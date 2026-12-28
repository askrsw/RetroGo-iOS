//
//  RetroRomCoverResolver.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/12.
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
import Combine
import ObjcHelper
import RACoordinator
import SQLite
import os

enum RetroRomCoverSource {
    case custom
    case autoMatched
    case snapshot
    case defaultIcon
}

@MainActor
final class RetroRomCoverResolver {
    static let shared = RetroRomCoverResolver()

    private var matches: [String: Task<RetroRomCoverInfo?, Never>] = [:]
    private var availableSlots = 2
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private let requests = NSMapTable<UIImageView, NSUUID>.weakToStrongObjects()

    private init() {}

    // Hold the slot across suspension, including the shared platform directory fetch.
    private func acquireSlot() async {
        if availableSlots > 0 {
            availableSlots -= 1
        } else {
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    private func releaseSlot() {
        if waiting.isEmpty {
            availableSlots += 1
        } else {
            waiting.removeFirst().resume()
        }
    }

    @Published private(set) var matchingMissing = false

    func matchMissing() async -> Int? {
        guard !matchingMissing, OnDemandResourceLoader.shared.rdbReady else { return nil }
        matchingMissing = true
        defer { matchingMissing = false }
        guard let keys = try? await Task.detached(priority: .utility, operation: {
            try RetroRomPersistence.shared.missingAutomaticCoverKeys()
        }).value else { return nil }
        let refreshID = UUID()
        var count = 0
        // Leave a slot available for visible games and avoid loading the entire library into memory.
        for key in keys {
            guard !Task.isCancelled else { return nil }
            if let info = await lookup(key: key, refreshID: refreshID), info.hasMatch {
                RetroRomFileManager.shared.applyAutomaticCover(info, key: key)
                count += 1
            }
        }
        return count
    }

    @discardableResult
    func matchIfNeeded(for item: RetroRomFileItem, force: Bool = false) async -> Bool {
        let original = item.coverInfo
        guard !item.isSample, original?.customFileName == nil, original?.preferSnapshotOnly != true,
              force || original?.hasMatch != true, OnDemandResourceLoader.shared.rdbReady else { return false }
        guard let info = await lookup(key: item.key, force: force, refreshID: force ? UUID() : nil) else { return false }
        if item.coverInfo == original { item.applyCoverInfo(info) }
        let matched = info.hasMatch && item.coverInfo == info
        if matched && (force || original != info) {
            NotificationCenter.default.post(name: .gameCoverDidChange, object: item.key)
        }
        return matched
    }

    private func lookup(key: String, force: Bool = false, refreshID: UUID?) async -> RetroRomCoverInfo? {
        let task: Task<RetroRomCoverInfo?, Never>
        if let current = matches[key] {
            task = current
        } else {
            task = Task(priority: .utility) {
                await acquireSlot()
                defer {
                    matches[key] = nil
                    releaseSlot()
                }
                return await Task.detached(priority: .utility) {
                    do {
                        return try await Self.match(key: key, force: force, refreshID: refreshID)
                    } catch {
                        RetroGoLogger.library.error("Cover lookup failed: \(String(describing: error))")
                        return nil
                    }
                }.value
            }
            matches[key] = task
        }
        return await task.value
    }

    /// The caller may cancel the returned task on reuse. Shared matches outlive individual views.
    @discardableResult
    func resolveImage(for item: RetroRomFileItem, into imageView: UIImageView,
                      placeholder: UIImage? = nil, keepCurrentImage: Bool = false,
                      priorityOverride: IconDisplayPriority? = nil,
                      completion: ((UIImage?) -> Void)? = nil) -> Task<Void, Never> {
        let token = NSUUID()
        requests.setObject(token, forKey: imageView)
        if !keepCurrentImage { imageView.image = placeholder }
        let priority = priorityOverride ?? RetroRomLibraryDisplayPreferences.shared.effectiveIconPriority(for: item.parentFolderItem)
        return Task { [weak imageView] in
            let (image, _) = await resolveImageAndSource(for: item, priorityOverride: priority) { snapshot in
                guard !Task.isCancelled, let imageView, self.requests.object(forKey: imageView) == token,
                      imageView.image == nil else { return }
                imageView.image = snapshot
                completion?(snapshot)
            }
            guard !Task.isCancelled, let imageView, requests.object(forKey: imageView) == token else { return }
            if let image, imageView.image != nil, imageView.image !== image, !UIAccessibility.isReduceMotionEnabled {
                UIView.transition(with: imageView, duration: 0.16, options: [.transitionCrossDissolve, .beginFromCurrentState]) {
                    imageView.image = image
                }
            } else {
                imageView.image = image ?? placeholder
            }
            completion?(image)
        }
    }

    /// Resolves the currently active cover image and its source following the exact same priority
    /// rules as `resolveImage(for:into:...)`.
    func resolveImageAndSource(for item: RetroRomFileItem, priorityOverride: IconDisplayPriority? = nil,
                               interim: ((UIImage) -> Void)? = nil) async -> (image: UIImage?, source: RetroRomCoverSource) {
        if item.isSample { return await SampleLibrary.shared.image(for: item) }
        let priority = priorityOverride ?? RetroRomLibraryDisplayPreferences.shared.effectiveIconPriority(for: item.parentFolderItem)
        let info = item.coverInfo
        let snapshotID = item.autoStateIdentifier

        if info?.preferSnapshotOnly == true {
            let snap = await Task.detached(priority: .userInitiated) { Self.snapshot(snapshotID) }.value
            if let snap {
                return (snap, .snapshot)
            }
            return (nil, .defaultIcon)
        }

        if let customPath = info?.customFilePath {
            let customImage = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let img = UIImage(contentsOfFile: customPath) else { return nil }
                return img.preparingForDisplay() ?? img
            }.value
            if let customImage {
                return (customImage, .custom)
            }
        }

        if priority == .coverFirst, let name = info?.matchedGameName, let rdb = info?.matchedRdbName,
           let cached = await GameCoverService.shared.localCachedImage(gameName: name, rdbName: rdb) {
            return (cached, .autoMatched)
        }
        let snapshot = await Task.detached(priority: .userInitiated) { Self.snapshot(snapshotID) }.value
        if let snapshot {
            if priority == .snapshotFirst { return (snapshot, .snapshot) }
            interim?(snapshot)
        }
        guard !Task.isCancelled else { return (nil, .defaultIcon) }
        await matchIfNeeded(for: item)
        if !Task.isCancelled, let name = item.coverInfo?.matchedGameName, let rdb = item.coverInfo?.matchedRdbName,
           let matched = await GameCoverService.libraryImage(gameName: name, rdbName: rdb) {
            return (matched, .autoMatched)
        }
        if let snapshot { return (snapshot, .snapshot) }

        return (nil, .defaultIcon)
    }

    /// Infers the most likely Libretro RDB platform name for a ROM item.
    func inferredRdbName(for item: RetroRomFileItem) -> String? {
        if item.isSample { return SampleLibrary.shared.onlineCover(for: item)?.rdbName }
        if let matched = item.coverInfo?.matchedRdbName, !matched.isEmpty {
            return matched
        }
        let platforms = RAGameRDBManager.shared().allPlatforms()
        guard !platforms.isEmpty else { return nil }
        let ext = (item.rawName as NSString).pathExtension.lowercased()
        let databases = Self.databaseNames(coreID: item.inheritedPreferCore, ext: ext)
        return Self.inferredPlatform(databases: databases, ext: ext, platforms: platforms)?.rdbName
    }

    /// Scales `image` to max 1024px, encodes as 0.85 JPEG, saves to `sharedCustomCoverFolderPath`,
    /// persists `RetroRomCoverInfo.customFileName`, removes the previous custom file, and refreshes UI.
    func saveCustomCover(_ image: UIImage, for item: RetroRomFileItem) async -> Bool {
        if item.isSample { return await SampleLibrary.shared.savePhoto(image, for: item) }
        let folderPath = AppConfig.shared.sharedCustomCoverFolderPath
        let oldPath = item.coverInfo?.customFilePath
        let newFileName = "\(UUID().uuidString).jpg"
        let newPath = folderPath + newFileName

        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            guard let data = Self.encodeCustomCoverJPEG(image, maxDimension: 1024, quality: 0.85) else {
                return false
            }
            do {
                try data.write(to: URL(fileURLWithPath: newPath), options: .atomic)
                return true
            } catch {
                RetroGoLogger.library.error("Failed to write custom cover file: \(error.localizedDescription)")
                return false
            }
        }.value

        guard written else { return false }

        var info = item.coverInfo ?? RetroRomCoverInfo()
        info.customFileName = newFileName
        info.preferSnapshotOnly = false
        guard RetroRomPersistence.shared.updateGameCoverInfo(key: item.key, info: info) else {
            try? FileManager.default.removeItem(atPath: newPath)
            return false
        }

        if let oldPath, oldPath != newPath {
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(atPath: oldPath)
            }
        }

        item.applyCoverInfo(info)
        NotificationCenter.default.post(name: .gameCoverDidChange, object: item.key)
        RetroGoLogger.library.info("Saved custom cover for item \(item.key, privacy: .public)")
        return true
    }

    /// Sets `preferSnapshotOnly`, persists, and refreshes UI immediately.
    @discardableResult
    func setPreferSnapshotOnly(_ enabled: Bool, for item: RetroRomFileItem) -> Bool {
        var info = item.coverInfo ?? RetroRomCoverInfo()
        guard info.preferSnapshotOnly != enabled else { return true }
        info.preferSnapshotOnly = enabled
        let persisted: RetroRomCoverInfo? = (info.customFileName != nil || info.hasMatch || info.autoMatchAttempted || info.preferSnapshotOnly) ? info : nil
        guard RetroRomPersistence.shared.updateGameCoverInfo(key: item.key, info: persisted) else {
            return false
        }
        item.applyCoverInfo(persisted)
        NotificationCenter.default.post(name: .gameCoverDidChange, object: item.key)
        RetroGoLogger.library.info("Updated preferSnapshotOnly=\(enabled, privacy: .public) for item \(item.key, privacy: .public)")
        return true
    }

    /// Deletes the custom cover file, clears `customFileName` and `preferSnapshotOnly`, persists, and refreshes UI.
    func removeCustomCover(for item: RetroRomFileItem) -> Bool {
        if item.isSample { return SampleLibrary.shared.select(nil, for: item) }
        guard var info = item.coverInfo, info.customFileName != nil || info.preferSnapshotOnly else { return true }
        let oldPath = info.customFilePath
        info.customFileName = nil
        info.preferSnapshotOnly = false
        let persisted: RetroRomCoverInfo? = (info.hasMatch || info.autoMatchAttempted) ? info : nil
        guard RetroRomPersistence.shared.updateGameCoverInfo(key: item.key, info: persisted) else {
            return false
        }
        if let oldPath {
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(atPath: oldPath)
            }
        }
        item.applyCoverInfo(persisted)
        NotificationCenter.default.post(name: .gameCoverDidChange, object: item.key)
        RetroGoLogger.library.info("Reset cover to default for item \(item.key, privacy: .public)")
        return true
    }

    nonisolated static func encodeCustomCoverJPEG(_ image: UIImage, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        let maxSide = max(pixelWidth, pixelHeight)
        let targetSize: CGSize
        if maxSide > maxDimension {
            let ratio = maxDimension / maxSide
            targetSize = CGSize(width: (pixelWidth * ratio).rounded(), height: (pixelHeight * ratio).rounded())
        } else {
            targetSize = CGSize(width: pixelWidth.rounded(), height: pixelHeight.rounded())
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered.jpegData(compressionQuality: quality)
    }

    nonisolated private static func snapshot(_ snapshotID: String?) -> UIImage? {
        guard let snapshotID, !snapshotID.isEmpty else { return nil }
        let path = AppConfig.shared.sharedAutoThumbnailFolderPath + "auto_\(snapshotID).png"
        guard let image = UIImage(contentsOfFile: path) else { return nil }
        return image.preparingForDisplay() ?? image
    }
}

extension RetroRomCoverResolver {
    private struct Candidate {
        let rdb: String
        let name: String
    }

    nonisolated private static func match(key: String, force: Bool, refreshID: UUID?) async throws -> RetroRomCoverInfo? {
        // Load an independent item: CRC backfill mutates the item and its member files.
        let store = RetroRomPersistence.shared
        guard let game = store.getFileItem(key: key) else { return nil }
        var info = game.coverInfo ?? RetroRomCoverInfo()
        guard info.customFileName == nil, !info.preferSnapshotOnly else { return nil }
        if info.hasMatch && !force { return info }

        let platforms = RAGameRDBManager.shared().allPlatforms()
        guard !platforms.isEmpty else { return nil }
        guard let (path, coreID) = try store.coverLocation(for: game) else { return nil }
        let ext = (game.rawName as NSString).pathExtension.lowercased()

        var route = AnalyticsCoverAccumulator.Match.direct
        var outcome = AnalyticsCoverAccumulator.Match.miss
        defer { AnalyticsService.covers.resolved(outcome) }
        let candidate: Candidate?
        if let exact = try exactMatch(game: game, path: path, ext: ext, platforms: platforms) {
            candidate = exact
            route = .crc32
            RetroGoLogger.library.info("Cover CRC32 hit: \(game.rawName) -> \(exact.rdb, privacy: .public) / \(exact.name, privacy: .public)")
        } else {
            let databases = await databaseNames(coreID: coreID, ext: ext)
            guard let platform = inferredPlatform(databases: databases, ext: ext, platforms: platforms) else {
                // An ambiguous extension may become identifiable after the user assigns a core.
                RetroGoLogger.library.info("Cover auto-match skipped: platform unresolved for \(game.rawName) ext=\(ext, privacy: .public) core=\(coreID ?? "none", privacy: .public)")
                return nil
            }
            let file = (game.rawName as NSString).lastPathComponent
            let stem = (file as NSString).deletingPathExtension
            if platform.rdbName == "MAME",
               let name = try await ArcadeNames.shared.name(for: stem, platformID: platform.platformId) {
                route = .mame
                candidate = Candidate(rdb: "MAME", name: name)
                RetroGoLogger.library.info("Cover MAME shortname hit: \(game.rawName) -> \(name, privacy: .public)")
            } else {
                let title = cleanName(stem)
                if title.range(of: #"\p{Han}"#, options: .regularExpression) != nil {
                    guard OnDemandResourceLoader.shared.activeLanguagePackPath != nil else {
                        RetroGoLogger.library.info("Cover auto-match skipped: language pack not active for \(game.rawName) platform=\(platform.rdbName, privacy: .public)")
                        return nil
                    }
                    route = .localized
                    candidate = try await localizedMatch(title, platform: platform)
                    if let candidate {
                        RetroGoLogger.library.info("Cover localized hit: \(game.rawName) -> \(candidate.rdb, privacy: .public) / \(candidate.name, privacy: .public)")
                    } else {
                        RetroGoLogger.library.info("Cover localized miss: \(game.rawName) cleaned=\(title) platform=\(platform.rdbName, privacy: .public)")
                    }
                } else {
                    candidate = title.isEmpty ? nil : Candidate(rdb: platform.rdbName, name: title)
                    if let candidate {
                        RetroGoLogger.library.info("Cover name candidate: \(game.rawName) -> \(candidate.rdb, privacy: .public) / \(candidate.name)")
                    } else {
                        RetroGoLogger.library.info("Cover auto-match miss: empty cleaned name for \(game.rawName)")
                    }
                }
            }
        }

        if let candidate {
            guard let filename = await GameCoverService.shared.matchedFilename(
                gameName: candidate.name, rdbName: candidate.rdb, retryMiss: true, refreshID: refreshID
            ) else {
                RetroGoLogger.library.notice("Cover directory unavailable for \(game.rawName) platform=\(candidate.rdb, privacy: .public)")
                return nil
            }
            if !filename.isEmpty {
                outcome = route
                info.matchedGameName = candidate.name
                info.matchedRdbName = candidate.rdb
                RetroGoLogger.library.info("Cover matched: \(game.rawName) -> \(candidate.rdb, privacy: .public) / \(filename, privacy: .public)")
            } else {
                RetroGoLogger.library.info("Cover no boxart match on CDN: \(game.rawName) candidate=\(candidate.name) platform=\(candidate.rdb, privacy: .public)")
            }
        }
        // Keep misses retryable on the next bind, including misses persisted by older builds.
        guard outcome != .miss else { return nil }
        info.autoMatchAttempted = true
        return store.saveAutomaticCover(key: key, original: game.coverInfo, info: info) ? info : nil
    }

    nonisolated private static func exactMatch(game: RetroRomFileItem, path: String?, ext: String,
                                               platforms: [RAPlatformItem]) throws -> Candidate? {
        func lookup(_ crc: String) throws -> Candidate? {
            var entry: RAGameEntry?
            try RAGameRDBManager.shared().lookupGame(byCRC32: crc.lowercased(), game: &entry)
            guard let entry, let platform = platforms.first(where: { $0.platformId == entry.platformId }) else { return nil }
            return Candidate(rdb: platform.rdbName, name: entry.name)
        }

        _ = try game.ensureCRC32(resolvedPath: path)
        for crc in game.crc32LookupCandidates() {
            if let hit = try lookup(crc) { return hit }
        }
        guard let path else { return nil }
        if game.fileGroupType == .single,
           ["nes", "smc", "sfc", "fig", "swc"].contains(ext),
           let crc = try headerlessCRC(path: path, ext: ext) {
            return try lookup(crc)
        }
        let tracks = game.fileGroupType == .single ? [path] : game.subItems.map { path + $0.rawName }
        for track in tracks where ["cue", "chd"].contains((track as NSString).pathExtension.lowercased()) {
            for crc in RAGameRDBManager.discDataTrackCRC32s(atPath: track) {
                if let hit = try lookup(crc) { return hit }
            }
        }
        return nil
    }

    nonisolated private static func headerlessCRC(path: String, ext: String) throws -> String? {
        let data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        let offset: Int
        if ext == "nes" {
            guard data.count > 16, data.starts(with: [0x4e, 0x45, 0x53, 0x1a]) else { return nil }
            offset = 16 + (data[6] & 4 == 0 ? 0 : 512)
        } else {
            guard data.count % 0x8000 == 512 else { return nil }
            offset = 512
        }
        guard data.count > offset else { return nil }
        return (data.dropFirst(offset) as NSData).crc32Hash()
    }

    private static func databaseNames(coreID: String?, ext: String) -> [String] {
        let manager = RetroRomCoreManager.shared
        if coreID == "mame" { return ["MAME"] }
        if let coreID, let core = manager.core(coreID) {
            if core.systemID == "mame" || core.systemID == "arcade" { return ["MAME"] }
            if let names = core.databases, !names.isEmpty { return names }
        }
        return manager.getExtOpenCores(ext: ext).first?.databases ?? []
    }

    nonisolated private static func inferredPlatform(databases: [String], ext: String,
                                                      platforms: [RAPlatformItem]) -> RAPlatformItem? {
        let available = databases.compactMap { name in platforms.first { $0.rdbName == name } }
        let preferred: String?
        switch ext {
        case "nes", "unf", "unif": preferred = "Nintendo - Nintendo Entertainment System"
        case "fds": preferred = "Nintendo - Family Computer Disk System"
        case "gb": preferred = "Nintendo - Game Boy"
        case "gbc": preferred = "Nintendo - Game Boy Color"
        case "gba": preferred = "Nintendo - Game Boy Advance"
        case "sfc", "smc", "fig", "swc": preferred = "Nintendo - Super Nintendo Entertainment System"
        case "n64", "z64", "v64": preferred = "Nintendo - Nintendo 64"
        case "nds": preferred = "Nintendo - Nintendo DS"
        case "md", "gen", "smd": preferred = "Sega - Mega Drive - Genesis"
        case "gdi": preferred = "Sega - Dreamcast"
        case "sgx": preferred = "NEC - PC Engine SuperGrafx"
        case "pce": preferred = "NEC - PC Engine - TurboGrafx 16"
        case "sms": preferred = "Sega - Master System - Mark III"
        case "sg": preferred = "Sega - SG-1000"
        case "gg": preferred = "Sega - Game Gear"
        case "cue", "chd", "m3u", "ccd", "mds", "iso":
            preferred = available.first { $0.rdbName.contains("CD") }?.rdbName
        default: preferred = nil
        }
        let choices = available.isEmpty ? platforms : available
        return choices.first { $0.rdbName == preferred } ?? available.first
    }

    nonisolated static func cleanName(_ stem: String) -> String {
        var name = stem.replacingOccurrences(of: "_", with: " ")
        for pattern in [#"\([^)]*\)|\[[^\]]*\]|（[^）]*）|【[^】]*】"#,
                        #"^\s*\d{3,5}(?:\s*[-.]\s*|\s+)"#,
                        #"(?i)(?:[\s-]*(?:中文版|汉化版?|漢化版?|简中|簡中|繁中|v\d+(?:\.\d+)*))+\s*$"#] {
            name = name.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    nonisolated private static func localizedMatch(_ title: String, platform: RAPlatformItem) async throws -> Candidate? {
        let games: [RAGameEntry] = try await withCheckedThrowingContinuation { continuation in
            RAGameRDBManager.shared().searchGames(withKeyword: title, platformId: platform.platformId) { games, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: games)
                }
            }
        }
        let exact = games.first { $0.localizedName == title || $0.name == title }
        guard let game = exact ?? (games.count == 1 ? games.first : nil) else { return nil }
        return Candidate(rdb: platform.rdbName, name: game.name)
    }

    // gamerdb has no index on rom_name. Scan MAME once instead of once per archive.
    private actor ArcadeNames {
        static let shared = ArcadeNames()
        private var names: [String: String]?

        func name(for stem: String, platformID: Int) throws -> String? {
            if names == nil {
                let db = try Connection(AppConfig.shared.gameRdbDatabasePath, readonly: true)
                var index: [String: String] = [:]
                let sql = "SELECT rom_name, name FROM game WHERE platform_id = ? AND rom_name IS NOT NULL"
                for row in try db.prepare(sql, platformID) {
                    guard let file = row[0] as? String, let name = row[1] as? String else { continue }
                    let key = (file as NSString).deletingPathExtension.lowercased()
                    if index[key] == nil { index[key] = name }
                }
                names = index
            }
            return names?[stem.lowercased()]
        }
    }
}
