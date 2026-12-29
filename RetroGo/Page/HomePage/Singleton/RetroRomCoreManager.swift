//
//  RetroRomCoreManager.swift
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
import RACoordinator

final class RetroRomCoreManager {
    static let shared = RetroRomCoreManager()
    private init() { }

    var allCores: [EmuCoreInfoItem] {
        RetroArchX.shared().allCores
    }

    private(set) lazy var cores: [String: EmuCoreInfoItem] = Dictionary(uniqueKeysWithValues: allCores.map { ($0.coreId, $0) })
    private(set) lazy var systems: [String: [EmuCoreInfoItem]] = Dictionary(grouping: allCores, by: { $0.systemID ?? "none" })

    var runnableDatabaseNames: Set<String> {
        Set(allCores.flatMap { $0.databases ?? [] })
    }

    // File extensions unique to each core
    private(set) lazy var coreUnqueExtensions: [String: Set<String>] = { [unowned self] in
        var result: [String: Set<String>] = [:]
        let allExtensions = cores.mapValues { Set($0.extensions ?? []) }
        for (key, exts) in allExtensions {
            // Collect the extensions of all other cores
            let otherExts = allExtensions
                .filter { $0.key != key }
                .reduce(into: Set<String>()) { $0.formUnion($1.value) }
            // Extensions unique to the current core
            let unique = exts.subtracting(otherExts)
            result[key] = unique
        }
        return result
    }()

    // File extensions unique to each system
    private(set) lazy var systemUnqueExtensions: [String: Set<String>] = { [unowned self] in
        var result: [String: Set<String>] = [:]
        // All extensions under each systemID
        let systemExtensions = systems.mapValues { cores in
            Set(cores.flatMap { $0.extensions ?? [] })
        }
        for (systemID, exts) in systemExtensions {
            // All extensions of the other systemIDs
            let otherExts = systemExtensions
                .filter { $0.key != systemID }
                .reduce(into: Set<String>()) { $0.formUnion($1.value) }
            // Extensions unique to the current systemID
            let unique = exts.subtracting(otherExts)
            result[systemID] = unique
        }
        return result
    }()

    // Cores registered in Core Info that can open a given file type
    private(set) lazy var extensionCores: [String: [EmuCoreInfoItem]] = { [unowned self] in
        var result: [String: [EmuCoreInfoItem]] = [:]

        // 1. Build the base mapping
        for core in cores.values {
            guard let extensions = core.extensions else { continue }
            for ext in extensions {
                let lowExt = ext.lowercased()
                // Use a default value to simplify insertion
                result[lowExt, default: []].append(core)
            }
        }

        // 2. Sort each extension's array by displayName in ascending order
        // mapValues keeps the keys and only transforms the values
        let sortedResult = result.mapValues { coreList in
            coreList.sorted {
                let name1 = $0.displayName
                let name2 = $1.displayName
                return name1.localizedStandardCompare(name2) == .orderedAscending
            }
        }

        return sortedResult
    }()

    private var extensionOpenCores: [String: [EmuCoreInfoItem]] = [:]

    func getExtOpenCores(ext: String) -> [EmuCoreInfoItem] {
        if let array = extensionOpenCores[ext] {
            return array
        } else {
            guard var cores = Self.shared.extensionCores[ext] else {
                extensionOpenCores[ext] = []
                return []
            }

            var notUniqueCores: Set<EmuCoreInfoItem> = []
            for core in cores {
                if let systemID = core.systemID , let extsSet = systemUnqueExtensions[systemID] {
                    if !extsSet.contains(ext) {
                        notUniqueCores.insert(core)
                    }
                }
            }
            cores.removeAll(where: { notUniqueCores.contains($0 )})
            if ext == "mds" {
                // Cores of the same systems that read cue sheets can open mds/mdf
                // images through RetroRomMdsCueSheet. They go after the cores that
                // read mds directly, which stay the default (getRunningCore).
                let systemIDs = Set(cores.compactMap(\.systemID))
                let cueCores = allCores.filter { core in
                    guard let systemID = core.systemID, systemIDs.contains(systemID), !cores.contains(core) else { return false }
                    return (core.extensions ?? []).contains { $0.lowercased() == "cue" }
                }
                cores += cueCores.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            }
            extensionOpenCores[ext] = cores
            return cores
        }
    }

    func core(_ key: String) -> EmuCoreInfoItem? {
        if key == RetroRomFileItemWrapper.uncategorizedKey {
            return .noneCore()
        }

        return cores[key]
    }

    /// Unambiguous ROM file extensions mapped directly to their canonical platform ID.
    /// Shared/ambiguous formats (e.g. `.cue`, `.chd`, `.iso`, `.m3u`, `.zip`) are
    /// intentionally omitted and handled by `RetroRomAutoCoreDetector`.
    static let unambiguousPlatformByExtension: [String: String] = [
        // NES / Famicom Disk System
        "nes": "nes",
        "unf": "nes",
        "unif": "nes",
        "fds": "nes",
        // Super NES / Satellaview
        "sfc": "super_nes",
        "smc": "super_nes",
        "fig": "super_nes",
        "swc": "super_nes",
        "bs": "super_nes",
        // Game Boy / Game Boy Color
        "gb": "game_boy",
        "gbc": "game_boy",
        "sgb": "game_boy",
        "dmg": "game_boy",
        "cgb": "game_boy",
        // Game Boy Advance
        "gba": "game_boy_advance",
        // Nintendo 64
        "n64": "nintendo_64",
        "z64": "nintendo_64",
        "v64": "nintendo_64",
        "ndd": "nintendo_64",
        // Nintendo DS / DSi
        "nds": "nds",
        "dsi": "nds",
        "ids": "nds",
        // PlayStation Portable
        "cso": "playstation_portable",
        // Sega Master System / Game Gear / SG-1000
        "sms": "master_system",
        "gg": "master_system",
        "sg": "master_system",
        // Sega Mega Drive / Genesis / 32X
        "md": "mega_drive",
        "gen": "mega_drive",
        "smd": "mega_drive",
        "32x": "mega_drive",
        // Sega Dreamcast
        "gdi": "dreamcast",
        "cdi": "dreamcast",
        // NEC PC Engine / SuperGrafx
        "pce": "pc_engine",
        "sgx": "pc_engine",
        // DOS
        "dosz": "dos",
    ]

    func getRunningCore(_ item: RetroRomFileItem) -> EmuCoreInfoItem? {
        guard let romPath = item.remoteOnly ? item.rawName : item.entryPath else { return nil }

        if let coreId = item.inheritedPreferCore, let core = core(coreId), core != .noneCore() {
            return core
        }

        let ext = (romPath as NSString).pathExtension.lowercased()
        return defaultCore(forExtension: ext)
    }

    func getRunningCore(_ url: URL) -> EmuCoreInfoItem? {
        let ext = url.pathExtension.lowercased()
        return defaultCore(forExtension: ext)
    }

    func defaultCore(forExtension ext: String) -> EmuCoreInfoItem? {
        let lowExt = ext.lowercased()

        // Tier 1: unambiguous extension -> platform -> user's preferred default core.
        if let platformId = Self.unambiguousPlatformByExtension[lowExt] {
            if let coreId = PlatformDefaultCorePreferences.resolvedDefaultCoreId(for: platformId),
               let core = self.core(coreId),
               core != .noneCore(),
               coreSupportsExtension(core, ext: lowExt) {
                return core
            }

            // If the platform's preferred core doesn't support this specific sub-extension
            // (e.g. `.sgb` when Gambatte is selected), pick a compatible core for that platform.
            if let extCores = extensionCores[lowExt], !extCores.isEmpty {
                let platformMatched = extCores.filter { $0.systemID == platformId }
                if let fallback = GameFreePlayQuota.preferredDefaultCore(in: platformMatched.isEmpty ? extCores : platformMatched) {
                    return fallback
                }
            }
        }

        let cores = getExtOpenCores(ext: lowExt)
        if lowExt == "mds" {
            // Preserve native MDS readers ahead of descriptor-conversion fallbacks.
            let nativeCores = cores.filter { core in
                coreSupportsExtension(core, ext: lowExt)
            }
            if !nativeCores.isEmpty {
                return GameFreePlayQuota.preferredDefaultCore(in: nativeCores)
            }
        }
        return GameFreePlayQuota.preferredDefaultCore(in: cores)
    }

    func coreSupportsExtension(_ core: EmuCoreInfoItem, ext: String) -> Bool {
        let lowExt = ext.lowercased()
        return (core.extensions ?? []).contains { $0.lowercased() == lowExt }
    }
}
