//
//  RetroRomCoreInfoViewController.swift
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

import UIKit
import SnapKit
import ObjcHelper
import RACoordinator
import os

final class RetroRomCoreInfoViewController: UIViewController {
    private var gamePauseLease: GamePauseCoordinator.Lease?

    let coreInfoItem: EmuCoreInfoItem
    let showCloseButton: Bool
    let interactive: Bool

    private lazy var collectionView = self.configUI()
    private lazy var dataSource = self.configDS()

    private var basicItems: [Item] = []
    private var actionItems: [Item] = []
    private var firmwareItems: [Item] = []
    private var descItems: [Item] = []
    private var databaseItems: [Item] = []
    private var rdbReadyObservation: NSKeyValueObservation?
    private var catalogDownloadInProgress = false
#if DEBUG
    private var isExportingMameListXML = false
#endif
    /// MAME only: required files each BIOS-folder archive lacks, by file name. Read from
    /// the archives (directories only) off the main thread; absent until checked.
    private var mameBiosMissing: [String: [String]] = [:]

    init(coreInfoItem: EmuCoreInfoItem, showCloseButton: Bool = false, interactive: Bool) {
        self.coreInfoItem = coreInfoItem
        self.showCloseButton = showCloseButton
        self.interactive = interactive
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        gamePauseLease = acquireGamePause(reason: "core-info")
        attachGamePauseLeaseToPresentation(gamePauseLease)
        view.backgroundColor = .systemBackground
        navigationItem.title = coreInfoItem.coreName
        navigationItem.titleView = makeTitleView()
        navigationItem.largeTitleDisplayMode = .never

        if showCloseButton {
            navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "xmark"), style: .plain, target: self, action: #selector(closeAction))
            navigationItem.leftBarButtonItem?.tintColor = .label
        }

        _ = collectionView
        applySnapshot()
        observeRdbReady()
        refreshMameBiosStatus()
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
    }

    @objc private func languageChanged() {
        navigationItem.title = coreInfoItem.coreName
        navigationItem.titleView = makeTitleView()
        applySnapshot(reloadData: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isClosingOrBeingDismissedFromGamePauseContext() {
            gamePauseLease?.release()
            gamePauseLease = nil
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        AnalyticsService.shared.use(.coreDetail, detail: .core(coreInfoItem))
        attachGamePauseLeaseToPresentation(gamePauseLease)
    }

    func updateFirmware(_ firmware: EmuCoreFirmware) {
        var snapshot = dataSource.snapshot()
        if #available(iOS 15.0, *) {
            snapshot.reconfigureItems([Item.firmware(data: firmware)])
        } else {
            snapshot.reloadItems([Item.firmware(data: firmware)])
        }
        dataSource.apply(snapshot, animatingDifferences: true)
    }
}

extension RetroRomCoreInfoViewController {
    private func makeTitleView() -> UIView? {
        guard let key = coreInfoItem.coreIcon else { return nil }
        let iconSize: CGFloat = 22
        let icon = IconRender.shared.platformIcon(key: key, size: CGSize(width: iconSize, height: iconSize))
        return Self.makeIconTitleView(coreInfoItem.coreName, icon: icon)
    }

    private func configUI() -> UICollectionView {
        let layoutConfig = UICollectionViewCompositionalLayoutConfiguration()
        layoutConfig.interSectionSpacing = 10

        let layout = UICollectionViewCompositionalLayout(sectionProvider: { [weak self] sectionIndex, layoutEnvironment in
            var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            let section = self?.dataSource.sectionIdentifier(for: sectionIndex)
            switch section {
            case .firmware:
                config.headerMode = .supplementary
                config.footerMode = self?.coreInfoItem.coreId == "ppsspp" ? .supplementary : .none
            case .database:
                config.headerMode = .supplementary
                config.footerMode = .supplementary
            default:
                config.headerMode = .none
                config.footerMode = .none
            }
            config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
                guard let self,
                      self.coreInfoItem.coreId == "mame",
                      self.dataSource.sectionIdentifier(for: indexPath.section) == .firmware,
                      let item = self.dataSource.itemIdentifier(for: indexPath),
                      case .firmware = item else { return nil }

                let deleteAction = UIContextualAction(style: .destructive, title: nil) { [weak self] _, _, completion in
                    guard let self else { return }
                    self.deleteFirmwareItem(item)
                    completion(true)
                }
                deleteAction.image = UIImage(systemName: "trash")
                return UISwipeActionsConfiguration(actions: [deleteAction])
            }
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
        }, configuration: layoutConfig)
        let collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        collectionView.allowsSelection = true
        view.addSubview(collectionView)
        return collectionView
    }

    private func configDS() -> DataSource {
        let normalCellReg = NormalCellRegistration { cell, _, item in
            cell.item = item
        }
        let firmwareCellReg = FirmwareCellRegistration { [weak self] cell, _, firmware in
            cell.firmware = firmware
            cell.holder   = self
        }
        let mameFirmwareTipCellReg = MameFirmwareTipCellRegistration { cell, _, item in
            if case .mameFirmwareTip(let core) = item {
                cell.core = core
            }
        }
        let listCellReg = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            self?.configureListCell(cell, item: item)
        }
        let ds = DataSource(collectionView: collectionView, cellProvider: { (collectionView, indexPath, item) -> UICollectionViewCell? in
            switch item {
            case .firmware(let firmware):
                return collectionView.dequeueConfiguredReusableCell(using: firmwareCellReg, for: indexPath, item: firmware)
            case .mameFirmwareTip:
                return collectionView.dequeueConfiguredReusableCell(using: mameFirmwareTipCellReg, for: indexPath, item: item)
            case .action, .databasePlatform, .databaseLoading:
                return collectionView.dequeueConfiguredReusableCell(using: listCellReg, for: indexPath, item: item)
            default:
                return collectionView.dequeueConfiguredReusableCell(using: normalCellReg, for: indexPath, item: item)
            }
        })

        let firmwareHeaderReg = FirmwareHeaderRegistration(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] headerView, _, _ in
            guard let self else { return }
            headerView.holder = self
            headerView.coreInfoItem = self.coreInfoItem
        }

        let firmwareFooterReg = FirmwareFooterRegistration(elementKind: UICollectionView.elementKindSectionFooter) { [weak self] footerView, _, _ in
            guard let self else { return }
            footerView.holder = self
            footerView.coreInfoItem = self.coreInfoItem
            footerView.isHidden = false
        }

        let textHeaderReg = UICollectionView.SupplementaryRegistration<RGCollectionSectionHeaderView>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { headerView, _, _ in
            headerView.topInset = 4
            headerView.text = Bundle.localizedString(forKey: "features_section_database")
        }

        let textFooterReg = UICollectionView.SupplementaryRegistration<RGCollectionSectionFooterView>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { footerView, _, _ in
            footerView.text = Bundle.localizedString(forKey: "coreinfo_database_footer")
        }

        ds.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            let section = self?.dataSource.sectionIdentifier(for: indexPath.section)
            if kind == UICollectionView.elementKindSectionHeader {
                if section == .database {
                    return collectionView.dequeueConfiguredReusableSupplementary(using: textHeaderReg, for: indexPath)
                }
                return collectionView.dequeueConfiguredReusableSupplementary(using: firmwareHeaderReg, for: indexPath)
            } else if kind == UICollectionView.elementKindSectionFooter {
                if section == .database {
                    return collectionView.dequeueConfiguredReusableSupplementary(using: textFooterReg, for: indexPath)
                }
                return collectionView.dequeueConfiguredReusableSupplementary(using: firmwareFooterReg, for: indexPath)
            }
            return nil
        }
        return ds
    }

    private func configureListCell(_ cell: UICollectionViewListCell, item: Item) {
        switch item {
        case .action(let kind):
            var content = cell.defaultContentConfiguration()
            let iconSize = CGSize(width: 30, height: 30)
            switch kind {
            case .coreSettings:
                let accent = coreInfoItem.coreIcon.map { IconRender.shared.platformTagColor(for: $0) } ?? .systemBlue
                content.image = IconRender.shared.settingsIcon(symbol: "slider.horizontal.3", background: accent, size: iconSize)
                content.text = Bundle.localizedString(forKey: "corelist_core_settings")
                content.secondaryText = Bundle.localizedString(forKey: "coreinfo_core_settings_subtitle")
                content.secondaryTextProperties.color = .secondaryLabel
                cell.accessories = [.disclosureIndicator()]
            case .coreOptions:
                content.image = IconRender.shared.settingsIcon(symbol: "cpu", background: .systemIndigo, size: iconSize)
                content.text = Bundle.localizedString(forKey: "coreoption_title")
                content.secondaryText = Bundle.localizedString(forKey: "coreinfo_core_options_subtitle")
                content.secondaryTextProperties.color = .secondaryLabel
                cell.accessories = [.disclosureIndicator()]
            case .mameHealth:
                content.image = IconRender.shared.settingsIcon(symbol: "stethoscope", background: .systemGreen, size: iconSize)
                content.text = Bundle.localizedString(forKey: "mame_health_title")
                cell.accessories = [.disclosureIndicator()]
#if DEBUG
            case .mameExportListXML:
                content.image = IconRender.shared.settingsIcon(symbol: "square.and.arrow.down", background: .systemOrange, size: iconSize)
                content.text = "Export MAME listxml (Debug)"
                if isExportingMameListXML {
                    let spinner = UIActivityIndicatorView(style: .medium)
                    spinner.startAnimating()
                    cell.accessories = [.customView(configuration: .init(customView: spinner, placement: .trailing()))]
                } else {
                    cell.accessories = [.disclosureIndicator()]
                }
#endif
            case .cheatCatalog:
                content.image = IconRender.shared.settingsIcon(symbol: "star.circle", background: .cheatIconColor, size: iconSize)
                if coreInfoItem.coreId == MameImportScreener.mameCoreId {
                    content.text = Bundle.localizedString(forKey: "mame_cheat_library_title")
                } else {
                    content.text = Bundle.localizedString(forKey: "cheat_catalog_title")
                }
                cell.accessories = [.disclosureIndicator()]
            }
            cell.contentConfiguration = content

        case .databasePlatform(let platform):
            var content = cell.defaultContentConfiguration()
            let iconSize = CGSize(width: 32, height: 32)
            if let key = platform.platformIcon {
                content.image = IconRender.shared.platformIcon(key: key, size: iconSize)
            } else {
                content.image = IconRender.shared.settingsIcon(symbol: "gamecontroller.fill", background: .systemGray, size: iconSize)
            }
            content.text = platform.displayName
            if !platform.manufacturer.isEmpty {
                content.secondaryText = platform.manufacturer
                content.secondaryTextProperties.color = .secondaryLabel
            }
            cell.contentConfiguration = content
            let countString = Self.gameCountFormatter.string(from: NSNumber(value: platform.gameCount)) ?? "\(platform.gameCount)"
            cell.accessories = [
                .label(text: countString, options: .init(tintColor: .tertiaryLabel, font: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))),
                .disclosureIndicator()
            ]

        case .databaseLoading:
            var content = cell.defaultContentConfiguration()
            content.text = Bundle.localizedString(forKey: "discover_building_database")
            content.textProperties.color = .secondaryLabel
            cell.contentConfiguration = content
            cell.accessories = []

        default:
            break
        }
    }

    private static let gameCountFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    private func deleteFirmwareItem(_ item: Item) {
        guard coreInfoItem.coreId == "mame", case .firmware(let firmware) = item, let firstItem = firmwareItems.first else {
            return
        }

        firmwareItems.removeAll(where: { $0 == item })

        coreInfoItem.deleteFirmware(firmware)
        MameRomSetPersistence.shared.deleteArchive(owner: .bios(fileName: firmware.name))
        mameBiosMissing[firmware.name] = nil

        var snapshot = dataSource.snapshot()
        snapshot.deleteItems([item])
        if #available(iOS 15.0, *) {
            snapshot.reconfigureItems([firstItem])
        } else {
            snapshot.reloadItems([firstItem])
        }

        dataSource.apply(snapshot, animatingDifferences: true)
    }

    private func applySnapshot(reloadData: Bool = false) {
        basicItems.removeAll()
        actionItems.removeAll()
        firmwareItems.removeAll()
        descItems.removeAll()
        databaseItems.removeAll()

        var sections: [Section] = []
        basicItems.append(.normal(tip: Bundle.localizedString(forKey: "coreinfo_full_name"), value: coreInfoItem.displayName))

        if let manufacturer = coreInfoItem.manufacturer {
            basicItems.append(.normal(tip: Bundle.localizedString(forKey: "coreinfo_manufacturer"), value: manufacturer))
        }

        if let systemName = coreInfoItem.systemName {
            basicItems.append(.normal(tip: Bundle.localizedString(forKey: "coreinfo_system_name"), value: systemName))
        }

        if let exts = coreInfoItem.extensions {
            basicItems.append(.extensions(
                tip: Bundle.localizedString(forKey: "coreinfo_extensions"),
                list: exts,
                platformKey: coreInfoItem.coreIcon
            ))
        }

        if interactive, coreInfoItem.supportNoContent {
            let tip = Bundle.localizedString(forKey: "coreinfo_support_no_content")
            let value = Bundle.localizedString(forKey: "coreinfo_start_core")
            let item: Item = .runCore(tip: tip, value: value) { [weak self] in
                guard let self = self else { return }
                let coreInfoItem = coreInfoItem
                RetroArchX.playGame(romUrl: nil, core: coreInfoItem)
            }
            basicItems.append(item)
        }

        sections.append(.basic)

        if interactive {
            actionItems = buildActionItems()
            if !actionItems.isEmpty {
                sections.append(.actions)
            }
        }

        if coreInfoItem.coreId == "mame" {
            firmwareItems.append(.mameFirmwareTip(core: coreInfoItem))
        }
        if let array = coreInfoItem.firmwares {
            firmwareItems.append(contentsOf: array.map({ Item.firmware(data: $0) }))
        }
        if firmwareItems.count > 0 {
            sections.append(.firmware)
        }

        if let developers = coreInfoItem.authors {
            let tip = Bundle.localizedString(forKey: "coreinfo_developers")
            let value = developers.joined(separator: ", ")
            descItems.append(.normal(tip: tip, value: value))
        }

        if let array = coreInfoItem.getLicenseDictionaryArray() {
            let tip = Bundle.localizedString(forKey: "coreinfo_licenses")
            let items = array.compactMap({ License(showName: $0["show_name"], fileName: $0["file_name"]) })
            descItems.append(.license(tip: tip, licenses: items))
        }

        if let url = coreInfoItem.getSourceURL() {
            let tip = Bundle.localizedString(forKey: "coreinfo_srcurl")
            descItems.append(.link(tip: tip, url: url))
        }

        if let desc = coreInfoItem.getLocalDesc(Bundle.currentSimpleLanguageKey()) {
            let tip = Bundle.localizedString(forKey: "coreinfo_descrption")
            descItems.append(.normal(tip: tip, value: desc))
        }

        do {
            let tip = Bundle.localizedString(forKey: "coreinfo_core_id")
            descItems.append(.normal(tip: tip, value: coreInfoItem.coreId))
        }

        if let systemId = coreInfoItem.systemID {
            let tip = Bundle.localizedString(forKey: "coreinfo_system_id")
            descItems.append(.normal(tip: tip, value: systemId))
        }

        if descItems.count > 0 {
            sections.append(.desc)
        }

        if interactive {
            databaseItems = buildDatabaseItems()
            if !databaseItems.isEmpty {
                sections.append(.database)
            }
        }

        var snapshot = Snapshot()
        snapshot.appendSections(sections)
        snapshot.appendItems(basicItems, toSection: .basic)
        if !actionItems.isEmpty {
            snapshot.appendItems(actionItems, toSection: .actions)
        }
        if firmwareItems.count > 0 {
            snapshot.appendItems(firmwareItems, toSection: .firmware)
        }
        if descItems.count > 0 {
            snapshot.appendItems(descItems, toSection: .desc)
        }
        if !databaseItems.isEmpty {
            snapshot.appendItems(databaseItems, toSection: .database)
        }
        if reloadData {
            dataSource.applySnapshotUsingReloadData(snapshot)
        } else {
            dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    private func buildActionItems() -> [Item] {
        var items: [Item] = [.action(.coreSettings)]
        if GameCoreOptionCatalog.resourceURL(coreId: coreInfoItem.coreId) != nil {
            items.append(.action(.coreOptions))
        }
        let isMame = coreInfoItem.coreId == MameImportScreener.mameCoreId
        if isMame {
            items.append(.action(.mameHealth))
#if DEBUG
            if AppConfig.isDebugToolsEnabled {
                let ra = RetroArchX.shared()
                let gameRunning = ra.currentCoreItem != nil && !ra.dummyCoreRunning
                if !gameRunning {
                    items.append(.action(.mameExportListXML))
                }
            }
#endif
        }
        if isMame || !coreInfoItem.cheatCatalogPlatformIds.isEmpty {
            items.append(.action(.cheatCatalog))
        }
        return items
    }

    private func buildDatabaseItems() -> [Item] {
        guard let rdbNames = coreInfoItem.databases, !rdbNames.isEmpty else { return [] }
        guard OnDemandResourceLoader.shared.rdbReady else {
            return [.databaseLoading]
        }
        let byName = Dictionary(uniqueKeysWithValues: RAGameRDBManager.shared().allPlatforms().map { ($0.rdbName, $0) })
        let matched = rdbNames.compactMap { byName[$0] }
        return matched.map { .databasePlatform($0) }
    }

    private func observeRdbReady() {
        guard interactive, !(coreInfoItem.databases ?? []).isEmpty else { return }
        rdbReadyObservation = OnDemandResourceLoader.shared.observe(\.rdbReady, options: [.new]) { [weak self] _, _ in
            self?.reloadDatabaseSection()
        }
    }

    private func reloadDatabaseSection() {
        guard interactive else { return }
        let newItems = buildDatabaseItems()
        databaseItems = newItems
        var snapshot = dataSource.snapshot()
        if snapshot.sectionIdentifiers.contains(.database) {
            snapshot.deleteSections([.database])
        }
        if !newItems.isEmpty {
            snapshot.appendSections([.database])
            snapshot.appendItems(newItems, toSection: .database)
        }
        dataSource.apply(snapshot, animatingDifferences: view.window != nil)
    }

    @objc
    private func closeAction() {
        Vibration.selection.vibrate()
        dismiss(animated: true)
    }
}

// MARK: - MAME BIOS folder

extension RetroRomCoreInfoViewController {
    /// Required files the MAME BIOS archive lacks; nil when unknown (not checked yet, not
    /// MAME, or not a BIOS/device set).
    func mameMissingFiles(for firmware: EmuCoreFirmware) -> [String]? {
        mameBiosMissing[firmware.name]
    }

    /// Imports a picked file or folder through the BIOS installer, which recognizes,
    /// renames, merges and indexes MAME BIOS/device archives like a Library import.
    func importMameBios(_ url: URL) {
        let title = Bundle.localizedString(forKey: "homepage_import_importing")
        let indicatorView = RetroRomActivityView(mainTitle: title)
        indicatorView.install()
        indicatorView.activeMessage(title, title: title)

        let core = coreInfoItem
        let messageFormat = Bundle.localizedString(forKey: "coreinfo_firmware_matching_file")
        DispatchQueue.global(qos: .userInitiated).async {
            let message = MameBiosInstaller.importPicked(url, core: core) { fileName in
                DispatchQueue.main.async {
                    indicatorView.activeMessage(String(format: messageFormat, fileName), title: title)
                }
            }
            DispatchQueue.main.async { [weak self = self] in
                indicatorView.successMessage(message, title: title, canDismiss: true)
                self?.reloadMameFirmwareSection()
            }
        }
    }

    /// Rebuilds the firmware rows from the core's list (imports may add, rename or drop
    /// files) and re-checks their completeness.
    private func reloadMameFirmwareSection() {
        var snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.firmware) else { return }
        snapshot.deleteItems(snapshot.itemIdentifiers(inSection: .firmware))
        firmwareItems = [.mameFirmwareTip(core: coreInfoItem)] + (coreInfoItem.firmwares ?? []).map { Item.firmware(data: $0) }
        snapshot.appendItems(firmwareItems, toSection: .firmware)
        dataSource.apply(snapshot, animatingDifferences: true)
        refreshMameBiosStatus()
    }

    private func refreshMameBiosStatus() {
        guard coreInfoItem.coreId == MameImportScreener.mameCoreId,
              let folder = MameBiosFolder(core: coreInfoItem) else { return }
        let names = (coreInfoItem.firmwares ?? []).filter(\.fileExists).map(\.name)
        DispatchQueue.global(qos: .userInitiated).async {
            guard MameCatalogBuilder.shared.waitUntilReady() else { return }
            var missing: [String: [String]] = [:]
            for name in names where MameBiosFolder.archiveExtensions.contains((name as NSString).pathExtension.lowercased()) {
                missing[name] = folder.missingFiles(ofSet: (name as NSString).deletingPathExtension)
            }
            DispatchQueue.main.async { [weak self = self] in
                guard let self else { return }
                self.mameBiosMissing = missing
                var snapshot = self.dataSource.snapshot()
                let items = snapshot.itemIdentifiers.filter {
                    if case .firmware = $0 { return true }
                    return false
                }
                guard !items.isEmpty else { return }
                snapshot.reconfigureItems(items)
                self.dataSource.apply(snapshot, animatingDifferences: false)
            }
        }
    }
}

// MARK: - Core Actions & Cheat Catalog

extension RetroRomCoreInfoViewController {
    private func openCoreSettings() {
        let session = GameConfigSession(scope: .core, core: coreInfoItem, game: nil)
        let controller = GameConfigViewController(session: session, applyInputBinding: true, showCloseButton: false)
        navigationController?.pushViewController(controller, animated: true)
    }

    private func openCoreOptions() {
        let settings = GameConfigSession(scope: .core, core: coreInfoItem, game: nil)
        do {
            let options = try settings.makeCoreOptionSession()
            let controller = GameCoreOptionViewController(session: options, settings: settings)
            navigationController?.pushViewController(controller, animated: true)
        } catch {
            RetroGoLogger.coreOption.error("Failed to load catalog for \(self.coreInfoItem.coreId, privacy: .public): \(String(describing: error))")
            let alert = UIAlertController(
                title: Bundle.localizedString(forKey: "coreoption_title"),
                message: Bundle.localizedString(forKey: "coreoption_load_error"),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "coreoption_ok"), style: .default))
            present(alert, animated: true)
        }
    }

    private func openMameHealth() {
        MameHealthReportViewController.show(from: self)
    }

    private func openCheatCatalog() {
        if coreInfoItem.coreId == MameImportScreener.mameCoreId {
            MameCheatLibraryViewController.show(from: self)
            return
        }
        let platformIds = coreInfoItem.cheatCatalogPlatformIds
        guard !platformIds.isEmpty else { return }
        ensureCheatCatalogReady { [weak self] in
            guard let self else { return }
            let browser = GameCheatCatalogBrowserViewController(platformIds: platformIds, session: nil)
            self.navigationController?.pushViewController(browser, animated: true)
        }
    }

    private func ensureCheatCatalogReady(_ completion: @escaping () -> Void) {
        let cheat = OnDemandResourceLoader.cheat
        let loader = OnDemandResourceLoader.shared
        switch loader.state(for: cheat) {
        case .ready:
            loader.openCheatCatalog { [weak self] ready in
                if ready {
                    completion()
                } else {
                    self?.replaceUnreadableCheatCatalog(cheat, completion: completion)
                }
            }
        case .downloading:
            return
        case .outdated:
            loader.openCheatCatalog { [weak self] ready in
                if ready {
                    completion()
                } else {
                    self?.replaceUnreadableCheatCatalog(cheat, completion: completion)
                }
            }
        case .notDownloaded:
            downloadCheatCatalog(cheat, completion: completion)
        }
    }

    private func replaceUnreadableCheatCatalog(_ cheat: ODRResource, completion: @escaping () -> Void) {
        RetroGoLogger.cheat.error("Installed cheat catalog is unreadable, downloading it again")
        OnDemandResourceLoader.shared.delete(cheat)
        downloadCheatCatalog(cheat, completion: completion)
    }

    private func downloadCheatCatalog(_ cheat: ODRResource, completion: @escaping () -> Void) {
        guard !catalogDownloadInProgress else { return }
        catalogDownloadInProgress = true

        let title = Bundle.localizedString(forKey: cheat.titleKey)
        let activity = RetroRomActivityView(mainTitle: title)
        activity.install()
        activity.activeMessage(downloadingText(0), title: title)
        OnDemandResourceLoader.shared.startDownload(cheat, progress: { [weak self, weak activity] progress in
            activity?.activeMessage(self?.downloadingText(progress) ?? "", title: title)
        }, completion: { [weak self, weak activity] ok, error in
            guard let self else { return }
            self.catalogDownloadInProgress = false
            if ok {
                activity?.successMessage(
                    Bundle.localizedString(forKey: "odr_download_done"),
                    title: title,
                    canDismiss: true)
                OnDemandResourceLoader.shared.openCheatCatalog { ready in
                    guard ready else { return }
                    completion()
                }
            } else {
                let message = Bundle.localizedString(forKey: "odr_download_failed")
                    + (error.map { "\n\($0.localizedDescription)" } ?? "")
                activity?.errorMessage(message, title: title, canDismiss: true)
            }
        })
    }

    private func downloadingText(_ progress: Double) -> String {
        String(format: Bundle.localizedString(forKey: "odr_downloading_format"), Int(progress * 100))
    }
}

#if DEBUG
// MARK: - Debug: MAME listxml export

extension RetroRomCoreInfoViewController {
    private func reconfigureMameExportRow() {
        var snapshot = dataSource.snapshot()
        let item = Item.action(.mameExportListXML)
        guard snapshot.itemIdentifiers.contains(item) else { return }
        snapshot.reconfigureItems([item])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func exportMameListXMLAction() {
        guard !isExportingMameListXML else { return }
        let ra = RetroArchX.shared()
        guard ra.currentCoreItem == nil || ra.dummyCoreRunning else {
            showMameListXMLResult(title: "Export unavailable", message: "Close the running game first.")
            return
        }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = documents.appendingPathComponent("mame-listxml-\(formatter.string(from: Date())).xml")

        isExportingMameListXML = true
        reconfigureMameExportRow()

        let coreInfoItem = self.coreInfoItem
        DispatchQueue.global(qos: .userInitiated).async {
            let start = CFAbsoluteTimeGetCurrent()
            var exportError: NSError?
            let ok: Bool
            do {
                try coreInfoItem.exportMameListXML(toPath: url.path)
                ok = true
            } catch {
                exportError = error as NSError
                ok = false
            }
            let seconds = CFAbsoluteTimeGetCurrent() - start
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            RetroGoLogger.mame.info("listxml export ok=\(ok, privacy: .public) seconds=\(seconds, format: .fixed(precision: 2)) bytes=\(bytes) path=\(url.path)")

            DispatchQueue.main.async { [weak self = self] in
                guard let self else { return }
                self.isExportingMameListXML = false
                self.reconfigureMameExportRow()
                let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                let message = ok
                    ? "\(url.lastPathComponent)\n\(size), \(String(format: "%.2f", seconds)) s"
                    : (exportError?.localizedDescription ?? "Unknown error")
                self.showMameListXMLResult(title: ok ? "MAME listxml exported" : "Export failed", message: message)
            }
        }
    }

    private func showMameListXMLResult(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
#endif // DEBUG

extension RetroRomCoreInfoViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        switch item {
        case .action(let kind):
#if DEBUG
            if kind == .mameExportListXML && isExportingMameListXML { return false }
#endif
            return true
        case .databasePlatform:
            return true
        case .firmware(let firmware):
            guard let missing = mameMissingFiles(for: firmware) else { return false }
            return !missing.isEmpty
        default:
            return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .action(let kind):
            Vibration.selection.vibrate()
            switch kind {
            case .coreSettings:
                openCoreSettings()
            case .coreOptions:
                openCoreOptions()
            case .mameHealth:
                openMameHealth()
#if DEBUG
            case .mameExportListXML:
                exportMameListXMLAction()
#endif
            case .cheatCatalog:
                openCheatCatalog()
            }
        case .databasePlatform(let platform):
            Vibration.selection.vibrate()
            let controller = DiscoverGameListViewController(platform: platform)
            navigationController?.pushViewController(controller, animated: true)
        case .firmware(let firmware):
            guard let missing = mameMissingFiles(for: firmware), !missing.isEmpty else { return }
            Vibration.selection.vibrate()
            let message = String(format: Bundle.localizedString(forKey: "coreinfo_mame_bios_missing_message"),
                                 firmware.name, missing.count, missing.joined(separator: "\n"))
            let alert = UIAlertController(title: Bundle.localizedString(forKey: "coreinfo_mame_bios_incomplete"),
                                          message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "ok"), style: .default))
            present(alert, animated: true)
        default:
            break
        }
    }
}

extension RetroRomCoreInfoViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }

        _ = url.startAccessingSecurityScopedResource()

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            url.stopAccessingSecurityScopedResource()

            if isDirectory.boolValue {
                openFrimwareFolder(url)
            } else {
                openFirmwareFile(url)
            }
        }
    }

    private func openFirmwareFile(_ url: URL) {
        guard coreInfoItem.coreId == "mame" else { return }
        importMameBios(url)
    }

    private func openFrimwareFolder(_ url: URL) {
        if coreInfoItem.coreId == "mame" {
            importMameBios(url)
            return
        }
        let title = Bundle.localizedString(forKey: "homepage_import_importing")
        let indicatorView = RetroRomActivityView(mainTitle: title)
        indicatorView.install()

        indicatorView.activeMessage(title, title: title)

        let match = coreInfoItem.coreId != "mame"
        let messageFormat = Bundle.localizedString(forKey: "coreinfo_firmware_matching_file")
        let isMame = coreInfoItem.coreId == "mame"
        coreInfoItem.scanFirmwareFolder(url, match: match, processing: { fileName in
            if isMame {
                MameRomSetPersistence.shared.deleteArchive(owner: .bios(fileName: fileName))
            }
            let message = String(format: messageFormat, fileName)
            indicatorView.activeMessage(message, title: title)
        }, errorHandler: { error in
            let message = String(format: Bundle.localizedString(forKey: "coreinfo_firmware_read_dir_failed"), error.localizedDescription)
            indicatorView.errorMessage(message, title: title, canDismiss: true)
        }) { updatedFirmwares in
            DispatchQueue.main.async { [weak self = self] in
                guard let self = self else { return }

                if !updatedFirmwares.isEmpty {
                    if match {
                        var snapshot = dataSource.snapshot()

                        // Key point: use reconfigureItems (iOS 15+) or reloadItems
                        // reconfigureItems doesn't recreate the cell, it just reruns the cellProvider, which is faster
                        if #available(iOS 15.0, *) {
                            snapshot.reconfigureItems(firmwareItems)
                        } else {
                            snapshot.reloadItems(firmwareItems)
                        }

                        // Apply the snapshot; the system diffs it and animates the changes
                        dataSource.apply(snapshot, animatingDifferences: true)
                    } else {
                        // Get the current full snapshot
                        var snapshot = dataSource.snapshot()

                        // 1. Get all items currently in the section (old data)
                        let oldFirmwareItems = snapshot.itemIdentifiers(inSection: .firmware)

                        // 2. Prepare the new items
                        let newItems = updatedFirmwares.map({ Item.firmware(data: $0) })

                        // 3. Append the new items to the section
                        snapshot.appendItems(newItems, toSection: .firmware)

                        // 4. Key: refresh all items in the section (both old and newly added)
                        // Note: to refresh only the old ones, pass oldFirmwareItems; to refresh everything, pass both
                        let allFirmwareItems = oldFirmwareItems + newItems

                        if #available(iOS 15.0, *) {
                            snapshot.reconfigureItems(allFirmwareItems)
                        } else {
                            snapshot.reloadItems(allFirmwareItems)
                        }

                        // 5. Apply the changes together
                        dataSource.apply(snapshot, animatingDifferences: true)
                    }

                    let message = String(format: Bundle.localizedString(forKey: "coreinfo_firmware_import_success"), updatedFirmwares.count)
                    indicatorView.successMessage(message, title: title, canDismiss: true)
                } else {
                    indicatorView.infoMessage(Bundle.localizedString(forKey: "coreinfo_firmware_import_zero"), title: title, canDismiss: true)
                }
            }
        }
    }
}

extension RetroRomCoreInfoViewController {
    enum Section: Hashable {
        case basic, actions, firmware, desc, database
    }

    enum CoreActionKind: Hashable {
        case coreSettings
        case coreOptions
        case mameHealth
#if DEBUG
        case mameExportListXML
#endif
        case cheatCatalog
    }

    struct License: Hashable, Equatable {
        let showName: String
        let fileName: String

        init?(showName: String?, fileName: String?) {
            if let showName = showName, let fileName = fileName {
                self.showName = showName
                self.fileName = fileName
            } else {
                return nil
            }
        }
    }

    enum Item: Hashable {
        case normal(tip: String, value: String)
        /// `platformKey` is used by the cell to color the extension tags
        /// with the platform's accent color. Carried in the Item so the
        /// cell stays stateless and doesn't need to know which core it
        /// belongs to.
        case extensions(tip: String, list: [String], platformKey: IconRender.PlatformIconKey?)
        case runCore(tip: String, value: String, action: (() -> Void)?)
        case action(CoreActionKind)
        case firmware(data: EmuCoreFirmware)
        case mameFirmwareTip(core: EmuCoreInfoItem)
        case license(tip: String, licenses: [License])
        case link(tip: String, url: String)
        case databasePlatform(RAPlatformItem)
        case databaseLoading

        // MARK: - Hashable
        func hash(into hasher: inout Hasher) {
            switch self {
                case .normal(let tip, let value):
                    hasher.combine("normal")
                    hasher.combine(tip)
                    hasher.combine(value)
                case .extensions(let tip, let list, let key):
                    hasher.combine("exts")
                    hasher.combine(tip)
                    hasher.combine(list)
                    hasher.combine(key?.rawValue)
                case .runCore(let tip, let value, _):
                    hasher.combine("run_core")
                    hasher.combine(tip)
                    hasher.combine(value)
                case .action(let kind):
                    hasher.combine("action")
                    hasher.combine(kind)
                case .firmware(let data):
                    hasher.combine("firmware")
                    hasher.combine(data)
                case .mameFirmwareTip(let core):
                    hasher.combine("mame_firmware_tip")
                    hasher.combine(core)
                case .license(let tip, let license):
                    hasher.combine("license")
                    hasher.combine(tip)
                    hasher.combine(license)
                case .link(let tip, let url):
                    hasher.combine("link")
                    hasher.combine(tip)
                    hasher.combine(url)
                case .databasePlatform(let platform):
                    hasher.combine("database_platform")
                    hasher.combine(platform.platformId)
                case .databaseLoading:
                    hasher.combine("database_loading")
            }
        }

        static func == (lhs: Item, rhs: Item) -> Bool {
            switch (lhs, rhs) {
                case (.normal(let lt, let lv), .normal(let rt, let rv)):
                    return lt == rt && lv == rv
                case (.extensions(let lt, let ll, let lk), .extensions(let rt, let rl, let rk)):
                    return lt == rt && ll == rl && lk == rk
                case (.runCore(let lt, let lv, _), .runCore(let rt, let rv, _)):
                    return lt == rt && lv == rv
                case (.action(let lk), .action(let rk)):
                    return lk == rk
                case (.firmware(let ld), .firmware(let rd)):
                    return ld == rd
                case (.mameFirmwareTip(let lc), .mameFirmwareTip(let rc)):
                    return lc == rc
                case (.license(let lt, let ll), license(let rt, licenses: let rl)):
                    return lt == rt && ll == rl
                case (.link(let lt, let lu), .link(let rt, let ru)):
                    return lt == rt && lu == ru
                case (.databasePlatform(let lp), .databasePlatform(let rp)):
                    return lp.platformId == rp.platformId
                case (.databaseLoading, .databaseLoading):
                    return true
                default: return false
            }
        }
    }

    typealias DataSource = UICollectionViewDiffableDataSource<Section, Item>
    typealias Snapshot = NSDiffableDataSourceSnapshot<Section, Item>
    typealias NormalCellRegistration = UICollectionView.CellRegistration<RetroRomCoreInfoViewCell, Item>
    typealias FirmwareCellRegistration = UICollectionView.CellRegistration<RetroRomCoreFrimwareViewCell, EmuCoreFirmware>
    typealias FirmwareHeaderRegistration = UICollectionView.SupplementaryRegistration<RetroRomCoreFirmwareHeaderView>
    typealias FirmwareFooterRegistration = UICollectionView.SupplementaryRegistration<RetroRomCoreFirmwareFooterView>
    typealias MameFirmwareTipCellRegistration = UICollectionView.CellRegistration<RetroRomMameFirmwareTipViewCell, Item>
}
