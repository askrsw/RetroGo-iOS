//
//  FeaturedCoverPickerViewController.swift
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
import ObjcHelper

/// Both real games and sample entries use this gallery. Only real games
/// copy the selected artwork into the user's ROM-specific cover directory.
final class FeaturedCoverPickerViewController: UICollectionViewController {
    private let sections = SampleLibrary.shared.featuredSections
    private let item: RetroRomFileItem
    private let didSave: () -> Void
    private var selectedFeaturedID: String?
    private var saving = false

    init(item: RetroRomFileItem, didSave: @escaping () -> Void) {
        self.item = item
        self.didSave = didSave
        self.selectedFeaturedID = SampleLibrary.shared.selectedFeaturedGameID(for: item)
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let width = environment.container.effectiveContentSize.width
            let count = max(2, Int(width / 118))
            let side = floor((width - 32 - CGFloat(count - 1) * 10) / CGFloat(count))
            let size = NSCollectionLayoutSize(widthDimension: .absolute(side), heightDimension: .absolute(side))
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side)),
                repeatingSubitem: NSCollectionLayoutItem(layoutSize: size), count: count)
            group.interItemSpacing = .fixed(10)
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 10
            section.contentInsets = .init(top: 8, leading: 16, bottom: 16, trailing: 16)
            let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36))
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            section.boundarySupplementaryItems = [header]
            return section
        }
        super.init(collectionViewLayout: layout)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = Bundle.localizedString(forKey: "library_featured_covers")
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.register(Cell.self, forCellWithReuseIdentifier: "cover")
        collectionView.register(
            SectionHeader.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: "header"
        )
    }

    override func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].games.count
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 viewForSupplementaryElementOfKind kind: String,
                                 at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: "header",
            for: indexPath
        ) as! SectionHeader
        let section = sections[indexPath.section]
        header.configure(title: section.title.localized, count: section.games.count)
        return header
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "cover", for: indexPath) as! Cell
        let game = sections[indexPath.section].games[indexPath.item]
        cell.configure(game, isCurrent: game.id == selectedFeaturedID)
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard !saving else { return }
        Vibration.selection.vibrate()
        saving = true
        let game = sections[indexPath.section].games[indexPath.item]
        Task { [weak self] in
            let image = await SampleLibrary.shared.featuredImage(game.id)
            guard let self, self.navigationController?.topViewController === self else { return }
            defer { saving = false }
            let saved: Bool
            if let image {
                if item.isSample {
                    saved = SampleLibrary.shared.select(.featured(game.id), for: item)
                } else {
                    saved = await RetroRomCoverResolver.shared.saveCustomCover(image, for: item)
                }
            } else {
                saved = false
            }
            guard saved else {
                AppToastManager.shared.toast(Bundle.localizedString(forKey: "library_cover_save_failed"), context: .ui, level: .error)
                return
            }
            if item.isSample {
                AnalyticsService.shared.sampleLibrary(.editCover, target: .cover(.featured))
            } else {
                AnalyticsService.shared.coverEdit(.featuredCover)
            }
            selectedFeaturedID = game.id
            didSave()
            if navigationController?.topViewController === self { navigationController?.popViewController(animated: true) }
        }
    }

    private final class SectionHeader: UICollectionReusableView {
        private let titleLabel = UILabel()
        private let countLabel = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            titleLabel.font = .preferredFont(forTextStyle: .headline)
            titleLabel.adjustsFontForContentSizeCategory = true
            titleLabel.textColor = .label
            titleLabel.translatesAutoresizingMaskIntoConstraints = false

            countLabel.font = .preferredFont(forTextStyle: .footnote)
            countLabel.adjustsFontForContentSizeCategory = true
            countLabel.textColor = .secondaryLabel
            countLabel.setContentHuggingPriority(.required, for: .horizontal)
            countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            countLabel.translatesAutoresizingMaskIntoConstraints = false

            addSubview(titleLabel)
            addSubview(countLabel)
            NSLayoutConstraint.activate([
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
                titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 12),
                titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
                countLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 8),
                countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
                countLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func configure(title: String, count: Int) {
            titleLabel.text = title
            countLabel.text = "\(count)"
        }
    }

    private final class Cell: UICollectionViewCell {
        private let artwork = UIImageView()
        private let badgeView = UIImageView()
        private var task: Task<Void, Never>?
        private var isCurrent = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            artwork.frame = contentView.bounds
            artwork.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            artwork.backgroundColor = .secondarySystemGroupedBackground
            artwork.layer.cornerRadius = 10
            artwork.layer.cornerCurve = .continuous
            artwork.clipsToBounds = true
            artwork.contentMode = .scaleAspectFill
            contentView.addSubview(artwork)

            let badgeConfig = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
                .applying(UIImage.SymbolConfiguration(paletteColors: [.white, .systemBlue]))
            badgeView.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: badgeConfig)
            badgeView.translatesAutoresizingMaskIntoConstraints = false
            badgeView.layer.shadowColor = UIColor.black.cgColor
            badgeView.layer.shadowOpacity = 0.25
            badgeView.layer.shadowRadius = 3
            badgeView.layer.shadowOffset = CGSize(width: 0, height: 1)
            badgeView.isHidden = true
            contentView.addSubview(badgeView)
            NSLayoutConstraint.activate([
                badgeView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
                badgeView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            ])

            isAccessibilityElement = true
            accessibilityTraits = .button

            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: Cell, _) in
                cell.updateSelectionAppearance()
            }
            updateSelectionAppearance()
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func prepareForReuse() {
            super.prepareForReuse()
            task?.cancel()
            task = nil
            artwork.image = nil
            isCurrent = false
            updateSelectionAppearance()
            accessibilityTraits = .button
        }

        func configure(_ game: SampleLibrary.Game, isCurrent: Bool) {
            task?.cancel()
            artwork.image = nil
            self.isCurrent = isCurrent
            updateSelectionAppearance()
            accessibilityLabel = game.name.localized
            accessibilityTraits = isCurrent ? [.button, .selected] : .button
            let pixels = Int(ceil(max(bounds.width, 118) * traitCollection.displayScale))
            task = Task { [weak self] in
                let image = await SampleLibrary.shared.featuredImage(game.id, maxPixelSize: pixels)
                guard !Task.isCancelled else { return }
                self?.artwork.image = image
            }
        }

        private func updateSelectionAppearance() {
            if isCurrent {
                artwork.layer.borderWidth = 3
                artwork.layer.borderColor = UIColor.systemBlue.cgColor
                badgeView.isHidden = false
            } else {
                artwork.layer.borderWidth = 0.5
                artwork.layer.borderColor = UIColor.separator.withAlphaComponent(0.3).cgColor
                badgeView.isHidden = true
            }
        }
    }
}
