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

    func getRunningCore(_ item: RetroRomFileItem) -> EmuCoreInfoItem? {
        guard let romPath = item.entryPath else { return nil }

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

    private func defaultCore(forExtension ext: String) -> EmuCoreInfoItem? {
        let cores = getExtOpenCores(ext: ext)
        if ext == "mds" {
            // Preserve native MDS readers ahead of descriptor-conversion fallbacks.
            let nativeCores = cores.filter { core in
                (core.extensions ?? []).contains { $0.lowercased() == ext }
            }
            if !nativeCores.isEmpty {
                return GameFreePlayQuota.preferredDefaultCore(in: nativeCores)
            }
        }
        return GameFreePlayQuota.preferredDefaultCore(in: cores)
    }
}
