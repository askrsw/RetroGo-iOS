//
//  RetroGoFeaturesViewController.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/3.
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
import SwiftUI
import ObjcHelper
import RACoordinator

final class RetroGoFeaturesViewController: UIViewController, UICollectionViewDelegate {
    private enum Section: Hashable {
        case scenariosHeader
        case scenarios
        case coresHeader
        case cores
        case coresFooter
    }

    private enum Item: Hashable {
        case scenariosHeader
        case scenario(String)
        case sectionHeader(String)
        case core(String)
        case sectionFooter(String)
    }

    private enum GridMetrics {
        static let sectionHorizontalInset: CGFloat = 20
        static let cardHorizontalPadding: CGFloat = 12
        static let cardVerticalPadding: CGFloat = 16
        static let columnSpacing: CGFloat = 12
        static let rowSpacing: CGFloat = 16
        static let minCellWidth: CGFloat = 80
        static let minColumns: Int = 4
    }

    private static let sectionBackgroundKind = "features.section.background"
    private static let coreDisplayOrder: [String] = [
        // Row 1: flagship handhelds & consoles
        "fceumm",
        "mgba",
        "melondsds",
        "ppsspp",
        // Row 2: classic consoles, arcade & Game Boy
        "pcsx-rearmed",
        "mesen-s",
        "mame",
        "gambatte",
        // Row 3: 3D & Sega classics
        "mupen64plus-next",
        "clownmdemu",
        "flycast",
        "mednafen-saturn",
        // Row 4: popular alternate cores
        "mesen",
        "nestopia",
        "vbam",
        "mednafen-psx",
        // Row 5: alternate handheld/Saturn, 8-bit Sega & DOS
        "gearboy",
        "yabause",
        "gearsystem",
        "dosbox-pure",
        // Row 6: NEC family
        "mednafen-pce",
        "mednafen-pce-fast",
        "mednafen-supergrafx",
        "mednafen-pcfx",
    ]
    private static let coreDisplayRank: [String: Int] = Dictionary(
        uniqueKeysWithValues: coreDisplayOrder.enumerated().map { ($0.element, $0.offset) }
    )
    private typealias Source = UICollectionViewDiffableDataSource<Section, Item>

    private var allFeatures: [RetroGoFeatureItem] = []
    private var featuredItems: [RetroGoFeatureItem] = []
    private var cores: [EmuCoreInfoItem] = []
    private let playbackCoordinator = RetroGoFeaturePlaybackCoordinator()
    private var isPageVisible: Bool = false
    private var isAppActive: Bool = true
    private var isCarouselVisibleVertically: Bool = true
    private var focusedScenarioID: String?
    private let collection = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewLayout())
    private let loadingLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var loading = UIStackView(arrangedSubviews: [spinner, loadingLabel])

    private lazy var source: Source = {
        let scenariosHeaderRegistration = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            self?.configureScenariosHeaderCell(cell)
        }
        let scenarioCardRegistration = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            self?.configureScenarioCardCell(cell, item: item)
        }
        let coreRegistration = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            self?.configureCoreCell(cell, item: item)
        }
        let textRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            self?.configureSectionTextCell(cell, item: item)
        }
        return Source(collectionView: collection) { collection, index, item in
            switch item {
            case .scenariosHeader:
                return collection.dequeueConfiguredReusableCell(using: scenariosHeaderRegistration, for: index, item: item)
            case .scenario:
                return collection.dequeueConfiguredReusableCell(using: scenarioCardRegistration, for: index, item: item)
            case .core:
                return collection.dequeueConfiguredReusableCell(using: coreRegistration, for: index, item: item)
            case .sectionHeader, .sectionFooter:
                return collection.dequeueConfiguredReusableCell(using: textRegistration, for: index, item: item)
            }
        }
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .always
        view.backgroundColor = .systemGroupedBackground
        collection.backgroundColor = .systemGroupedBackground
        collection.delegate = self
        collection.frame = view.bounds
        collection.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(collection)
        _ = source
        collection.setCollectionViewLayout(makeLayout(), animated: false)

        loading.axis = .vertical
        loading.spacing = 16
        loading.alignment = .center
        loading.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loading)
        NSLayoutConstraint.activate([
            loading.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loading.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 100)
        ])

        isAppActive = UIApplication.shared.applicationState == .active
        NotificationCenter.default.addObserver(self, selector: #selector(refreshIfVisible), name: .languageChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshIfVisible), name: .RetroArchXReady, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        isPageVisible = true
        refresh()
        updateCarouselPlaybackState()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isPageVisible = true
        updateVerticalCarouselVisibility()
        updateCarouselPlaybackState()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isPageVisible = false
        updateCarouselPlaybackState()
    }

    @objc private func appWillResignActive() {
        isAppActive = false
        updateCarouselPlaybackState()
    }

    @objc private func appDidBecomeActive() {
        isAppActive = true
        updateVerticalCarouselVisibility()
        updateCarouselPlaybackState()
    }

    @objc private func refreshIfVisible() {
        if viewIfLoaded?.window != nil { refresh() }
    }

    private func refresh() {
        navigationItem.title = Bundle.localizedString(forKey: "features_main_title")
        loadingLabel.text = Bundle.localizedString(forKey: "features_loading")
        let ready = RetroArchX.shared().initialized
        collection.isHidden = !ready
        loading.isHidden = ready
        if ready { spinner.stopAnimating() } else { spinner.startAnimating() }
        guard ready else { return }
        if allFeatures.isEmpty {
            allFeatures = RetroGoFeatureCatalog.loadAll()
            featuredItems = allFeatures.filter(\.featured)
        }
        if cores.isEmpty {
            cores = Self.sortedCoresForDisplay(RetroRomCoreManager.shared.allCores)
        }
        applySnapshot()
    }

    private static func sortedCoresForDisplay(_ items: [EmuCoreInfoItem]) -> [EmuCoreInfoItem] {
        items.enumerated().sorted { lhs, rhs in
            let leftRank = coreDisplayRank[lhs.element.coreId] ?? Int.max
            let rightRank = coreDisplayRank[rhs.element.coreId] ?? Int.max
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !featuredItems.isEmpty {
            snapshot.appendSections([.scenariosHeader, .scenarios])
            snapshot.appendItems([.scenariosHeader], toSection: .scenariosHeader)
            snapshot.appendItems(featuredItems.map { .scenario($0.id) }, toSection: .scenarios)
        }
        if !cores.isEmpty {
            snapshot.appendSections([.coresHeader, .cores, .coresFooter])
            snapshot.appendItems([.sectionHeader("cores")], toSection: .coresHeader)
            snapshot.appendItems(cores.map { .core($0.coreId) }, toSection: .cores)
            snapshot.appendItems([.sectionFooter("cores")], toSection: .coresFooter)
        }
        source.applySnapshotUsingReloadData(snapshot)
        updateCarouselPlaybackState()
    }

    private func makeLayout() -> UICollectionViewLayout {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = self.source.sectionIdentifier(for: index) else { return nil }
            switch section {
            case .scenariosHeader:
                return Self.makeSectionTextSection(top: 12, bottom: 8)
            case .scenarios:
                return self.makeScenariosCarouselSection(environment: environment)
            case .coresHeader:
                return Self.makeSectionTextSection(top: 32, bottom: 8)
            case .cores:
                return Self.makeCoresGridSection(environment: environment)
            case .coresFooter:
                return Self.makeSectionTextSection(top: 8, bottom: 16)
            }
        }
        layout.register(FeatureSectionBackgroundView.self, forDecorationViewOfKind: Self.sectionBackgroundKind)
        return layout
    }

    private func makeScenariosCarouselSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let inset = GridMetrics.sectionHorizontalInset
        let availableWidth = max(1, environment.container.effectiveContentSize.width - inset * 2)
        // Use full card width when only 1 featured item exists; switch to peek width (82%) for 2+ items.
        let cardWidth: CGFloat = featuredItems.count <= 1
            ? availableWidth
            : min(340, floor(availableWidth * 0.82))
        let cardHeight = RetroGoFeatureCardView.cardHeight

        let itemSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0),
            heightDimension: .fractionalHeight(1.0)
        )
        let item = NSCollectionLayoutItem(layoutSize: itemSize)

        let groupSize = NSCollectionLayoutSize(
            widthDimension: .absolute(cardWidth),
            heightDimension: .absolute(cardHeight)
        )
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])

        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .groupPaging
        section.interGroupSpacing = 12
        section.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: inset, bottom: 8, trailing: inset)
        section.contentInsetsReference = .safeArea
        section.visibleItemsInvalidationHandler = { [weak self] visibleItems, scrollOffset, env in
            self?.handleCarouselVisibleItems(
                visibleItems,
                scrollOffset: scrollOffset,
                containerWidth: env.container.effectiveContentSize.width
            )
        }
        return section
    }

    private static func makeSectionTextSection(top: CGFloat, bottom: CGFloat) -> NSCollectionLayoutSection {
        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(24))
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(24))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(
            top: top,
            leading: GridMetrics.sectionHorizontalInset,
            bottom: bottom,
            trailing: GridMetrics.sectionHorizontalInset
        )
        section.contentInsetsReference = .safeArea
        return section
    }

    private static func makeCoresGridSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let sectionInset = GridMetrics.sectionHorizontalInset
        let cardPadding = GridMetrics.cardHorizontalPadding
        let columnSpacing = GridMetrics.columnSpacing
        let availableWidth = max(1, environment.container.effectiveContentSize.width - (sectionInset + cardPadding) * 2)
        let columns = max(
            GridMetrics.minColumns,
            Int(floor((availableWidth + columnSpacing) / (GridMetrics.minCellWidth + columnSpacing)))
        )

        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: environment.traitCollection)
        let rowHeight = RetroGoFeatureCoreGridCell.iconSide
            + RetroGoFeatureCoreGridCell.iconTitleSpacing
            + ceil(captionFont.lineHeight * 2)
            + 4

        let itemSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
            heightDimension: .absolute(rowHeight)
        )
        let item = NSCollectionLayoutItem(layoutSize: itemSize)

        let groupSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0),
            heightDimension: .absolute(rowHeight)
        )
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(columnSpacing)
        group.contentInsets = NSDirectionalEdgeInsets(
            top: 0,
            leading: cardPadding,
            bottom: 0,
            trailing: cardPadding
        )

        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = GridMetrics.rowSpacing
        section.contentInsets = NSDirectionalEdgeInsets(
            top: GridMetrics.cardVerticalPadding,
            leading: sectionInset,
            bottom: GridMetrics.cardVerticalPadding,
            trailing: sectionInset
        )
        section.contentInsetsReference = .safeArea

        let background = NSCollectionLayoutDecorationItem.background(elementKind: sectionBackgroundKind)
        background.contentInsets = NSDirectionalEdgeInsets(
            top: 0,
            leading: sectionInset,
            bottom: 0,
            trailing: sectionInset
        )
        section.decorationItems = [background]
        return section
    }

    private func configureScenariosHeaderCell(_ cell: UICollectionViewCell) {
        let title = Bundle.localizedString(forKey: "features_section_highlights")
        let allTitle = String(format: Bundle.localizedString(forKey: "features_all_count_format"), allFeatures.count)
        cell.backgroundConfiguration = .clear()
        cell.contentConfiguration = UIHostingConfiguration {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                Spacer()
                Button { [weak self] in
                    self?.openAllFeatures()
                } label: {
                    HStack(spacing: 3) {
                        Text(allTitle)
                            .font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color(uiColor: .mainColor))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
        }.margins(.all, 0)
    }

    private func configureScenarioCardCell(_ cell: UICollectionViewCell, item: Item) {
        guard case .scenario(let featureID) = item, let feature = feature(for: featureID) else { return }
        let languageKey = Bundle.currentSimpleLanguageKey()
        let coordinator = playbackCoordinator
        cell.backgroundConfiguration = .clear()
        cell.contentConfiguration = UIHostingConfiguration {
            RetroGoFeatureCardView(item: feature, languageKey: languageKey, playbackCoordinator: coordinator)
        }.margins(.all, 0)
    }

    private func configureCoreCell(_ cell: UICollectionViewCell, item: Item) {
        guard case .core(let coreID) = item, let core = core(for: coreID) else { return }
        cell.backgroundConfiguration = .clear()
        cell.contentConfiguration = UIHostingConfiguration {
            RetroGoFeatureCoreGridCell(core: core)
        }.margins(.all, 0)
    }

    private func configureSectionTextCell(_ cell: UICollectionViewListCell, item: Item) {
        cell.backgroundConfiguration = .clear()
        switch item {
        case .sectionHeader:
            var content = UIListContentConfiguration.prominentInsetGroupedHeader()
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
            content.text = Bundle.localizedString(forKey: "features_section_builtin_cores")
            cell.contentConfiguration = content
            cell.accessibilityTraits = .header
        case .sectionFooter:
            var content = UIListContentConfiguration.groupedFooter()
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
            content.text = coreCountText(for: cores.count)
            cell.contentConfiguration = content
            cell.accessibilityTraits = .staticText
        case .scenariosHeader, .scenario, .core:
            break
        }
    }

    private func feature(for featureID: String) -> RetroGoFeatureItem? {
        allFeatures.first { $0.id == featureID }
    }

    private func core(for coreID: String) -> EmuCoreInfoItem? {
        cores.first { $0.coreId == coreID }
    }

    private func openAllFeatures() {
        Vibration.selection.vibrate()
        let controller = RetroGoFeatureListViewController(features: allFeatures)
        navigationController?.pushViewController(controller, animated: true)
    }

    private func coreCountText(for count: Int) -> String {
        if count == 1 {
            return Bundle.localizedString(forKey: "features_core_count_one")
        }
        return String(format: Bundle.localizedString(forKey: "features_core_count_format"), count)
    }

    private func handleCarouselVisibleItems(
        _ visibleItems: [any NSCollectionLayoutVisibleItem],
        scrollOffset: CGPoint,
        containerWidth: CGFloat
    ) {
        let minX = scrollOffset.x
        let maxX = minX + max(1, containerWidth)
        var bestID: String?
        var bestOverlap: CGFloat = 0

        for visibleItem in visibleItems where visibleItem.representedElementCategory == .cell {
            let idx = visibleItem.indexPath.item
            guard idx >= 0, idx < featuredItems.count else { continue }
            let overlap = max(0, min(visibleItem.frame.maxX, maxX) - max(visibleItem.frame.minX, minX))
            if overlap > bestOverlap {
                bestOverlap = overlap
                bestID = featuredItems[idx].id
            }
        }

        if let bestID, focusedScenarioID != bestID {
            focusedScenarioID = bestID
            updateCarouselPlaybackState()
        }
    }

    private func updateVerticalCarouselVisibility() {
        guard collection.bounds.height > 0 else { return }
        guard !featuredItems.isEmpty, let scenariosSectionIndex = source.snapshot().indexOfSection(.scenarios) else {
            if isCarouselVisibleVertically {
                isCarouselVisibleVertically = false
                updateCarouselPlaybackState()
            }
            return
        }

        let firstIndexPath = IndexPath(item: 0, section: scenariosSectionIndex)
        guard let attr = collection.layoutAttributesForItem(at: firstIndexPath) else { return }

        let visibleMinY = collection.contentOffset.y + collection.adjustedContentInset.top
        let visibleMaxY = collection.contentOffset.y + collection.bounds.height - collection.adjustedContentInset.bottom
        let overlap = min(attr.frame.maxY, visibleMaxY) - max(attr.frame.minY, visibleMinY)
        let visible = overlap >= RetroGoFeatureCardView.visualHeight * 0.25

        if isCarouselVisibleVertically != visible {
            isCarouselVisibleVertically = visible
            updateCarouselPlaybackState()
        }
    }

    private func updateCarouselPlaybackState() {
        let targetID: String?
        if isPageVisible && isAppActive && isCarouselVisibleVertically && !collection.isHidden {
            targetID = focusedScenarioID ?? featuredItems.first?.id
        } else {
            targetID = nil
        }
        if playbackCoordinator.activeFeatureID != targetID {
            playbackCoordinator.activeFeatureID = targetID
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateVerticalCarouselVisibility()
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch source.itemIdentifier(for: indexPath) {
        case .core, .scenario: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch source.itemIdentifier(for: indexPath) {
        case .core, .scenario: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = source.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .scenario(let featureID):
            guard let feature = feature(for: featureID) else { return }
            Vibration.selection.vibrate()
            let controller = RetroGoFeatureDetailViewController(feature: feature)
            navigationController?.pushViewController(controller, animated: true)
        case .core(let coreID):
            guard let core = core(for: coreID) else { return }
            Vibration.selection.vibrate()
            let controller = RetroRomCoreInfoViewController(coreInfoItem: core, showCloseButton: false, interactive: true)
            navigationController?.pushViewController(controller, animated: true)
        default:
            break
        }
    }
}

private final class FeatureSectionBackgroundView: UICollectionReusableView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
