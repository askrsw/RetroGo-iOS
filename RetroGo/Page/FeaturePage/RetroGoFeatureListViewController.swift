//
//  RetroGoFeatureListViewController.swift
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

/// Full list of all RetroGo feature guides grouped by usage scenario category.
final class RetroGoFeatureListViewController: UITableViewController {
    private static let cellID = "FeatureListCell"

    private struct SectionGroup {
        let category: RetroGoFeatureCategory
        let items: [RetroGoFeatureItem]
    }

    private var features: [RetroGoFeatureItem]
    private var groups: [SectionGroup] = []

    init(features: [RetroGoFeatureItem]) {
        self.features = features
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellID)
        tableView.register(RGSectionHeaderView.self, forHeaderFooterViewReuseIdentifier: RGSectionHeaderView.className)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 36
        rebuildGroups()
        updateLocalizedTitle()
        NotificationCenter.default.addObserver(self, selector: #selector(languageDidChange), name: .languageChanged, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func languageDidChange() {
        features = RetroGoFeatureCatalog.loadAll()
        rebuildGroups()
        updateLocalizedTitle()
        tableView.reloadData()
    }

    private func updateLocalizedTitle() {
        let title = Bundle.localizedString(forKey: "features_all_title")
        navigationItem.title = title
        let icon = IconRender.shared.settingsIcon(
            symbol: "sparkles",
            background: .systemOrange,
            size: CGSize(width: 22, height: 22)
        )
        navigationItem.titleView = Self.makeIconTitleView(title, icon: icon)
    }

    private func rebuildGroups() {
        groups = RetroGoFeatureCategory.allCases.compactMap { category in
            let matched = features.filter { $0.resolvedCategory == category }
            return matched.isEmpty ? nil : SectionGroup(category: category, items: matched)
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        groups.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].items.count
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionHeaderView.className) as? RGSectionHeaderView
        header?.text = groups[section].category.localizedTitle
        return header
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellID, for: indexPath)
        let item = groups[indexPath.section].items[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.image = IconRender.shared.settingsIcon(
            symbol: item.iconSymbol,
            background: item.accentColor,
            size: CGSize(width: 34, height: 34)
        )
        content.text = item.localizedShortTitle
        content.textProperties.font = .systemFont(ofSize: 16, weight: .semibold)
        content.textProperties.numberOfLines = 1
        content.secondaryText = item.localizedTitle
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 2
        content.textToSecondaryTextVerticalPadding = 4
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        Vibration.selection.vibrate()
        let item = groups[indexPath.section].items[indexPath.row]
        let detail = RetroGoFeatureDetailViewController(feature: item)
        navigationController?.pushViewController(detail, animated: true)
    }
}
