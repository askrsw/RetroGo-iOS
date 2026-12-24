//
//  PlatformDefaultCoreViewController.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/13.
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
import RACoordinator

final class PlatformDefaultCoreViewController: UITableViewController {
    private static let cellReuseID = "PlatformDefaultCoreCell"

    private let preferences = PlatformDefaultCorePreferences.shared
    private var groups: [PlatformCoreGroup] = []

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        AnalyticsService.shared.use(.defaultCoresPage)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.largeTitleDisplayMode = .never
        let title = Bundle.localizedString(forKey: "appsetting_default_cores")
        navigationItem.title = title
        navigationItem.titleView = makeTitleView(title: title)

        tableView.tintColor = .mainColor
        tableView.estimatedRowHeight = 60
        tableView.rowHeight = UITableView.automaticDimension
        tableView.sectionHeaderTopPadding = 0
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 44
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = 32
        tableView.register(RGSectionHeaderView.self, forHeaderFooterViewReuseIdentifier: RGSectionHeaderView.className)
        tableView.register(RGSectionFooterView.self, forHeaderFooterViewReuseIdentifier: RGSectionFooterView.className)

        groups = preferences.allPlatformGroups()
    }

    private func makeTitleView(title: String) -> UIView? {
        let icon = IconRender.shared.settingsIcon(
            symbol: "cpu.fill",
            background: .systemOrange,
            size: CGSize(width: 28, height: 28)
        )
        return Self.makeIconTitleView(title, icon: icon)
    }

    // MARK: - UITableViewDataSource

    override func numberOfSections(in tableView: UITableView) -> Int {
        groups.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].cores.count
    }

    private var showsFreeCoreFooter: Bool {
        !AppStorePurchaseManager.hasLocallyValidCachedProEntitlement
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionHeaderView.className) as? RGSectionHeaderView
            ?? RGSectionHeaderView(reuseIdentifier: RGSectionHeaderView.className)
        header.topInset = section == 0 ? 12 : 18
        header.text = platformDisplayName(for: groups[section])
        return header
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        UITableView.automaticDimension
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard let text = footerText(for: section) else {
            return section < groups.count - 1 ? UIView() : nil
        }
        let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionFooterView.className) as? RGSectionFooterView
            ?? RGSectionFooterView(reuseIdentifier: RGSectionFooterView.className)
        footer.text = text
        return footer
    }

    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        if footerText(for: section) != nil {
            return UITableView.automaticDimension
        }
        return section < groups.count - 1 ? 8 : .leastNonzeroMagnitude
    }

    private func footerText(for section: Int) -> String? {
        guard showsFreeCoreFooter else { return nil }
        let group = groups[section]
        guard let freeId = group.freeCoreId,
              let freeCore = group.cores.first(where: { $0.coreId == freeId }) else {
            return nil
        }
        return String(
            format: Bundle.localizedString(forKey: "default_cores_free_core_fmt"),
            freeCore.coreName
        )
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellReuseID)
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: Self.cellReuseID)

        let group = groups[indexPath.section]
        let core = group.cores[indexPath.row]
        let selectedCoreId = preferences.defaultCoreId(for: group.platformId)

        var content = cell.defaultContentConfiguration()
        content.text = core.coreName
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.color = .label

        content.secondaryText = coreSummary(for: core)
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        content.textToSecondaryTextVerticalPadding = 3

        let iconSize = CGSize(width: 30, height: 30)
        if let key = core.coreIcon {
            content.image = IconRender.shared.platformIcon(key: key, size: iconSize)
        } else {
            content.image = UIImage(systemName: "cpu.fill")
            content.imageProperties.tintColor = .label
        }
        content.imageProperties.reservedLayoutSize = iconSize
        content.imageToTextPadding = 12
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)

        cell.contentConfiguration = content
        cell.accessoryType = (core.coreId == selectedCoreId) ? .checkmark : .none
        cell.tintColor = .mainColor
        cell.selectionStyle = .none

        return cell
    }

    // MARK: - UITableViewDelegate

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let group = groups[indexPath.section]
        guard group.isMultiCore else { return }

        let core = group.cores[indexPath.row]
        guard preferences.defaultCoreId(for: group.platformId) != core.coreId else { return }

        Vibration.selection.vibrate()
        preferences.setDefaultCoreId(core.coreId, for: group.platformId)
        if preferences.defaultCoreId(for: group.platformId) == core.coreId {
            AnalyticsService.shared.coreChanged(.platformDefault, core: core, group: group)
        }
        for row in 0..<group.cores.count {
            let ip = IndexPath(row: row, section: indexPath.section)
            tableView.cellForRow(at: ip)?.accessoryType = (row == indexPath.row) ? .checkmark : .none
        }
    }

    // MARK: - Helpers

    private func platformDisplayName(for group: PlatformCoreGroup) -> String {
        switch group.platformId {
        case "nes":                  return "NES / Famicom"
        case "super_nes":            return "SNES / Super Famicom"
        case "game_boy":             return "Game Boy / Game Boy Color"
        case "game_boy_advance":     return "Game Boy Advance"
        case "nintendo_64":          return "Nintendo 64"
        case "nds":                  return "Nintendo DS"
        case "playstation":          return "PlayStation"
        case "playstation_portable": return "PSP"
        case "master_system":        return "Master System / Game Gear / SG-1000"
        case "mega_drive":           return "Mega Drive / Genesis / Sega CD"
        case "sega_saturn":          return "Sega Saturn"
        case "dreamcast":            return "Dreamcast / Naomi"
        case "pc_engine":            return "PC Engine / TurboGrafx-16"
        case "pc_fx":                return "PC-FX"
        case "mame":                 return "Arcade (MAME)"
        case "dos":                  return "DOS"
        default:
            return group.cores.first?.systemName ?? group.platformId
        }
    }

    private func coreSummary(for core: EmuCoreInfoItem) -> String {
        let key = "default_core_desc_\(core.coreId)"
        let localized = Bundle.localizedString(forKey: key)
        return localized == key ? (core.desc ?? core.displayName) : localized
    }
}
