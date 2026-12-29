//
//  RetroRomFileManager.swift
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

import Combine
import ObjcHelper
import RACoordinator
import os

final class RetroRomFileManager {
    static let shared = RetroRomFileManager()

    private var folderItemCache = Dictionary<String, RetroRomFolderItem>()
    private var fileItemCache   = Dictionary<String, RetroRomFileItem>()
    private var fileTagCache    = Dictionary<Int, RetroRomFileTag>()

    func folderItem(key: String) -> RetroRomFolderItem? {
        if let item = folderItemCache[key] {
            return item
        } else {
            if let item = RetroRomPersistence.shared.getFolderItem(key: key) {
                folderItemCache[key] = item
                return item
            } else {
                return nil
            }
        }
    }

    func folderItem(parent: String, rawName: String) -> RetroRomFolderItem? {
        if let item = RetroRomPersistence.shared.getFolderItem(parent: parent, rawName: rawName) {
            if let stored = folderItemCache[item.key] {
                return stored
            } else {
                folderItemCache[item.key] = item
                return item
            }
        } else {
            return nil
        }
    }

    func invalidateLibraryLocation(_ key: String) {
        fileItemCache.removeValue(forKey: key)
    }

    func fileItem(key: String) -> RetroRomFileItem? {
        if let item = fileItemCache[key] {
            return item
        } else {
            if let item = RetroRomPersistence.shared.getFileItem(key: key) {
                fileItemCache[key] = item
                return item
            } else {
                return nil
            }
        }
    }

    @MainActor
    func applyAutomaticCover(_ info: RetroRomCoverInfo, key: String) {
        guard let item = fileItemCache[key], item.coverInfo?.customFileName == nil,
              item.coverInfo?.preferSnapshotOnly != true else { return }
        item.applyCoverInfo(info)
    }

    @MainActor
    func resetCachedUnmatchedCovers(keys: [String]) {
        for key in keys {
            guard let item = fileItemCache[key], var info = item.coverInfo, !info.hasMatch else { continue }
            info.autoMatchAttempted = false
            item.applyCoverInfo(info)
        }
    }

    func recentFileItems() -> [RetroRomFileItem] {
        let fetched = RetroRomPersistence.shared.getRecentFileItems()
        return fetched.map { item in
            // Remote launches use a separate, leased item for the duration of play.
            if item.remoteOnly { return item }
            if let cached = fileItemCache[item.key] {
                return cached
            }
            fileItemCache[item.key] = item
            return item
        }
    }

    func hasRecentFileItems() -> Bool {
        RetroRomPersistence.shared.hasRecentFileItems()
    }

    func fileTag(id: Int) -> RetroRomFileTag? {
        if id == 0 {
            return .untaged
        }

        if let tag = fileTagCache[id] {
            return tag
        } else {
            if let tag = RetroRomPersistence.shared.getFileTag(id: id) {
                fileTagCache[id] = tag
                return tag
            } else {
                return nil
            }
        }
    }

    func fileTags(in idArray: [Int], order: Bool = false) -> [RetroRomFileTag] {
        var lacked: [Int] = []
        var result: [RetroRomFileTag] = []
        for id in idArray {
            if id == 0 {
                result.append(.untaged)
            } else if let tag = fileTagCache[id] {
                result.append(tag)
            } else {
                lacked.append(id)
            }
        }
        if !lacked.isEmpty {
            let fetched = RetroRomPersistence.shared.getFileTags(in: lacked) ?? []
            for tag in fetched {
                fileTagCache[tag.id] = tag
            }
            result.append(contentsOf: fetched)
        }

        if order {
            let tagDict = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })
            result = idArray.compactMap { tagDict[$0] }
        }

        return result
    }

    func retroItem(key: String) -> RetroRomBaseItem? {
        fileItem(key: key) ?? folderItem(key: key)
    }

    func retroItems(parent: String) -> [RetroRomBaseItem]? {
        let files = RetroRomPersistence.shared.getFileItems(parent: parent)
        let folders = RetroRomPersistence.shared.getFolderItems(parent: parent)
        guard let files = files, let folders = folders else {
            return nil
        }
        return files + folders
    }

    func retroRomFileItems(in keys: Set<String>) -> [RetroRomFileItem] {
        var lacked: [String] = []
        var result: [RetroRomFileItem] = []
        for key in keys {
            if let item = fileItemCache[key] {
                result.append(item)
            } else {
                lacked.append(key)
            }
        }

        if !lacked.isEmpty {
            let fetched = RetroRomPersistence.shared.getFileItems(in: lacked) ?? []
            for item in fetched {
                fileItemCache[item.key] = item
            }
            result.append(contentsOf: fetched)
        }

        return result
    }

    func retroRomFolderItems(in keys: Set<String>) -> [RetroRomFolderItem] {
        var lacked: [String] = []
        var result: [RetroRomFolderItem] = []
        for key in keys {
            if let item = folderItemCache[key] {
                result.append(item)
            } else {
                lacked.append(key)
            }
        }

        if !lacked.isEmpty {
            let fetched = RetroRomPersistence.shared.getFolderItems(in: lacked) ?? []
            for item in fetched {
                folderItemCache[item.key] = item
            }
            result.append(contentsOf: fetched)
        }

        return result
    }

    /// Only a completed, app-owned batch can bypass document-provider access.
    @MainActor
    func importGame(batch: RomTransferBatch, rootParent: String) async throws -> RemoteImportResult {
        guard folderItem(key: rootParent)?.fullPath != nil else { throw RemoteTransferError.target }
        return try await withCheckedThrowingContinuation { continuation in
            let complete: (RemoteImportResult) -> Void = { continuation.resume(returning: $0) }
            if let folder = batch.folder {
                guard let worker = RetroRomFolderImportor(rootUrl: folder, rootParent: rootParent, batch: batch) else {
                    continuation.resume(throwing: RemoteTransferError.target)
                    return
                }
                worker.onQueueCompletion = complete
                worker.start()
            } else {
                guard let worker = RetroRomFileImportor(urls: batch.files, rootParent: rootParent, batch: batch) else {
                    continuation.resume(throwing: RemoteTransferError.target)
                    return
                }
                worker.onQueueCompletion = complete
                worker.start()
            }
        }
    }

    func importGame(urls: [URL], rootParent: String) {
        func start(_ importer: Thread?, source: @autoclosure () -> AnalyticsEvent.Source) {
            guard let importer else {
                let source = source()
                DispatchQueue.main.async {
                    AnalyticsService.shared.imported(source, count: 0, matched: 0, failed: 1)
                }
                return
            }
            importer.start()
        }
        if urls.count == 1 {
            let url = urls[0]
            if url.startAccessingSecurityScopedResource() {
                if FileManager.default.pathIsDirectory(url.path(percentEncoded: false)){
                    url.stopAccessingSecurityScopedResource()
                    let importor = RetroRomFolderImportor(rootUrl: url, rootParent: rootParent)
                    start(importor, source: .folder)
                } else {
                    url.stopAccessingSecurityScopedResource()
                    let importor = RetroRomFileImportor(urls: urls, rootParent: rootParent)
                    start(importor, source: RetroRomFileImportor.source(for: urls))
                }
            } else {
                start(nil, source: url.hasDirectoryPath ? .folder : RetroRomFileImportor.source(for: urls))
            }
        } else {
            let importor = RetroRomFileImportor(urls: urls, rootParent: rootParent)
            start(importor, source: RetroRomFileImportor.source(for: urls))
        }
    }

    /// Delete a file or folder item asynchronously. Shows a progress
    /// indicator, posts `.romCountChanged` on success, fires `completion`
    /// on the main queue with the final outcome.
    ///
    /// Decoupled from any view-layer protocol — callers wire their own
    /// post-delete reaction (snapshot update, empty-state refresh, etc.)
    /// in the `completion` closure.
    func deleteItem(_ item: RetroRomBaseItem, completion: ((Bool) -> Void)? = nil) {
        let indicatorView = RetroRomActivityView(mainTitle: Bundle.localizedString(forKey: "homepage_delete_deleting"))
        indicatorView.install()

        DispatchQueue.global().async {
            if item.delete(path: "", indicatorView: indicatorView) {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .romCountChanged, object: nil)
                    let message = String(format: Bundle.localizedString(forKey: "homepage_delete_item_success"), item.itemName)
                    indicatorView.successMessage(message, title: Bundle.localizedString(forKey: "info"), canDismiss: true)
                    completion?(true)
                }
            } else {
                DispatchQueue.main.async {
                    completion?(false)
                }
            }
        }
    }

    /// Move an item into a destination folder, then surface the result
    /// through the user-facing UI (success/failure toast, forbidden-
    /// destination alert). `onSuccess` fires only when the move actually
    /// landed — useful for post-move side effects like navigating into
    /// the destination folder.
    ///
    /// The "forbidden destination" alert is presented from `presentingVC`
    /// (forbidden case: dst is a descendant of src, or a name collision).
    /// Toasts are global via `AppToastManager` and don't need a VC.
    ///
    /// Decoupled from any browser protocol. Callers (legacy browsers,
    /// new FolderHost) invoke this directly and react via `onSuccess`.
    func moveItem(
        _ srcItem: RetroRomBaseItem,
        to dstFolder: RetroRomFolderItem,
        presentingVC: UIViewController,
        onSuccess: (() -> Void)? = nil
    ) {
        guard dstFolder.canAddItem(srcItem) else {
            let title   = Bundle.localizedString(forKey: "homepage_move_forbidden_title")
            let format  = Bundle.localizedString(forKey: "homepage_move_forbidden_detail")
            let message = String(format: format, dstFolder.itemName, srcItem.itemName, srcItem.itemName)
            let alert   = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "ok"), style: .default))
            presentingVC.present(alert, animated: true)
            return
        }

        if dstFolder.addNewItem(srcItem) {
            let format = srcItem.isFile
                ? Bundle.localizedString(forKey: "homepage_move_file_success")
                : Bundle.localizedString(forKey: "homepage_move_folder_success")
            AppToastManager.shared.toast(
                String(format: format, srcItem.itemName),
                context: .ui,
                level: .success
            )
            // Inform the destination host (which may be sitting in the
            // nav stack, currently off-screen) that a new item landed
            // under its folder. Without this, the parent host stays
            // stale until the user manually refreshes — the source
            // host already updates itself through `onSuccess` below.
            //
            // Posted BEFORE `onSuccess` so the destination's subview
            // has already absorbed the item by the time the source's
            // closure runs — no race even though both run on main.
            RetroRomFolderPageState.shared.itemMoved.send(
                .init(item: srcItem, destinationFolderKey: dstFolder.key)
            )
            onSuccess?()
        } else {
            let format = srcItem.isFile
                ? Bundle.localizedString(forKey: "homepage_move_file_failed")
                : Bundle.localizedString(forKey: "homepage_move_folder_failed")
            AppToastManager.shared.toast(
                String(format: format, srcItem.itemName),
                context: .ui,
                level: .error
            )
        }
    }

    /// Create a new subfolder under `parentFolderKey`. Returns the newly
    /// created `RetroRomFolderItem` on success, or `nil` on any failure
    /// (parent missing, unique-key generation failed, mkdir failed,
    /// SQLite insert failed). All failure paths roll back any partial
    /// state — the on-disk directory is removed if SQLite insert fails —
    /// so a `nil` return guarantees the filesystem and database are both
    /// untouched.
    ///
    /// User-facing toast (success / failure) is emitted from here so all
    /// call sites get consistent messaging. The default `showName` is the
    /// localized "New Folder" string; callers that immediately follow up
    /// with a rename flow (the blank-menu "New Folder" action) overwrite
    /// it through `item.updateShowName(_:)`.
    func createNewFolder(in parentFolderKey: String) -> RetroRomFolderItem? {
        // Lookup parent + unique key in one go; either failing means we
        // can't proceed, both produce the same user-facing error.
        guard let parent = folderItem(key: parentFolderKey),
              let uniqueKey = RetroRomPersistence.shared.getUniqueKey(parent) else {
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "homepage_new_folder_failed"),
                context: .ui, level: .error, shouldVibrate: false
            )
            return nil
        }

        let showName = Bundle.localizedString(forKey: "homepage_new_folder")
        let newFolder = RetroRomFolderItem(
            key: uniqueKey,
            rawName: uniqueKey,
            showName: showName,
            parent: parentFolderKey,
            createAt: Date(),
            updateAt: Date()
        )

        // mkdir first — if this fails we haven't touched SQLite yet, so
        // no rollback is needed.
        guard let fullPath = newFolder.fullPath else {
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "homepage_new_folder_failed"),
                context: .ui, level: .error, shouldVibrate: false
            )
            return nil
        }
        do {
            try FileManager.default.createDirectory(atPath: fullPath, withIntermediateDirectories: false)
        } catch {
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "homepage_new_folder_failed"),
                context: .ui, level: .error, shouldVibrate: false
            )
            return nil
        }

        // Persistence write. On failure, undo the mkdir so we don't leak
        // an empty directory tracked by nothing.
        guard RetroRomPersistence.shared.storeRomFiles([], folders: [newFolder]) else {
            try? FileManager.default.removeItem(atPath: fullPath)
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "homepage_new_folder_failed"),
                context: .ui, level: .error, shouldVibrate: false
            )
            return nil
        }

        // Wire the new folder into the parent's in-memory child set so
        // subsequent reads (sort, subItems queries) see it without going
        // back to SQLite.
        parent.addSubItemKeys(newFolderKeys: [newFolder.key], newFileKeys: [])

        AppToastManager.shared.toast(
            Bundle.localizedString(forKey: "homepage_new_folder_success"),
            context: .ui, level: .success
        )
        return newFolder
    }

    @discardableResult
    func deleteGameStateItem(_ item: RetroRomGameStateItem) -> Bool {
        let ret1 = RetroRomPersistence.shared.deleteGameState(coreId: item.coreId, sha256: item.sha256, fileName: item.rawName)
        let ret2 = {
            do {
                try FileManager.default.removeItem(atPath: item.statePath)
                return true
            } catch {
            #if DEBUG
                fatalError(error.localizedDescription)
            #else
                return false
            #endif
            }
        }()
        try? FileManager.default.removeItem(atPath: item.pngPath)
        return ret1 && ret2
    }

    func saveState(rawName: String, showName: String?, sha256: String?, romKey: String?, autoSave: Bool) -> Bool {
        guard let currentCoreItem = RetroArchX.shared().currentCoreItem else {
            return false
        }

        let stateFolder = AppConfig.shared.statesFolder + currentCoreItem.coreId
        if !FileManager.default.createDirectoryIfNotExists(atPath: stateFolder) {
            return false
        }

        let imageFolder: String?
        if autoSave {
            imageFolder = AppConfig.shared.sharedAutoThumbnailFolderPath
        } else {
            imageFolder = nil
        }

        if RetroArchX.shared().saveState(to: stateFolder, imageFolder: imageFolder, name: rawName) {
            let item = RetroRomGameStateItem(rawName: rawName, coreId: currentCoreItem.coreId, showName: showName, romKey: romKey, sha256: sha256, createAt: Date())
            if !RetroRomPersistence.shared.insertGameStateItem(item) {
                deleteGameStateItem(item)
                return false
            } else {
                return true
            }
        } else {
            return false
        }
    }

    @discardableResult
    func deleteGameStateItem(_ romKey: String) -> Bool {
        let items = RetroRomPersistence.shared.getGameStateItems(romKey: romKey) ?? []
        var result = true
        for item in items {
            if !deleteGameStateItem(item) {
                result = false
            }
        }
        return result
    }

    @discardableResult
    func deleteFileTag(_ tag: RetroRomFileTag) -> Bool {
        guard RetroRomPersistence.shared.deleteFileTag(id: tag.id) else {
            return false
        }

        fileTagCache.removeValue(forKey: tag.id)

        for (_, v) in fileItemCache {
            v.removeFileTag(id: tag.id)
        }

        NotificationCenter.default.post(name: .fileTagDeleted, object: tag)

        return true
    }

    func getAllFileTags() -> [RetroRomFileTag] {
        guard let tagIds = RetroRomPersistence.shared.getAllFileTagIDs() else {
            return []
        }

        return fileTags(in: tagIds, order: true)
    }

    func getRomFileArrayByTag() -> [Int: [RetroRomFileItem]] {
        var result = [Int: [RetroRomFileItem]]()
        guard let tagFileKeys = RetroRomPersistence.shared.getAllTagFileKeys() else {
            return result
        }

        for (k, v) in tagFileKeys {
            let keys = v.split(separator: ",").map({ String($0) })
            let items = retroRomFileItems(in: Set(keys))
            if items.count > 0 {
                result[k] = items
            }
        }

        return result
    }

    func getUntagFileItems() -> [RetroRomFileItem] {
        guard let keys = RetroRomPersistence.shared.getUntagFileItemKeys() else {
            return []
        }

        return retroRomFileItems(in: keys)
    }

    func getRomFileArrayByCore() -> [String: [RetroRomFileItem]] {
        guard let keys = RetroRomPersistence.shared.getAllFileItemKeys() else {
            return [:]
        }
        let noneKey = RetroRomFileItemWrapper.uncategorizedKey
        var result = [String: [RetroRomFileItem]]()
        let items = retroRomFileItems(in: keys)
        result[noneKey] = []

        for item in items {
            let cores = item.getSupportedCoresByExtension()
            if cores.count > 0 {
                for core in cores {
                    if result[core.coreId] != nil {
                        result[core.coreId]?.append(item)
                    } else {
                        result[core.coreId] = [item]
                    }
                }
            } else if item.inheritedPreferCore == nil {
                result[noneKey]?.append(item)
            }

            if let coreId = item.inheritedPreferCore, !(result[coreId]?.contains(item) ?? false) {
                if result[coreId] != nil {
                    result[coreId]?.append(item)
                } else {
                    result[coreId] = [item]
                }
            }
        }

        return result
    }

    func storeFileTag(_ tag: RetroRomFileTag) -> Bool {
        if RetroRomPersistence.shared.storeFileTag(tag) {
            fileTagCache[tag.id] = tag
            return true
        } else {
            return false
        }
    }

    func deleteFolderItem(_ key: String) -> Bool {
        if RetroRomPersistence.shared.deleteFolderItem(key) {
            folderItemCache.removeValue(forKey: key)
            return true
        } else {
            return false
        }
    }

    func deleteFileItem(_ key: String) -> Bool {
        if RetroRomPersistence.shared.deleteFileItem(key) {
            fileItemCache.removeValue(forKey: key)
            MameRomSetPersistence.shared.deleteArchive(owner: .game(romgameKey: key))
            return true
        } else {
            return false
        }
    }
}

extension RetroRomFileManager {
    // v1.0 -> v1.1.0~
    func performDataMigrationIfNeeded() {
        let fileManager = FileManager.default
        let legacyDataRoot = fileManager.documentFolder + "/data"

        guard fileManager.fileExists(atPath: legacyDataRoot) else { return }
        if isSymbolicLink(at: legacyDataRoot) { return }

        // Migration mapping: [old subdirectory : new subdirectory]
        let migrationMap: [String: String] = [
            legacyDataRoot + "/states": AppConfig.shared.statesFolder,
            legacyDataRoot + "/database": (AppConfig.shared.romDatabasePath as NSString).deletingLastPathComponent,
            legacyDataRoot + "/roms": AppConfig.shared.romFolderPath,
            legacyDataRoot + "/auto_snapshots": AppConfig.shared.sharedAutoThumbnailFolderPath
        ]

        for (oldDir, newDir) in migrationMap {
            migrateSubFolderContent(from: oldDir, to: newDir)
        }

        // Remove legacyDataRoot only once it is empty; if not, it holds user data, so keep it
        if let contents = try? fileManager.contentsOfDirectory(atPath: legacyDataRoot), contents.isEmpty {
            try? fileManager.removeItem(atPath: legacyDataRoot)
        }
    }

    private func isSymbolicLink(at path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        return (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    // Core: move files one by one without breaking the directory structure
    private func migrateSubFolderContent(from oldDir: String, to newDir: String) {
        let fileManager = FileManager.default
        guard fileManager.pathIsDirectory(oldDir) else { return }
        if isSymbolicLink(at: oldDir) { return }
        if normalizedPath(oldDir) == normalizedPath(newDir) { return }

        do {
            let files = try fileManager.contentsOfDirectory(atPath: oldDir)
            for fileName in files {
                let oldPath = oldDir + "/" + fileName
                let newPath = newDir + "/" + fileName

                if !fileManager.fileExists(atPath: newPath) {
                    // Use moveItem: within the same sandbox this just moves a pointer, fast and space-free
                    try fileManager.moveItem(atPath: oldPath, toPath: newPath)
                } else {
                    // If the destination exists (an earlier migration was interrupted halfway), removing the old item is the safe choice
                    try? fileManager.removeItem(atPath: oldPath)
                }
            }
            // Try to remove old subdirectories that are now empty
            try? fileManager.removeItem(atPath: oldDir)
        } catch {
            RetroGoLogger.library.error("Migration failed at \(oldDir): \(String(describing: error))")
        }
    }
}
