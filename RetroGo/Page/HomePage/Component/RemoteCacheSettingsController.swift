//
//  RemoteCacheSettingsController.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/26.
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

final class RemoteCacheSettingsController: UITableViewController {
    private var copies = [RemoteGameCache.Copy]()
    private var dataSummary: (count: Int, bytes: Int64) = (0, 0)
    private var refresh: Task<Void, Never>?
    private var updating = false

    init() {
        super.init(style: .insetGrouped)
        navigationItem.largeTitleDisplayMode = .never
        applyNavigationTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = 32
        tableView.register(RGSectionFooterView.self, forHeaderFooterViewReuseIdentifier: RGSectionFooterView.className)
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: .romCountChanged, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    @objc nonisolated private func libraryChanged() {
        Task { @MainActor [weak self] in
            guard let self, viewIfLoaded?.window != nil else { return }
            reload()
        }
    }

    @objc private func languageChanged() {
        applyNavigationTitle()
        tableView.reloadData()
    }

    private func applyNavigationTitle() {
        let title = smbText("storage")
        navigationItem.title = title
        let icon = IconRender.shared.settingsIcon(
            symbol: "externaldrive.connected.to.line.below",
            background: .systemBlue,
            size: CGSize(width: 22, height: 22)
        )
        navigationItem.titleView = Self.makeIconTitleView(title, icon: icon)
    }

    private func reload() {
        refresh?.cancel()
        refresh = Task { [weak self] in
            do {
                let copies = try await RemoteGameCache.shared.reconcile()
                let dataSummary = try await RemoteGameCache.shared.remotePersonalDataSummary()
                guard !Task.isCancelled, let self else { return }
                self.copies = copies
                self.dataSummary = dataSummary
                tableView.reloadData()
            } catch {
                if !Task.isCancelled { self?.smbAlert(error.localizedDescription) }
            }
        }
    }

    private func size(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: value)
    }

    private func bytes(_ retained: Bool) -> Int64 {
        copies.filter { $0.retained == retained }.reduce(0) { $0 + $1.bytes }
    }

    private func footerText(for section: Int) -> String? {
        switch section {
        case 1: return smbText("limitHint")
        case 2: return smbText("storageClearFooter")
        default: return nil
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        [3, 1, 4][section]
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard let text = footerText(for: section) else {
            return section < 2 ? UIView() : nil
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
        return section < 2 ? 8 : .leastNonzeroMagnitude
    }

    private func gameDataDetail() -> String {
        guard dataSummary.count > 0 else { return "0" }
        let formattedSize = size(dataSummary.bytes)
        if dataSummary.count == 1 {
            return String(format: smbText("gameDataSummaryOne"), formattedSize)
        }
        return String(format: smbText("gameDataSummaryMany"), dataSummary.count, formattedSize)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        switch indexPath.section {
        case 0:
            cell.selectionStyle = .none
            cell.textLabel?.text = smbText(["automatic", "pinned", "available"][indexPath.row])
            let available = try? URL.cachesDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
            cell.detailTextLabel?.text = indexPath.row == 2 ? available.map { size(Int64($0)) } ?? "—" : size(bytes(indexPath.row == 1))
        case 1:
            cell.textLabel?.text = smbText("limit")
            cell.detailTextLabel?.text = size(AppSettings.shared.remoteCacheByteLimit)
            cell.accessoryType = .disclosureIndicator
        default:
            switch indexPath.row {
            case 0:
                cell.textLabel?.text = smbText("cached")
                cell.accessoryType = .disclosureIndicator
                cell.detailTextLabel?.text = String(copies.count)
            case 1:
                cell.textLabel?.text = smbText("gameData")
                cell.accessoryType = .disclosureIndicator
                cell.detailTextLabel?.text = gameDataDetail()
            case 2:
                cell.textLabel?.text = smbText("clear")
                cell.textLabel?.textColor = bytes(false) > 0 ? .systemRed : .tertiaryLabel
            default:
                cell.textLabel?.text = smbText("clearPinned")
                cell.textLabel?.textColor = bytes(true) > 0 ? .systemRed : .tertiaryLabel
            }
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        guard !updating else { return false }
        switch indexPath.section {
        case 1: return true
        case 2:
            switch indexPath.row {
            case 0, 1: return true
            case 2: return bytes(false) > 0
            default: return bytes(true) > 0
            }
        default: return false
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        Vibration.selection.vibrate()
        if indexPath.section == 1 {
            let sheet = UIAlertController(title: smbText("limit"), message: smbText("limitHint"), preferredStyle: .actionSheet)
            for gb in AppConfig.shared.remoteCacheLimitOptionsGB {
                let limit = gb * 1_000_000_000
                let label = (limit == AppSettings.shared.remoteCacheByteLimit ? "✓  " : "") + size(limit)
                sheet.addAction(UIAlertAction(title: label, style: .default) { [weak self] _ in
                    Vibration.selection.vibrate()
                    guard let self else { return }
                    if limit < bytes(false) { confirm(limit) } else { apply(limit) }
                })
            }
            sheet.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
            sheet.popoverPresentationController?.sourceView = tableView.cellForRow(at: indexPath)
            present(sheet, animated: true)
        } else if indexPath.row == 0 {
            navigationController?.pushViewController(RemoteCachedGamesController(), animated: true)
        } else if indexPath.row == 1 {
            navigationController?.pushViewController(RemoteGameDataController(), animated: true)
        } else if indexPath.row == 2 {
            confirm(nil)
        } else {
            confirmClearPinned()
        }
    }

    private func confirm(_ limit: Int64?) {
        let alert = UIAlertController(title: smbText(limit == nil ? "clear" : "shrink"),
                                      message: smbText("clearHint"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("continue"), style: .destructive) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.apply(limit)
        })
        present(alert, animated: true)
    }

    private func confirmClearPinned() {
        let alert = UIAlertController(title: smbText("clearPinned"),
                                      message: smbText("clearPinnedHint"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("continue"), style: .destructive) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.applyClearPinned()
        })
        present(alert, animated: true)
    }

    private func apply(_ limit: Int64?) {
        updating = true
        let autoCount = copies.filter { !$0.retained }.count
        if let limit {
            AppSettings.shared.remoteCacheByteLimit = limit
            AnalyticsService.shared.remoteStorage(.changeLimit, value: "\(limit / 1_000_000_000)gb")
        }
        Task { [weak self] in
            do {
                let remaining = try await RemoteGameCache.shared.trim(to: limit ?? 0)
                if limit == nil {
                    AnalyticsService.shared.remoteStorage(.clearAuto, value: AnalyticsEvent.remoteCachedBucket(autoCount))
                }
                if remaining > (limit ?? 0) { self?.smbAlert(smbText("protected")) }
            } catch {
                self?.smbAlert(error.localizedDescription)
            }
            self?.updating = false
            self?.reload()
        }
    }

    private func applyClearPinned() {
        updating = true
        let pinnedCount = copies.filter(\.retained).count
        Task { [weak self] in
            do {
                let skipped = try await RemoteGameCache.shared.clearRetained()
                let cleared = max(0, pinnedCount - skipped)
                if cleared > 0 {
                    AnalyticsService.shared.remoteStorage(.clearPinned, value: AnalyticsEvent.remoteCachedBucket(cleared))
                }
                if skipped > 0 { self?.smbAlert(smbText("protected")) }
            } catch {
                self?.smbAlert(error.localizedDescription)
            }
            self?.updating = false
            self?.reload()
        }
    }
}
