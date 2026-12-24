//
//  RetroRomAutoCoreDetector.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/13.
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
import os
import RACoordinator
import SQLite

/// Automatically identifies the target platform and preferred core for ambiguous
/// ROM formats (`.m3u`, `.cue`, `.chd`, `.iso`, `.ccd`, `.mds`, `.pbp`, `.zip`):
/// - Tier 2a: fast offline disc header magic bytes (first 128 KB).
/// - Tier 2b: disc data track CRC32 lookup against `gamerdb.sqlite`.
/// - Tier 3: `.zip` archive inspection (MAME shortname or single-entry unambiguous ROM).
enum RetroRomAutoCoreDetector {
    static let ambiguousExtensions: Set<String> = [
        "m3u", "cue", "chd", "iso", "ccd", "mds", "pbp", "zip",
    ]

    private static let discExtensions: Set<String> = [
        "m3u", "cue", "chd", "iso", "ccd", "mds", "pbp",
    ]

    private static let headerReadLimit = 128 * 1024

    /// Order matters: `PSP_GAME` must be checked before `PLAYSTATION` because
    /// some PSP ISOs also carry `"PLAYSTATION"` in their ISO9660 system identifier.
    private static let discMagicSignatures: [(bytes: Data, platformId: String)] = [
        (Data("SEGA SEGASATURN".utf8), "sega_saturn"),
        (Data("SEGA SEGAKATANA".utf8), "dreamcast"),
        (Data("SEGADISCSYSTEM".utf8), "mega_drive"),
        (Data("PSP_GAME".utf8), "playstation_portable"),
        (Data("PC-FX:Hu_CD-ROM".utf8), "pc_fx"),
        (Data("PC Engine CD-ROM SYSTEM".utf8), "pc_engine"),
        (Data("PLAYSTATION".utf8), "playstation"),
        (Data("BOOT = cdrom:".utf8), "playstation"),
        (Data("BOOT=cdrom:".utf8), "playstation"),
    ]

    private static let mameLock = NSLock()
    private static var cachedMameShortNames: Set<String>?

    // MARK: - Public API

    static func isAmbiguousExtension(_ ext: String) -> Bool {
        ambiguousExtensions.contains(ext.lowercased())
    }

    static func isAmbiguousFile(_ item: RetroRomFileItem) -> Bool {
        guard let entryPath = item.entryPath else { return false }
        let ext = (entryPath as NSString).pathExtension.lowercased()
        return isAmbiguousExtension(ext)
    }

    /// Detects the best matching core for `item`. Blocking file/DB I/O — call off the main thread.
    static func detectCore(for item: RetroRomFileItem) -> EmuCoreInfoItem? {
        guard let entryPath = item.entryPath else { return nil }
        return detectCore(atPath: entryPath)
    }

    /// Detects the best matching core for a ROM entry file on disk.
    /// Blocking file/DB I/O — call off the main thread.
    static func detectCore(atPath entryPath: String) -> EmuCoreInfoItem? {
        guard let platformId = detectPlatformId(atPath: entryPath) else { return nil }
        let ext = (entryPath as NSString).pathExtension.lowercased()
        return resolveCore(forPlatformId: platformId, entryExtension: ext)
    }

    /// Detects the canonical platform ID for an ambiguous ROM file on disk.
    /// Blocking file/DB I/O — call off the main thread.
    static func detectPlatformId(atPath path: String) -> String? {
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "zip" {
            return detectZipPlatformId(atPath: path)
        }
        if discExtensions.contains(ext) {
            if let magicPlatform = detectDiscMagicPlatformId(atPath: path, depth: 0) {
                return magicPlatform
            }
            return detectDiscCRCPlatformId(atPath: path)
        }
        return nil
    }

    /// Schedules background auto-detection for newly imported file keys whose
    /// `inheritedPreferCore` is nil and whose extension has no Tier 1 default core.
    static func detectAndAssignInBackground(fileKeys: [String], completion: @escaping @MainActor (Int) -> Void) {
        // Accessed only by FIFO main queue blocks, including the final callback.
        final class Matches { var count = 0 }
        let matches = Matches()

        DispatchQueue.main.async {
            guard !fileKeys.isEmpty else { completion(0); return }
            let coreManager = RetroRomCoreManager.shared
            var candidates: [(key: String, entryPath: String, rawName: String)] = []

            for key in fileKeys {
                guard let item = RetroRomFileManager.shared.fileItem(key: key), let entryPath = item.entryPath else { continue }
                if item.inheritedPreferCore != nil {
                    if item.preferCore == MameImportScreener.mameCoreId { matches.count += 1 }
                    continue
                }
                let ext = (entryPath as NSString).pathExtension.lowercased()
                if coreManager.defaultCore(forExtension: ext) != nil {
                    matches.count += 1
                    continue
                }
                guard isAmbiguousExtension(ext) else { continue }
                candidates.append((key: key, entryPath: entryPath, rawName: item.rawName))
            }

            guard !candidates.isEmpty else { completion(matches.count); return }

            DispatchQueue.global(qos: .utility).async {
                for candidate in candidates {
                    guard let core = detectCore(atPath: candidate.entryPath) else { continue }
                    DispatchQueue.main.async {
                        guard let item = RetroRomFileManager.shared.fileItem(key: candidate.key),
                              item.inheritedPreferCore == nil else {
                            return
                        }
                        if item.assignCore(core) {
                            matches.count += 1
                            RetroGoLogger.import.info("Auto-detected core \(core.coreId, privacy: .public) for imported ROM \(candidate.rawName)")
                        }
                    }
                }
                DispatchQueue.main.async { completion(matches.count) }
            }
        }
    }

    // MARK: - Core Resolution

    private static func resolveCore(forPlatformId platformId: String, entryExtension ext: String) -> EmuCoreInfoItem? {
        let manager = RetroRomCoreManager.shared

        if let preferredId = PlatformDefaultCorePreferences.resolvedDefaultCoreId(for: platformId),
           let preferredCore = manager.core(preferredId),
           preferredCore != .noneCore(),
           coreCanOpen(preferredCore, ext: ext) {
            return preferredCore
        }

        let platformCores = manager.allCores.filter { core in
            core.systemID == platformId && coreCanOpen(core, ext: ext)
        }
        if let fallback = GameFreePlayQuota.preferredDefaultCore(in: platformCores) {
            return fallback
        }

        // Fallback for cross-platform cores (e.g. GB/GBC zip opened by a core
        // whose systemID is game_boy_advance or super_nes).
        if let preferredId = PlatformDefaultCorePreferences.resolvedDefaultCoreId(for: platformId),
           let preferredCore = manager.core(preferredId),
           preferredCore != .noneCore() {
            return preferredCore
        }

        return nil
    }

    private static func coreCanOpen(_ core: EmuCoreInfoItem, ext: String) -> Bool {
        let manager = RetroRomCoreManager.shared
        if manager.coreSupportsExtension(core, ext: ext) {
            return true
        }
        // Cores that read cue sheets can also open mds/mdf via RetroRomMdsCueSheet.
        if ext == "mds" && manager.coreSupportsExtension(core, ext: "cue") {
            return true
        }
        // Libretro frontend transparently unzips single-ROM `.zip` archives for
        // cores that don't declare `zip` in supported_extensions.
        if ext == "zip" {
            return true
        }
        return false
    }

    // MARK: - Tier 2a: Disc Header Magic Bytes

    private static func detectDiscMagicPlatformId(atPath path: String, depth: Int) -> String? {
        guard depth < 3 else { return nil }
        let ext = (path as NSString).pathExtension.lowercased()

        let binaryImagePath: String?
        switch ext {
        case "m3u":
            guard let firstDiscPath = firstValidM3UEntryPath(m3uPath: path) else { return nil }
            return detectDiscMagicPlatformId(atPath: firstDiscPath, depth: depth + 1)
        case "cue":
            binaryImagePath = firstCueImagePath(cuePath: path)
        case "ccd":
            binaryImagePath = companionImagePath(forDescriptor: path, targetExtensions: ["img"])
        case "mds":
            binaryImagePath = companionImagePath(forDescriptor: path, targetExtensions: ["mdf"])
        case "iso", "pbp":
            binaryImagePath = path
        default:
            binaryImagePath = nil
        }

        guard let imagePath = binaryImagePath,
              let headerData = readPrefix(atPath: imagePath, maxBytes: headerReadLimit),
              !headerData.isEmpty else {
            return nil
        }

        for signature in discMagicSignatures {
            if headerData.range(of: signature.bytes) != nil {
                return signature.platformId
            }
        }
        return nil
    }

    private static func firstValidM3UEntryPath(m3uPath: String) -> String? {
        guard let content = readTextFile(atPath: m3uPath) else { return nil }
        let baseDir = (m3uPath as NSString).deletingLastPathComponent
        let fileManager = FileManager.default

        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }
            let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
            let candidate = normalized.hasPrefix("/")
                ? normalized
                : (baseDir as NSString).appendingPathComponent(normalized)
            if fileManager.fileExists(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func firstCueImagePath(cuePath: String) -> String? {
        guard let content = readTextFile(atPath: cuePath) else { return nil }
        let baseDir = (cuePath as NSString).deletingLastPathComponent
        let fileManager = FileManager.default

        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count > 5,
                  trimmed.prefix(5).lowercased() == "file " else {
                continue
            }
            let remainder = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            let fileName: String
            if remainder.hasPrefix("\"") {
                let afterOpen = remainder.dropFirst()
                if let closeQuote = afterOpen.firstIndex(of: "\"") {
                    fileName = String(afterOpen[..<closeQuote])
                } else {
                    continue
                }
            } else {
                fileName = String(remainder.split(whereSeparator: \.isWhitespace).first ?? "")
            }

            guard !fileName.isEmpty else { continue }
            let normalized = fileName.replacingOccurrences(of: "\\", with: "/")
            let candidate = (baseDir as NSString).appendingPathComponent(normalized)
            if fileManager.fileExists(atPath: candidate) {
                return candidate
            }
            // Fallback to basename lookup in the same folder when cue contains Windows path prefixes.
            let lastComponent = (normalized as NSString).lastPathComponent
            let sameDirCandidate = (baseDir as NSString).appendingPathComponent(lastComponent)
            if fileManager.fileExists(atPath: sameDirCandidate) {
                return sameDirCandidate
            }
        }

        return companionImagePath(forDescriptor: cuePath, targetExtensions: ["bin", "img", "iso"])
    }

    private static func companionImagePath(forDescriptor descriptorPath: String, targetExtensions: [String]) -> String? {
        let folder = (descriptorPath as NSString).deletingLastPathComponent
        let baseName = ((descriptorPath as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
            return nil
        }

        for targetExt in targetExtensions {
            if let match = entries.first(where: {
                ($0 as NSString).pathExtension.lowercased() == targetExt &&
                ($0 as NSString).deletingPathExtension.caseInsensitiveCompare(baseName) == .orderedSame
            }) {
                return (folder as NSString).appendingPathComponent(match)
            }
        }
        return nil
    }

    private static func readTextFile(atPath path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
            return nil
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func readPrefix(atPath path: String, maxBytes: Int) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }

    // MARK: - Tier 2b: Disc Data Track CRC32 -> gamerdb.sqlite

    private static func detectDiscCRCPlatformId(atPath path: String) -> String? {
        let rdbManager = RAGameRDBManager.shared()
        let platforms = rdbManager.allPlatforms()
        guard !platforms.isEmpty else { return nil }

        let targetPath: String?
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "m3u" {
            if let first = firstValidM3UEntryPath(m3uPath: path) {
                let firstExt = (first as NSString).pathExtension.lowercased()
                targetPath = (firstExt == "cue" || firstExt == "chd") ? first : nil
            } else {
                targetPath = nil
            }
        } else if ext == "cue" || ext == "chd" {
            targetPath = path
        } else {
            targetPath = nil
        }

        guard let discPath = targetPath else { return nil }
        let crcs = RAGameRDBManager.discDataTrackCRC32s(atPath: discPath)
        guard !crcs.isEmpty else { return nil }

        for crc in crcs {
            var entry: RAGameEntry?
            do {
                try rdbManager.lookupGame(byCRC32: crc.lowercased(), game: &entry)
            } catch {
                RetroGoLogger.library.debug("Auto-detect disc CRC lookup failed: \(error.localizedDescription)")
                continue
            }
            if let entry,
               let platform = platforms.first(where: { $0.platformId == entry.platformId }),
               let platformId = PlatformDefaultCorePreferences.platformId(forRdbName: platform.rdbName) {
                return platformId
            }
        }
        return nil
    }

    // MARK: - Tier 3: ZIP Archive Inspection

    private static func detectZipPlatformId(atPath path: String) -> String? {
        let fileName = (path as NSString).lastPathComponent
        let stem = (fileName as NSString).deletingPathExtension.lowercased()

        // 1. Check MAME shortname in gamerdb (or MAME romset catalog).
        if isKnownMameShortName(stem) {
            return "mame"
        }

        // 2. Inspect ZIP central directory without decompressing entries.
        guard let entries = try? RAArchiveReader.entriesOfArchive(atPath: path) else {
            return nil
        }
        let meaningfulEntries = entries.filter { !isIgnoredArchiveEntry($0.name) }
        guard meaningfulEntries.count == 1, let onlyEntry = meaningfulEntries.first else {
            return nil
        }

        let innerExt = (onlyEntry.name as NSString).pathExtension.lowercased()
        // Only match Tier 1 unambiguous extensions; ignore ambiguous formats like .cue / .m3u / .bin.
        return RetroRomCoreManager.unambiguousPlatformByExtension[innerExt]
    }

    private static func isKnownMameShortName(_ stem: String) -> Bool {
        guard !stem.isEmpty else { return false }

        if MameRomSetPersistence.shared.machine(named: stem) != nil {
            return true
        }

        mameLock.lock()
        if let cached = cachedMameShortNames {
            mameLock.unlock()
            return cached.contains(stem)
        }
        mameLock.unlock()

        let loaded = loadMameShortNamesFromRDB()
        guard let loaded else { return false }

        mameLock.lock()
        cachedMameShortNames = loaded
        mameLock.unlock()
        return loaded.contains(stem)
    }

    private static func loadMameShortNamesFromRDB() -> Set<String>? {
        let platforms = RAGameRDBManager.shared().allPlatforms()
        guard let mamePlatform = platforms.first(where: { $0.rdbName == "MAME" }) else {
            return nil
        }

        do {
            let db = try Connection(AppConfig.shared.gameRdbDatabasePath, readonly: true)
            var names: Set<String> = []
            let sql = "SELECT rom_name FROM game WHERE platform_id = ? AND rom_name IS NOT NULL"
            for row in try db.prepare(sql, mamePlatform.platformId) {
                guard let romName = row[0] as? String, !romName.isEmpty else { continue }
                let shortName = (romName as NSString).deletingPathExtension.lowercased()
                if !shortName.isEmpty {
                    names.insert(shortName)
                }
            }
            return names
        } catch {
            RetroGoLogger.library.debug("Failed to load MAME short names from gamerdb: \(error.localizedDescription)")
            return nil
        }
    }

    private static func isIgnoredArchiveEntry(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasSuffix("/") {
            return true
        }
        let components = trimmed.split(separator: "/")
        for component in components {
            let lower = component.lowercased()
            if lower == "__macosx" || lower == ".ds_store" || lower.hasPrefix("._")
                || lower == "thumbs.db" || lower == "desktop.ini" {
                return true
            }
        }
        return false
    }
}
