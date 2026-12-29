//
//  RemoteLibraryDestinationController.swift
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

import UIKit
import os
import ObjcHelper

/// Coordinates choosing a local Library destination via `RetroRomLocationSelector`
/// and running the remote-to-library copy flow with `RetroRomActivityView`.
@MainActor
final class RemoteLibraryDestinationController {
    typealias Prepare = (@escaping RemoteGameDownloads.Update) async throws -> RemoteGameCache.Lease

    @MainActor
    private final class Selection {
        let walk: RemoteGameWalk?
        let prepare: Prepare?
        let cachedKeys: [String]
        private var cachedIndex = 0
        private var ignoreMameAudit = false
        var targets = [[String]: String]()
        var copied = 0
        var skipped = 0
        var failed = 0
        var usedCopyAnyway = false
        private var analyticsSettled = false

        var analyticsSource: AnalyticsEvent.RemoteCopySource {
            walk != nil ? .remoteBrowser : .remoteCached
        }

        func settleAnalytics() {
            guard !analyticsSettled else { return }
            analyticsSettled = true
            AnalyticsService.shared.remoteCopyToLibrary(source: analyticsSource,
                                                        copied: copied,
                                                        skipped: skipped,
                                                        failed: failed,
                                                        usedCopyAnyway: usedCopyAnyway)
        }

        init(walk: RemoteGameWalk? = nil, prepare: Prepare? = nil, cachedKeys: [String] = []) {
            self.walk = walk
            self.prepare = prepare
            self.cachedKeys = cachedKeys
        }

        var canSkip: Bool {
            walk?.current != nil || (!cachedKeys.isEmpty && cachedIndex < cachedKeys.count)
        }

        var canIgnoreMameAudit: Bool {
            walk?.current != nil
        }

        func ignoreMameAuditForCurrent() {
            ignoreMameAudit = true
            usedCopyAnyway = true
        }

        var currentDescription: String? {
            if let current = walk?.current { return current.path }
            guard !cachedKeys.isEmpty, cachedIndex < cachedKeys.count else { return nil }
            return RetroRomPersistence.shared.getFileItem(key: cachedKeys[cachedIndex])?.itemName
        }

        func next(update: @escaping RemoteGameDownloads.Update) async throws -> RemoteGameCache.Lease? {
            if !cachedKeys.isEmpty {
                while cachedIndex < cachedKeys.count {
                    let key = cachedKeys[cachedIndex]
                    if RetroRomPersistence.shared.getFileItem(key: key)?.remoteCopy != nil {
                        skipped += 1
                        cachedIndex += 1
                        continue
                    }
                    guard let lease = try await RemoteGameCache.shared.acquire(key: key) else {
                        throw RemoteGameCache.Failure.incomplete
                    }
                    return lease
                }
                return nil
            }
            guard let walk else { return copied == 0 ? try await prepare?(update) : nil }
            while let entry = try await walk.next() {
                guard entry.item.playable else {
                    walk.advance()
                    continue
                }
                let source = RemoteGameSource(server: walk.provider.serverID, share: walk.share, path: walk.remotePath(entry))
                let changed = try source.changed(entry.item, in: RetroRomPersistence.sqlite)
                if !changed, let key = try source.key(in: RetroRomPersistence.sqlite),
                   let existing = RetroRomPersistence.shared.getFileItem(key: key), let json = existing.remoteCopy {
                    let local = try RemoteGameCache.LibraryCopy.decode(json)
                    skipped += 1
                    advance(key: key, dependencies: Array(local.dependencies.keys))
                    continue
                }
                if !changed, let hit = try await RemoteGameCache.shared.acquire(source: source) { return hit }
                let ignoreAudit = ignoreMameAudit
                ignoreMameAudit = false
                do {
                    let lease = try await RemoteGameDownloads.shared.fetch(source, client: walk.provider, item: entry.item,
                        forceRefresh: changed, ignoreMameAudit: ignoreAudit, allowOversize: true, update: update)
                    if RetroRomPersistence.shared.getFileItem(key: lease.key)?.remoteCopy != nil {
                        skipped += 1
                        advance(key: lease.key, dependencies: Array(lease.dependencies.keys))
                        continue
                    }
                    return lease
                } catch is RemoteMameDependencies.SupportArchive {
                    walk.advance(ignored: true)
                }
            }
            return nil
        }

        func advance(key: String, dependencies: [String]) {
            ignoreMameAudit = false
            if !cachedKeys.isEmpty {
                if cachedIndex < cachedKeys.count && cachedKeys[cachedIndex] == key {
                    cachedIndex += 1
                }
                return
            }
            guard let walk else { return }
            let members = RetroRomPersistence.shared.getGameFileSubItems(key: key) ?? []
            walk.advance(members: members.filter { $0.fileRole != .entry }.map(\.rawName) + dependencies)
        }

        func skipCurrent() {
            ignoreMameAudit = false
            skipped += 1
            if let walk {
                walk.advance()
            } else if cachedIndex < cachedKeys.count {
                cachedIndex += 1
            }
        }
    }

    private weak var host: UIViewController?
    private let folderKey: String
    private let selection: Selection
    private var operation: Task<Void, Never>?
    private var activityView: RetroRomActivityView?

    private static var copyingTitle: String {
        Bundle.localizedString(forKey: "homepage_location_selector_copying_to_library")
    }

    static func sourceCard(for item: RetroRomBaseItem) -> RetroRomLocationSelector.SourceCard {
        RetroRomLocationSelector.SourceCard(
            title: item.itemName,
            subtitle: copyingTitle,
            item: item,
            symbolName: item.isFolder ? "folder.fill" : "gamecontroller.fill"
        )
    }

    static func sourceCard(title: String,
                           item: RetroRomBaseItem? = nil,
                           symbolName: String = "gamecontroller.fill") -> RetroRomLocationSelector.SourceCard {
        RetroRomLocationSelector.SourceCard(
            title: title,
            subtitle: copyingTitle,
            item: item,
            symbolName: symbolName
        )
    }

    static func show(from host: UIViewController,
                     source: RetroRomLocationSelector.SourceCard,
                     selected: String = "root",
                     prepare: @escaping Prepare) {
        show(from: host, source: source, selected: selected, selection: Selection(prepare: prepare))
    }

    static func show(from host: UIViewController,
                     source: RetroRomLocationSelector.SourceCard,
                     selected: String = "root",
                     cachedKeys: [String]) {
        show(from: host, source: source, selected: selected, selection: Selection(cachedKeys: cachedKeys))
    }

    static func show(from host: UIViewController,
                     source: RetroRomLocationSelector.SourceCard,
                     selected: String,
                     walk: RemoteGameWalk) {
        show(from: host, source: source, selected: selected, selection: Selection(walk: walk))
    }

    private static func show(from host: UIViewController,
                             source: RetroRomLocationSelector.SourceCard,
                             selected: String,
                             selection: Selection) {
        guard RetroRomFileManager.shared.folderItem(key: "root") != nil else {
            host.smbAlert(smbText("target"))
            return
        }
        let initialKey = RetroRomFileManager.shared.folderItem(key: selected) != nil ? selected : "root"
        let selector = RetroRomLocationSelector(source: source, initialFolderKey: initialKey) { [weak host] folderKey in
            guard let host else { return }
            let coordinator = RemoteLibraryDestinationController(host: host, folderKey: folderKey, selection: selection)
            coordinator.copyGame()
        }
        host.present(UINavigationController(rootViewController: selector), animated: true)
    }

    private init(host: UIViewController, folderKey: String, selection: Selection) {
        self.host = host
        self.folderKey = folderKey
        self.selection = selection
    }

    private func showActivity() {
        let title = Self.copyingTitle
        let view = RetroRomActivityView(mainTitle: title,
                                        keepScreenAwake: true,
                                        cancelTitle: smbText("cancel")) { [weak self] in
            self?.cancelCopy()
        }
        view.activeMessage(smbText("preparing"), title: title)
        view.install()
        activityView = view
    }

    private func cancelCopy() {
        operation?.cancel()
        selection.settleAnalytics()
        dismissActivity(animated: true)
    }

    private func dismissActivity(animated: Bool) {
        guard let view = activityView else { return }
        activityView = nil
        view.dismiss(animated: animated)
    }

    private func commit(_ lease: RemoteGameCache.Lease) async throws -> String? {
        let members = RetroRomPersistence.shared.getGameFileSubItems(key: lease.key)?
            .filter { $0.fileRole != .entry }.map(\.rawName) ?? []
        let dependencyKeys = Array(lease.dependencies.keys)
        let destination: RemoteGameWalk.Destination
        if let walk = selection.walk, let entry = walk.current {
            destination = walk.destination(for: entry, members: members, dependencies: dependencyKeys,
                                           playable: { $0.playable },
                                           isSupportArchive: Self.isMameSupportArchive)
        } else {
            destination = RemoteGameWalk.Destination(folders: [], preferredDisplayName: nil)
        }
        let names = destination.folders
        // Keep destination mappings scoped to the chosen Library folder.
        var path = [folderKey]
        var parent = folderKey
        for name in names {
            guard let key = selection.targets[path + [name]] else { break }
            path.append(name)
            parent = key
        }
        let missing = Array(names.dropFirst(path.count - 1))
        let keys = try await RemoteGameCache.shared.copyToLibrary(lease, parent: parent, subfolders: missing)
        let manager = RetroRomFileManager.shared
        manager.invalidateLibraryLocation(lease.key)
        for (name, key) in zip(missing, keys) {
            path.append(name)
            selection.targets[path] = key
            manager.folderItem(key: parent)?.addSubItemKeys(newFolderKeys: [key], newFileKeys: [])
            parent = key
        }
        manager.folderItem(key: parent)?.addSubItemKeys(newFolderKeys: [], newFileKeys: [lease.key])
        await applyDisplayNameIfNeeded(key: lease.key, preferredDisplayName: destination.preferredDisplayName)
        return keys.first
    }

    private static func isConnectionError(_ reason: Error) -> Bool {
        if (reason as NSError).domain == NSPOSIXErrorDomain || reason is RemoteReconnectError {
            return true
        }
        if let failure = reason as? SMBFailure {
            switch failure {
            case .invalid, .encryptedShare:
                return true
            case .missing, .space, .changed:
                return false
            }
        }
        return false
    }

    private static func isRetryableError(_ reason: Error) -> Bool {
        if reason is RemoteMameDependencies.Missing { return false }
        if let failure = reason as? SMBFailure {
            switch failure {
            case .missing, .space, .changed:
                return false
            case .invalid, .encryptedShare:
                return true
            }
        }
        return true
    }

    private static func isMameSupportArchive(_ item: RemoteFileItem) -> Bool {
        guard !item.directory else { return false }
        let ext = (item.name as NSString).pathExtension.lowercased()
        guard MameBiosFolder.archiveExtensions.contains(ext) else { return false }
        let baseName = (item.name as NSString).deletingPathExtension
        return MameRomSetPersistence.shared.machine(named: baseName)?.isSupportSet == true
    }

    private static func hasDefaultDisplayName(_ item: RetroRomFileItem) -> Bool {
        guard let showName = item.showName?.trimmingCharacters(in: .whitespacesAndNewlines), !showName.isEmpty else {
            return true
        }
        let baseName = (item.rawName as NSString).deletingPathExtension
        return showName == item.rawName || showName == baseName
    }

    private func applyDisplayNameIfNeeded(key: String, preferredDisplayName: String?) async {
        guard let item = RetroRomFileManager.shared.fileItem(key: key),
              Self.hasDefaultDisplayName(item) else { return }

        if let preferred = preferredDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !preferred.isEmpty {
            _ = item.updateShowName(preferred)
            return
        }

        guard item.fileGroupType == .single,
              let entryPath = item.entryPath,
              MameBiosFolder.archiveExtensions.contains((item.rawName as NSString).pathExtension.lowercased()) else {
            return
        }

        let rawName = item.rawName
        let displayName: String? = await Task.detached(priority: .userInitiated) {
            guard MameCatalogBuilder.shared.waitUntilReady(),
                  let match = MameArchiveIdentifier.identify(archiveAtPath: entryPath, fileName: rawName),
                  !match.machine.isSupportSet else { return nil }
            MameImportScreener.recordImportedGames([(key, match)])
            return MameGameNameLocalizer.shared.displayName(for: match.machine)
        }.value

        if let displayName,
           let current = RetroRomFileManager.shared.fileItem(key: key),
           Self.hasDefaultDisplayName(current) {
            _ = current.updateShowName(displayName)
        }
    }

    private func removeRemoteCache(key: String, generation: UUID) async {
        do {
            try await RemoteGameCache.shared.remove(key: key, generation: generation)
        } catch RemoteGameCache.Failure.busy {
            RetroGoLogger.library.notice("Skipped removing remote cache after library copy because it is busy: \(key, privacy: .public)")
        } catch {
            RetroGoLogger.library.notice("Failed to remove remote cache after library copy for \(key, privacy: .public): \(String(describing: error))")
        }
    }

    private func postImportNotifications(createdFolderKey: String?, fileKey: String) {
        NotificationCenter.default.post(name: .romCountChanged, object: nil)
        NotificationCenter.default.post(name: RemoteGameDownloads.activityChanged, object: nil)
        if let created = createdFolderKey {
            NotificationCenter.default.post(name: .retroFolderImported, object: nil,
                                            userInfo: ["folderKey": created, "fileKeys": [fileKey]])
        } else {
            NotificationCenter.default.post(name: .retroFileImported, object: nil, userInfo: ["fileKeys": [fileKey]])
        }
    }

    private func copyGame() {
        guard operation == nil else { return }
        showActivity()
        operation = Task { [self] in
            var committed = [String]()
            defer {
                operation = nil
                dismissActivity(animated: false)
                if !committed.isEmpty {
                    RetroRomAutoCoreDetector.detectAndAssignInBackground(fileKeys: committed) { _ in }
                }
            }
            do {
                while true {
                    try Task.checkCancellation()
                    let meter = RemoteTransferMeter()
                    guard let lease = try await selection.next(update: { [weak self] name, bytes, total in
                        DispatchQueue.main.async {
                            guard let self, self.operation != nil, let activity = self.activityView else { return }
                            let fraction: Float? = total > 0 ? Float(bytes) / Float(total) : nil
                            activity.updateProgress(fraction, detail: meter.progress(bytes, total), message: name)
                        }
                    }) else { break }
                    try Task.checkCancellation()
                    if let activity = activityView {
                        let displayName = RetroRomPersistence.shared.getFileItem(key: lease.key)?.itemName
                            ?? lease.entry.lastPathComponent
                        activity.updateProgress(nil, detail: nil, message: displayName)
                    }
                    let key = lease.key
                    let generation = lease.generation
                    let dependencyKeys = Array(lease.dependencies.keys)
                    let createdFolderKey = try await commit(lease)
                    await RemoteGameCache.shared.release(lease)
                    await removeRemoteCache(key: key, generation: generation)
                    postImportNotifications(createdFolderKey: createdFolderKey, fileKey: key)
                    committed.append(key)
                    selection.copied += 1
                    selection.advance(key: key, dependencies: dependencyKeys)
                }
                dismissActivity(animated: false)
                selection.settleAnalytics()
                guard let host, host.viewIfLoaded?.window != nil else { return }
                guard selection.copied > 0 || selection.skipped > 0 else {
                    host.smbAlert(smbText("noGames"))
                    return
                }
                let message = selection.copied == 1 && selection.skipped == 0 ? smbText("copied") :
                    String(format: smbText("copySummary"), selection.copied, selection.skipped)
                host.smbAlert(message)
            } catch {
                dismissActivity(animated: false)
                if Task.isCancelled {
                    selection.settleAnalytics()
                    return
                }
                selection.failed += 1
                guard let host, host.viewIfLoaded?.window != nil else {
                    selection.settleAnalytics()
                    return
                }
                operation = nil
                let reason = (error as? RemoteGameDownloads.Pending)?.reason ?? error
                let prefix = selection.currentDescription.map { $0 + "\n" } ?? ""
                let alert = UIAlertController(title: smbText("copy"), message: prefix + reason.localizedDescription,
                                              preferredStyle: .alert)
                if Self.isRetryableError(reason) {
                    alert.addAction(UIAlertAction(title: smbText("retry"), style: .default) { _ in
                        Vibration.selection.vibrate()
                        self.copyGame()
                    })
                }
                if reason is RemoteMameDependencies.Missing, selection.canIgnoreMameAudit {
                    alert.addAction(UIAlertAction(title: smbText("copyAnyway"), style: .default) { _ in
                        Vibration.selection.vibrate()
                        self.selection.ignoreMameAuditForCurrent()
                        self.copyGame()
                    })
                }
                if Self.isConnectionError(reason) {
                    host.addSMBHelp(to: alert)
                }
                if selection.canSkip {
                    alert.addAction(UIAlertAction(title: smbText("skip"), style: .default) { _ in
                        Vibration.selection.vibrate()
                        self.selection.skipCurrent()
                        self.copyGame()
                    })
                }
                alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in
                    Vibration.selection.vibrate()
                    self.selection.settleAnalytics()
                })
                host.present(alert, animated: true)
            }
        }
    }
}
