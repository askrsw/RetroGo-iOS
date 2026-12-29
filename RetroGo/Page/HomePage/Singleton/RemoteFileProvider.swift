//
//  RemoteFileProvider.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/25.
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
import ObjcHelper

enum RemoteTransferError: LocalizedError {
    case unsafe, target

    var errorDescription: String? {
        switch self {
        case .unsafe: return Bundle.localizedString(forKey: "smb_unsafe")
        case .target: return Bundle.localizedString(forKey: "smb_target")
        }
    }
}

/// A directory snapshot. Names are relative to the current volume and path.
struct RemoteFileItem: Sendable {
    let name: String
    let directory: Bool
    let size: Int64

    var modified: Date?
    var hiddenAttribute = false
    var cached: Cached?
    var downloading = false
    var dateSubtitle: String?
    var displaySize: Int64?

    struct Cached: Sendable, Equatable {
        let key: String
        let generation: UUID
        let retained: Bool
    }

    func matchesSource(bytes: Int64?, timestamp: Double?) -> Bool {
        if let bytes, bytes != size { return false }
        guard let timestamp, let modified else { return true }
        return abs(timestamp - modified.timeIntervalSince1970) <= 0.001
    }

    var isHidden: Bool {
        hiddenAttribute || name.hasPrefix(".") || Self.hiddenNames.contains(name.lowercased())
    }

    private static let hiddenNames: Set<String> = [
        "desktop.ini", "thumbs.db", "@eadir", "#recycle", "$recycle.bin",
        "system volume information", "__macosx", "ehthumbs.db",
        "@recycle", "@recently-snapshot", "#snapshot"
    ]

    static func validFolder(_ path: String) -> Bool {
        if path.isEmpty { return true }
        let parts = path.components(separatedBy: "/")
        return parts.count <= AppConfig.shared.remoteMaximumPathDepth && parts.allSatisfy(valid)
    }

    static func valid(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." &&
        name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:\0")) == nil
    }
}

/// Expand one selected directory at a time. Leave the current row in place
/// until its game commits so retries never repeat completed downloads.
@MainActor
final class RemoteGameWalk {
    struct Entry {
        let folders: [String]
        let item: RemoteFileItem
        var path: String { (folders + [item.name]).joined(separator: "/") }
    }

    struct Destination: Equatable {
        let folders: [String]
        let preferredDisplayName: String?
    }

    let provider: any RemoteFileProvider
    let share: String
    private let base: String
    private let includeHidden: Bool
    private var pending = [Entry]()
    private var consumed = Set<String>()
    private var leafDirectories = [[String]: [RemoteFileItem]]()
    private var ignoredPaths = Set<String>()
    var current: Entry? { pending.last }

    init(provider: any RemoteFileProvider, share: String, base: String, rows: [RemoteFileItem], includeHidden: Bool) {
        self.provider = provider
        self.share = share
        self.base = base
        self.includeHidden = includeHidden
        push(rows, folders: [])
    }

    private func push(_ rows: [RemoteFileItem], folders: [String]) {
        func priority(_ item: RemoteFileItem) -> Int {
            if item.directory { return 4 }
            switch (item.name as NSString).pathExtension.lowercased() {
            case "m3u", "lst": return 0
            case "cue", "gdi", "mds", "ccd": return 1
            case "chd": return 3
            default: return 2
            }
        }
        for item in rows.sorted(by: { priority($0) < priority($1) }).reversed() {
            pending.append(Entry(folders: folders, item: item))
        }
    }

    func remotePath(_ entry: Entry) -> String {
        base.isEmpty ? entry.path : base + "/" + entry.path
    }

    func next() async throws -> Entry? {
        while let entry = current {
            try Task.checkCancellation()
            guard entry.folders.count < AppConfig.shared.remoteMaximumPathDepth,
                  RemoteFileItem.valid(entry.item.name) else { throw RemoteTransferError.unsafe }
            if consumed.contains(entry.path) {
                pending.removeLast()
                continue
            }
            guard entry.item.directory else { return entry }
            let rows = try await provider.entries(share: share, path: remotePath(entry))
            try Task.checkCancellation()
            pending.removeLast()
            let visible = rows.filter { includeHidden || !$0.isHidden }
            let childFolders = entry.folders + [entry.item.name]
            if !visible.contains(where: \.directory) {
                leafDirectories[childFolders] = visible
            }
            push(visible, folders: childFolders)
        }
        return nil
    }

    /// Metadata only. Descriptor members and support sets can reduce the
    /// final count. Referenced files outside the selection may add bytes.
    func estimate(playable: (RemoteFileItem) -> Bool,
                  update: (Int, Int64) -> Void) async throws -> (games: Int, bytes: Int64) {
        var games = 0
        var bytes: Int64 = 0
        var scanned = 0
        while let entry = try await next() {
            let row = entry.item
            if playable(row) { games += 1 }
            guard row.size >= 0, row.size <= Int64.max - bytes else { throw RemoteTransferError.unsafe }
            bytes += row.size
            advance()
            scanned += 1
            if scanned.isMultiple(of: 128) {
                update(games, bytes)
                await Task.yield()
            }
        }
        return (games, bytes)
    }

    /// Resolves local destination folders and optional absorbed folder display name.
    /// A leaf directory with no subdirectories and a single playable game group
    /// is flattened into its parent and its folder name becomes the preferred title.
    func destination(for entry: Entry,
                     members: [String] = [],
                     dependencies: [String] = [],
                     playable: (RemoteFileItem) -> Bool,
                     isSupportArchive: (RemoteFileItem) -> Bool = { _ in false }) -> Destination {
        guard !entry.folders.isEmpty,
              let files = leafDirectories[entry.folders] else {
            return Destination(folders: entry.folders, preferredDisplayName: nil)
        }
        var owned = Set<String>([entry.item.name.lowercased()])
        for name in members {
            owned.insert(name.lowercased())
        }
        for dep in dependencies {
            owned.insert(dep.lowercased())
        }
        let hasOtherPlayable = files.contains { file in
            let lower = file.name.lowercased()
            if owned.contains(lower) { return false }
            let fullPath = (entry.folders + [file.name]).joined(separator: "/").lowercased()
            if ignoredPaths.contains(fullPath) { return false }
            return playable(file) && !isSupportArchive(file)
        }
        guard !hasOtherPlayable else {
            return Destination(folders: entry.folders, preferredDisplayName: nil)
        }
        return Destination(folders: Array(entry.folders.dropLast()),
                           preferredDisplayName: entry.folders.last)
    }

    func advance(members: [String] = [], ignored: Bool = false) {
        guard let entry = pending.popLast() else { return }
        if ignored {
            ignoredPaths.insert(entry.path.lowercased())
        }
        for name in members {
            consumed.insert((entry.folders + [name]).joined(separator: "/"))
        }
        if !entry.folders.isEmpty, pending.last?.folders != entry.folders {
            leafDirectories.removeValue(forKey: entry.folders)
        }
    }
}

/// Preserve each folder root and keep loose descriptor sets together.
struct RemoteImportPlan {
    let groups: [[RemoteFileItem]]

    init(_ selection: [RemoteFileItem]) {
        let files = selection.filter { !$0.directory }
        groups = (files.isEmpty ? [] : [files]) + selection.filter(\.directory).map { [$0] }
    }

    struct Report {
        var imported = 0
        var failed = 0
        var cancelled = false
        var notices = [(name: String?, message: String)]()
        var retry = [RemoteFileItem]()
        var error: Error?
    }

    /// Each operation must finish both staging and the local database commit.
    /// Only failed transfers can be retried without repeating a commit.
    @MainActor
    func run(_ operation: (Int, [RemoteFileItem]) async throws -> RemoteImportResult) async -> Report {
        var report = Report()
        for (index, group) in groups.enumerated() {
            if Task.isCancelled { report.cancelled = true; break }
            let name = group.count == 1 ? group[0].name : nil
            do {
                let result = try await operation(index, group)
                report.imported += result.imported
                report.failed += result.failed
                if let message = result.message { report.notices.append((name, message)) }
                if result.cancelled { report.cancelled = true; break }
            } catch {
                if Task.isCancelled || error is CancellationError { report.cancelled = true; break }
                report.failed += 1
                report.error = error
                report.notices.append((name, error.localizedDescription))
                if case RemoteTransferError.target = error {
                    report.retry.removeAll()
                    break
                }
                report.retry.append(contentsOf: group)
            }
        }
        return report
    }
}

protocol RemoteFileProvider: Actor {
    nonisolated var serverID: UUID { get }
    func entries(share: String?, path: String) async throws -> [RemoteFileItem]
    func receive(share: String, path: String, selection: [RemoteFileItem], includeHidden: Bool,
                 progress: Progress, update: @escaping @Sendable (String, Int64, Int64) -> Void) async throws -> RomTransferBatch
}

struct RemoteImportResult {
    let imported: Int
    let failed: Int
    let cancelled: Bool
    let message: String?
}

/// A batch lives through download, optional preview and the asynchronous importer.
final class RomTransferBatch {
    private static let base: URL = {
        let base = AppConfig.shared.remoteTransferFolder
        // Executed once per process, before any active batches exist.
        try? FileManager.default.removeItem(at: base)
        #if DEBUG
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        #endif
        return base
    }()
    static func prepareStorage() { _ = base }

    let root: URL
    let content: URL
    let saves: URL
    var folder: URL?
    var files = [URL]()
    var sourceEntry: RemoteFileItem?
    // Session-relative MAME files are not part of the game's identity.
    var dependencies = [String: Int64]()
    var detectedCoreID: String?

    init() throws {
        root = Self.base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let config = AppConfig.shared
        content = root.appendingPathComponent(config.remoteTransferContentName, isDirectory: true)
        saves = root.appendingPathComponent(config.remotePreviewSavesName, isDirectory: true)
        try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
    }

    func relativePath(of url: URL) throws -> String {
        let prefix = content.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(prefix) else { throw RemoteTransferError.unsafe }
        return String(path.dropFirst(prefix.count))
    }

    deinit {
        let directory = root
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: directory) }
    }
}
