//
//  AppConfig.swift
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

import Foundation
import ObjcHelper

final class AppConfig {
    static let shared = AppConfig()
    private init() { }

    let romBusinessKeyLength = 10

    static var versionAndBuild: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String, !version.isEmpty else { return "" }
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return version }
        return "\(version) (\(build))"
    }

    /// Debug only: run with the `-EnableDebugTools` launch argument to show
    /// internal export, screenshot, and debug menu entries.
    static let isDebugToolsEnabled: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-EnableDebugTools")
        #else
        return false
        #endif
    }()

    /// Private app data; exposed through a Documents symlink in Debug builds only.
    var dataFolder: String { FileManager.default.applicationSupportFolder + "/data/" }

    var sampleCoverDirectory: URL {
        URL(fileURLWithPath: dataFolder, isDirectory: true)
            .appendingPathComponent("sample_library/custom_covers", isDirectory: true)
    }

    var shaderFolder: String { dataFolder + "shaders/" }
    var shaderImportsFolder: String { shaderFolder + "imports/" }
    var shaderNoticesURL: URL {
        bundledShaderFolder.appendingPathComponent("notices", isDirectory: true)
            .appendingPathComponent("notices.\(Bundle.currentSimpleLanguageKey()).html")
    }
    /// Bump manually when the Shader compiler, compile options or cache format becomes incompatible.
    var shaderCacheVersion: Int { 1 }
    var shaderCacheFolder: String { shaderFolder + "cache/spirv/v\(shaderCacheVersion)/" }
    var shaderCacheByteLimit: Int { 256 * 1024 * 1024 }
    var bundledShaderFolder: URL {
        Bundle.main.bundleURL.appendingPathComponent("Data/shaders", isDirectory: true)
    }
    var bundledShaderSourceFolder: URL {
        bundledShaderFolder.appendingPathComponent("shaders_slang", isDirectory: true)
    }
    var bundledShaderCatalogURL: URL { bundledShaderFolder.appendingPathComponent("catalog.json") }

    private(set) lazy var statesFolder = { () -> String in
        let folder = self.gameStatesDirectory.path + "/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder
        } else {
            fatalError()
        }
    }()

    private(set) lazy var snapshotFolder = { () -> String in
        let folder = FileManager.default.documentFolder + "/snapshots/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder
        } else {
            fatalError()
        }
    }()

    private(set) lazy var featureScreenshotFolder = { () -> String in
        let folder = FileManager.default.documentFolder + "/feature_screenshots/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder
        } else {
            fatalError()
        }
    }()

    // Read-only probes during launch must not create the database directory.
    private var romDatabaseRelativePath: String { "database/roms.db" }
    var romDatabaseProbePath: String { dataFolder + romDatabaseRelativePath }
    var legacyRomDatabasePath: String { URL.documentsDirectory.appending(path: "data/" + romDatabaseRelativePath).path }

    private(set) lazy var romDatabasePath = { () -> String in
        let path = self.romDatabaseProbePath
        let folder = (path as NSString).deletingLastPathComponent
        guard FileManager.default.createDirectoryIfNotExists(atPath: folder) else { fatalError() }
        return path
    }()

    private(set) lazy var gameRdbDatabasePath = { () -> String in
        let folder = FileManager.default.applicationSupportFolder + "/data/database/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder + "gamerdb.db"
        } else {
            fatalError()
        }
    }()

    private(set) lazy var mameRomSetDatabasePath = { () -> String in
        let folder = FileManager.default.applicationSupportFolder + "/data/database/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder + "mame_romset.db"
        } else {
            fatalError()
        }
    }()

    /// MAME cheat XMLs imported from Pugsy's cheat.7z (see MameCheatLibrary).
    private(set) lazy var mameCheatDatabasePath = { () -> String in
        let folder = FileManager.default.applicationSupportFolder + "/data/database/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder + "mame_cheat.db"
        } else {
            fatalError()
        }
    }()

    /// Originals of MAME sets replaced by a repair, kept until the user clears them.
    private(set) lazy var mameRepairBackupFolder = { () -> String in
        let folder = FileManager.default.applicationSupportFolder + "/data/romset_backup/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder
        } else {
            fatalError()
        }
    }()

    private(set) lazy var romFolderPath = { () -> String in
        let folder = FileManager.default.applicationSupportFolder + "/data/roms/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder
        } else {
            fatalError()
        }
    }()

    var sharedCustomCoverFolderPath: String { Self.customCoverFolder }
    private static let customCoverFolder: String = {
        let folder = AppConfig.shared.gameCoversDirectory.path + "/"
        guard FileManager.default.createDirectoryIfNotExists(atPath: folder) else { fatalError() }
        return folder
    }()

    var sharedAutoThumbnailFolderPath: String { Self.autoThumbnailFolder }
    private static let autoThumbnailFolder = { () -> String in
        let folder = AppConfig.shared.gameThumbnailsDirectory.path + "/"
        if FileManager.default.createDirectoryIfNotExists(atPath: folder) {
            return folder
        } else {
            fatalError()
        }
    }()

    var sharedFolderIconCacheFolderPath: String { Self.folderIconCacheFolder }
    private static let folderIconCacheFolder: String = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent("folder_icons", isDirectory: true).path + "/"
        guard FileManager.default.createDirectoryIfNotExists(atPath: folder) else { fatalError() }
        return folder
    }()
}

// MARK: - Remote Library

extension AppConfig {
    // Reading these locations for inventory or cleanup must not create missing directories.
    private var dataDirectory: URL { URL(fileURLWithPath: dataFolder, isDirectory: true) }
    var gameStatesDirectory: URL { dataDirectory.appending(path: "states", directoryHint: .isDirectory) }
    var gameCoversDirectory: URL { dataDirectory.appending(path: "custom_covers", directoryHint: .isDirectory) }
    var gameThumbnailsDirectory: URL { dataDirectory.appending(path: "auto_snapshots", directoryHint: .isDirectory) }
    var remoteFolder: URL { dataDirectory.appending(path: "remote", directoryHint: .isDirectory) }
    var remoteOfflineFolder: URL { remoteFolder.appending(path: "offline", directoryHint: .isDirectory) }
    var remoteSaveFolder: URL { remoteFolder.appending(path: "saves", directoryHint: .isDirectory) }
    var remoteLibraryDependenciesFolder: URL { remoteFolder.appending(path: "library-dependencies", directoryHint: .isDirectory) }
    var remoteCacheFolder: URL { URL.cachesDirectory.appending(path: "remote", directoryHint: .isDirectory) }
    var remoteGameCacheFolder: URL { remoteCacheFolder.appending(path: "games", directoryHint: .isDirectory) }
    var remoteTransferFolder: URL { URL.temporaryDirectory.appending(path: "RetroGoTransfers", directoryHint: .isDirectory) }
    var legacyRemoteCacheFolder: URL { URL.cachesDirectory.appending(path: "RemoteGames", directoryHint: .isDirectory) }
    var legacyRemoteOfflineFolder: URL { URL.applicationSupportDirectory.appending(path: "RemoteGames", directoryHint: .isDirectory) }

    var remoteTransferContentName: String { "content" }
    var remotePreviewSavesName: String { "saves" }
    var remoteCacheDefaultByteLimit: Int64 { 5_000_000_000 }
    var remoteDescriptorByteLimit: Int64 { 16 * 1024 * 1024 }
    var remoteHashBufferSize: Int { 1024 * 1024 }
    var remoteProgressInterval: TimeInterval { 0.1 }
    var remoteMaximumPathDepth: Int { 64 }
    var remoteCacheLimitOptionsGB: [Int64] { [1, 2, 5, 10, 20, 50, 100] }
    var remoteDependencyFolderName: String { ".retrogo-dependencies" }

    var smbKeychainService: String { (Bundle.main.bundleIdentifier ?? "RetroGo") + ".smb" }
    var smbDefaultPort: Int { 445 }
    var smbConnectionTimeout: TimeInterval { 15 }
    var smbDiscoveryService: String { "_smb._tcp." }
    var smbDiscoveryDomain: String { "local." }
    var smbDiscoveryTimeout: TimeInterval { 6 }
}
