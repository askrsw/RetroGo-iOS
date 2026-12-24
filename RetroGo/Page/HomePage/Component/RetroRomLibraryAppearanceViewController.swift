//
//  RetroRomLibraryAppearanceViewController.swift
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
import ObjcHelper
import SnapKit

final class RetroRomLibraryAppearanceViewController: UITableViewController {
    enum Scope {
        case global
        case folder(RetroRomFolderItem)
        case recents
    }

    private enum Row {
        case scope
        case extensions
        case matchMissing
        case cacheLimitSlider
        case cacheUsage
        case priority(IconDisplayPriority?)
        case ratio(CoverAspectRatio?)
        case density(GridColumnDensity?)
        case reset
    }

    private let preferences = RetroRomLibraryDisplayPreferences.shared
    private let scope: Scope
    private let showCacheManagement: Bool
    private let sections: [(title: String?, rows: [Row])]
    private let extraSectionSpacing: CGFloat = 10
    private var coverCacheSize: Int64?
    private var matchObserver: AnyCancellable?

    init(scope: Scope, showCacheManagement: Bool = false) {
        self.scope = scope
        self.showCacheManagement = showCacheManagement
        let priorities = IconDisplayPriority.allCases.map { Row.priority($0) }
        let ratios = CoverAspectRatio.allCases.map { Row.ratio($0) }
        let densities = GridColumnDensity.allCases.map { Row.density($0) }
        switch scope {
        case .global:
            var list: [(title: String?, rows: [Row])] = [(nil, [.scope, .extensions])]
            if showCacheManagement {
                list.append(("library_cover_cache", [.cacheLimitSlider, .cacheUsage]))
                list.append(("library_automatic_covers", [.matchMissing]))
            }
            list.append(contentsOf: [
                ("library_priority", priorities),
                ("library_default_ratio", ratios),
                ("library_default_density", densities),
            ])
            sections = list
        case .folder(let folder) where folder.isSample:
            sections = [
                (nil, [.scope]),
                ("library_ratio", ratios),
                ("library_density", densities),
                (nil, [.reset])
            ]
        case .folder:
            sections = [
                (nil, [.scope]),
                ("library_priority", [.priority(nil)] + priorities),
                ("library_ratio", [.ratio(nil)] + ratios),
                ("library_density", [.density(nil)] + densities),
                (nil, [.reset])
            ]
        case .recents:
            sections = [
                (nil, [.scope]),
                ("library_priority", priorities),
                ("library_ratio", ratios),
                ("library_density", densities),
                (nil, [.reset])
            ]
        }
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static let opaqueSheetBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0, green: 0, blue: 0, alpha: 1)
            : UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if case .global = scope { AnalyticsService.shared.use(.globalLibraryAppearance) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        let titleKey: String
        switch scope {
        case .global:  titleKey = "library_appearance"
        case .folder:  titleKey = "library_folder_appearance"
        case .recents: titleKey = "library_recents_appearance"
        }
        let title = Bundle.localizedString(forKey: titleKey)
        navigationItem.title = title
        navigationItem.titleView = makeTitleView(title: title)
        // Non-semantic opaque color + backgroundView prevents iOS 26 partial sheets from glassifying the table background.
        view.backgroundColor = Self.opaqueSheetBackground
        tableView.backgroundColor = Self.opaqueSheetBackground
        let bgView = UIView()
        bgView.backgroundColor = Self.opaqueSheetBackground
        tableView.backgroundView = bgView
        tableView.tintColor = .mainColor
        tableView.estimatedRowHeight = 50
        tableView.rowHeight = UITableView.automaticDimension
        tableView.sectionHeaderTopPadding = 0
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 41 + extraSectionSpacing
        tableView.estimatedSectionFooterHeight = 44
        if showCacheManagement, case .global = scope {
            matchObserver = RetroRomCoverResolver.shared.$matchingMissing
                .dropFirst().receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.tableView.reloadData() }
        }
        tableView.register(RGSectionHeaderView.self, forHeaderFooterViewReuseIdentifier: RGSectionHeaderView.className)
        tableView.register(RGSectionFooterView.self, forHeaderFooterViewReuseIdentifier: RGSectionFooterView.className)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if showCacheManagement, case .global = scope {
            reloadCoverCacheSize()
        }
    }

    private func makeTitleView(title: String) -> UIView? {
        let icon = IconRender.shared.settingsIcon(
            symbol: "rectangle.3.group.fill",
            background: .systemIndigo,
            size: CGSize(width: 28, height: 28)
        )
        return Self.makeIconTitleView(title, icon: icon)
    }

    func makeSheet() -> UINavigationController {
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.dismiss(animated: true)
        })
        let navigation = UINavigationController(rootViewController: self)
        navigation.view.backgroundColor = Self.opaqueSheetBackground
        let barAppearance = UINavigationBarAppearance()
        barAppearance.configureWithOpaqueBackground()
        barAppearance.backgroundColor = Self.opaqueSheetBackground
        barAppearance.shadowColor = .clear
        navigation.navigationBar.standardAppearance = barAppearance
        navigation.navigationBar.scrollEdgeAppearance = barAppearance
        navigation.navigationBar.compactAppearance = barAppearance
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .medium
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            sheet.prefersEdgeAttachedInCompactHeight = true
        }
        return navigation
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = sections[section].title else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionHeaderView.className) as? RGSectionHeaderView
            ?? RGSectionHeaderView(reuseIdentifier: RGSectionHeaderView.className)
        header.topInset = 12 + extraSectionSpacing
        header.text = Bundle.localizedString(forKey: title)
        return header
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        sections[section].title == nil ? .leastNonzeroMagnitude : UITableView.automaticDimension
    }

    private func footerKey(for section: Int) -> String? {
        if section == 0 {
            switch scope {
            case .global:  return "library_scope_global_desc"
            case .folder(let folder): return folder.isSample ? "sample_scope" : "library_scope_folder_desc"
            case .recents: return "library_scope_recents_desc"
            }
        }
        switch sections[section].title {
        case "library_automatic_covers":
            return "library_auto_missing_desc"
        case "library_cover_cache":
            return "library_cover_cache_footer"
        case "library_priority":
            return "library_priority_footer"
        default:
            return nil
        }
    }

    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        if footerKey(for: section) != nil { return UITableView.automaticDimension }
        guard section < sections.count - 1 else { return .leastNonzeroMagnitude }
        // The reset section has no title to carry the extra spacing.
        let nextSectionHasTitle = sections[section + 1].title != nil
        return nextSectionHasTitle ? 10 : 10 + extraSectionSpacing
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard let key = footerKey(for: section) else {
            return section < sections.count - 1 ? UIView() : nil
        }
        let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionFooterView.className) as? RGSectionFooterView
            ?? RGSectionFooterView(reuseIdentifier: RGSectionFooterView.className)
        footer.text = Bundle.localizedString(forKey: key)
        return footer
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var selected = false
        var content = cell.defaultContentConfiguration()
        content.directionalLayoutMargins.top = 14
        content.directionalLayoutMargins.bottom = 14

        switch sections[indexPath.section].rows[indexPath.row] {
        case .scope:
            switch scope {
            case .global:
                content.text = Bundle.localizedString(forKey: "library_scope_global")
            case .folder(let folder):
                content.text = String(format: Bundle.localizedString(forKey: "library_scope_folder_fmt"), folder.itemName)
            case .recents:
                content.text = Bundle.localizedString(forKey: "library_scope_recents")
            }
            cell.selectionStyle = .none
        case .extensions:
            content.text = Bundle.localizedString(forKey: "library_show_extensions")
            cell.selectionStyle = .none
            let toggle = UISwitch()
            toggle.isOn = preferences.showExtensions
            toggle.onTintColor = .mainColor
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let toggle else { return }
                Vibration.selection.vibrate()
                self?.preferences.showExtensions = toggle.isOn
            }, for: .valueChanged)
            cell.accessoryView = toggle
        case .matchMissing:
            let busy = RetroRomCoverResolver.shared.matchingMissing
            content.text = Bundle.localizedString(forKey: busy ? "library_auto_matching" : "library_auto_missing")
            content.textProperties.color = busy ? .secondaryLabel : .mainColor
        case .cacheLimitSlider:
            cell.selectionStyle = .none
            configureCacheLimitCell(cell)
        case .cacheUsage:
            cell.selectionStyle = .none
            configureCacheUsageCell(cell)
        case .priority(let priority):
            switch scope {
            case .global:             selected = priority == preferences.iconPriority
            case .folder(let folder): selected = priority == folder.displayConfig?.iconPriority
            case .recents:            selected = priority == preferences.effectiveRecentsIconPriority()
            }
            content.text = priority?.appearanceTitle ?? followGlobal(preferences.iconPriority.appearanceTitle)
        case .ratio(let ratio):
            // An explicit override stays selected even if it equals the global value.
            switch scope {
            case .global:             selected = ratio == preferences.coverAspectRatio
            case .folder(let folder): selected = ratio == folder.displayConfig?.coverAspectRatio
            case .recents:            selected = ratio == preferences.effectiveRecentsAspectRatio()
            }
            if let ratio {
                configureRatioTitle(ratio, in: cell)
            } else {
                content.text = followGlobal(preferences.coverAspectRatio.appearanceTitle)
            }
        case .density(let density):
            switch scope {
            case .global:             selected = density == preferences.gridColumnDensity
            case .folder(let folder): selected = density == folder.displayConfig?.gridColumnDensity
            case .recents:            selected = density == preferences.effectiveRecentsColumnDensity()
            }
            content.text = density?.appearanceTitle ?? followGlobal(preferences.gridColumnDensity.appearanceTitle)
        case .reset:
            let resetKey: String
            if case .folder(let folder) = scope, folder.isSample {
                resetKey = "sample_reset_folder"
            } else if case .recents = scope {
                resetKey = "library_reset_recents"
            } else {
                resetKey = "library_reset_folder"
            }
            content.text = Bundle.localizedString(forKey: resetKey)
            content.textProperties.color = .mainColor
            content.textProperties.alignment = .center
        }
        if content.text != nil { cell.contentConfiguration = content }
        if selected {
            cell.accessibilityTraits.insert(.selected)
            cell.accessoryType = .checkmark
        }
        return cell
    }

    private func followGlobal(_ value: String) -> String {
        String(format: Bundle.localizedString(forKey: "library_follow_global_fmt"), value)
    }

    private func configureRatioTitle(_ ratio: CoverAspectRatio, in cell: UITableViewCell) {
        let title = UILabel()
        title.text = ratio.appearanceTitle
        title.font = .preferredFont(forTextStyle: .body)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0

        let button = UIButton(type: .system)
        button.contentHorizontalAlignment = .leading
        button.tintColor = .label
        button.setPreferredSymbolConfiguration(.init(pointSize: 17), forImageIn: .normal)
        button.setImage(UIImage(systemName: "questionmark.circle"), for: .normal)
        button.accessibilityLabel = String(format: Bundle.localizedString(forKey: "library_ratio_help_fmt"), ratio.appearanceTitle)
        button.addAction(UIAction { [weak button] _ in
            guard let button else { return }
            Vibration.selection.vibrate()
            GameConfigDescView(desc: ratio.appearanceDescription).install(source: button.imageView ?? button)
        }, for: .touchUpInside)
        let titleGroup = UIStackView(arrangedSubviews: [title, button])
        titleGroup.alignment = .center
        titleGroup.spacing = 12
        cell.contentView.addSubview(titleGroup)
        titleGroup.snp.makeConstraints { make in
            make.leading.equalTo(cell.contentView.layoutMarginsGuide)
            make.trailing.lessThanOrEqualTo(cell.contentView.layoutMarginsGuide)
            make.centerY.equalToSuperview()
            make.top.greaterThanOrEqualToSuperview().offset(4)
        }
        button.snp.makeConstraints { make in
            make.size.equalTo(44)
        }
    }

    private func configureCacheLimitCell(_ cell: UITableViewCell) {
        let limits = CoverCacheSizeLimit.allCases
        let currentIndex = limits.firstIndex(of: preferences.coverCacheSizeLimit) ?? 0

        let titleLabel = UILabel()
        titleLabel.text = Bundle.localizedString(forKey: "library_cover_cache_limit_short")
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label

        let valueLabel = UILabel()
        valueLabel.text = preferences.coverCacheSizeLimit.appearanceTitle
        valueLabel.font = .preferredFont(forTextStyle: .body)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = .secondaryLabel
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let headerRow = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 8

        let slider = UISlider()
        slider.minimumValue = 0
        slider.maximumValue = Float(max(limits.count - 1, 0))
        slider.value = Float(currentIndex)
        slider.minimumTrackTintColor = .mainColor
        slider.isContinuous = true
        slider.addAction(UIAction { [weak self, weak slider, weak valueLabel] _ in
            guard let self, let slider else { return }
            let stepped = Int(slider.value.rounded())
            let clamped = max(0, min(limits.count - 1, stepped))
            let newLimit = limits[clamped]
            if self.preferences.coverCacheSizeLimit != newLimit {
                Vibration.selection.vibrate()
                self.preferences.coverCacheSizeLimit = newLimit
                valueLabel?.text = newLimit.appearanceTitle
            }
        }, for: .valueChanged)
        let snapAction = UIAction { [weak slider] _ in
            guard let slider else { return }
            let stepped = Int(slider.value.rounded())
            let clamped = max(0, min(limits.count - 1, stepped))
            slider.setValue(Float(clamped), animated: true)
        }
        slider.addAction(snapAction, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let stack = UIStackView(arrangedSubviews: [headerRow, slider])
        stack.axis = .vertical
        stack.spacing = 10
        cell.contentView.addSubview(stack)
        stack.snp.makeConstraints { make in
            make.leading.trailing.equalTo(cell.contentView.layoutMarginsGuide)
            make.top.equalToSuperview().offset(14)
            make.bottom.equalToSuperview().offset(-14)
        }
    }

    private func configureCacheUsageCell(_ cell: UITableViewCell) {
        let titleLabel = UILabel()
        titleLabel.text = Bundle.localizedString(forKey: "library_cover_cache_used")
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label

        let sizeLabel = UILabel()
        if let coverCacheSize {
            sizeLabel.text = ByteCountFormatter.string(fromByteCount: coverCacheSize, countStyle: .file)
        } else {
            sizeLabel.text = Bundle.localizedString(forKey: "odr_cache_calculating")
        }
        sizeLabel.font = .preferredFont(forTextStyle: .subheadline)
        sizeLabel.adjustsFontForContentSizeCategory = true
        sizeLabel.textColor = .secondaryLabel

        let textStack = UIStackView(arrangedSubviews: [titleLabel, sizeLabel])
        textStack.axis = .vertical
        textStack.spacing = 4

        let hasCache = (coverCacheSize ?? 0) > 0
        let clearButton = UIButton(type: .system)
        clearButton.tintColor = .systemRed
        clearButton.setPreferredSymbolConfiguration(.init(pointSize: 17, weight: .regular), forImageIn: .normal)
        clearButton.setImage(UIImage(systemName: "trash"), for: .normal)
        clearButton.accessibilityLabel = Bundle.localizedString(forKey: "library_cover_cache_clear")
        clearButton.isEnabled = hasCache
        clearButton.alpha = hasCache ? 1.0 : 0.35
        clearButton.addAction(UIAction { [weak self] _ in
            guard let self, (self.coverCacheSize ?? 0) > 0 else { return }
            Vibration.selection.vibrate()
            self.confirmClearCoverCache()
        }, for: .touchUpInside)

        let rowStack = UIStackView(arrangedSubviews: [textStack, clearButton])
        rowStack.axis = .horizontal
        rowStack.alignment = .center
        rowStack.spacing = 12
        cell.contentView.addSubview(rowStack)
        rowStack.snp.makeConstraints { make in
            make.leading.trailing.equalTo(cell.contentView.layoutMarginsGuide)
            make.top.equalToSuperview().offset(12)
            make.bottom.equalToSuperview().offset(-12)
        }
        clearButton.snp.makeConstraints { make in
            make.size.equalTo(44)
        }
    }

    private func reloadCoverCacheSize() {
        GameCoverService.shared.diskCacheSize { [weak self] bytes in
            guard let self else { return }
            self.coverCacheSize = bytes
            self.reloadCacheUsageRow()
        }
    }

    private func reloadCacheUsageRow() {
        for (sectionIndex, section) in sections.enumerated() {
            if let rowIndex = section.rows.firstIndex(where: {
                if case .cacheUsage = $0 { return true }
                return false
            }) {
                tableView.reloadRows(at: [IndexPath(row: rowIndex, section: sectionIndex)], with: .none)
                return
            }
        }
    }

    private func confirmClearCoverCache() {
        let alert = UIAlertController(
            title: Bundle.localizedString(forKey: "odr_cache_delete_confirm_title"),
            message: Bundle.localizedString(forKey: "odr_cache_delete_confirm_msg"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "cancel"), style: .cancel))
        alert.addAction(UIAlertAction(
            title: Bundle.localizedString(forKey: "odr_action_delete"),
            style: .destructive
        ) { [weak self] _ in
            GameCoverService.shared.clearCache { [weak self] in
                guard let self else { return }
                self.coverCacheSize = 0
                self.reloadCacheUsageRow()
            }
        })
        present(alert, animated: true)
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        switch sections[indexPath.section].rows[indexPath.row] {
        case .scope, .extensions, .cacheLimitSlider, .cacheUsage: return false
        case .matchMissing: return !RetroRomCoverResolver.shared.matchingMissing
        default: return true
        }
    }

    // Compare persisted overrides (including inheritance) after the edit.
    private struct Snapshot: Equatable {
        let scope: AnalyticsEvent.AppearanceScope
        let priority: IconDisplayPriority?
        let ratio: CoverAspectRatio?
        let density: GridColumnDensity?
        let large: Bool
    }

    private var appearanceSnapshot: Snapshot {
        switch scope {
        case .global:
            return Snapshot(scope: .global, priority: preferences.iconPriority, ratio: preferences.coverAspectRatio,
                            density: preferences.gridColumnDensity, large: preferences.gridColumnDensity == .large)
        case .folder(let folder):
            let config = folder.displayConfig
            return Snapshot(scope: .folder, priority: config?.iconPriority, ratio: config?.coverAspectRatio,
                            density: config?.gridColumnDensity, large: preferences.effectiveColumnDensity(for: folder) == .large)
        case .recents:
            let config = preferences.recentsConfig
            return Snapshot(scope: .recents, priority: config?.iconPriority, ratio: config?.coverAspectRatio,
                            density: config?.gridColumnDensity, large: preferences.effectiveRecentsColumnDensity() == .large)
        }
    }

    private func recordChange(_ row: Row, from before: Snapshot) {
        let after = appearanceSnapshot
        guard before != after else { return }
        if case .folder(let folder) = scope, folder.isSample {
            let target: AnalyticsEvent.SampleFolderTarget?
            switch row {
            case .ratio: target = .aspectRatio
            case .density: target = .gridDensity
            case .reset: target = .resetFolder
            default: target = nil
            }
            if let target {
                AnalyticsService.shared.sampleLibrary(.editFolder, target: .folderEdit(target))
            }
            return
        }
        let service = AnalyticsService.shared
        switch row {
        case .priority(let priority):
            service.appearance(after.scope, .coverPriority, priority.map { $0 == .coverFirst ? .coverFirst : .snapshotFirst } ?? .default)
        case .ratio(let ratio):
            service.appearance(after.scope, .aspectRatio, ratio.flatMap { .init(rawValue: $0.rawValue) } ?? .default)
        case .density(let density):
            service.appearance(after.scope, .gridDensity, density.flatMap { .init(rawValue: $0.rawValue) } ?? .default)
        case .reset:
            service.appearance(after.scope, .reset, .default)
        default: return
        }
        if before.large != after.large {
            service.appearance(after.scope, .largeCards, after.large ? .on : .off)
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard self.tableView(tableView, shouldHighlightRowAt: indexPath) else { return }
        Vibration.selection.vibrate()
        let row = sections[indexPath.section].rows[indexPath.row]
        let before = appearanceSnapshot
        defer { recordChange(row, from: before) }
        switch row {
        case .priority(let priority):
            switch scope {
            case .global:
                if let priority { preferences.iconPriority = priority }
            case .folder(let folder):
                return updateFolder(folder) { $0.iconPriority = priority }
            case .recents:
                return updateRecents { $0.iconPriority = priority }
            }
        case .ratio(let ratio):
            switch scope {
            case .global:
                if let ratio { preferences.coverAspectRatio = ratio }
            case .folder(let folder):
                return updateFolder(folder) { $0.coverAspectRatio = ratio }
            case .recents:
                return updateRecents { $0.coverAspectRatio = ratio }
            }
        case .density(let density):
            switch scope {
            case .global:
                if let density { preferences.gridColumnDensity = density }
            case .folder(let folder):
                return updateFolder(folder) { $0.gridColumnDensity = density }
            case .recents:
                return updateRecents { $0.gridColumnDensity = density }
            }
        case .reset:
            switch scope {
            case .global:
                return
            case .folder(let folder):
                return updateFolder(folder) {
                    $0.iconPriority = nil
                    $0.coverAspectRatio = nil
                    $0.gridColumnDensity = nil
                }
            case .recents:
                preferences.recentsConfig = nil
                tableView.reloadData()
                return
            }
        case .matchMissing:
            let resolver = RetroRomCoverResolver.shared
            Task {
                let count = await resolver.matchMissing()
                let message = count.map { String(format: Bundle.localizedString(forKey: "library_auto_count"), $0) }
                    ?? Bundle.localizedString(forKey: "library_auto_unavailable")
                AppToastManager.shared.toast(message, context: .ui, level: count == nil ? .warning : .info)
            }
            return
        case .scope, .extensions, .cacheLimitSlider, .cacheUsage:
            return
        }
        tableView.reloadData()
    }

    private func updateFolder(_ folder: RetroRomFolderItem, reload: Bool = true, _ edit: (inout RetroRomFolderDisplayConfig) -> Void) {
        var config = folder.displayConfig ?? RetroRomFolderDisplayConfig()
        edit(&config)
        guard folder.updateDisplayConfig(config) else {
            let message = Bundle.localizedString(forKey: "library_appearance_save_failed")
            AppToastManager.shared.toast(message, context: .ui, level: .error)
            return
        }
        if reload { tableView.reloadData() }
    }

    private func updateRecents(_ edit: (inout RetroRomRecentsDisplayConfig) -> Void) {
        var config = preferences.recentsConfig ?? RetroRomRecentsDisplayConfig()
        edit(&config)
        preferences.recentsConfig = config.isEmpty ? nil : config
        tableView.reloadData()
    }
}

private extension IconDisplayPriority {
    var appearanceTitle: String {
        Bundle.localizedString(forKey: self == .snapshotFirst ? "library_snapshot_first" : "library_cover_first")
    }
}

private extension CoverAspectRatio {
    var appearanceTitle: String {
        Bundle.localizedString(forKey: "library_ratio_\(rawValue)")
    }

    var appearanceDescription: String {
        Bundle.localizedString(forKey: "library_ratio_\(rawValue)_desc")
    }
}

private extension GridColumnDensity {
    var appearanceTitle: String {
        Bundle.localizedString(forKey: "library_density_\(rawValue)")
    }
}

private extension CoverCacheSizeLimit {
    var appearanceTitle: String {
        switch self {
        case .mb512:     return "512 MB"
        case .gb1:       return "1 GB"
        case .gb2:       return "2 GB"
        case .gb4:       return "4 GB"
        case .unlimited: return Bundle.localizedString(forKey: "library_cover_cache_limit_unlimited")
        }
    }
}
