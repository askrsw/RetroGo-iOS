//
//  RemoteGameCache.swift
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
import CryptoKit
import zlib
import SQLite
import os

/// Serializes ROM cache access and explicit deletion of remote-only game data.
actor RemoteGameCache {
    static let shared = RemoteGameCache()

    enum Failure: LocalizedError {
        case conflict, busy, incomplete, exceedsLimit
        case sourceChanged(String)

        var errorDescription: String? {
            switch self {
            case .conflict: return smbText("conflict")
            case .busy: return smbText("busy")
            case .incomplete: return smbText("incomplete")
            case .exceedsLimit: return smbText("oversize")
            case .sourceChanged: return smbText("restoreChanged")
            }
        }
    }

    struct Copy: Sendable {
        let key: String
        let generation: UUID
        let retained: Bool
        let bytes: Int64
        let dependencies: [String: Int64]
    }

    struct PersonalDataRecord: Sendable {
        let key: String
        let hasCache: Bool
        let dataBytes: Int64
        let stateCount: Int
    }

    private struct CoverInfoFilename: Decodable {
        let customFileName: String?
    }

    final class Lease: Sendable {
        let key: String
        let entry: URL
        let saves: URL
        let dependencies: [String: String]
        let generation: UUID
        fileprivate let id = UUID()

        fileprivate init(key: String, generation: UUID, entry: URL, saves: URL, dependencies: [String: String]) {
            self.key = key
            self.generation = generation
            self.entry = entry
            self.saves = saves
            self.dependencies = dependencies
        }

        // Also covers a cancelled picker, a denied Pro gate and a rejected presentation.
        deinit {
            let token = id
            Task { await RemoteGameCache.shared.release(token) }
        }
    }

    private let fm = FileManager.default
    private let automatic: URL
    private let offline: URL
    private var leases = [UUID: String]()
    // Promotion can finish while another subscriber is using the automatic copy.
    private var retired = [String: Copy]()
    private var db: Connection { RetroRomPersistence.sqlite }

    private init() {
        let config = AppConfig.shared
        automatic = config.remoteGameCacheFolder
        offline = config.remoteOfflineFolder
    }

    func prepareStorage() {
        do {
            try retryPendingCleanup()
        } catch {
            RetroGoLogger.library.error("Remote cleanup remains pending: \(String(describing: error))")
        }
        do {
            let config = AppConfig.shared
            let roots = [automatic, offline, config.legacyRemoteCacheFolder, config.legacyRemoteOfflineFolder]
            if !roots.contains(where: { fm.fileExists(atPath: $0.path) }),
               try db.scalar("SELECT 1 FROM remote_cache LIMIT 1") == nil { return }
            _ = try reconcile()
            try trim()
        } catch {
            RetroGoLogger.library.error("Remote cache reconciliation failed: \(String(describing: error))")
        }
    }

    func summary() throws -> (count: Int, bytes: Int64) {
        guard let row = try db.prepare("SELECT COUNT(*),COALESCE(SUM(byte_count),0) FROM remote_cache").makeIterator().next(),
              let count = row[0] as? Int64, let bytes = row[1] as? Int64 else { throw Failure.incomplete }
        return (Int(count), bytes)
    }

    private func root(_ retained: Bool) throws -> URL {
        var url = retained ? offline : automatic
        let parent = url.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try Self.check(parent)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw RemoteTransferError.unsafe
        }
        if retained {
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try url.setResourceValues(flags)
        }
        return url
    }

    private func directory(_ copy: Copy) throws -> URL {
        let name = copy.generation.uuidString
        return try root(copy.retained).appendingPathComponent(name, isDirectory: true)
    }

    // Move only indexed generations from earlier development builds. Never
    // merge directories or remove an old copy when migration is interrupted.
    private func migrateIfNeeded(_ copy: Copy, to target: URL) throws {
        let config = AppConfig.shared
        let legacy = copy.retained ? config.legacyRemoteOfflineFolder : config.legacyRemoteCacheFolder
        guard !fm.fileExists(atPath: target.path), fm.fileExists(atPath: legacy.path) else { return }
        try Self.check(legacy)
        let source = legacy.appendingPathComponent(copy.generation.uuidString, isDirectory: true)
        guard fm.fileExists(atPath: source.path) else { return }
        try Self.check(source)
        try fm.moveItem(at: source, to: target)
    }

    // The home screen needs a small preview, not a filesystem audit. Full
    // validation remains mandatory when acquiring a lease and in reconcile().
    func homePreview(limit: Int) throws -> (count: Int, bytes: Int64, copies: [Copy]) {
        let totals = try summary()
        let copies = limit > 0 ? try records(recentLimit: limit) : []
        return (totals.count, totals.bytes, copies)
    }

    private func records(key: String? = nil, recentLimit: Int? = nil) throws -> [Copy] {
        let columns = "SELECT rom_key,generation,retained,byte_count,dependencies FROM remote_cache "
        let rows: Statement
        if let recentLimit {
            rows = try db.prepare(columns + "ORDER BY last_used DESC, rom_key DESC LIMIT ?", recentLimit)
        } else if let key {
            rows = try db.prepare(columns + "WHERE rom_key = ?", key)
        } else {
            rows = try db.prepare(columns + "ORDER BY last_used, rom_key")
        }
        return try rows.map { row in
            guard let key = row[0] as? String, let name = row[1] as? String,
                  let generation = UUID(uuidString: name), generation.uuidString == name,
                  let retained = row[2] as? Int64, let size = row[3] as? Int64,
                  let json = row[4] as? String else { throw Failure.incomplete }
            let dependencies = try JSONDecoder().decode([String: Int64].self, from: Data(json.utf8))
            return Copy(key: key, generation: generation, retained: retained == 1, bytes: size, dependencies: dependencies)
        }
    }

    // Inspect each component before descending. A cached symlink is never followed.
    private static func check(_ url: URL, size: Int64? = nil) throws {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch CocoaError.fileReadNoSuchFile {
            throw Failure.incomplete
        }
        let expected: FileAttributeType = size == nil ? .typeDirectory : .typeRegular
        guard attributes[.type] as? FileAttributeType == expected else { throw Failure.incomplete }
        if let size, (attributes[.size] as? NSNumber)?.int64Value != size { throw Failure.incomplete }
    }

    private func member(_ path: String, under base: URL, size: Int64) throws -> URL {
        let parts = path.components(separatedBy: "/")
        guard parts.count <= AppConfig.shared.remoteMaximumPathDepth,
              parts.allSatisfy(RemoteFileItem.valid) else { throw RemoteTransferError.unsafe }
        var url = base
        for part in parts.dropLast() {
            url.appendPathComponent(part)
            try Self.check(url)
        }
        url.appendPathComponent(parts.last!)
        try Self.check(url, size: size)
        return url
    }

    private func validate(_ copy: Copy) throws -> URL {
        let base = try directory(copy)
        try migrateIfNeeded(copy, to: base)
        try Self.check(base)
        let rows = try db.prepare("""
            SELECT f.raw_name,f.file_size,g.entry_file_key FROM romgamefile f
            JOIN romgame g USING(key) WHERE f.key = ?
            """, copy.key)
        var total: Int64 = 0
        var entry: URL?
        for row in rows {
            guard let name = row[0] as? String, let size = row[1] as? Int64,
                  size >= 0, size <= copy.bytes - total else { throw Failure.incomplete }
            let url = try member(name, under: base, size: size)
            if name == row[2] as? String { entry = url }
            total += size
        }
        for (name, bytes) in copy.dependencies {
            guard bytes > 0, bytes <= copy.bytes - total else { throw Failure.incomplete }
            _ = try member(AppConfig.shared.remoteDependencyFolderName + "/" + name, under: base, size: bytes)
            total += bytes
        }
        guard let entry, total == copy.bytes else { throw Failure.incomplete }
        return entry
    }

    /// Read the current directory's manifest in one query. Launch always
    /// validates the actual files again, even if the UI has a cached badge.
    struct Directory {
        var games = [String: String]()
        var copies = [String: RemoteFileItem.Cached]()
        var folders = [String: [RemoteFileItem.Cached]]()
        var members = [String: Set<String>]()
    }

    // Resolve known identities independently of cache lifetime. Descendant copies
    // are grouped by the first path component without walking the SMB subtree.
    func directoryIndex(server: UUID, share: String, folder: String, entries: [RemoteFileItem]) throws -> Directory {
        let prefix = folder.isEmpty ? "" : folder + "/"
        let listing = Dictionary(entries.filter { !$0.directory }.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let rows = try db.prepare("""
            SELECT substr(entry_path,length(?)+1),rom_key,generation,retained,entry_bytes,modified,
                   f.raw_name, f.file_size
            FROM remote_source s LEFT JOIN remote_cache USING(rom_key)
            LEFT JOIN romgame g ON g.key=s.rom_key
            LEFT JOIN romgamefile f ON f.key=g.key AND f.raw_name<>g.entry_file_key
                AND instr(substr(entry_path,length(?)+1),'/')=0
            WHERE server_id=? AND share=? AND substr(entry_path,1,length(?))=?
            """, prefix, prefix, server.uuidString, share, prefix, prefix)
        var result = Directory()
        for row in rows {
            try Task.checkCancellation()
            guard let name = row[0] as? String, let key = row[1] as? String else { continue }
            let slash = name.firstIndex(of: "/")
            if slash == nil, let item = listing[name],
               item.matchesSource(bytes: row[4] as? Int64, timestamp: row[5] as? Double) {
                result.games[name] = key
                if let member = row[6] as? String, let resource = listing[member], resource.size == row[7] as? Int64 {
                    result.members[name, default: []].insert(member)
                }
            }
            guard let id = row[2] as? String, let generation = UUID(uuidString: id),
                  let retained = row[3] as? Int64 else { continue }
            let copy = RemoteFileItem.Cached(key: key, generation: generation, retained: retained == 1)
            if let slash { result.folders[String(name[..<slash]), default: []].append(copy) }
            else { result.copies[name] = copy }
        }
        return result
    }

    func directoryStatus(server: UUID, share: String, folder: String) throws -> [String: RemoteFileItem.Cached] {
        try directoryIndex(server: server, share: share, folder: folder, entries: []).copies
    }

    func remove(_ selection: [RemoteFileItem.Cached]) throws -> Int {
        let requested = Set(selection.map(\.generation))
        var skipped = 0
        for copy in try records() where requested.contains(copy.generation) {
            try Task.checkCancellation()
            if leases.values.contains(copy.key) { skipped += 1; continue }
            try remove(key: copy.key)
        }
        return skipped
    }

    func clearRetained() throws -> Int {
        var skipped = 0
        for copy in try records() where copy.retained {
            try Task.checkCancellation()
            if leases.values.contains(copy.key) { skipped += 1; continue }
            try remove(key: copy.key, generation: copy.generation)
        }
        return skipped
    }

    func cachedKey(source: RemoteGameSource) throws -> String? {
        guard let key = try source.key(in: db), let copy = try records(key: key).first else { return nil }
        do {
            _ = try validate(copy)
            return key
        } catch Failure.incomplete {
            return nil
        }
    }

    func acquire(source: RemoteGameSource) throws -> Lease? {
        guard let key = try source.key(in: db) else { return nil }
        return try acquire(key: key)
    }

    func acquire(key: String) throws -> Lease? {
        guard let copy = try records(key: key).first else { return nil }
        do {
            let entry = try validate(copy)
            try db.run("UPDATE remote_cache SET last_used = ? WHERE rom_key = ?", Date().timeIntervalSince1970, key)
            let config = AppConfig.shared
            let saves = try Self.saveDirectory(key)
            let root = try directory(copy).appendingPathComponent(config.remoteDependencyFolderName)
            let paths = Dictionary(uniqueKeysWithValues: copy.dependencies.keys.map { ($0, root.appendingPathComponent($0).path) })
            let lease = Lease(key: key, generation: copy.generation, entry: entry, saves: saves, dependencies: paths)
            leases[lease.id] = key
            return lease
        } catch Failure.incomplete {
            return nil
        }
    }

    static func saveDirectory(_ key: String) throws -> URL {
        let config = AppConfig.shared
        guard key.utf8.count == config.romBusinessKeyLength,
              key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw RemoteTransferError.unsafe }
        let saves = config.remoteSaveFolder.appendingPathComponent(key, isDirectory: true)
        for url in [config.remoteFolder, config.remoteSaveFolder, saves] {
            try ensureDirectory(url)
        }
        return saves
    }

    private static func ensureDirectory(_ url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw RemoteTransferError.unsafe
        }
    }

    struct LibraryCopy: Codable {
        let id: UUID
        let dependencies: [String: Int64]
        var root: URL { AppConfig.shared.remoteLibraryDependenciesFolder.appendingPathComponent(id.uuidString) }

        static func decode(_ value: String) throws -> Self {
            try JSONDecoder().decode(Self.self, from: Data(value.utf8))
        }

        func paths() throws -> [String: String] {
            guard !dependencies.isEmpty else { return [:] }
            try RemoteGameCache.check(AppConfig.shared.remoteFolder)
            try RemoteGameCache.check(AppConfig.shared.remoteLibraryDependenciesFolder)
            try RemoteGameCache.check(root)
            var paths = [String: String]()
            for (name, size) in dependencies {
                let parts = name.components(separatedBy: "/")
                guard parts.allSatisfy(RemoteFileItem.valid), parts.count <= 2 else { throw RemoteTransferError.unsafe }
                guard size > 0 else { throw Failure.incomplete }
                if parts.count == 2 { try RemoteGameCache.check(root.appendingPathComponent(parts[0])) }
                let file = root.appendingPathComponent(name)
                try RemoteGameCache.check(file, size: size)
                paths[name] = file.path
            }
            return paths
        }
    }

    private func libraryFolder(_ key: String) throws -> URL {
        var components = [String]()
        var current = key
        var seen = Set<String>()
        while current != "root" {
            guard seen.insert(current).inserted,
                  let row = try db.prepare("SELECT parent,raw_name FROM romfolder WHERE key=?", current).makeIterator().next(),
                  let parent = row[0] as? String, let name = row[1] as? String,
                  RemoteFileItem.valid(name) else { throw RemoteTransferError.target }
            components.append(name)
            current = parent
        }
        var folder = URL(fileURLWithPath: AppConfig.shared.romFolderPath, isDirectory: true)
        try Self.check(folder)
        for name in components.reversed() {
            folder.appendPathComponent(name, isDirectory: true)
            try Self.check(folder)
        }
        return folder
    }

    /// Publish the first game and any new ancestors in the same transaction.
    /// Folder display names never become path components on the device.
    @discardableResult
    func copyToLibrary(_ lease: Lease, parent: String, subfolders: [String] = []) throws -> [String] {
        guard subfolders.count < AppConfig.shared.remoteMaximumPathDepth,
              subfolders.allSatisfy(RemoteFileItem.valid) else { throw RemoteTransferError.unsafe }
        guard leases[lease.id] == lease.key, let copy = try leasedCopy(lease),
              try validate(copy) == lease.entry,
              let type = try db.scalar("SELECT file_group_type FROM romgame WHERE key=? AND remote_only=1", lease.key) as? String
        else { throw Failure.conflict }
        let folder = try libraryFolder(parent)
        let single = type == RetroRomFileGroupType.single.rawValue
        let name = single ? lease.entry.lastPathComponent : lease.entry.deletingPathExtension().lastPathComponent
        guard RemoteFileItem.valid(name) else { throw RemoteTransferError.unsafe }
        var ancestors = [RetroRomFolderItem]()
        var container = folder
        for title in subfolders {
            let key = try RetroRomPersistence.reserveKey(db: db) {
                !fm.fileExists(atPath: container.appendingPathComponent($0).path)
            }
            let next = RetroRomFolderItem(key: key, rawName: key, showName: title,
                                          parent: ancestors.last?.key ?? parent, createAt: Date(), updateAt: Date())
            ancestors.append(next)
            container.appendPathComponent(key, isDirectory: true)
        }
        let target = container.appendingPathComponent(name, isDirectory: !single)
        guard !fm.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        let local = LibraryCopy(id: UUID(), dependencies: copy.dependencies)
        let json = String(decoding: try JSONEncoder().encode(local), as: UTF8.self)
        let stage = try RomTransferBatch()
        var stagedFolder = stage.content
        for child in ancestors {
            stagedFolder.appendPathComponent(child.rawName, isDirectory: true)
            try fm.createDirectory(at: stagedFolder, withIntermediateDirectories: false)
        }
        let prepared = stagedFolder.appendingPathComponent(name, isDirectory: !single)
        let publishFrom = ancestors.first.map { stage.content.appendingPathComponent($0.rawName) } ?? prepared
        let publishTo = ancestors.first.map { folder.appendingPathComponent($0.rawName) } ?? target
        var published = false
        do {
            if single {
                try fm.copyItem(at: lease.entry, to: prepared)
            } else {
                let base = try directory(copy)
                for row in try db.prepare("SELECT raw_name,file_size FROM romgamefile WHERE key=?", lease.key) {
                    try Task.checkCancellation()
                    guard let path = row[0] as? String, let size = row[1] as? Int64 else { throw Failure.incomplete }
                    let source = try member(path, under: base, size: size)
                    let dest = prepared.appendingPathComponent(path)
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(at: source, to: dest)
                }
            }
            if !copy.dependencies.isEmpty {
                try Self.ensureDirectory(AppConfig.shared.remoteFolder)
                try Self.ensureDirectory(AppConfig.shared.remoteLibraryDependenciesFolder)
                for (name, path) in lease.dependencies {
                    let dest = local.root.appendingPathComponent(name)
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.copyItem(atPath: path, toPath: dest.path)
                }
                _ = try local.paths()
            }
            try Task.checkCancellation()
            try db.transaction(.immediate) {
                guard try libraryFolder(parent) == folder else { throw RemoteTransferError.target }
                for child in ancestors { try db.run(child.insert) }
                try db.run("UPDATE romgame SET parent=?,remote_only=0,remote_copy=? WHERE key=? AND remote_only=1",
                           ancestors.last?.key ?? parent, json, lease.key)
                guard db.changes == 1 else { throw Failure.conflict }
                try fm.moveItem(at: publishFrom, to: publishTo)
                published = true
            }
            return ancestors.map(\.key)
        } catch {
            if published { try? fm.removeItem(at: publishTo) }
            if !copy.dependencies.isEmpty { try? fm.removeItem(at: local.root) }
            throw error
        }
    }

    static func detachLibraryCopy(key: String, parent: String, manifest: String, url: URL) throws {
        let local = try LibraryCopy.decode(manifest)
        let stage = try RomTransferBatch()
        let trash = stage.content.appendingPathComponent(url.lastPathComponent)
        let db = RetroRomPersistence.sqlite
        var moved = false
        do {
            try db.transaction(.immediate) {
                try db.run("UPDATE romgame SET parent='root',remote_only=1,remote_copy=NULL WHERE key=? AND parent=? AND remote_copy=?",
                           key, parent, manifest)
                guard db.changes == 1 else { throw Failure.conflict }
                do {
                    try FileManager.default.moveItem(at: url, to: trash)
                    moved = true
                } catch CocoaError.fileNoSuchFile {}
            }
        } catch {
            if moved { try FileManager.default.moveItem(at: trash, to: url) }
            throw error
        }
        if !local.dependencies.isEmpty,
           (try? Self.check(AppConfig.shared.remoteFolder)) != nil,
           (try? Self.check(AppConfig.shared.remoteLibraryDependenciesFolder)) != nil {
            try? FileManager.default.removeItem(at: local.root)
        }
    }

    private func leasedCopy(_ lease: Lease) throws -> Copy? {
        if let previous = retired[lease.key], previous.generation == lease.generation {
            return previous
        }
        return try records(key: lease.key).first
    }

    func subscriberLeases(for original: Lease, count: Int) -> [Lease] {
        precondition(count > 0 && leases[original.id] == original.key)
        var readers = [original]
        for _ in 1..<count {
            let reader = Lease(key: original.key, generation: original.generation, entry: original.entry,
                               saves: original.saves, dependencies: original.dependencies)
            leases[reader.id] = reader.key
            readers.append(reader)
        }
        return readers
    }

    func release(_ lease: Lease) {
        release(lease.id)
    }

    private func release(_ token: UUID) {
        guard let key = leases.removeValue(forKey: token), !leases.values.contains(key) else { return }
        if let previous = retired.removeValue(forKey: key) { try? fm.removeItem(at: directory(previous)) }
        do { try trim() } catch {
            RetroGoLogger.library.error("Failed to trim remote cache after use: \(String(describing: error))")
        }
    }

    // The staging directory belongs to this transfer. Hash it outside the
    // cache actor so a large disc cannot block unrelated offline launches.
    @concurrent
    private static func remoteMembers(_ group: RetroRomImportGroupBuilder.Group, key: String,
                                      files: [String: RetroRomImportGroupBuilder.SourceFile]) async throws -> [RetroRomFileSubItem] {
        let chunk = AppConfig.shared.remoteHashBufferSize
        return try RetroRomImportGroupBuilder().buildSubItems(group: group, key: key, fileMap: files) { file in
            try Task.checkCancellation()
            let handle = try FileHandle(forReadingFrom: file.url)
            defer { try? handle.close() }
            var sha = SHA256()
            var crc: uLong = 0
            var remaining = file.fileSize
            while let data = try handle.read(upToCount: chunk), !data.isEmpty {
                try Task.checkCancellation()
                guard data.count <= remaining else { throw Failure.incomplete }
                remaining -= data.count
                sha.update(data: data)
                crc = data.withUnsafeBytes { buffer in
                    zlib.crc32(crc, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(buffer.count))
                }
            }
            guard remaining == 0 else { throw Failure.incomplete }
            let hash = sha.finalize().map { String(format: "%02x", $0) }.joined()
            return (hash, String(format: "%08X", UInt32(truncatingIfNeeded: crc)))
        }
    }

    func publishAndAcquire(_ batch: RomTransferBatch, source: RemoteGameSource, retained: Bool = false,
                           allowOversize: Bool, replacing key: String?, expectedKey: String? = nil) async throws -> Lease {
        let published = try await publish(batch, source: source, retained: retained,
                                    allowOversize: allowOversize, replacing: key, expectedKey: expectedKey)
        guard let lease = try acquire(key: published) else { throw Failure.incomplete }
        return lease
    }

    // Only a complete, selected group can be published. The transfer batch is
    // consumed. Renaming a single ROM preserves its original on-disk basename.
    func publish(_ batch: RomTransferBatch, source: RemoteGameSource, retained: Bool,
                 limit: Int64 = AppSettings.shared.remoteCacheByteLimit, allowOversize: Bool = false,
                 replacing confirmedKey: String? = nil, expectedKey: String? = nil) async throws -> String {
        try Task.checkCancellation()
        guard batch.folder == nil, RemoteFileItem.valid(source.share),
              source.path.components(separatedBy: "/").allSatisfy(RemoteFileItem.valid) else {
            throw RemoteTransferError.unsafe
        }
        try Self.check(batch.content)
        let files = try batch.files.map { url in
            let path = try batch.relativePath(of: url)
            let file = try RetroRomImportGroupBuilder.SourceFile(relativePath: path, url: url)
            _ = try member(path, under: batch.content, size: Int64(file.fileSize))
            return file
        }
        let builder = RetroRomImportGroupBuilder()
        let analysis = try builder.analyzeGroups(from: files)
        guard analysis.groups.count == 1, let group = analysis.groups.first,
              group.entryPath == (source.path as NSString).lastPathComponent,
              analysis.incompleteGroups.isEmpty, Set(group.memberPaths) == Set(files.map(\.relativePath)) else {
            throw Failure.incomplete
        }
        var bytes: Int64 = 0
        for file in files {
            guard file.fileSize >= 0, file.fileSize <= Int64.max - bytes else { throw RemoteTransferError.unsafe }
            bytes += Int64(file.fileSize)
        }
        for size in batch.dependencies.values {
            guard size > 0, size <= Int64.max - bytes else { throw RemoteTransferError.unsafe }
            bytes += size
        }
        guard retained || allowOversize || bytes <= limit else { throw Failure.exceedsLimit }
        let key = try RetroRomPersistence.reserveKey(db: db) {
            !fm.fileExists(atPath: AppConfig.shared.remoteSaveFolder.appendingPathComponent($0).path)
        }
        let members = try await Self.remoteMembers(group, key: key, files: analysis.map)
        guard let entry = members.first(where: { $0.rawName == group.entryPath }) else { throw Failure.incomplete }
        let hash = try builder.contentSHA256(for: group, entrySubItem: entry, subItems: members)
        let crc = try builder.contentCRC32(for: group, entrySubItem: entry, subItems: members)
        let game = RetroRomFileItem(key: key, rawName: group.entryPath, parent: "root",
                                    createAt: Date(), updateAt: Date(), preferCore: batch.detectedCoreID, fileSize: Int(bytes),
                                    sha256: hash, crc32: crc, fileGroupType: group.type,
                                    subItems: members, remoteOnly: true)
        try Task.checkCancellation()
        var old: Copy?
        var destination: URL?
        var result = key
        do {
            try db.transaction(.immediate) {
                let identity = try source.resolve(game, replacing: confirmedKey, in: db)
                if let expectedKey, identity.key != expectedKey { throw Failure.sourceChanged(expectedKey) }
                try source.record(batch.sourceEntry, in: db)
                result = identity.key
                guard !leases.values.contains(result) else { throw Failure.busy }
                old = try records(key: result).first
                let copy = Copy(key: result, generation: UUID(), retained: retained || old?.retained == true,
                                bytes: bytes, dependencies: batch.dependencies)
                let target = try directory(copy)
                if identity.entry != group.entryPath {
                    guard group.type == .single, RemoteFileItem.valid(identity.entry) else { throw Failure.conflict }
                    try fm.moveItem(at: batch.content.appendingPathComponent(group.entryPath),
                                    to: batch.content.appendingPathComponent(identity.entry))
                }
                try fm.moveItem(at: batch.content, to: target)
                destination = target
                _ = try validate(copy)
                try Task.checkCancellation()
                try commit(copy)
            }
        } catch {
            if let destination { try? fm.removeItem(at: destination) }
            throw error
        }
        if let old { try? fm.removeItem(at: directory(old)) }
        if !retained {
            do {
                try trim(to: limit, excluding: result)
            } catch {
                RetroGoLogger.library.error("Remote cache eviction failed: \(String(describing: error))")
            }
        }
        return result
    }

    private func commit(_ copy: Copy) throws {
        try db.run("""
            INSERT INTO remote_cache(rom_key,generation,retained,byte_count,last_used,dependencies) VALUES(?,?,?,?,?,?)
            ON CONFLICT(rom_key) DO UPDATE SET generation=excluded.generation,retained=excluded.retained,
                byte_count=excluded.byte_count,last_used=excluded.last_used,dependencies=excluded.dependencies
            """, copy.key, copy.generation.uuidString, copy.retained ? 1 : 0, copy.bytes, Date().timeIntervalSince1970,
            String(decoding: try JSONEncoder().encode(copy.dependencies), as: UTF8.self))
        RemoteGameDownloads.notifyChange()
    }

    func setRetained(_ retained: Bool, key: String, generation: UUID? = nil) throws {
        guard let old = try records(key: key).first, generation == nil || old.generation == generation else { throw Failure.incomplete }
        guard old.retained != retained else { return }
        let inUse = leases.values.contains(key)
        guard !inUse || retained else { throw Failure.busy }
        _ = try validate(old)
        let copy = Copy(key: key, generation: UUID(), retained: retained, bytes: old.bytes, dependencies: old.dependencies)
        let target = try directory(copy)
        let origin = try directory(old)
        do {
            try fm.copyItem(at: origin, to: target)
            _ = try validate(copy)
            try Task.checkCancellation()
            try commit(copy)
        } catch {
            try? fm.removeItem(at: target)
            throw error
        }
        if inUse { retired[key] = old }
        else { try? fm.removeItem(at: origin) }
    }

    func remove(key: String, generation: UUID? = nil) throws {
        guard !leases.values.contains(key) else { throw Failure.busy }
        guard let copy = try records(key: key).first else { return }
        guard generation == nil || generation == copy.generation else { throw Failure.incomplete }
        let url = try directory(copy)
        do { try fm.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
        try db.run("DELETE FROM remote_cache WHERE rom_key = ?", key)
        RemoteGameDownloads.notifyChange()
    }

    @discardableResult
    func trim(to limit: Int64 = AppSettings.shared.remoteCacheByteLimit, excluding key: String? = nil) throws -> Int64 {
        // Releasing each lease in a folder download must not decode the
        // dependency manifests for every previously retained game.
        var total = try db.scalar("SELECT COALESCE(SUM(byte_count),0) FROM remote_cache WHERE retained=0") as? Int64 ?? 0
        guard total > limit else { return total }
        let rows = try db.prepare("SELECT rom_key,byte_count FROM remote_cache WHERE retained=0 ORDER BY last_used,rom_key")
        var candidates = [(String, Int64)]()
        var projected = total
        for row in rows {
            guard let id = row[0] as? String, let size = row[1] as? Int64 else { throw Failure.incomplete }
            guard id != key, !leases.values.contains(id) else { continue }
            candidates.append((id, size))
            projected -= size
            if projected <= limit { break }
        }
        for (id, size) in candidates {
            try remove(key: id)
            total -= size
        }
        return total
    }

    /// Reconcile on first access after launch. Permission errors propagate and
    /// cannot be mistaken for a system purge while protected data is unavailable.
    func reconcile() throws -> [Copy] {
        let copies = try records()
        var valid = [Copy]()
        for copy in copies {
            try Task.checkCancellation()
            do {
                _ = try validate(copy)
                valid.append(copy)
            } catch Failure.incomplete {
                if !leases.values.contains(copy.key) { try remove(key: copy.key) }
            }
        }
        let live = Set(copies.map(\.generation)).union(retired.values.map(\.generation))
        for retained in [false, true] {
            let base = try root(retained)
            for url in try fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
                if let id = UUID(uuidString: url.lastPathComponent), !live.contains(id) {
                    try fm.removeItem(at: url)
                }
            }
        }
        return valid
    }

    // MARK: - Remote Game Personal Data

    private var statesRoot: URL { AppConfig.shared.gameStatesDirectory }
    private var autoThumbnailsRoot: URL { AppConfig.shared.gameThumbnailsDirectory }
    private var customCoversRoot: URL { AppConfig.shared.gameCoversDirectory }

    private static func isValidGameKey(_ key: String) -> Bool {
        key.utf8.count == AppConfig.shared.romBusinessKeyLength &&
            key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private func stateFileURL(coreId: String, rawName: String) -> URL? {
        guard RemoteFileItem.valid(coreId), RemoteFileItem.valid(rawName) else { return nil }
        return statesRoot.appendingPathComponent(coreId, isDirectory: true)
            .appendingPathComponent(rawName + ".state")
    }

    private func stateImageURL(coreId: String, rawName: String, romKey: String, sha256: String?) -> URL? {
        guard RemoteFileItem.valid(coreId), RemoteFileItem.valid(rawName) else { return nil }
        let isAutoSaved = rawName == "auto_\(sha256 ?? coreId)" || rawName == "auto_remote_\(romKey)"
        if isAutoSaved {
            return autoThumbnailsRoot.appendingPathComponent(rawName + ".png")
        }
        return statesRoot.appendingPathComponent(coreId, isDirectory: true)
            .appendingPathComponent(rawName + ".png")
    }

    private func customCoverURL(from coverInfoJSON: String?) -> URL? {
        guard let json = coverInfoJSON,
              let info = try? JSONDecoder().decode(CoverInfoFilename.self, from: Data(json.utf8)),
              let name = info.customFileName,
              !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\0") else { return nil }
        return customCoversRoot.appendingPathComponent(name)
    }

    private func regularFileSize(at url: URL) -> Int64 {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              attrs[.type] as? FileAttributeType == .typeRegular else { return 0 }
        return (attrs[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func directorySize(at url: URL) -> Int64 {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              attrs[.type] as? FileAttributeType == .typeDirectory,
              let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                options: []
              ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else {
                continue
            }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isRegularFile == true, let fileSize = values.fileSize, fileSize > 0 {
                total += Int64(fileSize)
            }
        }
        return total
    }

    /// Lists all `remote_only == 1` games and computes their personal data footprint
    /// (SRAM saves, save states & thumbnails, custom cover), excluding ROM cache bytes.
    func remotePersonalDataRecords() throws -> [PersonalDataRecord] {
        var cachedKeys = Set<String>()
        for row in try db.prepare("SELECT rom_key FROM remote_cache") {
            if let key = row[0] as? String { cachedKeys.insert(key) }
        }

        let gameRows = try db.prepare("""
            SELECT key, cover_info FROM romgame
            WHERE remote_only = 1
            ORDER BY COALESCE(last_play_at, update_at, create_at) DESC, key ASC
            """)
        var result = [PersonalDataRecord]()
        for row in gameRows {
            try Task.checkCancellation()
            guard let key = row[0] as? String else { continue }
            let coverJSON = row[1] as? String

            var totalBytes: Int64 = 0
            if Self.isValidGameKey(key) {
                let sramDir = AppConfig.shared.remoteSaveFolder.appendingPathComponent(key, isDirectory: true)
                totalBytes += directorySize(at: sramDir)
            }

            var countedPaths = Set<String>()
            var stateCount = 0
            for stateRow in try db.prepare("SELECT raw_name, core_id, sha256 FROM romstate WHERE rom_key = ?", key) {
                stateCount += 1
                guard let rawName = stateRow[0] as? String, let coreId = stateRow[1] as? String else { continue }
                let sha256 = stateRow[2] as? String
                if let stateURL = stateFileURL(coreId: coreId, rawName: rawName),
                   countedPaths.insert(stateURL.path).inserted {
                    totalBytes += regularFileSize(at: stateURL)
                }
                if let imageURL = stateImageURL(coreId: coreId, rawName: rawName, romKey: key, sha256: sha256),
                   countedPaths.insert(imageURL.path).inserted {
                    totalBytes += regularFileSize(at: imageURL)
                }
            }

            if Self.isValidGameKey(key) {
                let fallbackThumb = autoThumbnailsRoot.appendingPathComponent(key + ".png")
                if countedPaths.insert(fallbackThumb.path).inserted {
                    totalBytes += regularFileSize(at: fallbackThumb)
                }
            }

            if let coverURL = customCoverURL(from: coverJSON),
               countedPaths.insert(coverURL.path).inserted {
                totalBytes += regularFileSize(at: coverURL)
            }

            result.append(PersonalDataRecord(
                key: key,
                hasCache: cachedKeys.contains(key),
                dataBytes: totalBytes,
                stateCount: stateCount
            ))
        }
        return result
    }

    func remotePersonalDataSummary() throws -> (count: Int, bytes: Int64) {
        let records = try remotePersonalDataRecords()
        return (records.count, records.reduce(0) { $0 + $1.dataBytes })
    }

    struct CleanupPending: LocalizedError {
        var errorDescription: String? { smbText("cleanupPending") }
    }

    private struct Cleanup: Codable {
        struct State: Codable {
            let rawName: String
            let coreId: String
            let sha256: String?
        }
        let generation: UUID?
        let retained: Bool
        let cover: String?
        let states: [State]
    }

    // Resolve only typed locations under the current sandbox, never absolute paths
    // from an older installation. Do not follow a replaced parent or delete a
    // directory where the manifest originally described a single file.
    private func removeArtifact(_ url: URL, parents: [URL], directory: Bool = false) throws {
        do {
            for parent in parents {
                guard try fm.attributesOfItem(atPath: parent.path)[.type] as? FileAttributeType == .typeDirectory else {
                    throw RemoteTransferError.unsafe
                }
            }
            let type = try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            guard type == (directory ? .typeDirectory : .typeRegular) else { throw RemoteTransferError.unsafe }
            try fm.removeItem(at: url)
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }

    private func finishCleanup(_ cleanup: Cleanup, key: String) throws {
        guard Self.isValidGameKey(key),
              try db.scalar("SELECT 1 FROM romgame WHERE key = ? COLLATE NOCASE", key) == nil else {
            throw Failure.conflict
        }
        let config = AppConfig.shared
        if let generation = cleanup.generation {
            let base = cleanup.retained ? offline : automatic
            try removeArtifact(base.appendingPathComponent(generation.uuidString),
                               parents: [base.deletingLastPathComponent(), base], directory: true)
        }
        try removeArtifact(config.remoteSaveFolder.appendingPathComponent(key),
                           parents: [config.remoteFolder, config.remoteSaveFolder], directory: true)
        try removeArtifact(autoThumbnailsRoot.appendingPathComponent(key + ".png"), parents: [autoThumbnailsRoot])
        for state in cleanup.states {
            // A manual save can reuse a timestamp-based name before a retry.
            if try db.scalar("SELECT 1 FROM romstate WHERE core_id = ? AND raw_name = ?",
                             state.coreId, state.rawName) != nil { continue }
            guard let file = stateFileURL(coreId: state.coreId, rawName: state.rawName),
                  let image = stateImageURL(coreId: state.coreId, rawName: state.rawName,
                                            romKey: key, sha256: state.sha256) else { throw RemoteTransferError.unsafe }
            let parents = [statesRoot, file.deletingLastPathComponent()]
            try removeArtifact(file, parents: parents)
            try removeArtifact(image, parents: image.deletingLastPathComponent().path == autoThumbnailsRoot.path
                               ? [autoThumbnailsRoot] : parents)
        }
        if let cover = cleanup.cover {
            guard RemoteFileItem.valid(cover) else { throw RemoteTransferError.unsafe }
            try removeArtifact(customCoversRoot.appendingPathComponent(cover), parents: [customCoversRoot])
        }
        try db.run("DELETE FROM remote_pending_cleanup WHERE rom_key = ?", key)
    }

    func retryPendingCleanup() throws {
        let pending = try db.prepare("SELECT rom_key,manifest FROM remote_pending_cleanup").map { row in
            (row[0] as? String, row[1] as? String)
        }
        var failed = false
        for (key, json) in pending {
            try Task.checkCancellation()
            do {
                guard let key, let json else { throw Failure.incomplete }
                try finishCleanup(JSONDecoder().decode(Cleanup.self, from: Data(json.utf8)), key: key)
            } catch {
                failed = true
                RetroGoLogger.library.error("Remote artifact cleanup retry failed: \(String(describing: error))")
            }
        }
        if failed { throw CleanupPending() }
    }

    func deleteRemoteGameData(key: String) throws {
        guard !leases.values.contains(key) else { throw Failure.busy }
        try deleteRemoteGameData(keys: [key])
    }

    /// Return the number protected by an active lease or a newly acquired cache.
    @discardableResult
    func deleteRemoteGameData(keys: [String], onlyUncached: Bool = false) throws -> Int {
        var seen = Set<String>()
        var skipped = 0
        var deleted = 0
        var pending = false
        defer {
            if deleted > 0 { postPersonalDataDeletedNotifications() }
        }
        for key in keys where seen.insert(key).inserted {
            try Task.checkCancellation()
            guard !leases.values.contains(key),
                  let cleanup = try deleteRemoteGameDataLocked(key: key, onlyUncached: onlyUncached) else {
                skipped += 1
                continue
            }
            deleted += 1
            do {
                try finishCleanup(cleanup, key: key)
            } catch {
                pending = true
                RetroGoLogger.library.error("Remote artifact cleanup deferred: \(String(describing: error))")
            }
        }
        if pending { throw CleanupPending() }
        return skipped
    }

    private func deleteRemoteGameDataLocked(key: String, onlyUncached: Bool) throws -> Cleanup? {
        var cleanup: Cleanup?
        try db.transaction(.immediate) {
            guard Self.isValidGameKey(key),
                  let row = try db.prepare("SELECT remote_only, cover_info FROM romgame WHERE key = ?", key).makeIterator().next(),
                  let remoteOnly = row[0] as? Int64, remoteOnly == 1 else { throw Failure.conflict }
            if onlyUncached, try db.scalar("SELECT 1 FROM remote_cache WHERE rom_key = ?", key) != nil { return }
            let copy = try records(key: key).first
            let states = try db.prepare("SELECT raw_name, core_id, sha256 FROM romstate WHERE rom_key = ?", key).map { state in
                guard let name = state[0] as? String, let core = state[1] as? String,
                      RemoteFileItem.valid(name), RemoteFileItem.valid(core) else { throw RemoteTransferError.unsafe }
                return Cleanup.State(rawName: name, coreId: core, sha256: state[2] as? String)
            }
            let plan = Cleanup(generation: copy?.generation, retained: copy?.retained ?? false,
                               cover: customCoverURL(from: row[1] as? String)?.lastPathComponent, states: states)
            try db.run("INSERT INTO remote_pending_cleanup(rom_key,manifest) VALUES(?,?)", key,
                       String(decoding: try JSONEncoder().encode(plan), as: UTF8.self))
            try db.run("DELETE FROM remote_cache WHERE rom_key = ?", key)
            try db.run("DELETE FROM remote_source WHERE rom_key = ?", key)
            try db.run("DELETE FROM romstate WHERE rom_key = ?", key)
            try db.run("DELETE FROM romgamefile WHERE key = ?", key)
            // Neither user-created cheats nor game configuration has a cascading FK.
            try db.run("DELETE FROM romcheat WHERE rom_key = ?", key)
            try db.run("DELETE FROM romconfig WHERE key = ? AND scope = 'game'", key)
            try db.run("DELETE FROM romgame WHERE key = ? AND remote_only = 1", key)
            guard db.changes == 1 else { throw Failure.conflict }
            cleanup = plan
        }
        return cleanup
    }

    private func postPersonalDataDeletedNotifications() {
        RemoteGameDownloads.notifyChange(personalDataDeleted: true)
    }
}
