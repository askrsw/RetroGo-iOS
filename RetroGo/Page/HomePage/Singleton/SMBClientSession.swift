//
//  SMBClientSession.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/24.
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
import AMSMB2
import ObjcHelper

func smbText(_ key: String) -> String {
    Bundle.localizedString(forKey: "smb_" + key)
}

/// Interpret transport errors at the failing call, including reconnects in nested folders.
enum SMBOperation {
    case shares, connect, list, download

    func failure(_ error: Error) -> Error {
        let ns = error as NSError
        guard ns.domain == NSPOSIXErrorDomain, let raw = Int32(exactly: ns.code),
              let code = POSIXErrorCode(rawValue: raw) else { return error }
        let key: String
        switch code {
        case .EPERM:
            key = self == .connect || self == .shares ? "connectionCheck" : "access"
        case .EAUTH: key = "auth"
        case .EACCES:
            switch self {
            case .shares: key = "shareList"
            case .connect: key = "auth"
            case .list, .download: key = "access"
            }
        case .ENOENT, .ENOTDIR:
            key = self == .connect ? "shareMissing" : "itemMissing"
        case .ENOSPC: return SMBFailure.space
        case .ECONNREFUSED: key = "refused"
        case .ENETDOWN, .ENETUNREACH, .EHOSTUNREACH, .EHOSTDOWN, .ETIMEDOUT: key = "offline"
        case .ECONNRESET, .ECONNABORTED, .ENOTCONN, .EPIPE: key = "disconnected"
        case .EPROTONOSUPPORT, .ENOTSUP: key = "protocol"
        default: return error
        }
        return NSError(domain: ns.domain, code: ns.code, userInfo: [
            NSLocalizedDescriptionKey: smbText(key), NSUnderlyingErrorKey: error
        ])
    }
}

enum SMBFailure: LocalizedError {
    case invalid, space, changed, encryptedShare, missing(String)
    var errorDescription: String? {
        switch self {
        case .invalid: return smbText("invalid")
        case .encryptedShare: return smbText("encryptedShare")
        case .space: return smbText("space")
        case .changed: return smbText("changed")
        case .missing(let path): return String(format: smbText("missing"), path)
        }
    }
}

extension AnalyticsEvent.RemoteErrorKind {
    static func classify(_ error: Error) -> Self {
        if let failure = error as? SMBFailure {
            switch failure {
            case .invalid: return .invalid
            case .encryptedShare: return .encryptedShare
            case .space, .changed, .missing: return .other
            }
        }
        if let reconnect = error as? RemoteReconnectError {
            return reconnect == .credentials ? .auth : .invalid
        }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, let raw = Int32(exactly: ns.code),
           let code = POSIXErrorCode(rawValue: raw) {
            switch code {
            case .EAUTH, .EACCES, .EPERM: return .auth
            case .ETIMEDOUT: return .timeout
            case .ECONNREFUSED: return .refused
            case .ENETDOWN, .ENETUNREACH, .EHOSTUNREACH, .EHOSTDOWN,
                 .ECONNRESET, .ECONNABORTED, .ENOTCONN, .EPIPE: return .offline
            default: return .other
            }
        }
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut: return .timeout
            case NSURLErrorCannotConnectToHost: return .refused
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                 NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return .offline
            case NSURLErrorUserAuthenticationRequired: return .auth
            case NSURLErrorBadURL, NSURLErrorUnsupportedURL: return .invalid
            default: return .other
            }
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return classify(underlying)
        }
        return .other
    }
}

enum SMBDevice: String, CaseIterable {
    case server, studio, mini, macbook, imac, macPro, pc, nas

    var symbol: String {
        switch self {
        case .server: return "server.rack"
        case .studio: return "macstudio"
        case .mini: return "macmini"
        case .macbook: return "laptopcomputer"
        case .imac: return "desktopcomputer"
        case .macPro: return "macpro.gen3"
        case .pc: return "pc"
        case .nas: return "externaldrive.connected.to.line.below"
        }
    }

    var analyticsDeviceType: AnalyticsEvent.RemoteDeviceType {
        switch self {
        case .pc: return .pc
        case .studio, .mini, .macbook, .imac, .macPro: return .mac
        case .nas: return .nas
        case .server: return .server
        }
    }

    static func identify(_ hint: String) -> Self {
        let words = hint.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let text = words.joined()
        if text.contains("macstudio") { return .studio }
        if text.contains("macmini") { return .mini }
        if text.contains("macbook") { return .macbook }
        if text.contains("imac") { return .imac }
        if text.contains("macpro") { return .macPro }
        if words.contains("nas") || ["synology","qnap","diskstation","truenas","unraid","asustor"].contains(where: text.contains) { return .nas }
        if words.contains("pc") || words.contains("desktop") || text.contains("windows") || words.contains("win") { return .pc }
        return .server
    }
}

struct SMBShortcut: Codable, Identifiable {
    var id = UUID()
    var server: UUID
    let share: String
    let path: String
    var name: String
    var symbol: String?
    var layout: Int?

    var valid: Bool {
        RemoteFileItem.valid(share) && (path.isEmpty || path.components(separatedBy: "/").allSatisfy(RemoteFileItem.valid))
    }

    func matches(_ other: Self) -> Bool {
        server == other.server && share == other.share && path == other.path
    }
}

extension AppSettings {
    var networkServers: [SMBServer] {
        get { (try? JSONDecoder().decode([SMBServer].self, from: smbServerData ?? Data())) ?? [] }
        set { if let data = try? JSONEncoder().encode(newValue) { smbServerData = data } }
    }

    var networkShortcuts: [SMBShortcut] {
        get { (try? JSONDecoder().decode([SMBShortcut].self, from: smbShortcutData ?? Data())) ?? [] }
        set { if let data = try? JSONEncoder().encode(newValue) { smbShortcutData = data } }
    }

    func markAccessed(_ id: UUID) {
        var servers = networkServers
        guard let index = servers.firstIndex(where: { $0.id == id }), servers[index].visited != true else { return }
        servers[index].visited = true
        networkServers = servers
    }

    func storeShortcut(_ shortcut: SMBShortcut) throws {
        var rows = networkShortcuts
        guard shortcut.valid else { throw RemoteTransferError.unsafe }
        guard !rows.contains(where: { $0.id != shortcut.id && $0.matches(shortcut) }) else {
            throw NSError(domain: "RetroGo.SMB", code: 1, userInfo: [NSLocalizedDescriptionKey: smbText("duplicateShortcut")])
        }
        if let index = rows.firstIndex(where: { $0.id == shortcut.id }) { rows[index] = shortcut }
        else { rows.append(shortcut) }
        networkShortcuts = rows
    }
}

struct SMBServer: Codable {
    var id = UUID()
    var name = ""
    var address = ""
    var user = ""
    var encrypted = false
    var visited: Bool?
    var device: String?
    var model: String?

    var resolvedDevice: SMBDevice {
        if let device, let choice = SMBDevice(rawValue: device) { return choice }
        if let model {
            let match = SMBDevice.identify(model)
            if match != .server { return match }
        }
        return SMBDevice.identify(name + " " + ((try? endpoint().url.host) ?? ""))
    }

    func endpoint() throws -> (url: URL, share: String?) {
        let input = address.lowercased().hasPrefix("smb://") ? address : "smb://" + address
        guard var parts = URLComponents(string: input), let host = parts.host, !host.isEmpty,
              !host.contains(where: \.isWhitespace), parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, (1...65535).contains(parts.port ?? AppConfig.shared.smbDefaultPort)
        else { throw SMBFailure.invalid }
        let names = parts.path.split(separator: "/").map(String.init)
        // AMSMB2 lists shares through IPC$ without encryption. Require a
        // direct share name when the user explicitly requires encryption.
        if encrypted && names.isEmpty { throw SMBFailure.encryptedShare }
        parts.path = ""
        guard names.count <= 1, names.allSatisfy(RemoteFileItem.valid), let url = parts.url else {
            throw SMBFailure.invalid
        }
        return (url, names.first)
    }
}

actor SMBClientSession: RemoteFileProvider {
    nonisolated let serverID: UUID
    private let manager: SMB2Manager
    private let encrypted: Bool

    init(server: SMBServer, password: String) throws {
        serverID = server.id
        let endpoint = try server.endpoint()
        let credential = server.user.isEmpty ? nil : URLCredential(user: server.user, password: password, persistence: .none)
        guard let client = SMB2Manager(url: endpoint.url, credential: credential) else { throw SMBFailure.invalid }
        client.timeout = AppConfig.shared.smbConnectionTimeout
        manager = client
        encrypted = server.encrypted
    }

    private init(serverID: UUID, manager: SMB2Manager, encrypted: Bool) {
        self.serverID = serverID
        self.manager = manager
        self.encrypted = encrypted
    }

    // Each manager has one current share. A reconnect from Recents must not
    // switch the share underneath a suspended browser transfer.
    func independentSession() throws -> SMBClientSession {
        guard let copy = manager.copy(with: nil) as? SMB2Manager else { throw SMBFailure.invalid }
        return SMBClientSession(serverID: serverID, manager: copy, encrypted: encrypted)
    }

    func entries(share name: String?, path: String) async throws -> [RemoteFileItem] {
        guard RemoteFileItem.validFolder(path), name != nil || path.isEmpty else { throw RemoteTransferError.unsafe }
        guard let name else {
            do {
                return try await manager.listShares().filter { RemoteFileItem.valid($0.name) }.map {
                    RemoteFileItem(name: $0.name, directory: true, size: 0)
                }
            } catch { throw SMBOperation.shares.failure(error) }
        }
        try await connect(name)
        return try await list(path)
    }

    private func connect(_ name: String) async throws {
        guard RemoteFileItem.valid(name) else { throw RemoteTransferError.unsafe }
        do { try await manager.connectShare(name: name, encrypted: encrypted) }
        catch { throw SMBOperation.connect.failure(error) }
    }

    private func list(_ path: String) async throws -> [RemoteFileItem] {
        try Task.checkCancellation()
        do {
            let rows = try await manager.contentsOfDirectory(atPath: path)
            let entries = rows.compactMap(Self.entry)
            guard Set(entries.map(\.name)).count == entries.count else { throw RemoteTransferError.unsafe }
            return entries
        } catch let error as RemoteTransferError { throw error }
        catch { throw SMBOperation.list.failure(error) }
    }

    private static func entry(_ values: [URLResourceKey: Any]) -> RemoteFileItem? {
        guard let name = values[.nameKey] as? String, RemoteFileItem.valid(name),
              values[.isSymbolicLinkKey] as? Bool == false,
              let folder = values[.isDirectoryKey] as? Bool,
              let size = (values[.fileSizeKey] as? NSNumber)?.int64Value, size >= 0 else { return nil }
        return RemoteFileItem(name: name, directory: folder, size: size,
                              modified: values[.contentModificationDateKey] as? Date,
                              hiddenAttribute: values[.isHiddenKey] as? Bool ?? false)
    }

    // Bound UI work on fast shares. Cancellation is still checked on every chunk.
    private final class ProgressGate: @unchecked Sendable {
        private let lock = NSLock()
        private let interval = AppConfig.shared.remoteProgressInterval
        private var next: TimeInterval = 0

        func shouldReport() -> Bool {
            lock.withLock {
                let now = ProcessInfo.processInfo.systemUptime
                guard now >= next else { return false }
                next = now + interval
                return true
            }
        }
    }

    /// Enumerate only the selected subtree, or the directories needed by a descriptor.
    func receive(share: String, path: String, selection: [RemoteFileItem], includeHidden: Bool = false, progress: Progress,
                 update: @escaping @Sendable (String, Int64, Int64) -> Void) async throws -> RomTransferBatch {
        guard RemoteFileItem.validFolder(path), !selection.isEmpty, selection.allSatisfy({ $0.size >= 0 && RemoteFileItem.valid($0.name) }),
              selection.count == 1 || selection.allSatisfy({ !$0.directory }) else {
            throw SMBFailure.invalid
        }
        try Task.checkCancellation()
        try await connect(share)
        let batch = try RomTransferBatch()
        let builder = RetroRomImportGroupBuilder()
        let fm = FileManager.default
        var listing = [String: [RemoteFileItem]]()
        var paths = [String: String]()
        var queue = [(String, RemoteFileItem)]()
        var total: Int64 = 0
        var received: Int64 = 0
        func join(_ parent: String, _ child: String) -> String { parent.isEmpty ? child : parent + "/" + child }
        func children(_ parent: String) async throws -> [RemoteFileItem] {
            if let cached = listing[parent] { return cached }
            let rows = try await list(join(path, parent))
            listing[parent] = rows
            return rows
        }
        func enqueue(_ relative: String, _ item: RemoteFileItem) throws {
            let key = relative.precomposedStringWithCanonicalMapping.lowercased()
            if let existing = paths[key] {
                guard existing.utf8.elementsEqual(relative.utf8) else { throw RemoteTransferError.unsafe }
                return
            }
            guard RemoteFileItem.validFolder(join(path, relative)), RemoteFileItem.valid(item.name),
                  item.size <= Int64.max - total else { throw RemoteTransferError.unsafe }
            paths[key] = relative
            queue.append((relative, item))
            if !item.directory { total += item.size }
        }
        for entry in selection { try enqueue(entry.name, entry) }
        if selection.count == 1, let first = selection.first, first.directory {
            batch.folder = batch.content.appendingPathComponent(first.name, isDirectory: true)
        }
        var index = 0
        while index < queue.count {
            try Task.checkCancellation()
            if progress.isCancelled { throw CancellationError() }
            let (relative, item) = queue[index]
            index += 1
            let url = batch.content.appendingPathComponent(relative)
            update(relative, received, total)
            if item.directory {
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
                // Keep the raw listing for descriptors that explicitly reference hidden tracks.
                for child in try await children(relative) where includeHidden || !child.isHidden {
                    try enqueue(join(relative, child.name), child)
                }
                continue
            }
            let ext = url.pathExtension.lowercased()
            if ["cue", "m3u", "lst", "gdi"].contains(ext), item.size > AppConfig.shared.remoteDescriptorByteLimit {
                throw RemoteTransferError.unsafe
            }
            if let capacity = try batch.root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
               Int64(capacity) < total - received { throw SMBFailure.space }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let start = received, expected = total
            let gate = ProgressGate()
            do {
                try await manager.downloadItem(atPath: join(path, relative), to: url) { bytes, _ in
                    guard !progress.isCancelled, bytes >= 0, bytes <= item.size else { return false }
                    if bytes == item.size || gate.shouldReport() { update(relative, start + bytes, expected) }
                    return true
                }
            } catch {
                if progress.isCancelled { throw CancellationError() }
                throw SMBOperation.download.failure(error)
            }
            if progress.isCancelled { throw CancellationError() }
            try Task.checkCancellation()
            let source = try RetroRomImportGroupBuilder.SourceFile(relativePath: relative, url: url)
            guard source.fileSize == item.size else { throw SMBFailure.changed }
            received += item.size
            batch.files.append(url)

            guard builder.descriptorType(for: ext) != nil else { continue }
            let parent = (relative as NSString).deletingLastPathComponent
            var siblings = [RetroRomImportGroupBuilder.SourceFile]()
            if ext == "mds" || ext == "ccd" {
                siblings = try await children(parent).filter { !$0.directory }.map {
                    let member = join(parent, $0.name)
                    return .init(relativePath: member, url: batch.content.appendingPathComponent(member), fileSize: Int($0.size))
                }
            }
            for ref in try builder.remoteReferences(source, siblings: siblings) {
                let parts = ref.components(separatedBy: "/")
                guard parts.allSatisfy(RemoteFileItem.valid), batch.folder == nil || parts.first == selection.first?.name else {
                    throw RemoteTransferError.unsafe
                }
                if paths[ref.lowercased()] == ref { continue }
                var directory = ""
                for (i, part) in parts.enumerated() {
                    let rows = try await children(directory)
                    var match = rows.first { $0.name == part }
                    if match == nil {
                        let candidates = rows.filter { $0.name.caseInsensitiveCompare(part) == .orderedSame }
                        guard candidates.count <= 1 else { throw RemoteTransferError.unsafe }
                        match = candidates.first
                    }
                    guard let child = match,
                          child.directory == (i < parts.count - 1) else { throw SMBFailure.missing(ref) }
                    directory = join(directory, child.name)
                    if !child.directory { try enqueue(directory, child) }
                }
            }
        }
        guard !batch.files.isEmpty else { throw SMBFailure.changed }
        return batch
    }
}
