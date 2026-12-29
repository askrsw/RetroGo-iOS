//
//  RetroRomFileImportor.swift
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
import ObjcHelper

final class RetroRomFileImportor: Thread {
    enum ConflictPolicy {
        case skip, cancel
    }

    enum IncompletePolicy {
        case skip, cancel
    }

    private let urls: [URL]
    private let rootParent: String
    private let destinationRootPath: String

    private let indicatorView = RetroRomActivityView(mainTitle: Bundle.localizedString(forKey: "homepage_import_importing"))
    private let procSemphore = DispatchSemaphore(value: 0)
    private var conflictPolicy = ConflictPolicy.skip
    private var incompletePolicy = IncompletePolicy.skip
    private var sourceFiles: [RetroRomImportGroupBuilder.SourceFile] = []
    private var sourceFileMap: [String: RetroRomImportGroupBuilder.SourceFile] = [:]
    /// Builder-synthesized files (multi-disc m3u), kept alive with the builder until copying ends.
    private var generatedFileMap: [String: RetroRomImportGroupBuilder.SourceFile] = [:]
    private var groupBuilder: RetroRomImportGroupBuilder?
    private var fileItems: [RetroRomFileItem] = []
    /// Recognized MAME games by item raw name, and BIOS files routed to the MAME BIOS folder.
    private var mameMatches: [String: MameArchiveMatch] = [:]
    private var mameBiosResults: [MameBiosInstallResult] = []
    private var mameCheatNotice: String?
    /// Library games to replace with a more complete copy found in this import.
    private var mameReplacements: [MameImportScreener.Replacement] = []

    private let startDate: Date = Date()
    private var success = false
    private var failedGroups = 0
    private var replacements = 0
    private var importFailed = false

    static func source(for urls: [URL]) -> AnalyticsEvent.Source {
        let inbox = URL.documentsDirectory.appending(path: "Inbox").standardizedFileURL.path
        return !urls.isEmpty && urls.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL.path == inbox }
            ? .inbox : .file
    }

    private var batch: RomTransferBatch?
    var onQueueCompletion: ((RemoteImportResult) -> Void)?
    private var userCancelled = false

    init?(urls: [URL], rootParent: String, batch: RomTransferBatch? = nil) {
        self.batch = batch
        self.urls = urls
        self.rootParent = rootParent

        let parentFolder = RetroRomFileManager.shared.folderItem(key: rootParent)
        guard let dstRootPath = parentFolder?.fullPath else {
            return nil
        }
        self.destinationRootPath = dstRootPath

        super.init()
    }

    override func start() {
        success  = false
        indicatorView.install()
        super.start()
    }

    override func main() {
        defer {
            postProcess()
            batch = nil
        }

        if !buildFileItems() {
            return
        }

        saveFiles()
    }
}

extension RetroRomFileImportor {
    private func postProcess() {
        let keys = success ? fileItems.map(\.key) : []
        let failed = failedGroups + (importFailed ? max(1, fileItems.count) : 0)
        let replaced = replacements
        let source: AnalyticsEvent.Source = Self.source(for: urls)
        let imported = keys.count + replaced
        defer {
            if let completion = onQueueCompletion {
                let cancelled = userCancelled
                DispatchQueue.main.async { [indicatorView] in
                    let message = indicatorView.finishQueuedImport()
                    completion(RemoteImportResult(imported: imported, failed: failed,
                                                  cancelled: cancelled, message: message))
                }
            }
        }
        RetroRomAutoCoreDetector.detectAndAssignInBackground(fileKeys: keys) { matched in
            AnalyticsService.shared.imported(source, count: imported,
                                             matched: matched + replaced, failed: failed)
        }
        groupBuilder?.cleanupGeneratedFiles()
        groupBuilder = nil
        if success {
            let newFileKeys = keys
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .romCountChanged, object: nil)
                NotificationCenter.default.post(name: .retroFileImported, object: nil, userInfo:  ["fileKeys": newFileKeys])
            }
        }
    }

    private func buildFileItems() -> Bool {
        do {
            let builder = RetroRomImportGroupBuilder(indicatorView: indicatorView)
            groupBuilder = builder
            sourceFiles.removeAll(keepingCapacity: true)
            sourceFileMap.removeAll(keepingCapacity: true)

            sourceFiles = try collectSelectedSourceFiles()
            sourceFileMap = Dictionary(uniqueKeysWithValues: sourceFiles.map { ($0.relativePath, $0) })
            let analysis = try builder.analyzeGroups(from: sourceFiles)
            generatedFileMap = analysis.map.filter { $0.value.isGenerated }
            if !handleIncompleteGroups(analysis.incompleteGroups) {
                let title = Bundle.localizedString(forKey: "info")
                userCancelled = true
                let message = Bundle.localizedString(forKey: "homepage_import_cancelled")
                indicatorView.infoMessage(message, title: title, canDismiss: true)
                return false
            }

            failedGroups = analysis.incompleteGroups.count
            var groups = analysis.groups
            if let screener = MameImportScreener.make(for: groups) {
                let screened = screener.screen(groups, fileMap: analysis.map) { fileName in
                    let formatter = Bundle.localizedString(forKey: "homepage_import_file_checking")
                    indicatorView.activeMessage(String(format: formatter, fileName), title: Bundle.localizedString(forKey: "homepage_import_importing"))
                }
                groups = screened.groups
                mameMatches = screened.gameMatches
                mameBiosResults = screened.biosResults
                mameCheatNotice = screened.cheatNotice
            }

            fileItems = try builder.buildFileItems(groups: groups, map: analysis.map, parent: rootParent) {
                RetroRomPersistence.shared.getUniqueKey()
            }
            for item in fileItems where item.fileGroupType == .single {
                if let match = mameMatches[item.rawName] {
                    MameImportScreener.prepare(item, with: match)
                }
            }

            var filteredItems: [RetroRomFileItem] = []
            for item in fileItems {
                if let choice = offerMameReplacement(for: item) {
                    if choice == .cancel {
                        let title = Bundle.localizedString(forKey: "info")
                        userCancelled = true
                        let message = Bundle.localizedString(forKey: "homepage_import_cancelled")
                        indicatorView.infoMessage(message, title: title, canDismiss: true)
                        return false
                    }
                    continue
                }
                if checkFileExists(item) {
                    procSemphore.wait()
                    if conflictPolicy == .cancel {
                        let title = Bundle.localizedString(forKey: "info")
                        userCancelled = true
                        let message = Bundle.localizedString(forKey: "homepage_import_cancelled")
                        indicatorView.infoMessage(message, title: title, canDismiss: true)
                        return false
                    } else if conflictPolicy == .skip {
                        let formatter = Bundle.localizedString(forKey: "homepage_import_file_skipped")
                        let message = String(format: formatter, item.itemName)
                        let title = Bundle.localizedString(forKey: "info")
                        indicatorView.infoMessage(message, title: title, canDismiss: false)
                        continue
                    }
                }
                filteredItems.append(item)
            }
            fileItems = filteredItems
            return true
        } catch RetroRomImportGroupBuilder.BuildError.keyCreationFailed {
            errorProcess(.uniqueKeyCreationFailed)
            return false
        } catch RetroRomImportGroupBuilder.BuildError.missingEntryFile(let path), RetroRomImportGroupBuilder.BuildError.missingMemberFile(let path) {
            errorProcess(.romFileReadFailed(error: path))
            return false
        } catch RetroRomImportGroupBuilder.BuildError.duplicatedRelativePath(let path) {
            errorProcess(.romFileReadFailed(error: path))
            return false
        } catch {
            errorProcess(.romFileReadFailed(error: error.localizedDescription))
            return false
        }
    }

    private func saveFiles() {
        var errorOccured = false
        for item in fileItems {
            if !copyFileItem(item) {
                errorOccured = true
                break
            }
        }

        if !errorOccured {
            if !RetroRomPersistence.shared.storeRomFiles(fileItems, folders: []) {
                errorProcess(.saveToDatabaseFailed)
                deleteFiles()
                return
            }
        }

        if errorOccured {
            deleteFiles()
        } else {
            let importedCount = fileItems.count
            let fileKeys = fileItems.map({ $0.key })
            RetroRomFileManager.shared.folderItem(key: rootParent)?.addSubItemKeys(newFolderKeys: [], newFileKeys: fileKeys)
            MameImportScreener.recordImportedGames(fileItems.compactMap { item in
                item.fileGroupType == .single ? mameMatches[item.rawName].map { (item.key, $0) } : nil
            })
            let replaced = MameImportScreener.performReplacements(mameReplacements)
            replacements = replaced
            failedGroups += mameReplacements.count - replaced
            if importedCount == 0 {
                let message = MameImportScreener.message(MameImportScreener.message(Bundle.localizedString(forKey: "homepage_import_finished"), appending: mameBiosResults, cheatNotice: mameCheatNotice), replaced: replaced)
                let title = Bundle.localizedString(forKey: "info")
                indicatorView.infoMessage(message, title: title, canDismiss: true)
            } else {
                success = true
                let message = MameImportScreener.message(MameImportScreener.message(Bundle.localizedString(forKey: "homepage_import_completed", count: importedCount), appending: mameBiosResults, cheatNotice: mameCheatNotice), replaced: replaced)
                let title = Bundle.localizedString(forKey: "homepage_import_success")
                indicatorView.successMessage(message, title: title, canDismiss: true)
            }
        }
    }

    private func copyFileItem(_ item: RetroRomFileItem) -> Bool {
        let fileManager = FileManager.default
        let formatter = Bundle.localizedString(forKey: "homepage_import_file_copying")
        let message = String(format: formatter, item.itemName)
        let title = Bundle.localizedString(forKey: "homepage_import_importing")
        indicatorView.activeMessage(message, title: title)

        do {
            if item.fileGroupType == .single {
                guard let source = sourceFileMap[item.rawName] else {
                    throw NSError(domain: "RetroRomError", code: 1, userInfo: [NSLocalizedDescriptionKey: item.rawName])
                }
                let dstPath = destinationRootPath + item.rawName
                try copySourceFile(source, toPath: dstPath)
            } else {
                guard let containerPath = item.fullPath else {
                    throw NSError(domain: "RetroRomError", code: 2, userInfo: [NSLocalizedDescriptionKey: item.itemName])
                }
                try fileManager.createDirectory(atPath: containerPath, withIntermediateDirectories: true)
                for sub in item.subItems {
                    guard let source = sourceFileMap[sub.rawName] ?? generatedFileMap[sub.rawName] else {
                        throw NSError(domain: "RetroRomError", code: 3, userInfo: [NSLocalizedDescriptionKey: sub.rawName])
                    }
                    let dstPath = containerPath + sub.rawName
                    let parentPath = (dstPath as NSString).deletingLastPathComponent
                    if !parentPath.isEmpty {
                        try fileManager.createDirectory(atPath: parentPath, withIntermediateDirectories: true)
                    }
                    try copySourceFile(source, toPath: dstPath)
                }
            }
            return true
        } catch {
            errorProcess(.fileCopyFailed(path: item.itemName))
            return false
        }
    }

    private func deleteFiles() {
        let fileManager = FileManager.default
        for item in fileItems {
            if let path = item.fullPath {
                try? fileManager.removeItem(atPath: path)
            }
        }
    }

    private func collectSelectedSourceFiles() throws -> [RetroRomImportGroupBuilder.SourceFile] {
        var files: [RetroRomImportGroupBuilder.SourceFile] = []
        files.reserveCapacity(urls.count)

        for url in urls.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
            let formatter = Bundle.localizedString(forKey: "homepage_import_file_checking")
            let message = String(format: formatter, url.lastPathComponent)
            indicatorView.activeMessage(message, title: Bundle.localizedString(forKey: "homepage_import_importing"))
            if let batch {
                files.append(try RetroRomImportGroupBuilder.SourceFile(relativePath: batch.relativePath(of: url), url: url))
                continue
            }
            guard url.startAccessingSecurityScopedResource() else {
                throw NSError(domain: "RetroRomError", code: 4, userInfo: [NSLocalizedDescriptionKey: url.lastPathComponent])
            }
            do {
                let source = try RetroRomImportGroupBuilder.SourceFile(relativePath: url.lastPathComponent, url: url)
                files.append(source)
            } catch {
                url.stopAccessingSecurityScopedResource()
                throw error
            }
            url.stopAccessingSecurityScopedResource()
        }
        return files
    }

    private func copySourceFile(_ source: RetroRomImportGroupBuilder.SourceFile, toPath destinationPath: String) throws {
        let shouldStopAccessing = source.url.startAccessingSecurityScopedResource()
        defer {
            if shouldStopAccessing {
                source.url.stopAccessingSecurityScopedResource()
            }
        }
        try FileManager.default.copyItem(atPath: source.url.path(percentEncoded: false), toPath: destinationPath)
    }

    /// When `item` already exists as a less complete copy of the same MAME set, asks
    /// whether to replace it. Nil when the regular conflict check applies.
    private func offerMameReplacement(for item: RetroRomFileItem) -> MameImportScreener.ConflictChoice? {
        guard item.fileGroupType == .single, let match = mameMatches[item.rawName],
              FileManager.default.fileExists(atPath: destinationRootPath + item.rawName),
              let existingKey = MameImportScreener.replacementTarget(parentKey: rootParent, rawName: item.rawName, match: match),
              let source = sourceFileMap[item.rawName] else {
            return nil
        }
        var choice = MameImportScreener.ConflictChoice.skip
        MameImportScreener.promptReplacement(gameName: item.itemName) { [unowned self] selected in
            choice = selected
            self.procSemphore.signal()
        }
        procSemphore.wait()
        if choice == .replace {
            mameReplacements.append(MameImportScreener.Replacement(romgameKey: existingKey, source: source.url, match: match))
        }
        return choice
    }

    private func handleIncompleteGroups(_ incompleteGroups: [RetroRomImportGroupBuilder.IncompleteGroup]) -> Bool {
        guard !incompleteGroups.isEmpty else {
            return true
        }
        promptIncompleteGroups(incompleteGroups)
        procSemphore.wait()
        return incompletePolicy != .cancel
    }

    private func promptIncompleteGroups(_ groups: [RetroRomImportGroupBuilder.IncompleteGroup]) {
        DispatchQueue.main.async {
            let details = groups.map { group -> String in
                if group.missingPaths.isEmpty {
                    return "• \(group.entryPath)"
                }
                let missing = group.missingPaths.joined(separator: "\n   - ")
                return "• \(group.entryPath)\n   - \(missing)"
            }.joined(separator: "\n\n")
            let format = Bundle.localizedString(forKey: "homepage_import_incomplete_files_message")
            let message = NSString.localizedStringWithFormat(format as NSString, details) as String
            let title = Bundle.localizedString(forKey: "homepage_import_incomplete_files_title")
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            let cancelAction = UIAlertAction(title: Bundle.localizedString(forKey: "cancel"), style: .cancel) { [unowned self = self] _ in
                self.incompletePolicy = .cancel
                self.procSemphore.signal()
            }
            alert.addAction(cancelAction)
            let skipAction = UIAlertAction(title: Bundle.localizedString(forKey: "skip"), style: .default) { [unowned self = self] _ in
                self.incompletePolicy = .skip
                self.procSemphore.signal()
            }
            alert.addAction(skipAction)
            UIViewController.currentActive()?.present(alert, animated: true)
        }
    }

    private func checkFileExists(_ item: RetroRomFileItem) -> Bool {
        let targetPath: String
        if item.fileGroupType == .single {
            targetPath = destinationRootPath + item.rawName
        } else {
            targetPath = destinationRootPath + item.baseName
        }
        if FileManager.default.fileExists(atPath: targetPath) {
            DispatchQueue.main.async {
                let title = Bundle.localizedString(forKey: "homepage_import_file_exists")
                let message: String
                if FileManager.default.pathIsDirectory(targetPath) {
                    let msgFormatter = Bundle.localizedString(forKey: "homepage_import_exist_same_name_folder_with_file")
                    message = String(format: msgFormatter, item.itemName, item.itemName)
                } else {
                    let msgFormatter = Bundle.localizedString(forKey: "homepage_import_file_exists_path")
                    message = String(format: msgFormatter, item.itemName)
                }
                let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
                let cancelAction = UIAlertAction(title: Bundle.localizedString(forKey: "cancel"), style: .cancel) { [unowned self = self] _ in
                    self.conflictPolicy = .cancel
                    self.procSemphore.signal()
                }
                alert.addAction(cancelAction)
                let skipAction = UIAlertAction(title: Bundle.localizedString(forKey: "skip"), style: .default) { [unowned self = self] _ in
                    self.conflictPolicy = .skip
                    self.procSemphore.signal()
                }
                alert.addAction(skipAction)
                UIViewController.currentActive()?.present(alert, animated: true)
            }
            return true
        } else {
            return false
        }
    }

    private func errorProcess(_ error: RetroRomImportMessage) {
        importFailed = true
        let title = Bundle.localizedString(forKey: "error")
        let message: String
        switch error {
            case .enumeratorBuildFailed:
                message = Bundle.localizedString(forKey: "homepage_import_error_enumerator_build_failed")
            case .uniqueKeyCreationFailed:
                message = Bundle.localizedString(forKey: "homepage_import_error_unique_key_create_failed")
            case .parentFolderDoesNotExist(path: let path):
                let formatter = Bundle.localizedString(forKey: "homepage_import_error_parent_folder_not_exist")
                message = String(format: formatter, path)
            case .romFileReadFailed(error: let error):
                let formatter = Bundle.localizedString(forKey: "homepage_import_error_rom_file_read_failed")
                message = String(format: formatter, error)
            case .folderCreationFailed(path: let path):
                let formatter = Bundle.localizedString(forKey: "homepage_import_error_folder_create_failed")
                message = String(format: formatter, path)
            case .fileCopyFailed(path: let path):
                let formatter = Bundle.localizedString(forKey: "homepage_import_error_file_copy_failed")
                message = String(format: formatter, path)
            case .saveToDatabaseFailed:
                message = Bundle.localizedString(forKey: "homepage_import_error_database_save_failed")
        }
        indicatorView.errorMessage(message, title: title, canDismiss: true)
    }
}
