//
//  RetroRomLibraryDisplayPreferences.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/12.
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

enum IconDisplayPriority: String, Codable, CaseIterable {
    case snapshotFirst, coverFirst
}

enum CoverAspectRatio: String, Codable, CaseIterable {
    case square, portrait, landscape

    var ratio: CGFloat {
        switch self {
        case .square: return 1
        case .portrait: return 3.0 / 4
        case .landscape: return 4.0 / 3
        }
    }
}

enum GridColumnDensity: String, Codable, CaseIterable {
    case large, medium, compact
}

enum CoverCacheSizeLimit: String, Codable, CaseIterable {
    case mb512
    case gb1
    case gb2
    case gb4
    case unlimited

    var bytes: UInt64 {
        switch self {
        case .mb512:     return 512 * 1024 * 1024
        case .gb1:       return 1 * 1024 * 1024 * 1024
        case .gb2:       return 2 * 1024 * 1024 * 1024
        case .gb4:       return 4 * 1024 * 1024 * 1024
        case .unlimited: return 0
        }
    }
}

struct RetroRomRecentsDisplayConfig: Codable, Equatable {
    var iconPriority: IconDisplayPriority?
    var coverAspectRatio: CoverAspectRatio?
    var gridColumnDensity: GridColumnDensity?

    var isEmpty: Bool {
        iconPriority == nil && coverAspectRatio == nil && gridColumnDensity == nil
    }
}

@MainActor
final class RetroRomLibraryDisplayPreferences: ObservableObject {
    static let shared = RetroRomLibraryDisplayPreferences()

    private enum Key {
        static let priority = "library.iconPriority"
        static let showExtensions = "library.showExtensions"
        static let ratio = "library.coverAspectRatio"
        static let density = "library.gridColumnDensity"
        static let coverCacheSizeLimit = "library.coverCacheSizeLimit"
        static let recentsConfig = "library.recentsConfig"
    }

    nonisolated static var persistedCoverCacheSizeLimit: CoverCacheSizeLimit {
        UserDefaults.standard.string(forKey: Key.coverCacheSizeLimit)
            .flatMap(CoverCacheSizeLimit.init(rawValue:)) ?? .gb2
    }

    @Published var showExtensions: Bool {
        didSet { UserDefaults.standard.set(showExtensions, forKey: Key.showExtensions) }
    }

    @Published var iconPriority: IconDisplayPriority {
        didSet { UserDefaults.standard.set(iconPriority.rawValue, forKey: Key.priority) }
    }

    @Published var coverAspectRatio: CoverAspectRatio {
        didSet { UserDefaults.standard.set(coverAspectRatio.rawValue, forKey: Key.ratio) }
    }

    @Published var gridColumnDensity: GridColumnDensity {
        didSet { UserDefaults.standard.set(gridColumnDensity.rawValue, forKey: Key.density) }
    }

    @Published var coverCacheSizeLimit: CoverCacheSizeLimit {
        didSet {
            UserDefaults.standard.set(coverCacheSizeLimit.rawValue, forKey: Key.coverCacheSizeLimit)
            GameCoverService.shared.applyDiskCacheSizeLimit(coverCacheSizeLimit)
        }
    }

    @Published var recentsConfig: RetroRomRecentsDisplayConfig? {
        didSet {
            if let config = recentsConfig, !config.isEmpty,
               let data = try? JSONEncoder().encode(config) {
                UserDefaults.standard.set(data, forKey: Key.recentsConfig)
            } else {
                UserDefaults.standard.removeObject(forKey: Key.recentsConfig)
            }
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        showExtensions = defaults.bool(forKey: Key.showExtensions)
        iconPriority = defaults.string(forKey: Key.priority).flatMap(IconDisplayPriority.init(rawValue:)) ?? .coverFirst
        coverAspectRatio = defaults.string(forKey: Key.ratio).flatMap(CoverAspectRatio.init(rawValue:)) ?? .square
        gridColumnDensity = defaults.string(forKey: Key.density).flatMap(GridColumnDensity.init(rawValue:)) ?? .compact
        coverCacheSizeLimit = Self.persistedCoverCacheSizeLimit
        if let data = defaults.data(forKey: Key.recentsConfig),
           let decoded = try? JSONDecoder().decode(RetroRomRecentsDisplayConfig.self, from: data),
           !decoded.isEmpty {
            recentsConfig = decoded
        } else {
            recentsConfig = nil
        }
    }

    func effectiveIconPriority(for folder: RetroRomFolderItem?) -> IconDisplayPriority {
        folder?.displayConfig?.iconPriority ?? iconPriority
    }

    func effectiveAspectRatio(for folder: RetroRomFolderItem?) -> CoverAspectRatio {
        folder?.displayConfig?.coverAspectRatio ?? coverAspectRatio
    }

    func effectiveColumnDensity(for folder: RetroRomFolderItem?) -> GridColumnDensity {
        folder?.displayConfig?.gridColumnDensity ?? gridColumnDensity
    }

    static let defaultRecentsIconPriority: IconDisplayPriority = .snapshotFirst
    static let defaultRecentsAspectRatio: CoverAspectRatio = .landscape
    static let defaultRecentsColumnDensity: GridColumnDensity = .large

    func effectiveRecentsIconPriority() -> IconDisplayPriority {
        recentsConfig?.iconPriority ?? Self.defaultRecentsIconPriority
    }

    func effectiveRecentsAspectRatio() -> CoverAspectRatio {
        recentsConfig?.coverAspectRatio ?? Self.defaultRecentsAspectRatio
    }

    func effectiveRecentsColumnDensity() -> GridColumnDensity {
        recentsConfig?.gridColumnDensity ?? Self.defaultRecentsColumnDensity
    }
}
