//
//  RetroRomGridLayoutCalculator.swift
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

import UIKit
import Combine

@MainActor
struct RetroRomGridLayoutCalculator {
    let columnCount: Int
    let itemSize: CGSize
    let spacing: CGFloat

    init(containerWidth: CGFloat,
         density: GridColumnDensity,
         aspectRatio: CoverAspectRatio,
         usesLargeCard: Bool = false) {
        let width = max(1, containerWidth)
        let phoneColumns: Int
        switch density {
        case .large: phoneColumns = 2
        case .medium: phoneColumns = 3
        case .compact: phoneColumns = 4
        }

        // Grow by one column at a time, keeping the same proportions as a 430pt phone.
        columnCount = width < 500 ? phoneColumns : Int((width * CGFloat(phoneColumns) / 430).rounded())
        spacing = min(24, width / 20)
        let itemWidth = (width - spacing * CGFloat(columnCount + 1)) / CGFloat(columnCount)
        let footerHeight = usesLargeCard ? RetroRomLargeCardIconViewCell.infoAreaHeight : RetroRomBaseIconViewCell.titleHeight
        itemSize = CGSize(width: itemWidth, height: itemWidth / aspectRatio.ratio + footerHeight)
    }

    static func usesLargeCard(for folder: RetroRomFolderItem? = nil) -> Bool {
        RetroRomLibraryDisplayPreferences.shared.effectiveColumnDensity(for: folder) == .large
    }

    static func usesLargeCardForRecents() -> Bool {
        RetroRomLibraryDisplayPreferences.shared.effectiveRecentsColumnDensity() == .large
    }

    static func section(in environment: NSCollectionLayoutEnvironment,
                        folder: RetroRomFolderItem? = nil,
                        aspectRatioOverride: CoverAspectRatio? = nil,
                        usesLargeCard: Bool? = nil) -> NSCollectionLayoutSection {
        let preferences = RetroRomLibraryDisplayPreferences.shared
        let density = preferences.effectiveColumnDensity(for: folder)
        let aspectRatio = aspectRatioOverride ?? preferences.effectiveAspectRatio(for: folder)
        let largeCard = usesLargeCard ?? (density == .large)
        return makeSection(in: environment, density: density, aspectRatio: aspectRatio, usesLargeCard: largeCard)
    }

    static func recentsSection(in environment: NSCollectionLayoutEnvironment,
                               aspectRatioOverride: CoverAspectRatio? = nil,
                               usesLargeCard: Bool? = nil) -> NSCollectionLayoutSection {
        let preferences = RetroRomLibraryDisplayPreferences.shared
        let density = preferences.effectiveRecentsColumnDensity()
        let aspectRatio = aspectRatioOverride ?? preferences.effectiveRecentsAspectRatio()
        let largeCard = usesLargeCard ?? (density == .large)
        return makeSection(in: environment, density: density, aspectRatio: aspectRatio, usesLargeCard: largeCard)
    }

    private static func makeSection(in environment: NSCollectionLayoutEnvironment,
                                    density: GridColumnDensity,
                                    aspectRatio: CoverAspectRatio,
                                    usesLargeCard: Bool) -> NSCollectionLayoutSection {
        let grid = Self(containerWidth: environment.container.effectiveContentSize.width,
                        density: density,
                        aspectRatio: aspectRatio,
                        usesLargeCard: usesLargeCard)
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
            widthDimension: .absolute(grid.itemSize.width), heightDimension: .fractionalHeight(1)))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                               heightDimension: .absolute(grid.itemSize.height)),
            repeatingSubitem: item, count: grid.columnCount)
        group.interItemSpacing = .fixed(grid.spacing)
        group.contentInsets = .init(top: 0, leading: grid.spacing, bottom: 0, trailing: grid.spacing)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = usesLargeCard ? 12 : 10
        return section
    }

    /// Recompute only when the effective grid changes. Defer until @Published has committed its value.
    static func observeChanges(for folder: RetroRomFolderItem? = nil,
                               onChange: @escaping () -> Void) -> AnyCancellable {
        let preferences = RetroRomLibraryDisplayPreferences.shared
        let config = folder?.$displayConfig.eraseToAnyPublisher()
            ?? Just<RetroRomFolderDisplayConfig?>(nil).eraseToAnyPublisher()
        return Publishers.CombineLatest3(preferences.$gridColumnDensity, preferences.$coverAspectRatio, config)
            .map { density, ratio, config in
                (config?.gridColumnDensity ?? density, config?.coverAspectRatio ?? ratio)
            }
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _ in onChange() }
    }

    static func observeRecentsChanges(onChange: @escaping () -> Void) -> AnyCancellable {
        let preferences = RetroRomLibraryDisplayPreferences.shared
        return Publishers.CombineLatest3(preferences.$gridColumnDensity, preferences.$coverAspectRatio, preferences.$recentsConfig)
            .map { density, ratio, config in
                (config?.gridColumnDensity ?? density, config?.coverAspectRatio ?? ratio)
            }
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _ in onChange() }
    }

    static func refresh(_ collectionView: UICollectionView) {
        collectionView.collectionViewLayout.invalidateLayout()
        if collectionView.window != nil, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                collectionView.layoutIfNeeded()
            }
        }
    }
}
