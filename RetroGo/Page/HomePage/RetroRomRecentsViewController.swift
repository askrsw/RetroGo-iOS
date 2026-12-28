//
//  RetroRomRecentsViewController.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/10.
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
import SnapKit
import Combine
import ObjcHelper
import RACoordinator
import os

// MARK: - Time bucket

private enum RetroRomRecentBucket: Int, CaseIterable, Hashable {
    case today = 0
    case yesterday = 1
    case last7Days = 2
    case last30Days = 3
    case earlier = 4

    var localizedTitle: String {
        switch self {
        case .today:      return Bundle.localizedString(forKey: "recents_section_today")
        case .yesterday:  return Bundle.localizedString(forKey: "recents_section_yesterday")
        case .last7Days:  return Bundle.localizedString(forKey: "recents_section_last_7_days")
        case .last30Days: return Bundle.localizedString(forKey: "recents_section_last_30_days")
        case .earlier:    return Bundle.localizedString(forKey: "recents_section_earlier")
        }
    }

    static func bucket(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> RetroRomRecentBucket {
        if calendar.isDateInToday(date) {
            return .today
        }
        if calendar.isDateInYesterday(date) {
            return .yesterday
        }
        let startOfToday = calendar.startOfDay(for: now)
        let startOfDate  = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: startOfDate, to: startOfToday).day ?? 0
        if days <= 7 {
            return .last7Days
        }
        if days <= 30 {
            return .last30Days
        }
        return .earlier
    }
}

// MARK: - Section header

private final class RetroRomRecentsSectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "RetroRomRecentsSectionHeaderView"

    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground
        titleLabel.font = .boldSystemFont(ofSize: 18)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        addSubview(titleLabel)
        titleLabel.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(16)
            make.trailing.equalToSuperview().inset(16)
            make.top.equalToSuperview().offset(12)
            make.bottom.equalToSuperview().inset(6)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String) {
        titleLabel.text = title
    }
}

// MARK: - Empty state view

private final class RetroRomRecentsEmptyView: UIView {
    var onGoToLibrary: (() -> Void)?

    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
        applyLocalizedTexts()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyLocalizedTexts() {
        titleLabel.text = Bundle.localizedString(forKey: "recents_empty_title")
        subtitleLabel.text = Bundle.localizedString(forKey: "recents_empty_subtitle")
        var config = actionButton.configuration ?? .filled()
        config.title = Bundle.localizedString(forKey: "recents_empty_go_library")
        actionButton.configuration = config
    }

    private func setupUI() {
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 44, weight: .regular)
        iconView.image = UIImage(systemName: "clock", withConfiguration: symbolConfig)
        iconView.tintColor = .tertiaryLabel
        iconView.contentMode = .scaleAspectFit

        titleLabel.font = .preferredFont(forTextStyle: .title3)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0

        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 0

        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = .mainColor
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        actionButton.configuration = config
        actionButton.addTarget(self, action: #selector(handleActionTap), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, subtitleLabel, actionButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.setCustomSpacing(16, after: iconView)
        stack.setCustomSpacing(20, after: subtitleLabel)

        addSubview(stack)
        stack.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.centerY.equalToSuperview().offset(-60)
            make.top.greaterThanOrEqualToSuperview().offset(12)
            make.leading.greaterThanOrEqualToSuperview().offset(32)
            make.trailing.lessThanOrEqualToSuperview().inset(32)
        }
    }

    @objc
    private func handleActionTap() {
        Vibration.selection.vibrate()
        onGoToLibrary?()
    }
}

// MARK: - RetroRomRecentsViewController

/// Files-app-style "Recents" tab showing recently played ROMs grouped by
/// recency bucket (Today / Yesterday / Last 7 Days / Last 30 Days / Earlier).
/// Shares `RetroRomFolderPageState.shared.viewLayout` (icon vs list) with the
/// Library tab, matching iOS Files behavior.
final class RetroRomRecentsViewController: UIViewController {

    private typealias DataSource = UICollectionViewDiffableDataSource<RetroRomRecentBucket, String>
    private typealias Snapshot   = NSDiffableDataSourceSnapshot<RetroRomRecentBucket, String>

    // MARK: - State

    private var itemsByKey: [String: RetroRomFileItem] = [:]
    private var remoteBadgeStates: [String: RemoteGameCacheBadgeState] = [:]
    private var bucketedKeys: [(RetroRomRecentBucket, [String])] = []
    private var viewLayout: RetroRomViewLayout = RetroRomFolderPageState.shared.viewLayout
    private var isUsingLargeCard: Bool = RetroRomGridLayoutCalculator.usesLargeCardForRecents()
    private var cancellables = Set<AnyCancellable>()
    private var needsReloadOnAppear = false
    private var isDetectingCoreForLaunch = false

    // MARK: - Views

    private var collectionView: UICollectionView!
    private var dataSource: DataSource!
    private var configBarButton: UIBarButtonItem?
    private let emptyView = RetroRomRecentsEmptyView()

    // MARK: - Lifecycle

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.title = Bundle.localizedString(forKey: "tab_recents")

        setupNavigationBarButtons()
        setupCollectionView()
        setupEmptyView()
        observeStateChanges()
        observeNotifications()
        reloadData(animated: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let shouldReloadAll = needsReloadOnAppear
        needsReloadOnAppear = false
        // Refresh thumbnails / play-time / sort-driven subtitles after returning
        // from gameplay or from Library sort-type changes.
        reloadData(animated: false, reloadAll: shouldReloadAll)
    }

    /// Smoothly scrolls back to the top (re-expanding the large title) if scrolled down.
    /// Returns `true` when scrolling was actually triggered.
    @discardableResult
    func scrollToTop(animated: Bool = true) -> Bool {
        guard isViewLoaded, let collectionView else { return false }
        let topY = -collectionView.adjustedContentInset.top
        guard collectionView.contentOffset.y > topY + 1 else { return false }
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: topY), animated: animated)
        return true
    }
}

// MARK: - Setup

private extension RetroRomRecentsViewController {

    func setupNavigationBarButtons() {
        let button = UIBarButtonItem(
            image: UIImage(systemName: "slider.horizontal.3"),
            menu: makeConfigMenu()
        )
        configBarButton = button
        #if DEBUG
        if AppConfig.isDebugToolsEnabled {
            let debugButton = UIBarButtonItem(
                image: UIImage(systemName: "dice"),
                style: .plain,
                target: self,
                action: #selector(handleDebugRandomizeRecents)
            )
            navigationItem.rightBarButtonItems = [button, debugButton]
            return
        }
        #endif
        navigationItem.rightBarButtonItem = button
    }

    func makeConfigMenu() -> UIMenu {
        let current = RetroRomFolderPageState.shared.viewLayout

        let iconAction = UIAction(
            title: Bundle.localizedString(forKey: "homepage_config_icon"),
            image: UIImage(systemName: "square.grid.2x2"),
            state: current == .icon ? .on : .off
        ) { _ in
            Vibration.selection.vibrate()
            guard current != .icon else { return }
            RetroRomFolderPageState.shared.viewLayout = .icon
            AnalyticsService.shared.appearance(.recents, .displayMode, .icon)
        }

        let listAction = UIAction(
            title: Bundle.localizedString(forKey: "homepage_config_list"),
            image: UIImage(systemName: "list.bullet"),
            state: current == .list ? .on : .off
        ) { _ in
            Vibration.selection.vibrate()
            guard current != .list else { return }
            RetroRomFolderPageState.shared.viewLayout = .list
            AnalyticsService.shared.appearance(.recents, .displayMode, .list)
        }

        let layoutMenu = UIMenu(options: .displayInline, children: [iconAction, listAction])
        var children: [UIMenuElement] = [layoutMenu]
        if current == .icon {
            let appearanceAction = UIAction(
                title: Bundle.localizedString(forKey: "library_display_options"),
                image: UIImage(systemName: "rectangle.3.group")
            ) { [weak self] _ in
                Vibration.selection.vibrate()
                let controller = RetroRomLibraryAppearanceViewController(scope: .recents)
                self?.present(controller.makeSheet(), animated: true)
            }
            children.append(appearanceAction)
        }
        return UIMenu(title: "", children: children)
    }

    func refreshConfigMenu() {
        configBarButton?.menu = makeConfigMenu()
    }

    func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout(for: viewLayout))
        collectionView.backgroundColor = .systemBackground
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self

        collectionView.register(RetroRomFileIconViewCell.self, forCellWithReuseIdentifier: "RetroRomFileIconViewCell")
        collectionView.register(RetroRomLargeCardIconViewCell.self, forCellWithReuseIdentifier: RetroRomLargeCardIconViewCell.reuseIdentifier)
        collectionView.register(RetroRomFileListViewCell.self, forCellWithReuseIdentifier: "RetroRomFileListViewCell")
        collectionView.register(
            RetroRomRecentsSectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: RetroRomRecentsSectionHeaderView.reuseIdentifier
        )

        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        dataSource = DataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, key in
            guard let self else { return nil }
            let item = self.itemsByKey[key]
            let badgeState: RemoteGameCacheBadgeState = (item?.remoteOnly == true)
                ? (self.remoteBadgeStates[key] ?? .uncached)
                : .none
            switch self.viewLayout {
            case .icon:
                if self.isUsingLargeCard {
                    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RetroRomLargeCardIconViewCell.reuseIdentifier, for: indexPath) as! RetroRomLargeCardIconViewCell
                    cell.useRecentsDisplayConfig = true
                    cell.item = item
                    cell.remoteBadgeState = badgeState
                    return cell
                }
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "RetroRomFileIconViewCell", for: indexPath) as! RetroRomFileIconViewCell
                cell.useRecentsDisplayConfig = true
                cell.item = item
                cell.remoteBadgeState = badgeState
                return cell
            case .list:
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "RetroRomFileListViewCell", for: indexPath) as! RetroRomFileListViewCell
                cell.useRecentsDisplayConfig = true
                cell.item = item
                cell.remoteBadgeState = badgeState
                return cell
            }
        }

        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard kind == UICollectionView.elementKindSectionHeader,
                  let self,
                  let bucket = self.dataSource.sectionIdentifier(for: indexPath.section) else {
                return nil
            }
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: RetroRomRecentsSectionHeaderView.reuseIdentifier,
                for: indexPath
            ) as! RetroRomRecentsSectionHeaderView
            header.configure(title: bucket.localizedTitle)
            return header
        }
    }

    func setupEmptyView() {
        emptyView.isHidden = true
        emptyView.onGoToLibrary = { [weak self] in
            (self?.tabBarController as? RetroGoTabBarController)?.selectLibraryTab()
        }
        view.addSubview(emptyView)
        emptyView.snp.makeConstraints { make in
            make.edges.equalTo(view.safeAreaLayoutGuide)
        }
    }

    func makeLayout(for layout: RetroRomViewLayout) -> UICollectionViewLayout {
        switch layout {
        case .icon:
            return makeIconLayout()
        case .list:
            return makeListLayout()
        }
    }

    func makeIconLayout() -> UICollectionViewCompositionalLayout {
        return UICollectionViewCompositionalLayout { _, environment in
            let section = RetroRomGridLayoutCalculator.recentsSection(in: environment)
            section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 16, trailing: 0)

            let headerSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(40)
            )
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            header.zIndex = 2
            header.pinToVisibleBounds = true
            section.boundarySupplementaryItems = [header]

            return section
        }
    }

    func makeListLayout() -> UICollectionViewCompositionalLayout {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = true
        config.backgroundColor = .systemBackground
        config.headerMode = .supplementary
        return UICollectionViewCompositionalLayout.list(using: config)
    }
}

// MARK: - State & Notifications

private extension RetroRomRecentsViewController {

    func observeStateChanges() {
        let state = RetroRomFolderPageState.shared

        RetroRomGridLayoutCalculator.observeRecentsChanges { [weak self] in
            guard let self else { return }
            let newLargeCard = RetroRomGridLayoutCalculator.usesLargeCardForRecents()
            let largeCardChanged = newLargeCard != self.isUsingLargeCard
            self.isUsingLargeCard = newLargeCard
            guard self.viewLayout == .icon else { return }
            if largeCardChanged {
                self.applySnapshot(animated: false, reloadAllItems: true)
            }
            RetroRomGridLayoutCalculator.refresh(self.collectionView)
        }
        .store(in: &cancellables)

        state.$viewLayout
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newLayout in
                guard let self else { return }
                self.viewLayout = newLayout
                self.refreshConfigMenu()
                self.collectionView.setCollectionViewLayout(self.makeLayout(for: newLayout), animated: false)
                self.applySnapshot(animated: false, reloadAllItems: true)
            }
            .store(in: &cancellables)

        state.$sortType
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                // Recents always stays ordered by `lastPlayAt`, but cells read
                // `sortType` to choose their subtitle (added date / last play /
                // play time). Refresh all items so visible cells stay in sync.
                if self.view.window != nil {
                    self.applySnapshot(animated: false, reloadAllItems: true)
                } else {
                    self.needsReloadOnAppear = true
                }
            }
            .store(in: &cancellables)
    }

    func observeNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleDataChanged), name: .fileLastPlayAtChanged, object: nil)
        nc.addObserver(self, selector: #selector(handleDataChanged), name: .romCountChanged, object: nil)
        nc.addObserver(self, selector: #selector(handleDataChanged), name: .fileCoreAssigned, object: nil)
        nc.addObserver(self, selector: #selector(handleDataChanged), name: .fileTagFileChanged, object: nil)
        nc.addObserver(self, selector: #selector(handleDataChanged), name: .fileTagColorChanged, object: nil)
        nc.addObserver(self, selector: #selector(handleDataChanged), name: .fileTagDeleted, object: nil)
        nc.addObserver(self, selector: #selector(handleDataChanged), name: RemoteGameDownloads.activityChanged, object: nil)
        nc.addObserver(self, selector: #selector(handleLanguageChanged), name: .languageChanged, object: nil)
    }

    @objc
    func handleDataChanged() {
        if view.window != nil {
            reloadData(animated: true)
        } else {
            needsReloadOnAppear = true
        }
    }

    @objc
    func handleLanguageChanged() {
        navigationItem.title = Bundle.localizedString(forKey: "tab_recents")
        refreshConfigMenu()
        emptyView.applyLocalizedTexts()
        reloadData(animated: false, reloadAll: true)
    }

    #if DEBUG
    @objc
    func handleDebugRandomizeRecents() {
        Vibration.selection.vibrate()
        let keys = RetroRomPersistence.shared.getAllRomFileKeys().shuffled()
        guard !keys.isEmpty else { return }

        let now = Date()
        let calendar = Calendar.current
        let assignCount = keys.count / 2

        for (index, key) in keys.enumerated() {
            guard let item = RetroRomFileManager.shared.fileItem(key: key) else { continue }
            if index < assignCount {
                let randomDate = Self.makeRandomRecentDate(now: now, calendar: calendar)
                item.debugSetLastPlayAt(randomDate)
            } else {
                item.debugSetLastPlayAt(nil)
            }
        }
        reloadData(animated: true)
    }

    /// Generates a random date evenly distributed across all 5 recency buckets
    /// (today, yesterday, last 7 days, last 30 days, earlier).
    private static func makeRandomRecentDate(now: Date, calendar: Calendar) -> Date {
        let bucket = RetroRomRecentBucket.allCases.randomElement() ?? .today
        let daysAgo: Int
        switch bucket {
        case .today:
            return now.addingTimeInterval(-TimeInterval.random(in: 0...(6 * 3600)))
        case .yesterday:
            daysAgo = 1
        case .last7Days:
            daysAgo = Int.random(in: 2...7)
        case .last30Days:
            daysAgo = Int.random(in: 8...30)
        case .earlier:
            daysAgo = Int.random(in: 31...365)
        }
        let base = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
        return base.addingTimeInterval(-TimeInterval.random(in: 0...(12 * 3600)))
    }
    #endif
}

// MARK: - Data loading

private extension RetroRomRecentsViewController {

    func reloadData(animated: Bool, reloadAll: Bool = false) {
        let recentItems = RetroRomFileManager.shared.recentFileItems()
        itemsByKey = Dictionary(uniqueKeysWithValues: recentItems.map { ($0.key, $0) })

        let remoteKeys = recentItems.filter(\.remoteOnly).map(\.key)
        let newBadgeStates = RetroRomPersistence.remoteCacheStates(for: remoteKeys)

        let now = Date()
        let calendar = Calendar.current
        var grouped: [RetroRomRecentBucket: [String]] = [:]
        var changedBadgeKeys: [String] = []

        for item in recentItems {
            guard let date = item.lastPlayAt else { continue }
            let bucket = RetroRomRecentBucket.bucket(for: date, now: now, calendar: calendar)
            grouped[bucket, default: []].append(item.key)

            if !reloadAll {
                let oldState = remoteBadgeStates[item.key] ?? .none
                let newState = item.remoteOnly ? (newBadgeStates[item.key] ?? .uncached) : .none
                if oldState != newState {
                    changedBadgeKeys.append(item.key)
                }
            }
        }

        remoteBadgeStates = newBadgeStates

        // Only include non-empty buckets, ordered from most recent to earliest.
        bucketedKeys = RetroRomRecentBucket.allCases.compactMap { bucket in
            guard let keys = grouped[bucket], !keys.isEmpty else { return nil }
            return (bucket, keys)
        }

        applySnapshot(animated: animated,
                      reloadAllItems: reloadAll,
                      reloadAllSections: reloadAll,
                      reloadedItemKeys: changedBadgeKeys)
        emptyView.isHidden = !bucketedKeys.isEmpty
    }

    func applySnapshot(animated: Bool,
                       reloadAllItems: Bool,
                       reloadAllSections: Bool = false,
                       reloadedItemKeys: [String] = []) {
        var snapshot = Snapshot()
        for (bucket, keys) in bucketedKeys {
            snapshot.appendSections([bucket])
            snapshot.appendItems(keys, toSection: bucket)
        }
        if reloadAllSections {
            snapshot.reloadSections(snapshot.sectionIdentifiers)
        }
        if reloadAllItems {
            snapshot.reloadItems(snapshot.itemIdentifiers)
        } else if !reloadedItemKeys.isEmpty {
            let existing = Set(snapshot.itemIdentifiers)
            let validKeys = reloadedItemKeys.filter { existing.contains($0) }
            if !validKeys.isEmpty {
                snapshot.reloadItems(validKeys)
            }
        }
        dataSource.apply(snapshot, animatingDifferences: animated)
    }
}

// MARK: - UICollectionViewDelegate

extension RetroRomRecentsViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let key = dataSource.itemIdentifier(for: indexPath),
              let file = itemsByKey[key] else {
            return
        }
        Vibration.selection.vibrate()
        launchGame(file)
    }

    func collectionView(_ collectionView: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let key = dataSource.itemIdentifier(for: indexPath),
              let file = itemsByKey[key] else {
            return nil
        }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.makeContextMenu(for: file)
        }
    }
}

// MARK: - Actions & Context Menu

private extension RetroRomRecentsViewController {

    func launchGame(_ file: RetroRomFileItem) {
        guard RetroArchX.shared().canRunOnThisDevice() else { return }
        if file.remoteOnly {
            RetroArchX.playRemoteGame(key: file.key, from: self, entry: .recents)
            return
        }
        if let core = RetroRomCoreManager.shared.getRunningCore(file) {
            RetroArchX.playGame(romItem: file, core: core, entry: .recents)
            return
        }

        guard let entryPath = file.entryPath,
              RetroRomAutoCoreDetector.isAmbiguousFile(file) else {
            presentCorePicker(for: file)
            return
        }

        guard !isDetectingCoreForLaunch else { return }
        isDetectingCoreForLaunch = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let detected = RetroRomAutoCoreDetector.detectCore(atPath: entryPath)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isDetectingCoreForLaunch = false
                if let core = detected {
                    _ = file.assignCore(core)
                    RetroGoLogger.library.info("Auto-detected core \(core.coreId, privacy: .public) before launch for \(file.rawName)")
                    RetroArchX.playGame(romItem: file, core: core, entry: .recents)
                } else {
                    self.presentCorePicker(for: file)
                }
            }
        }
    }

    func presentCorePicker(for file: RetroRomFileItem) {
        let picker = RetroRomCoreSelectViewController(action: .runRomWithItem(item: file))
        picker.launchEntry = .recents
        let nav    = UINavigationController(rootViewController: picker)
        present(nav, animated: true)
    }

    func makeContextMenu(for file: RetroRomFileItem) -> UIMenu {
        let playAction = UIAction(
            title: Bundle.localizedString(forKey: "homepage_play"),
            image: UIImage(systemName: "play")
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.launchGame(file)
        }

        let assignCoreAction = UIAction(
            title: Bundle.localizedString(forKey: "homepage_asign_core"),
            image: UIImage(systemName: "cpu")
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            let picker = RetroRomCoreSelectViewController(action: .assignCoreForFile(item: file))
            let nav    = UINavigationController(rootViewController: picker)
            self?.present(nav, animated: true)
        }

        let gameSettingAction = UIAction(
            title: Bundle.localizedString(forKey: "configpage_rom_setting"),
            image: UIImage(systemName: "gear")
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            let core    = RetroRomCoreManager.shared.getRunningCore(file)
            let session = GameConfigSession(scope: .game, core: core, game: file)
            let vc      = GameConfigViewController(session: session, applyInputBinding: true, showCloseButton: true)
            let nav     = UINavigationController(rootViewController: vc)
            self?.present(nav, animated: true)
        }

        let showInLibraryAction = UIAction(
            title: Bundle.localizedString(forKey: "recents_show_in_library"),
            image: UIImage(systemName: "folder")
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            (self?.tabBarController as? RetroGoTabBarController)?.revealFileInLibrary(file)
        }

        let coverArtAction = UIAction(
            title: Bundle.localizedString(forKey: "library_game_info_title"),
            image: UIImage(systemName: "info.circle")
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            let controller = RetroRomCoverEditViewController(item: file, fromRecents: true)
            self?.present(controller.makeSheet(), animated: true)
        }

        let renameAction = UIAction(
            title: Bundle.localizedString(forKey: "homepage_rename"),
            image: UIImage(systemName: "pencil.line")
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.presentRenameAlert(for: file)
        }

        let tagAction = UIAction(
            title: Bundle.localizedString(forKey: "tags"),
            image: UIImage(systemName: "tag")
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            let selector = RetroRomTagSelector(fileItem: file)
            let nav      = UINavigationController(rootViewController: selector)
            self?.present(nav, animated: true)
        }

        let removeFromRecentsAction = UIAction(
            title: Bundle.localizedString(forKey: "recents_remove_from_recents"),
            image: UIImage(systemName: "clock.badge.xmark")
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            if file.clearLastPlayAt() {
                self?.reloadData(animated: true)
            }
        }

        let deleteAction = UIAction(
            title: Bundle.localizedString(forKey: "homepage_delete"),
            image: UIImage(systemName: "trash"),
            attributes: .destructive
        ) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.confirmDelete(file)
        }

        if file.remoteOnly {
            return UIMenu(children: [playAction, assignCoreAction, gameSettingAction,
                                     coverArtAction, renameAction, removeFromRecentsAction])
        }

        let primaryMenu = UIMenu(options: .displayInline, children: [
            playAction,
            assignCoreAction,
            gameSettingAction,
            showInLibraryAction
        ])

        let editMenu = UIMenu(options: .displayInline, children: [
            coverArtAction,
            renameAction,
            tagAction,
            removeFromRecentsAction
        ])

        let destructiveMenu = UIMenu(options: .displayInline, children: [
            deleteAction
        ])

        return UIMenu(title: "", children: [primaryMenu, editMenu, destructiveMenu])
    }

    func presentRenameAlert(for item: RetroRomFileItem) {
        let currentName = item.itemName
        let alert = UIAlertController(
            title: Bundle.localizedString(forKey: "homepage_rename"),
            message: currentName,
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.text = currentName
            tf.clearButtonMode = .whileEditing
            tf.autocorrectionType = .no
            tf.autocapitalizationType = .none
            tf.returnKeyType = .done
            tf.font = .systemFont(ofSize: 17)
        }
        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "cancel"), style: .cancel) { _ in
            Vibration.light.vibrate()
        })
        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "ok"), style: .default) { [weak alert] _ in
            Vibration.selection.vibrate()
            guard let tf = alert?.textFields?.first else { return }
            let newName = (tf.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty else {
                AppToastManager.shared.toast(Bundle.localizedString(forKey: "homepage_rename_empty"), context: .ui, level: .error)
                return
            }
            guard newName != currentName else { return }
            if item.updateShowName(newName) {
                AppToastManager.shared.toast(Bundle.localizedString(forKey: "homepage_rename_success"), context: .ui, level: .success)
            } else {
                AppToastManager.shared.toast(Bundle.localizedString(forKey: "homepage_rename_failed"), context: .ui, level: .error)
            }
        })
        alert.view.tintColor = .label
        present(alert, animated: true) {
            guard let tf = alert.textFields?.first else { return }
            let nsText = (tf.text ?? "") as NSString
            let dotRange = nsText.range(of: ".")
            let endOffset = dotRange.location == NSNotFound ? nsText.length : dotRange.location
            guard endOffset > 0,
                  let endPos = tf.position(from: tf.beginningOfDocument, offset: endOffset) else { return }
            tf.selectedTextRange = tf.textRange(from: tf.beginningOfDocument, to: endPos)
        }
    }

    func confirmDelete(_ file: RetroRomFileItem) {
        let alert = UIAlertController(
            title: file.itemName,
            message: Bundle.localizedString(forKey: "homepage_delete_confirm_file"),
            preferredStyle: .alert
        )
        alert.addAction(.init(title: Bundle.localizedString(forKey: "delete"), style: .destructive) { [weak self] _ in
            Vibration.medium.vibrate()
            RetroRomFileManager.shared.deleteItem(file) { [weak self] success in
                if success {
                    self?.reloadData(animated: true)
                }
            }
        })
        alert.addAction(.init(title: Bundle.localizedString(forKey: "cancel"), style: .cancel) { _ in
            Vibration.light.vibrate()
        })
        alert.view.tintColor = .label
        present(alert, animated: true)
    }
}
