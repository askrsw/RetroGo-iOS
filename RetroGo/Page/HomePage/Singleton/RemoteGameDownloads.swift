//
//  RemoteGameDownloads.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/26.
//  Copyright © 2026 haharsw. All rights reserved.
//
//  ---------------------------------------------------------------------------------
//  This file is part of RetroGo.
//  ---------------------------------------------------------------------------------
//
//  RetroGo is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  RetroGo is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <https://www.gnu.org/licenses/>.
//

import Foundation

/// One network operation and one publication per game. Each subscriber can
/// leave independently, including when its navigation controller disappears.
actor RemoteGameDownloads {
    static let shared = RemoteGameDownloads()
    typealias Update = @Sendable (String, Int64, Int64) -> Void
    typealias Lease = RemoteGameCache.Lease

    struct Pending: Error {
        let reason: RemoteGameCache.Failure
        let batch: RomTransferBatch
        let source: RemoteGameSource
    }

    private struct Listener {
        let continuation: CheckedContinuation<Lease, Error>
        let retain: Bool
        let update: Update
    }

    private final class Flight {
        let id = UUID()
        let progress = Progress(totalUnitCount: 0)
        var listeners = [UUID: Listener]()
        var work: Task<Void, Never>?
    }

    private enum Identity: Hashable {
        case game(String)
        case location(RemoteGameSource, Bool)
    }
    private var active = [Identity: Flight]()
    static let activityChanged = Notification.Name("RemoteGameDownloads.activityChanged")

    nonisolated static func notifyChange(personalDataDeleted: Bool = false) {
        Task { @MainActor in
            NotificationCenter.default.post(name: activityChanged, object: nil)
            if personalDataDeleted {
                NotificationCenter.default.post(name: .romCountChanged, object: nil)
            }
        }
    }

    func downloading(server: UUID, share: String, folder: String, games: [String: String]) -> Set<String> {
        var names = Set<String>()
        for identity in active.keys {
            switch identity {
            case .location(let source, _):
                if source.server == server && source.share == share && source.folder == folder { names.insert(source.filename) }
            case .game(let key):
                names.formUnion(games.compactMap { $0.value == key ? $0.key : nil })
            }
        }
        return names
    }

    func restore(key: String, allowOversize: Bool = false, staged: Pending? = nil,
                 update: @escaping Update) async throws -> Lease {
        if let hit = try await RemoteGameCache.shared.acquire(key: key) { return hit }
        let locations = try RemoteGameSource.locations(for: key, in: RetroRomPersistence.sqlite)
        var failure: Error = RemoteGameCache.Failure.incomplete
        let candidates = staged.map { pending in
            [pending.source] + locations.filter { $0 != pending.source }
        } ?? locations
        for source in candidates {
            try Task.checkCancellation()
            do {
                let result = try await fetch(source, expectedKey: key, allowOversize: allowOversize,
                                             staged: staged?.source == source ? staged?.batch : nil, update: update)
                guard result.key == key else { throw RemoteGameCache.Failure.sourceChanged(key) }
                return result
            } catch let pending as Pending {
                if case .exceedsLimit = pending.reason { throw pending }
                failure = pending.reason
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = error
            }
        }
        throw failure
    }

    func fetch(_ source: RemoteGameSource, client: (any RemoteFileProvider)? = nil,
               item: RemoteFileItem? = nil, retained: Bool = false, expectedKey: String? = nil,
               forceRefresh: Bool = false, ignoreMameAudit: Bool = false,
               allowOversize: Bool = false, replacing: String? = nil, staged: RomTransferBatch? = nil,
               update: @escaping Update) async throws -> Lease {
        try Task.checkCancellation()
        let key = try source.key(in: RetroRomPersistence.sqlite)
        if let expectedKey, key != expectedKey { throw RemoteGameCache.Failure.sourceChanged(expectedKey) }
        let identity = staged != nil || replacing != nil || forceRefresh || ignoreMameAudit
            ? Identity.location(source, ignoreMameAudit) : key.map(Identity.game) ?? .location(source, false)
        let token = UUID()
        let result: Lease = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let flight = active[identity] ?? Flight()
                flight.listeners[token] = Listener(continuation: continuation, retain: retained, update: update)
                guard flight.work == nil else { return }
                active[identity] = flight
                Self.notifyChange()
                let id = flight.id
                let progress = flight.progress
                flight.work = Task {
                    let notify: Update = { name, done, total in
                        Task { await self.report(identity, id: id, name: name, done: done, total: total) }
                    }
                    do {
                        let batch: RomTransferBatch
                        if let staged {
                            batch = staged
                        } else {
                            let provider: any RemoteFileProvider
                            if let client { provider = client }
                            else { provider = try await SMBConnections.reconnect(source) }
                            guard provider.serverID == source.server else { throw RemoteTransferError.unsafe }
                            let row: RemoteFileItem
                            if let item { row = item }
                            else {
                                let entries = try await provider.entries(share: source.share, path: source.folder)
                                guard let found = entries.first(where: { !$0.directory && $0.name == source.filename }) else {
                                    throw SMBFailure.missing(source.filename)
                                }
                                row = found
                            }
                            try Task.checkCancellation()
                            guard row.name == source.filename, !row.directory else { throw RemoteTransferError.unsafe }
                            batch = try await provider.receive(share: source.share, path: source.folder, selection: [row],
                                                               includeHidden: true, progress: progress, update: notify)
                            batch.sourceEntry = row
                            try await RemoteMameDependencies.prepare(batch, source: source, provider: provider,
                                                                     ignoreMameAudit: ignoreMameAudit,
                                                                     progress: progress, update: notify)
                        }
                        try Task.checkCancellation()
                        guard let current = active[identity], current.id == id else { return }
                        let retain = current.listeners.values.contains(where: \.retain)
                        notify(smbText("preparing"), 0, 0)
                        do {
                            let lease = try await RemoteGameCache.shared.publishAndAcquire(batch, source: source,
                                retained: retain, allowOversize: allowOversize, replacing: replacing, expectedKey: expectedKey)
                            await complete(identity, id: id, result: .success(lease))
                        } catch let reason as RemoteGameCache.Failure {
                            switch reason {
                            case .sourceChanged, .exceedsLimit: throw Pending(reason: reason, batch: batch, source: source)
                            default: throw reason
                            }
                        }
                    } catch {
                        await complete(identity, id: id, result: .failure(error))
                    }
                }
            }
        } onCancel: {
            Task { await self.cancel(identity, token: token) }
        }
        try Task.checkCancellation()
        // A late subscriber may have arrived while the cache actor was publishing.
        // Never report an automatic copy as a successful offline download.
        if retained { try await RemoteGameCache.shared.setRetained(true, key: result.key) }
        return result
    }

    private func report(_ identity: Identity, id: UUID, name: String, done: Int64, total: Int64) {
        guard let flight = active[identity], flight.id == id else { return }
        for listener in flight.listeners.values { listener.update(name, done, total) }
    }

    private func cancel(_ identity: Identity, token: UUID) {
        guard let flight = active[identity], let waiter = flight.listeners.removeValue(forKey: token) else { return }
        waiter.continuation.resume(throwing: CancellationError())
        if flight.listeners.isEmpty {
            active[identity] = nil
            Self.notifyChange()
            flight.progress.cancel()
            flight.work?.cancel()
        }
    }

    private func complete(_ identity: Identity, id: UUID, result: Swift.Result<Lease, Error>) async {
        guard let flight = active[identity], flight.id == id else { return }
        active[identity] = nil
        Self.notifyChange()
        let listeners = flight.listeners.values
        guard case .success(let lease) = result, listeners.count > 1 else {
            for listener in listeners { listener.continuation.resume(with: result) }
            return
        }
        // Register every reader before the first continuation can release its copy.
        let leases = await RemoteGameCache.shared.subscriberLeases(for: lease, count: listeners.count)
        for (listener, reader) in zip(listeners, leases) {
            listener.continuation.resume(returning: reader)
        }
    }
}
