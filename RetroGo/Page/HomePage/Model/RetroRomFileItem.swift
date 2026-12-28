//
//  RetroRomFileItem.swift
//  RetroGo
//
//  Created by haharsw on 2026/2/11.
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
import SQLite
import ObjcHelper
import RACoordinator
import os

enum RetroRomFileGroupType: String, Value {
    case single = "single"
    case cue = "cue"
    case mds = "mds"
    case m3u = "m3u"
    case gdi = "gdi"
    case ccd = "ccd"
    case lst = "lst"

    // 1. Define the underlying storage data type (String corresponds to String.Datatype, which is TEXT in SQLite)
    static var declaredDatatype: String {
        return String.declaredDatatype
    }

    // 2. Read from Database: Convert the stored String back into the enum type
    static func fromDatatypeValue(_ datatypeValue: String) -> RetroRomFileGroupType {
        // Fallback to .single if the value in the database is invalid or unrecognized
        return RetroRomFileGroupType(rawValue: datatypeValue) ?? .single
    }

    // 3. Write to Database: Convert the enum instance into its String rawValue for storage
    var datatypeValue: String {
        return rawValue
    }
}

enum RetroRomFileSubRole: String, Value {
    case entry
    case resource
    case disc
    case track
    case descriptor

    static var declaredDatatype: String {
        return String.declaredDatatype
    }

    static func fromDatatypeValue(_ datatypeValue: String) -> RetroRomFileSubRole {
        return RetroRomFileSubRole(rawValue: datatypeValue) ?? .entry
    }

    var datatypeValue: String {
        return rawValue
    }
}

final class RetroRomFileSubItem {
    let key: String
    let rawName: String
    let fileRole: RetroRomFileSubRole
    let sha256: String
    private(set) var crc32: String?
    let fileSize: Int
    let sortIndex: Int

    init(key: String, rawName: String, fileRole: RetroRomFileSubRole, sha256: String, crc32: String?, fileSize: Int, sortIndex: Int) {
        self.key = key
        self.rawName = rawName
        self.fileRole = fileRole
        self.sha256 = sha256
        self.fileSize = fileSize
        self.sortIndex = sortIndex
        self.crc32 = crc32
    }

    fileprivate func updateCRC32(_ value: String) {
        crc32 = value
    }
}

struct RetroRomCoverInfo: Codable, Equatable {
    var customFileName: String?
    var matchedRdbName: String?
    var matchedGameName: String?
    var autoMatchAttempted = false
    var preferSnapshotOnly = false

    init(
        customFileName: String? = nil,
        matchedRdbName: String? = nil,
        matchedGameName: String? = nil,
        autoMatchAttempted: Bool = false,
        preferSnapshotOnly: Bool = false
    ) {
        self.customFileName = customFileName
        self.matchedRdbName = matchedRdbName
        self.matchedGameName = matchedGameName
        self.autoMatchAttempted = autoMatchAttempted
        self.preferSnapshotOnly = preferSnapshotOnly
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        customFileName = try container.decodeIfPresent(String.self, forKey: .customFileName)
        matchedRdbName = try container.decodeIfPresent(String.self, forKey: .matchedRdbName)
        matchedGameName = try container.decodeIfPresent(String.self, forKey: .matchedGameName)
        autoMatchAttempted = try container.decodeIfPresent(Bool.self, forKey: .autoMatchAttempted) ?? false
        preferSnapshotOnly = try container.decodeIfPresent(Bool.self, forKey: .preferSnapshotOnly) ?? false
    }

    var hasMatch: Bool {
        matchedRdbName?.isEmpty == false && matchedGameName?.isEmpty == false
    }

    var customFilePath: String? {
        guard let name = customFileName, !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\0") else { return nil }
        return AppConfig.shared.sharedCustomCoverFolderPath + name
    }
}

final class RetroRomFileItem: RetroRomBaseItem {
    private(set) var coverInfo: RetroRomCoverInfo?
    private(set) var fileSize: Int
    let sha256: String?
    private(set) var crc32: String?
    private(set) var lastPlayAt: Date?
    private(set) var playTime: Int
    private(set) var tagIdArray: [Int]
    private(set) var fileGroupType: RetroRomFileGroupType
    private(set) var subItems: [RetroRomFileSubItem]

    let remoteCopy: String?
    var remoteOrigin: Bool { remoteOnly || remoteCopy != nil }
    let remoteOnly: Bool
    let remoteLease: RemoteGameCache.Lease?
    var autoStateIdentifier: String? { remoteOrigin ? "remote_\(key)" : sha256 }

    init(key: String, rawName: String, showName: String? = nil, parent: String, createAt: Date, updateAt: Date, preferCore: String? = nil, coverInfo: RetroRomCoverInfo? = nil, fileSize: Int, sha256: String?, crc32: String?, lastPlayAt: Date? = nil,  playTime: Int = 0, tagIdArray: [Int] = [], fileGroupType: RetroRomFileGroupType = .single, subItems: [RetroRomFileSubItem] = [], remoteCopy: String? = nil, remoteOnly: Bool = false, remoteLease: RemoteGameCache.Lease? = nil) {
        self.remoteCopy = remoteCopy
        self.remoteOnly = remoteOnly
        self.remoteLease = remoteLease
        self.coverInfo  = coverInfo
        self.fileSize   = fileSize
        self.sha256     = sha256
        self.crc32      = crc32
        self.lastPlayAt = lastPlayAt
        self.playTime   = playTime
        self.tagIdArray = tagIdArray
        self.fileGroupType = fileGroupType
        self.subItems = subItems
        super.init(key: key, rawName: rawName, showName: showName, parent: parent, createAt: createAt, updateAt: updateAt, preferCore: preferCore)
    }

    @MainActor
    func applyCoverInfo(_ info: RetroRomCoverInfo?) {
        guard coverInfo != info else { return }
        coverInfo = info
        pulseImage.toggle()
    }

    /// Mirrors `RetroRomPersistence.replaceSingleFile` in memory, so views holding this
    /// item launch the new file right away. The game-level sha256/crc32 stay unchanged.
    func applyReplacedSingleFile(rawName newName: String, sha256: String, crc32: String?, fileSize newSize: Int) {
        guard fileGroupType == .single else { return }
        fileSize = newSize
        subItems = [RetroRomFileSubItem(key: key, rawName: newName, fileRole: .entry, sha256: sha256,
                                        crc32: crc32, fileSize: newSize, sortIndex: 0)]
        updateRawNameAfterFileReplacement(newName)
    }

    override var lastPlayDate: Date? {
        lastPlayAt
    }

    override var playedTime: Int? {
        playTime
    }

    override var thumbnail: UIImage? {
        let path = AppConfig.shared.sharedAutoThumbnailFolderPath + "auto_\(autoStateIdentifier ?? "").png"
        return UIImage(contentsOfFile: path)
    }

    var lastPlayAtFullString: String {
        guard let date = lastPlayAt else {
            return "-"
        }

        return getDateFullString(date)
    }

    var lastPlayAtSimpleString: String {
        if let date = lastPlayAt {
            return getDateSimpleString(date)
        } else {
            return "-"
        }
    }

    var playTimeString: String {
        switch playTime {
            case 0:
                return "-"
            case 1 ..< 60:
                return "\(playTime) \(Bundle.localizedString(forKey: "homepage_second"))"
            case 60 ..< 3600:
                let m = playTime / 60
                return "\(m) \(Bundle.localizedString(forKey: "homepage_minute"))"
            default:
                let h = playTime / 3600
                let m = (playTime - h * 3600) / 60
                if m == 0 {
                    return "\(h) \(Bundle.localizedString(forKey: "homepage_hour"))"
                } else {
                    return "\(h) \(Bundle.localizedString(forKey: "homepage_hour")) \(m) \(Bundle.localizedString(forKey: "homepage_minute"))"
                }
        }
    }

    var fileSizeString: String? {
        formatFileSize(fileSize)
    }

    override var baseName: String {
        if fileGroupType == .single {
            return super.baseName
        } else {
            return ((rawName as NSString).lastPathComponent as NSString).deletingPathExtension
        }
    }

    override var fullPath: String? {
        if remoteOnly || remoteLease != nil {
            guard let entry = remoteLease?.entry else { return nil }
            return fileGroupType == .single ? entry.path : entry.deletingLastPathComponent().path + "/"
        }
        guard let parentPath = parentFolderItem?.fullPath else {
            return nil
        }

        if fileGroupType == .single {
            return parentPath + rawName
        } else {
            return "\(parentPath)\(baseName)/"
        }
    }

    var entryPath: String? {
        guard let fullPath else {
            return nil
        }

        if fileGroupType == .single {
            return fullPath
        } else {
            let entryName = subItems.first(where: { $0.fileRole == .entry })?.rawName ?? rawName
            return fullPath + entryName
        }
    }

    override func delete(path: String, indicatorView: RetroRomActivityView) -> Bool {
        guard !isSample, !remoteOnly else { return false }
        let title = Bundle.localizedString(forKey: "homepage_delete_deleting")
        let filePath = (path.count > 0 ? path + "/" : "") + itemName
        let message = Bundle.localizedString(forKey: "homepage_delete_file") + filePath
        indicatorView.activeMessage(message, title: title)

        if let remoteCopy {
            do {
                guard remoteLease == nil, let fullPath else { throw RemoteTransferError.target }
                try RemoteGameCache.detachLibraryCopy(key: key, parent: parent, manifest: remoteCopy,
                                                      url: URL(fileURLWithPath: fullPath))
                parentFolderItem?.removeSubFileItemKey(key)
                RetroRomFileManager.shared.invalidateLibraryLocation(key)
                MameRomSetPersistence.shared.deleteArchive(owner: .game(romgameKey: key))
                return true
            } catch {
                indicatorView.errorMessage(error.localizedDescription, title: Bundle.localizedString(forKey: "error"), canDismiss: true)
                return false
            }
        }

        if !GameCheatSession.deleteAll(romKey: key) {
            let message = String(format: Bundle.localizedString(forKey: "homepage_delete_item_failed"), filePath)
            indicatorView.errorMessage(message, title: Bundle.localizedString(forKey: "error"), canDismiss: true)
            return false
        }

        if !RetroRomFileManager.shared.deleteGameStateItem(key) {
            let message = String(format: Bundle.localizedString(forKey: "homepage_delete_item_failed"), filePath)
            indicatorView.errorMessage(message, title: Bundle.localizedString(forKey: "error"), canDismiss: true)
            return false
        }

        guard let fullPath = self.fullPath else {
            let message = String(format: Bundle.localizedString(forKey: "homepage_delete_item_failed"), filePath)
            indicatorView.errorMessage(message, title: Bundle.localizedString(forKey: "error"), canDismiss: true)
            return false
        }

        do {
            try FileManager.default.removeItem(atPath: fullPath)
        } catch CocoaError.fileNoSuchFile {
            // The file is already gone (e.g. an earlier delete removed it but not the
            // record). That is the state we want: keep removing the record, otherwise
            // the item and its folder can never be deleted.
            let parentExists = FileManager.default.fileExists(atPath: (fullPath as NSString).deletingLastPathComponent)
            RetroGoLogger.library.notice("ROM file of item \(self.key, privacy: .public) is already missing (parent folder exists: \(parentExists)), removing the record")
        } catch {
            RetroGoLogger.library.error("Failed to delete rom file \(self.rawName) for item \(self.itemName): \(String(describing: error))")
            let message = String(format: Bundle.localizedString(forKey: "homepage_delete_item_failed"), filePath)
            indicatorView.errorMessage(message, title: Bundle.localizedString(forKey: "error"), canDismiss: true)
            return false
        }

        do {
            try GameConfigSession.deleteGameConfig(key)
        } catch {
            RetroGoLogger.library.error("Failed to delete game config \(self.key, privacy: .public) for item \(self.itemName): \(String(describing: error))")
        }

        if !RetroRomFileManager.shared.deleteFileItem(key) {
            let message = String(format: Bundle.localizedString(forKey: "homepage_delete_item_failed"), filePath)
            indicatorView.errorMessage(message, title: Bundle.localizedString(forKey: "error"), canDismiss: true)
            return false
        }

        parentFolderItem?.removeSubFileItemKey(key)
        if let path = coverInfo?.customFilePath {
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch CocoaError.fileNoSuchFile {
                // Already removed.
            } catch {
                RetroGoLogger.library.error("Failed to delete custom cover: \(String(describing: error))")
            }
        }
        let thumbnailPath = AppConfig.shared.sharedAutoThumbnailFolderPath + key + ".png"
        try? FileManager.default.removeItem(atPath: thumbnailPath)
        return true
    }

    override func assignCore(_ core: EmuCoreInfoItem) -> Bool {
        let oldCore = inheritedPreferCore
        if super.assignCore(core) {
            let new = core.coreId
            if oldCore != new {
                let ext = entryFileExtension
                let coresFromExt = RetroRomCoreManager.shared.getExtOpenCores(ext: ext)
                var info: [String: String] = [:]
                if let old = oldCore, !coresFromExt.contains(where: { $0.coreId == old }) {
                    info["old"] = old
                }
                if !coresFromExt.contains(where: { $0.coreId == new }) {
                    info["new"] = new
                }
                if info.count > 0 {
                    NotificationCenter.default.post(name: .fileCoreAssigned, object: self, userInfo: info)
                }
            }
            return true
        } else {
            return false
        }
    }

    func updateLastPlayAt() {
        guard !isSample else { return }
        let now = Date()
        if RetroRomPersistence.shared.updateLastPlayAt(key: key, date: now) {
            lastPlayAt = now
            pulseText = !pulseText
            NotificationCenter.default.post(name: .fileLastPlayAtChanged, object: self)
        }
    }

    @discardableResult
    func clearLastPlayAt() -> Bool {
        guard !isSample else { return false }
        guard RetroRomPersistence.shared.clearLastPlayAt(key: key) else {
            return false
        }
        lastPlayAt = nil
        pulseText = !pulseText
        NotificationCenter.default.post(name: .fileLastPlayAtChanged, object: self)
        return true
    }

    #if DEBUG
    @discardableResult
    func debugSetLastPlayAt(_ date: Date?) -> Bool {
        guard !isSample else { return false }
        let ok: Bool
        if let date {
            ok = RetroRomPersistence.shared.updateLastPlayAt(key: key, date: date)
        } else {
            ok = RetroRomPersistence.shared.clearLastPlayAt(key: key)
        }
        guard ok else { return false }
        lastPlayAt = date
        pulseText = !pulseText
        return true
    }
    #endif

    func updatePlayTime(seconds: Int) {
        guard !isSample else { return }
        if RetroRomPersistence.shared.updatePlayTime(key: key, seconds: playTime + seconds) {
            playTime += seconds
            pulseText = !pulseText
        }
    }

    /// Backfills CRC32 for libraries created before v7. New imports already have
    /// the value, so the common path is a cheap in-memory nil check.
    @discardableResult
    func ensureCRC32(resolvedPath: String? = nil) throws -> String? {
        guard !isSample else { return nil }
        if let crc32, !crc32.isEmpty {
            // A multi-file game's own CRC is an aggregate that never matches a
            // database record; lookups use the member CRCs, so load them first.
            if fileGroupType == .single || !subItems.isEmpty {
                return crc32
            }
            if let loaded = RetroRomPersistence.shared.getGameFileSubItems(key: key), !loaded.isEmpty,
               loaded.allSatisfy({ $0.crc32?.isEmpty == false }) {
                subItems = loaded
                return crc32
            }
        }

        if fileGroupType == .single {
            guard let entryPath = resolvedPath ?? entryPath else { return nil }
            let value = try (URL(fileURLWithPath: entryPath) as NSURL).computeCRC32String()
            guard !value.isEmpty else {
                return nil
            }
            if RetroRomPersistence.shared.updateGameCRC32(key: key, crc32: value),
               RetroRomPersistence.shared.updateGameFileCRC32(key: key, rawName: rawName, crc32: value) {
                crc32 = value
                updateCachedSubItemCRC32(rawName: rawName, crc32: value)
                return value
            }
            return nil
        }

        var loadedSubItems = subItems
        if loadedSubItems.isEmpty {
            loadedSubItems = RetroRomPersistence.shared.getGameFileSubItems(key: key) ?? []
        }

        guard let fullPath = resolvedPath ?? fullPath else { return nil }
        var didChangeSubItems = false
        for subItem in loadedSubItems where subItem.crc32?.isEmpty != false {
            let path = fullPath + subItem.rawName
            let value = try (URL(fileURLWithPath: path) as NSURL).computeCRC32String()
            guard !value.isEmpty else {
                continue
            }
            if RetroRomPersistence.shared.updateGameFileCRC32(key: key, rawName: subItem.rawName, crc32: value) {
                subItem.updateCRC32(value)
                didChangeSubItems = true
            }
        }

        if subItems.isEmpty || didChangeSubItems {
            subItems = loadedSubItems
        }

        guard let value = aggregatedCRC32(from: loadedSubItems) else {
            return nil
        }
        if RetroRomPersistence.shared.updateGameCRC32(key: key, crc32: value) {
            crc32 = value
            return value
        }
        return nil
    }

    private func updateCachedSubItemCRC32(rawName: String, crc32: String) {
        subItems.first(where: { $0.rawName == rawName })?.updateCRC32(crc32)
    }

    private func aggregatedCRC32(from subItems: [RetroRomFileSubItem]) -> String? {
        let sortedItems = subItems.sorted { lhs, rhs in
            lhs.rawName.localizedCaseInsensitiveCompare(rhs.rawName) == .orderedAscending
        }
        guard !sortedItems.isEmpty else { return nil }

        let parts = sortedItems.compactMap { item -> String? in
            guard let crc32 = item.crc32, !crc32.isEmpty else { return nil }
            return "\(item.rawName)|\(crc32)"
        }
        guard parts.count == sortedItems.count else { return nil }
        guard let data = parts.joined(separator: "\n").data(using: .utf8) else {
            return nil
        }
        return (data as NSData).crc32Hash()
    }

    @discardableResult
    func updateFileTags(_ newTags: Set<Int>, oldTags: Set<Int>) -> Bool {
        guard !isSample else { return false }
        let added = newTags.subtracting(oldTags)
        let removed = oldTags.subtracting(newTags)

        if added.count > 0 || removed.count > 0 {
            let ret = RetroRomPersistence.shared.updateRetroFileTags(romKey: key, addedTags: added, removedTags: removed)
            tagIdArray = Array(newTags).sorted()
            pulseText = !pulseText
            NotificationCenter.default.post(name: .fileTagFileChanged, object: self, userInfo: ["added": added, "removed": removed])
            return ret
        } else {
            return true
        }
    }

    func removeFileTag(id: Int) {
        if tagIdArray.contains(id) {
            tagIdArray.removeAll(where: { $0 == id })
            pulseText = !pulseText
        }
    }

    func getSupportedCoresByExtension() -> [EmuCoreInfoItem] {
        let suffix: String
        if let str = (showName as? NSString)?.pathExtension, str.count > 0 {
            suffix = str.lowercased()
        } else {
            suffix = entryFileExtension
        }
        return RetroRomCoreManager.shared.getExtOpenCores(ext: suffix)
    }

    func getSupportedCores() -> [EmuCoreInfoItem] {
        let cores = getSupportedCoresByExtension()
        if let c = inheritedPreferCore, !cores.contains(where: { $0.coreId == c }), let core = RetroRomCoreManager.shared.core(c) {
            return [core] + cores
        } else {
            return cores
        }
    }
}

extension RetroRomFileItem {
    private var entryFileExtension: String {
        if fileGroupType == .single {
            return (rawName as NSString).pathExtension.lowercased()
        }
        return (subItems.first(where: { $0.fileRole == .entry })?.rawName as? NSString)?.pathExtension.lowercased() ?? (rawName as NSString).pathExtension.lowercased()
    }

    private func formatFileSize(_ size: Int) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var fileSize = Double(size)
        var unitIndex = 0

        while fileSize >= 1024 && unitIndex < units.count - 1 {
            fileSize /= 1024
            unitIndex += 1
        }

        return String(format: "%.2f %@", fileSize, units[unitIndex])
    }
}

final class RetroRomFileItemWrapper: Hashable {
    static let uncategorizedKey = "0"

    let index: Int64
    let item: RetroRomFileItem
    let tag: RetroRomFileTag?
    let core: EmuCoreInfoItem?

    init(item: RetroRomFileItem, tag: RetroRomFileTag?) {
        self.index = RetroRomFileItemWrapper.indexQueue.sync {
            let current = RetroRomFileItemWrapper.index
            RetroRomFileItemWrapper.index += 1
            return current
        }
        self.item = item
        self.tag  = tag
        self.core = nil
    }

    init(item: RetroRomFileItem, core: EmuCoreInfoItem?) {
        self.index = RetroRomFileItemWrapper.indexQueue.sync {
            let current = RetroRomFileItemWrapper.index
            RetroRomFileItemWrapper.index += 1
            return current
        }
        self.item = item
        self.core = core
        self.tag  = nil
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(index)
    }

    static func == (lhs: RetroRomFileItemWrapper, rhs: RetroRomFileItemWrapper) -> Bool {
        lhs.index == rhs.index
    }

    private static var index: Int64 = 1
    private static let indexQueue = DispatchQueue(label: "com.haharsw.pudge.file_wraper.index_quene")
}

extension RetroRomFileItemWrapper: RetroRomArraySortFunction {
    var itemName: String {
        item.itemName
    }

    var latinFileName: String {
        item.latinFileName
    }

    var createAt: Date {
        item.createAt
    }

    var lastPlayDate: Date? {
        item.lastPlayDate
    }

    var isFile: Bool {
        item.isFile
    }

    var playedTime: Int? {
        item.playedTime
    }
}
