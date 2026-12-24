//
//  SampleLibrary.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/14.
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
import ImageIO
import ObjcHelper
import RACoordinator
import os

/// Sample items exist only in the presentation layer. Real ROM keys are generated UUIDs.
extension RetroRomBaseItem {
    static let samplePrefix = "sample-library:"
    var isSample: Bool { key.hasPrefix(Self.samplePrefix) }
}

@MainActor
final class SampleLibrary {
    static let shared = SampleLibrary()
    private static let defaultsKey = "library.sampleLibrary"

    struct Title: Decodable {
        let zh: String
        let en: String
        var localized: String { localized(for: Bundle.currentSimpleLanguageKey()) }
        func localized(for languageKey: String) -> String { languageKey == "zh" ? zh : en }
    }

    struct Game: Decodable {
        struct Cover: Decodable {
            enum Source: String, Decodable { case local, online }
            let source: Source
            let asset: String?
            let rdbName: String?
            let gameName: String?
        }
        let id: String
        let name: Title
        let cover: Cover
        let coreId: String
        let fileSize: Int64
    }

    struct FeaturedSection {
        let id: String
        let title: Title
        let games: [Game]
    }

    private struct Folder: Decodable {
        let id: String
        let name: Title
        let displayConfig: RetroRomFolderDisplayConfig
        let fallbackSymbolName: String?
        let folders: [Folder]
        let games: [Game]
    }

    private struct Catalog: Decodable {
        let schemaVersion: Int
        let kind: String
        let playable: Bool
        let onlineCoverPolicy: String
        let root: Folder
    }

    enum Layout: String, Codable, CaseIterable { case icon, list, tree }
    enum Sort: String, Codable, CaseIterable { case original, ascending, descending }
    enum Selection: Codable {
        case featured(String)
        case photo(UUID)
    }

    private struct Preferences: Codable {
        var version = 1
        var layout = Layout.icon
        var sort = Sort.original
        var folders: [String: RetroRomFolderDisplayConfig] = [:]
        var covers: [String: Selection] = [:]
    }

    private var preferences: Preferences?
    private(set) var root: RetroRomFolderItem?
    private(set) var featured: [Game] = []
    private(set) var featuredSections: [FeaturedSection] = []
    private var folders: [String: Folder] = [:]
    private var games: [String: Game] = [:]
    private var items: [String: RetroRomBaseItem] = [:]
    private var photoGeneration = UUID()
    private var catalog: Catalog?

    var enabled: Bool { preferences != nil }
    var layout: Layout { preferences?.layout ?? .icon }
    var sort: Sort { preferences?.sort ?? .original }

    private init() {
        do {
            guard let url = Bundle.main.url(forResource: "sample_library", withExtension: "json", subdirectory: "Data/jsons") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
            guard catalog.schemaVersion == 1, catalog.kind == "sampleLibrary", !catalog.playable,
                  catalog.onlineCoverPolicy == "onFolderOpen" else { throw CocoaError(.fileReadCorruptFile) }
            self.catalog = catalog
            index(catalog.root)
            featuredSections = buildFeaturedSections(from: catalog.root, isRoot: true)
            featured = featuredSections.flatMap(\.games)
        } catch {
            RetroGoLogger.library.fault("Invalid sample library catalog: \(error.localizedDescription)")
            return
        }
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey) {
            guard let value = try? JSONDecoder().decode(Preferences.self, from: data), value.version == 1 else {
                RetroGoLogger.library.error("Cannot decode sample library settings")
                return
            }
            preferences = value
            buildItems()
        }
    }

    private func index(_ folder: Folder) {
        folders[folder.id] = folder
        for game in folder.games { games[game.id] = game }
        folder.folders.forEach { index($0) }
    }

    private func buildFeaturedSections(from folder: Folder, isRoot: Bool) -> [FeaturedSection] {
        var result: [FeaturedSection] = []
        let localGames = folder.games.filter { $0.cover.source == .local && $0.cover.asset != nil }
        if !localGames.isEmpty {
            let title = isRoot ? Title(zh: "首页精选", en: "Featured Picks") : folder.name
            result.append(FeaturedSection(id: folder.id, title: title, games: localGames))
        }
        for subFolder in folder.folders {
            result.append(contentsOf: buildFeaturedSections(from: subFolder, isRoot: false))
        }
        return result
    }

    private func buildItems() {
        guard let catalog else { return }
        let prefix = RetroRomBaseItem.samplePrefix
        let date = Date()
        for (id, folder) in folders {
            let key = prefix + id
            let parent = folders.values.first { $0.folders.contains { $0.id == id } }
            let item = RetroRomFolderItem(key: key, rawName: folder.name.localized, parent: parent.map { prefix + $0.id } ?? "root",
                                          createAt: date, updateAt: date, displayConfig: resolved(folder),
                                          subFolderKeys: Set(folder.folders.map { prefix + $0.id }),
                                          subFileKeys: Set(folder.games.map { prefix + $0.id }))
            items[id] = item
            if id == catalog.root.id { root = item }
            for game in folder.games {
                items[game.id] = RetroRomFileItem(key: prefix + game.id, rawName: game.name.localized, parent: key,
                                                  createAt: date, updateAt: date, fileSize: Int(game.fileSize), sha256: nil, crc32: nil)
            }
        }
    }

    func refreshNames() {
        for (id, item) in items {
            if let title = folders[id]?.name ?? games[id]?.name, title.localized != item.itemName {
                item.updateRawNameAfterFileReplacement(title.localized)
            }
        }
    }

    private func id(_ key: String) -> String { String(key.dropFirst(RetroRomBaseItem.samplePrefix.count)) }

    func folder(_ key: String) -> RetroRomFolderItem? {
        guard key.hasPrefix(RetroRomBaseItem.samplePrefix) else { return nil }
        return items[id(key)] as? RetroRomFolderItem
    }

    func folderID(for key: String) -> String? {
        guard key.hasPrefix(RetroRomBaseItem.samplePrefix) else { return nil }
        let candidate = id(key)
        return folders[candidate] != nil ? candidate : nil
    }

    func folderTitle(for id: String) -> Title? {
        folders[id]?.name
    }

    func folderSymbolName(for id: String) -> String? {
        guard let folder = folders[id], let symbol = folder.displayConfig.folderSymbolName else { return nil }
        return UIImage(systemName: symbol) != nil ? symbol : folder.fallbackSymbolName
    }

    func children(_ key: String) -> [RetroRomBaseItem] {
        guard let folder = folders[id(key)] else { return [] }
        var children = (folder.folders.map(\.id) + folder.games.map(\.id)).compactMap { items[$0] }
        switch sort {
        case .original: break
        case .ascending: children.sortByFileNameAscFolderFirst()
        case .descending: children.sortByFileNameDescFolderFirst()
        }
        return children
    }

    @discardableResult
    private func save(_ updated: Preferences) -> Bool {
        guard let data = try? JSONEncoder().encode(updated) else { return false }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        preferences = updated
        return true
    }

    func create() -> RetroRomFolderItem? {
        if let root { return root }
        guard catalog != nil, save(Preferences()) else { return nil }
        buildItems()
        return root
    }

    func update(layout: Layout? = nil, sort: Sort? = nil) {
        guard var updated = preferences else { return }
        if let layout { updated.layout = layout }
        if let sort { updated.sort = sort }
        save(updated)
    }

    func clear(remove: Bool) {
        photoGeneration = UUID()
        if remove {
            UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
            preferences = nil
            root = nil
            items.removeAll()
        } else {
            guard save(Preferences()) else { return }
            for (id, item) in items {
                if let folder = item as? RetroRomFolderItem, let definition = folders[id] {
                    folder.expand = false
                    folder.applySampleConfig(resolved(definition))
                } else {
                    item.pulseImage.toggle()
                }
            }
        }
        let directory = AppConfig.shared.sampleCoverDirectory
        do {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        } catch {
            RetroGoLogger.library.error("Failed to remove sample covers: \(error.localizedDescription)")
        }
    }

    private func resolved(_ folder: Folder) -> RetroRomFolderDisplayConfig {
        var config = folder.displayConfig
        let overrides = preferences?.folders[folder.id]
        config.iconPriority = .coverFirst
        config.coverAspectRatio = overrides?.coverAspectRatio ?? config.coverAspectRatio ?? .square
        config.gridColumnDensity = overrides?.gridColumnDensity ?? config.gridColumnDensity ?? .medium
        if let symbol = overrides?.folderSymbolName {
            config.folderSymbolName = symbol.isEmpty ? nil : symbol
        } else if let symbol = config.folderSymbolName, UIImage(systemName: symbol) == nil {
            config.folderSymbolName = folder.fallbackSymbolName
        }
        return config
    }

    func update(_ item: RetroRomFolderItem, config: RetroRomFolderDisplayConfig) -> Bool {
        let key = id(item.key)
        guard var updated = preferences, items[key] === item, let folder = folders[key] else { return false }
        let defaults = folder.displayConfig
        var delta = updated.folders[key] ?? RetroRomFolderDisplayConfig()
        // An explicit plain folder must remain distinguishable from no override.
        if item.displayConfig?.folderSymbolName != config.folderSymbolName {
            delta.folderSymbolName = config.folderSymbolName == defaults.folderSymbolName ? nil : (config.folderSymbolName ?? "")
        }
        delta.coverAspectRatio = config.coverAspectRatio == defaults.coverAspectRatio ? nil : config.coverAspectRatio
        delta.gridColumnDensity = config.gridColumnDensity == defaults.gridColumnDensity ? nil : config.gridColumnDensity
        updated.folders[key] = delta.isEmpty ? nil : delta
        guard save(updated) else { return false }
        item.applySampleConfig(resolved(folder))
        return true
    }

    func hasCustomCover(_ file: RetroRomFileItem) -> Bool {
        preferences?.covers[id(file.key)] != nil
    }

    func core(for file: RetroRomFileItem) -> EmuCoreInfoItem? {
        guard file.isSample, let coreId = games[id(file.key)]?.coreId else { return nil }
        return RetroRomCoreManager.shared.core(coreId)
    }

    func coreName(for file: RetroRomFileItem) -> String? {
        core(for: file)?.coreName
    }

    func selectedFeaturedGameID(for file: RetroRomFileItem) -> String? {
        guard file.isSample else { return nil }
        let key = id(file.key)
        switch preferences?.covers[key] {
        case .featured(let featuredID):
            return featuredID
        case .photo:
            return nil
        case nil:
            guard let game = games[key], game.cover.source == .local, game.cover.asset != nil else { return nil }
            return game.id
        }
    }

    func onlineCover(for file: RetroRomFileItem) -> Game.Cover? {
        guard file.isSample, let cover = games[id(file.key)]?.cover, cover.source == .online else { return nil }
        return cover
    }

    func select(_ selection: Selection?, for file: RetroRomFileItem) -> Bool {
        let key = id(file.key)
        guard var updated = preferences, items[key] === file else { return false }
        let previous = updated.covers[key]
        updated.covers[key] = selection
        guard save(updated) else { return false }
        if case .photo(let uuid) = previous { try? FileManager.default.removeItem(at: photoURL(uuid)) }
        file.pulseImage.toggle()
        return true
    }

    private func photoURL(_ uuid: UUID) -> URL {
        AppConfig.shared.sampleCoverDirectory.appendingPathComponent(uuid.uuidString + ".jpg")
    }

    func savePhoto(_ image: UIImage, for file: RetroRomFileItem) async -> Bool {
        let generation = photoGeneration
        let uuid = UUID()
        let url = photoURL(uuid)
        let written = await Task.detached(priority: .userInitiated) {
            guard let data = RetroRomCoverResolver.encodeCustomCoverJPEG(image, maxDimension: 1024, quality: 0.85) else { return false }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                RetroGoLogger.library.error("Failed to write sample cover: \(error.localizedDescription)")
                return false
            }
        }.value
        guard written else { return false }
        guard generation == photoGeneration, select(.photo(uuid), for: file) else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }

    func image(for file: RetroRomFileItem) async -> (UIImage?, RetroRomCoverSource) {
        let key = id(file.key)
        guard items[key] === file, let game = games[key] else { return (nil, .defaultIcon) }
        switch preferences?.covers[key] {
        case .photo(let uuid):
            if let image = await Self.loadImage(at: photoURL(uuid)) { return (image, .custom) }
        case .featured(let id):
            if let image = await featuredImage(id) { return (image, .custom) }
        case nil: break
        }
        guard !Task.isCancelled else { return (nil, .defaultIcon) }
        if game.cover.source == .online, let platform = game.cover.rdbName, let name = game.cover.gameName,
           let image = await GameCoverService.downloadCoverImage(rdbName: platform, filename: name + ".png") {
            return (image, .autoMatched)
        }
        if let image = await featuredImage(key) { return (image, .custom) }
        return (nil, .defaultIcon)
    }

    /// Keep bundle resolution here so future downloaded packs can use the same logical keys.
    func featuredImage(_ id: String, maxPixelSize: Int? = nil) async -> UIImage? {
        guard let key = games[id]?.cover.asset,
              let url = Bundle.main.url(forResource: key, withExtension: "jpg", subdirectory: "Data/assets/featured_covers") else { return nil }
        return await Self.loadImage(at: url, maxPixelSize: maxPixelSize)
    }

    @concurrent
    private static func loadImage(at url: URL, maxPixelSize: Int? = nil) async -> UIImage? {
        if let maxPixelSize {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: thumbnail)
        }
        guard !Task.isCancelled, let image = UIImage(contentsOfFile: url.path) else { return nil }
        return image.preparingForDisplay() ?? image
    }
}
