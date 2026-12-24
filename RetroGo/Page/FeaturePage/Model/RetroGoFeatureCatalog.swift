//
//  RetroGoFeatureCatalog.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/4.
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
import os

enum RetroGoFeatureCategory: String, Decodable, CaseIterable, Hashable {
    case controls
    case visuals
    case arcadeCheats = "arcade_cheats"
    case library

    var localizedTitle: String {
        let isZh = Bundle.currentSimpleLanguageKey() == "zh"
        switch self {
        case .controls: return isZh ? "操控与手感" : "Controls & Feel"
        case .visuals: return isZh ? "画面与体验" : "Visuals & Play"
        case .arcadeCheats: return isZh ? "街机与金手指" : "Arcade & Cheats"
        case .library: return isZh ? "游戏库管理" : "Library & Files"
        }
    }
}

struct RetroGoFeatureExample: Decodable, Hashable {
    let guideStep: Int?
    let image: [String: String]
    let caption: [String: String]?

    func localizedImageName(for languageKey: String = Bundle.currentSimpleLanguageKey()) -> String? {
        if let value = image[languageKey], !value.isEmpty {
            return value
        }
        if let fallback = image["en"], !fallback.isEmpty {
            return fallback
        }
        return image.values.first(where: { !$0.isEmpty })
    }

    func localizedCaption(for languageKey: String = Bundle.currentSimpleLanguageKey()) -> String? {
        guard let caption else { return nil }
        if let value = caption[languageKey], !value.isEmpty {
            return value
        }
        let fallback = caption["en"] ?? caption.values.first ?? ""
        return fallback.isEmpty ? nil : fallback
    }
}

struct RetroGoFeatureItem: Decodable, Hashable {
    let id: String
    let order: Int?
    let visualKey: String
    let featured: Bool
    let category: RetroGoFeatureCategory?
    let iconSymbol: String
    let accentHex: String
    let eyebrow: [String: String]?
    let shortTitle: [String: String]?
    let title: [String: String]
    let subtitle: [String: String]
    let detailHeadline: [String: String]
    let detailSummary: [String: String]
    let exampleHeight: Double?
    let examples: [RetroGoFeatureExample]?
    let steps: [String: [String]]
    let tips: [String: [String]]?
    let note: [String: String]?

    var resolvedExamples: [RetroGoFeatureExample] {
        examples ?? []
    }

    var resolvedCategory: RetroGoFeatureCategory {
        category ?? .controls
    }

    var localizedEyebrow: String? {
        guard let eyebrow else { return nil }
        let value = localizedText(from: eyebrow)
        return value.isEmpty ? nil : value
    }

    var localizedShortTitle: String {
        if let shortTitle {
            let value = localizedText(from: shortTitle)
            if !value.isEmpty { return value }
        }
        return localizedTitle
    }

    var localizedTitle: String {
        localizedText(from: title)
    }

    var localizedSubtitle: String {
        localizedText(from: subtitle)
    }

    var localizedDetailHeadline: String {
        localizedText(from: detailHeadline)
    }

    var localizedDetailSummary: String {
        localizedText(from: detailSummary)
    }

    var localizedSteps: [String] {
        let lang = Bundle.currentSimpleLanguageKey()
        if let list = steps[lang], !list.isEmpty {
            return list
        }
        return steps["en"] ?? steps.values.first ?? []
    }

    func localizedTips(for languageKey: String = Bundle.currentSimpleLanguageKey()) -> [String] {
        guard let tips else { return [] }
        if let list = tips[languageKey], !list.isEmpty {
            return list
        }
        return tips["en"] ?? tips.values.first ?? []
    }

    func localizedNote(for languageKey: String = Bundle.currentSimpleLanguageKey()) -> String? {
        guard let note else { return nil }
        if let value = note[languageKey], !value.isEmpty {
            return value
        }
        let fallback = note["en"] ?? note.values.first ?? ""
        return fallback.isEmpty ? nil : fallback
    }

    var accentColor: UIColor {
        UIColor(featureHex: accentHex) ?? .mainColor
    }

    private func localizedText(from map: [String: String]) -> String {
        let lang = Bundle.currentSimpleLanguageKey()
        if let value = map[lang], !value.isEmpty {
            return value
        }
        return map["en"] ?? map.values.first ?? ""
    }
}

enum RetroGoFeatureCatalog {
    /// Loads every per-feature JSON file under `Data/jsons/feature`, sorted by `(order, id)`.
    static func loadAll() -> [RetroGoFeatureItem] {
        let language = Bundle.currentSimpleLanguageKey()
        return bundledItems.filter { $0.title[language] != nil || $0.title["en"] != nil }
    }

    private static let bundledItems: [RetroGoFeatureItem] = {
        guard let urls = Bundle.main.urls(
            forResourcesWithExtension: "json",
            subdirectory: "Data/jsons/feature"
        ), !urls.isEmpty else {
            RetroGoLogger.general.error("No feature JSON files found in Data/jsons/feature")
            return []
        }

        let decoder = JSONDecoder()
        var items: [RetroGoFeatureItem] = []
        for url in urls {
            do {
                let data = try Data(contentsOf: url)
                let item = try decoder.decode(RetroGoFeatureItem.self, from: data)
                items.append(item)
            } catch {
                RetroGoLogger.general.error("Failed to decode feature JSON \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return items.sorted { lhs, rhs in
            let lo = lhs.order ?? Int.max
            let ro = rhs.order ?? Int.max
            if lo != ro { return lo < ro }
            return lhs.id < rhs.id
        }
    }()
}

private extension UIColor {
    convenience init?(featureHex: String) {
        let cleaned = featureHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
        let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
        let b = CGFloat(value & 0x0000FF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}
