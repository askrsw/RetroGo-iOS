//
//  GameOverlayLayoutSession.swift
//  RetroGo
//
//  Created by haharsw on 2026/10/8.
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

import SQLite
import Foundation
import RACoordinator
import os

/// A named on-screen control layout the user made for one platform overlay.
struct GameOverlayLayoutItem: Equatable {
    /// Portable identity retained across edits and future export/import.
    let id: String
    let templateId: String
    /// Device class this layout belongs to.
    let idiom: GameOverlayLayoutIdiom
    let name: String
    let data: GameOverlayLayoutData
    let position: Int
    let createAt: Date
    let updateAt: Date
}

/// Which layout one game uses on one platform overlay.
enum GameOverlayLayoutGameChoice: Equatable {
    /// No choice at this level: inherit from the driver/platform.
    case followPlatform
    /// The built-in layout, chosen for this game even if the platform uses a custom one.
    case builtIn
    case custom(String)
}

/// Where the layout a game ends up with comes from.
enum GameOverlayLayoutSource: Equatable {
    case game
    case driver
    case platform
    case builtIn
}

/// Custom overlay layouts of one platform overlay (`nes`, `snes`...) on this
/// device class, and which one a game uses.
///
/// Choices cascade: game -> MAME driver -> platform -> built-in layout.
/// Layouts are scoped by the bundle template ID, so every core sharing
/// `nes.json` shares the NES layouts. A game-level choice is also kept per
/// template and device class. Each layout row belongs to one device class.
///
/// Tables are created by v9 and upgraded to UUID keys in v10. Deleting
/// a layout cascades to the choices that point at it, which then fall back to
/// the next level; deleting a game drops its choices.
final class GameOverlayLayoutSession {
    let templateId: String
    let idiom: GameOverlayLayoutIdiom
    let game: RetroRomFileItem?
    private let coreId: String?

    init(templateId: String, idiom: GameOverlayLayoutIdiom = .current, game: RetroRomFileItem?, coreId: String? = nil) {
        self.templateId = templateId
        self.idiom = idiom
        self.game = game
        self.coreId = coreId
    }

    convenience init(core: EmuCoreInfoItem, game: RetroRomFileItem?) {
        self.init(templateId: GamePageOverlayConfig.resolvedOverlayName(core.overlayName), game: game, coreId: core.coreId)
    }

    var supportsMahjongPanel: Bool { coreId == MameImportScreener.mameCoreId && game != nil }

    var usesMahjongPanel: Bool {
        guard supportsMahjongPanel, let game else { return false }
        do {
            return try RetroRomPersistence.sqlite.pluck(Self.mahjongPanelTable.filter(Self.romKey == game.key)) != nil
        } catch {
            RetroGoLogger.game.error("Failed to read mahjong panel choice: \(String(describing: error))")
            return false
        }
    }

    func selectMahjongPanel(_ enabled: Bool) {
        guard supportsMahjongPanel, let game else { return }
        do {
            let db = RetroRomPersistence.sqlite
            if enabled {
                try db.run(Self.mahjongPanelTable.insert(or: .ignore, Self.romKey <- game.key))
            } else {
                try db.run(Self.mahjongPanelTable.filter(Self.romKey == game.key).delete())
            }
            postChange()
        } catch {
            RetroGoLogger.game.error("Failed to save mahjong panel choice: \(String(describing: error))")
        }
    }

    /// Only recognized MAME games participate. Never guess from the archive name.
    var driverIdentifier: String? {
        guard coreId == MameImportScreener.mameCoreId, let game,
              let archive = MameRomSetPersistence.shared.archiveRecord(owner: .game(romgameKey: game.key)),
              let machine = MameRomSetPersistence.shared.machine(named: archive.matchedSet),
              let source = machine.sourceFile else { return nil }
        let normalized = source.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/").lowercased()
        return normalized.isEmpty ? nil : normalized
    }
}

extension GameOverlayLayoutSession {
    /// Short name of the platform the layouts belong to, for "all NES games"; nil when the overlay has none.
    var platformTitle: String? {
        switch templateId {
        case "nes": return "NES"
        case "snes": return "SNES"
        case "gbc": return "Game Boy"
        case "gba": return "GBA"
        case "nds": return "NDS"
        case "n64": return "N64"
        case "ps": return "PlayStation"
        case "psp": return "PSP"
        case "pce": return "PC Engine"
        case "pcfx": return "PC-FX"
        case "saturn": return "Saturn"
        case "dreamcast": return "Dreamcast"
        case "genesis": return "Mega Drive"
        case "sms": return "Master System"
        default: return nil
        }
    }
}

// MARK: - Resolution

extension GameOverlayLayoutSession {
    /// The layout the game uses and where the choice comes from; nil item means the built-in layout.
    func resolvedLayout() -> (item: GameOverlayLayoutItem?, source: GameOverlayLayoutSource) {
        switch gameChoice() {
        case .builtIn:
            return (nil, .game)
        case .custom(let id):
            if let item = layout(id: id) {
                return (item, .game)
            }
        case .followPlatform:
            break
        }

        return inheritedLayout()
    }

    /// Resolution without this game's override; used for both display and gating.
    private func inheritedLayout() -> (item: GameOverlayLayoutItem?, source: GameOverlayLayoutSource) {
        switch driverChoice() {
        case .builtIn: return (nil, .driver)
        case .custom(let id):
            if let item = layout(id: id) { return (item, .driver) }
        case .followPlatform: break
        }

        if let id = platformLayoutId(), let item = layout(id: id) {
            return (item, .platform)
        }
        return (nil, .builtIn)
    }

    /// No row inherits the platform; NULL explicitly selects the built-in layout.
    func driverChoice() -> GameOverlayLayoutGameChoice {
        guard let driver = driverIdentifier else { return .followPlatform }
        let T = Self.self
        do {
            guard let row = try RetroRomPersistence.sqlite.pluck(driverChoiceRow(driver: driver)) else { return .followPlatform }
            return row[T.optionalLayoutId].map { .custom($0) } ?? .builtIn
        } catch {
            RetroGoLogger.game.error("Failed to read driver overlay choice: \(String(describing: error))")
            return .followPlatform
        }
    }

    @discardableResult
    @MainActor func chooseForDriver(layoutId: String?) -> Bool {
        guard let driver = driverIdentifier, let romKey = game?.key,
              canChooseLayout(id: layoutId) else { return false }
        let T = Self.self
        let db = RetroRomPersistence.sqlite
        do {
            try db.transaction {
                try db.run(T.driverChoiceTable.insert(or: .replace,
                    T.driverId <- driver, T.templateId <- templateId, T.idiom <- idiom.rawValue,
                    T.optionalLayoutId <- layoutId, T.updateAt <- Date()))
                try db.run(gameChoiceRow(romKey: romKey).delete())
            }
            postChange()
            return true
        } catch {
            RetroGoLogger.game.error("Failed to choose driver overlay layout: \(String(describing: error))")
            return false
        }
    }

    @MainActor var canResetDriver: Bool {
        let target = platformLayoutId()
        return canChooseLayout(id: target) || target == resolvedLayout().item?.id
    }

    /// Remove the driver's binding, preserving other games' explicit choices.
    @discardableResult
    @MainActor func resetDriver() -> Bool {
        guard let driver = driverIdentifier, let romKey = game?.key, canResetDriver else { return false }
        let db = RetroRomPersistence.sqlite
        do {
            try db.transaction {
                try db.run(driverChoiceRow(driver: driver).delete())
                try db.run(gameChoiceRow(romKey: romKey).delete())
            }
            postChange()
            return true
        } catch {
            RetroGoLogger.game.error("Failed to reset driver overlay choice: \(String(describing: error))")
            return false
        }
    }

    private func driverChoiceRow(driver: String) -> SQLite.Table {
        let T = Self.self
        return T.driverChoiceTable.filter(T.driverId == driver && T.templateId == templateId && T.idiom == idiom.rawValue)
    }

    func gameChoice() -> GameOverlayLayoutGameChoice {
        guard let romKey = game?.key else { return .followPlatform }
        let T = Self.self
        do {
            let query = T.gameChoiceTable.filter(T.romKey == romKey && T.templateId == templateId && T.idiom == idiom.rawValue)
            guard let row = try RetroRomPersistence.sqlite.pluck(query) else { return .followPlatform }
            return row[T.optionalLayoutId].map { .custom($0) } ?? .builtIn
        } catch {
            RetroGoLogger.game.error("Failed to read game overlay layout choice for \(self.templateId, privacy: .public): \(String(describing: error))")
            return .followPlatform
        }
    }

    /// Custom layout chosen for the whole platform; nil means the built-in layout.
    func platformLayoutId() -> String? {
        let T = Self.self
        do {
            let query = T.platformChoiceTable.filter(T.templateId == templateId && T.idiom == idiom.rawValue)
            return try RetroRomPersistence.sqlite.pluck(query)?[T.layoutId]
        } catch {
            RetroGoLogger.game.error("Failed to read platform overlay layout choice for \(self.templateId, privacy: .public): \(String(describing: error))")
            return nil
        }
    }

    /// Uses a layout (nil = built-in) for this game, or for the whole platform.
    ///
    /// Applying to the platform drops this game's choice. Existing driver
    /// choices still take priority; other games keep their game-level choices.
    @discardableResult
    @MainActor func choose(layoutId: String?, applyToPlatform: Bool) -> Bool {
        guard canChooseLayout(id: layoutId) else { return false }
        let T = Self.self
        let db = RetroRomPersistence.sqlite
        do {
            try db.transaction {
                if applyToPlatform {
                    let platformRow = T.platformChoiceTable.filter(T.templateId == templateId && T.idiom == idiom.rawValue)
                    if let layoutId {
                        try db.run(T.platformChoiceTable.insert(or: .replace,
                            T.templateId <- templateId,
                            T.idiom <- idiom.rawValue,
                            T.layoutId <- layoutId,
                            T.updateAt <- Date()
                        ))
                    } else {
                        try db.run(platformRow.delete())
                    }
                    if let romKey = game?.key {
                        try db.run(gameChoiceRow(romKey: romKey).delete())
                    }
                } else {
                    guard let romKey = game?.key else { return }
                    try db.run(T.gameChoiceTable.insert(or: .replace,
                        T.romKey <- romKey,
                        T.templateId <- templateId,
                        T.idiom <- idiom.rawValue,
                        T.optionalLayoutId <- layoutId,
                        T.updateAt <- Date()
                    ))
                }
            }
            RetroGoLogger.game.info("Overlay layout \(layoutId.map { String($0) } ?? "built-in", privacy: .public) chosen for \(self.templateId, privacy: .public) \(applyToPlatform ? "platform" : "game", privacy: .public)")
            postChange()
            return true
        } catch {
            RetroGoLogger.game.error("Failed to choose overlay layout for \(self.templateId, privacy: .public): \(String(describing: error))")
            return false
        }
    }

    /// Drops this game's choice so its driver (when available), then platform applies.
    @discardableResult
    @MainActor func followPlatform() -> Bool {
        guard canFollowPlatform else { return false }
        guard let romKey = game?.key else { return false }
        do {
            try RetroRomPersistence.sqlite.run(gameChoiceRow(romKey: romKey).delete())
            postChange()
            return true
        } catch {
            RetroGoLogger.game.error("Failed to reset game overlay layout choice for \(self.templateId, privacy: .public): \(String(describing: error))")
            return false
        }
    }

    private func gameChoiceRow(romKey: String) -> SQLite.Table {
        let T = Self.self
        return T.gameChoiceTable.filter(T.romKey == romKey && T.templateId == templateId && T.idiom == idiom.rawValue)
    }
}

// MARK: - Layouts

extension GameOverlayLayoutSession {
    func layouts() -> [GameOverlayLayoutItem] {
        let T = Self.self
        do {
            let query = T.layoutTable
                .filter(T.templateId == templateId && T.idiom == idiom.rawValue)
                .order(T.createAt.asc, SQLite.Expression<Int64>("rowid").asc)
            return try RetroRomPersistence.sqlite.prepare(query).compactMap(makeItem)
        } catch {
            RetroGoLogger.game.error("Failed to load overlay layouts for \(self.templateId, privacy: .public): \(String(describing: error))")
            return []
        }
    }

    func layout(id: String) -> GameOverlayLayoutItem? {
        let T = Self.self
        do {
            // Scoped to this overlay and idiom so a stale id never brings in another platform's layout.
            let query = T.layoutTable.filter(T.id == id && T.templateId == templateId && T.idiom == idiom.rawValue)
            return try RetroRomPersistence.sqlite.pluck(query).flatMap(makeItem)
        } catch {
            RetroGoLogger.game.error("Failed to load overlay layout \(id, privacy: .public): \(String(describing: error))")
            return nil
        }
    }

    /// Whether another layout of this platform already has the name (trimmed, case-insensitive).
    func isNameTaken(_ name: String, excluding id: String? = nil) -> Bool {
        let key = Self.nameKey(name)
        return layouts().contains { $0.id != id && Self.nameKey($0.name) == key }
    }

    /// First "<prefix> N" name not used yet, e.g. "Layout 3".
    func suggestedName(prefix: String) -> String {
        let taken = Set(layouts().map { Self.nameKey($0.name) })
        var number = 1
        while taken.contains(Self.nameKey("\(prefix) \(number)")) {
            number += 1
        }
        return "\(prefix) \(number)"
    }

    /// The oldest surviving layout is free, per platform and device class.
    @MainActor func canEditLayout(id: String) -> Bool {
        AppStoreProFeatureGate.shared.isProUnlocked || layouts().first?.id == id
    }

    /// Only explicit selections are gated; startup resolution retains existing choices.
    @MainActor func canChooseLayout(id: String?) -> Bool {
        guard let id else { return true }
        return canEditLayout(id: id)
    }

    @MainActor var canFollowPlatform: Bool {
        let platformId = inheritedLayout().item?.id
        return canChooseLayout(id: platformId) || platformId == resolvedLayout().item?.id
    }

    @MainActor var canCreateAnotherLayout: Bool {
        AppStoreProFeatureGate.shared.isProUnlocked ||
            layouts().count < AppStoreProFeaturePolicy.freeOverlayLayoutsPerPlatform
    }

    /// Adds a layout at the end of the list; nil when the name is empty or taken, or saving fails.
    @MainActor func createLayout(name: String, data: GameOverlayLayoutData, bindings: RAInputBindingProfile? = nil) -> GameOverlayLayoutItem? {
        guard canCreateAnotherLayout, data.hasValidMacros else { return nil }
        let T = Self.self
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isNameTaken(name) else { return nil }

        let db = RetroRomPersistence.sqlite
        do {
            let json = try data.encodedString()
            let scope = T.layoutTable.filter(T.templateId == templateId && T.idiom == idiom.rawValue)
            let position = (try db.scalar(scope.select(T.position.max)) ?? -1) + 1
            let now = Date()
            let id = UUID().uuidString.lowercased()
            try db.transaction {
                try db.run(T.layoutTable.insert(
                    T.id <- id,
                    T.templateId <- templateId,
                    T.idiom <- idiom.rawValue,
                    T.name <- name,
                    T.data <- json,
                    T.position <- position,
                    T.createAt <- now,
                    T.updateAt <- now
                ))
                if let bindings {
                    try GameLayoutInputBindingStore(templateId: templateId, idiom: idiom, layoutId: id).write(bindings, db: db)
                }
            }
            RetroGoLogger.game.info("Created overlay layout \(id, privacy: .public) for \(self.templateId, privacy: .public)")
            postChange()
            return layout(id: id)
        } catch {
            RetroGoLogger.game.error("Failed to create overlay layout for \(self.templateId, privacy: .public): \(String(describing: error))")
            return nil
        }
    }

    @discardableResult
    @MainActor func updateLayout(id: String, data: GameOverlayLayoutData) -> Bool {
        guard canEditLayout(id: id), data.hasValidMacros else { return false }
        let T = Self.self
        do {
            let json = try data.encodedString()
            let db = RetroRomPersistence.sqlite
            var changes = 0
            try db.transaction {
                changes = try db.run(layoutRow(id: id).update(T.data <- json, T.updateAt <- Date()))
                if changes > 0 {
                    let bindings = GameLayoutInputBindingStore(templateId: templateId, idiom: idiom, layoutId: id)
                    if let profile = try bindings.read(db: db) {
                        try bindings.write(GameLayoutInputBindingStore.resolve(profile, data: data, forStorage: true), db: db)
                    }
                }
            }
            guard changes > 0 else { return false }
            postChange()
            return true
        } catch {
            RetroGoLogger.game.error("Failed to update overlay layout \(id, privacy: .public): \(String(describing: error))")
            return false
        }
    }

    /// False when the name is empty or used by another layout of this platform.
    @discardableResult
    @MainActor func renameLayout(id: String, name: String) -> Bool {
        let T = Self.self
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isNameTaken(name, excluding: id) else { return false }
        do {
            let changes = try RetroRomPersistence.sqlite.run(layoutRow(id: id).update(T.name <- name, T.updateAt <- Date()))
            guard changes > 0 else { return false }
            postChange()
            return true
        } catch {
            RetroGoLogger.game.error("Failed to rename overlay layout \(id, privacy: .public): \(String(describing: error))")
            return false
        }
    }

    @MainActor func duplicateLayout(id: String, name: String) -> GameOverlayLayoutItem? {
        guard let source = layout(id: id) else { return nil }
        do {
            let profile = try GameLayoutInputBindingStore(templateId: templateId, idiom: idiom, layoutId: id).read()
            return createLayout(name: name, data: source.data, bindings: profile)
        } catch {
            RetroGoLogger.game.error("Failed to copy layout controller mapping: \(String(describing: error))")
            return nil
        }
    }

    /// Choices pointing at the layout fall back to the next level (cascade delete).
    @discardableResult
    func deleteLayout(id: String) -> Bool {
        do {
            let changes = try RetroRomPersistence.sqlite.run(layoutRow(id: id).delete())
            guard changes > 0 else { return false }
            RetroGoLogger.game.info("Deleted overlay layout \(id, privacy: .public) for \(self.templateId, privacy: .public)")
            postChange()
            return true
        } catch {
            RetroGoLogger.game.error("Failed to delete overlay layout \(id, privacy: .public): \(String(describing: error))")
            return false
        }
    }

    /// Explicit game/driver references and whether it is the platform choice.
    func usage(of id: String) -> (games: Int, platform: Bool, drivers: Int) {
        let T = Self.self
        do {
            let db = RetroRomPersistence.sqlite
            let games = try db.scalar(T.gameChoiceTable.filter(T.optionalLayoutId == id).count)
            let drivers = try db.scalar(T.driverChoiceTable.filter(T.optionalLayoutId == id).count)
            return (games, platformLayoutId() == id, drivers)
        } catch {
            RetroGoLogger.game.error("Failed to count overlay layout \(id, privacy: .public) usage: \(String(describing: error))")
            return (0, false, 0)
        }
    }

    private func layoutRow(id: String) -> SQLite.Table {
        let T = Self.self
        return T.layoutTable.filter(T.id == id && T.templateId == templateId && T.idiom == idiom.rawValue)
    }

    private func makeItem(_ row: Row) -> GameOverlayLayoutItem? {
        let T = Self.self
        let id = row[T.id]
        let source = row[T.data]
        var data: GameOverlayLayoutData
        do {
            data = try GameOverlayLayoutData.decode(source)
        } catch {
            // Keep the layout listed (so it can still be deleted or renamed) but without changes.
            RetroGoLogger.game.notice("Overlay layout \(id, privacy: .public) has unreadable data, using the built-in positions: \(String(describing: error))")
            data = GameOverlayLayoutData()
        }
        if data.version == 1 {
            do {
                data = try GameOverlayLayoutV1Migration.upgrade(data, source: source, overlayName: templateId)
                data = GameOverlayLayoutResolver.migrateIndependentGroups(data, config: .loadOverlayConfig(templateId))
                // Preserve the edit timestamp and migrate regardless of Pro status.
                try RetroRomPersistence.sqlite.run(layoutRow(id: id).update(T.data <- data.encodedString()))
            } catch {
                // Keep the migrated data usable even if the compatibility write fails.
                RetroGoLogger.game.error("Failed to upgrade or persist overlay layout migration for \(id, privacy: .public): \(String(describing: error))")
            }
        }
        return GameOverlayLayoutItem(
            id: id,
            templateId: row[T.templateId],
            idiom: GameOverlayLayoutIdiom(rawValue: row[T.idiom]) ?? idiom,
            name: row[T.name],
            data: data,
            position: row[T.position],
            createAt: row[T.createAt],
            updateAt: row[T.updateAt]
        )
    }

    private static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func postChange() {
        NotificationCenter.default.post(name: .overlayLayoutChanged, object: templateId)
    }
}

// MARK: - Schema

extension GameOverlayLayoutSession {
    static let mahjongPanelTable   = SQLite.Table("mame_mahjong_panel")
    static let layoutTable         = SQLite.Table("overlay_layout")
    static let platformChoiceTable = SQLite.Table("overlay_layout_platform_choice")
    static let gameChoiceTable     = SQLite.Table("overlay_layout_game_choice")
    static let driverChoiceTable   = SQLite.Table("overlay_layout_driver_choice")
    static let driverId           = SQLite.Expression<String>("driver_id")

    static let id               = SQLite.Expression<String>("id")
    static let templateId      = SQLite.Expression<String>("template_id")
    static let idiom            = SQLite.Expression<String>("idiom")
    static let name             = SQLite.Expression<String>("name")
    static let data             = SQLite.Expression<String>("data")
    static let position         = SQLite.Expression<Int>("position")
    static let romKey           = SQLite.Expression<String>("rom_key")
    static let layoutId         = SQLite.Expression<String>("layout_id")
    /// Game-level `layout_id`: NULL is an explicit choice of the built-in layout.
    static let optionalLayoutId = SQLite.Expression<String?>("layout_id")
    static let createAt         = SQLite.Expression<Date>("create_at")
    static let updateAt         = SQLite.Expression<Date>("update_at")
}
