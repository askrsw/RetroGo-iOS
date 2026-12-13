//
//  PlatformDefaultCorePreferences.swift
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

import Combine
import Foundation
import os
import RACoordinator

struct PlatformCoreGroup {
    let platformId: String
    let cores: [EmuCoreInfoItem]
    let freeCoreId: String?

    var isMultiCore: Bool {
        cores.count > 1
    }
}

@MainActor
final class PlatformDefaultCorePreferences: ObservableObject {
    static let shared = PlatformDefaultCorePreferences()

    nonisolated private static let defaultsKey = "retrogo.platform_default_cores.v1"

    /// Default core IDs for single-core platforms (multi-core platforms use
    /// `GameFreePlayQuota.freeCoreId(forPlatform:)`).
    nonisolated private static let singleCoreByPlatform: [String: String] = [
        "super_nes": "mesen-s",
        "nintendo_64": "mupen64plus-next",
        "nds": "melondsds",
        "playstation_portable": "ppsspp",
        "master_system": "gearsystem",
        "mega_drive": "clownmdemu",
        "dreamcast": "flycast",
        "pc_fx": "mednafen-pcfx",
        "mame": "mame",
        "dos": "dosbox-pure",
    ]

    /// Maps `gamerdb.sqlite` RDB platform names to RetroGo canonical platform IDs.
    nonisolated private static let rdbNameToPlatformId: [String: String] = [
        "nintendo - nintendo entertainment system": "nes",
        "nintendo - family computer disk system": "nes",
        "nintendo - super nintendo entertainment system": "super_nes",
        "nintendo - satellaview": "super_nes",
        "nintendo - sufami turbo": "super_nes",
        "nintendo - game boy": "game_boy",
        "nintendo - game boy color": "game_boy",
        "nintendo - game boy advance": "game_boy_advance",
        "nintendo - nintendo 64": "nintendo_64",
        "nintendo - nintendo 64dd": "nintendo_64",
        "nintendo - nintendo ds": "nds",
        "nintendo - nintendo ds (download play)": "nds",
        "nintendo - nintendo dsi": "nds",
        "nintendo - nintendo dsi decrypted": "nds",
        "nintendo - nintendo dsi (digital)": "nds",
        "sony - playstation": "playstation",
        "sony - playstation portable": "playstation_portable",
        "sony - playstation portable (psn)": "playstation_portable",
        "sega - master system - mark iii": "master_system",
        "sega - game gear": "master_system",
        "sega - sg-1000": "master_system",
        "sega - mega drive - genesis": "mega_drive",
        "sega - mega-cd - sega cd": "mega_drive",
        "sega - 32x": "mega_drive",
        "sega - saturn": "sega_saturn",
        "sega - dreamcast": "dreamcast",
        "sega - naomi": "dreamcast",
        "sega - naomi 2": "dreamcast",
        "atomiswave": "dreamcast",
        "nec - pc engine - turbografx 16": "pc_engine",
        "nec - pc engine cd - turbografx-cd": "pc_engine",
        "nec - pc engine supergrafx": "pc_engine",
        "nec - pc-fx": "pc_fx",
        "mame": "mame",
        "fbneo - arcade games": "mame",
        "dos": "dos",
    ]

    /// Thread-safe lookup for the user's preferred default core of a platform.
    /// Reads user overrides from `UserDefaults.standard` and falls back to the
    /// platform's free/default core when no override is saved.
    nonisolated static func resolvedDefaultCoreId(for platformId: String) -> String? {
        if let overrides = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String],
           let preferred = overrides[platformId],
           !preferred.isEmpty {
            return preferred
        }
        if let freeId = GameFreePlayQuota.freeCoreId(forPlatform: platformId) {
            return freeId
        }
        return singleCoreByPlatform[platformId]
    }

    /// Maps a `gamerdb` RDB platform name (e.g. `"Sony - PlayStation"`) to one of
    /// the built-in platform IDs.
    nonisolated static func platformId(forRdbName rdbName: String) -> String? {
        let normalized = rdbName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        return rdbNameToPlatformId[normalized]
    }

    /// Canonical display order for built-in platforms. Any future `systemID` not
    /// listed here is appended alphabetically so new cores appear automatically.
    private static let platformOrder: [String] = [
        "nes",
        "super_nes",
        "game_boy",
        "game_boy_advance",
        "nintendo_64",
        "nds",
        "playstation",
        "playstation_portable",
        "master_system",
        "mega_drive",
        "sega_saturn",
        "dreamcast",
        "pc_engine",
        "pc_fx",
        "mame",
        "dos",
    ]

    private let userDefaults: UserDefaults

    @Published private(set) var overrides: [String: String]

    private init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.overrides = userDefaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    /// Returns all supported platforms with their available cores (including
    /// cross-platform cores such as mGBA / VBA-M / Mesen-S for Game Boy / Color).
    func allPlatformGroups() -> [PlatformCoreGroup] {
        let allCores = RetroRomCoreManager.shared.allCores
        var knownIds = Set(allCores.compactMap(\.systemID))
        var orderedIds: [String] = []

        for id in Self.platformOrder where knownIds.remove(id) != nil {
            orderedIds.append(id)
        }
        orderedIds.append(contentsOf: knownIds.sorted())

        return orderedIds.compactMap { platformId in
            let platformCores = cores(for: platformId, in: allCores)
            guard !platformCores.isEmpty else { return nil }
            let freeId = resolvedFreeCoreId(for: platformId, cores: platformCores)
            return PlatformCoreGroup(platformId: platformId, cores: platformCores, freeCoreId: freeId)
        }
    }

    func cores(for platformId: String) -> [EmuCoreInfoItem] {
        cores(for: platformId, in: RetroRomCoreManager.shared.allCores)
    }

    func defaultCoreId(for platformId: String) -> String? {
        let platformCores = cores(for: platformId)
        guard !platformCores.isEmpty else { return nil }

        if let preferredId = overrides[platformId],
           platformCores.contains(where: { $0.coreId == preferredId }) {
            return preferredId
        }
        return resolvedFreeCoreId(for: platformId, cores: platformCores)
    }

    func setDefaultCoreId(_ coreId: String, for platformId: String) {
        let platformCores = cores(for: platformId)
        guard platformCores.contains(where: { $0.coreId == coreId }) else {
            RetroGoLogger.general.notice("Ignored invalid default core \(coreId, privacy: .public) for platform \(platformId, privacy: .public)")
            return
        }

        let freeId = resolvedFreeCoreId(for: platformId, cores: platformCores)
        if coreId == freeId {
            overrides.removeValue(forKey: platformId)
        } else {
            overrides[platformId] = coreId
        }
        persist()
        RetroGoLogger.general.info("Updated default core for platform \(platformId, privacy: .public) to \(coreId, privacy: .public)")
    }

    func resetAllToDefaults() {
        guard !overrides.isEmpty else { return }
        overrides.removeAll()
        persist()
        RetroGoLogger.general.info("Reset all platform default core preferences to defaults")
    }

    // MARK: - Private

    private func persist() {
        if overrides.isEmpty {
            userDefaults.removeObject(forKey: Self.defaultsKey)
        } else {
            userDefaults.set(overrides, forKey: Self.defaultsKey)
        }
    }

    private func cores(for platformId: String, in allCores: [EmuCoreInfoItem]) -> [EmuCoreInfoItem] {
        let matched = allCores.filter { core in
            if core.systemID == platformId {
                return true
            }
            // Cross-platform cores (e.g. mGBA, VBA-M, Mesen-S) also run GB/GBC ROMs.
            if platformId == "game_boy" {
                let exts = Set((core.extensions ?? []).map { $0.lowercased() })
                return exts.contains("gb") || exts.contains("gbc")
            }
            return false
        }

        let freeId = GameFreePlayQuota.freeCoreId(forPlatform: platformId)
        return matched.sorted { lhs, rhs in
            let lhsFree = lhs.coreId == freeId
            let rhsFree = rhs.coreId == freeId
            if lhsFree != rhsFree { return lhsFree }

            let lhsNative = lhs.systemID == platformId
            let rhsNative = rhs.systemID == platformId
            if lhsNative != rhsNative { return lhsNative }

            return lhs.coreName.localizedStandardCompare(rhs.coreName) == .orderedAscending
        }
    }

    private func resolvedFreeCoreId(for platformId: String, cores: [EmuCoreInfoItem]) -> String? {
        if let freeId = GameFreePlayQuota.freeCoreId(forPlatform: platformId),
           cores.contains(where: { $0.coreId == freeId }) {
            return freeId
        }
        return cores.first?.coreId
    }
}
