//
//  SMBHelpController.swift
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

extension UIViewController {
    func openSMBHelp(fromError: Bool = false) {
        let help = SMBHelpController(style: .insetGrouped, fromError: fromError)
        if let nav = navigationController, nav.topViewController === self {
            nav.pushViewController(help, animated: true)
        } else {
            help.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak help] _ in
                Vibration.selection.vibrate()
                help?.dismiss(animated: true)
            })
            present(UINavigationController(rootViewController: help), animated: true)
        }
    }

    func addSMBHelp(to alert: UIAlertController) {
        alert.addAction(UIAlertAction(title: smbText("help"), style: .default) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.openSMBHelp(fromError: true)
        })
    }
}

private final class SMBHelpController: UITableViewController {
    private enum Section: Int, CaseIterable { case connect, problems, agent }
    private let fromError: Bool
    private let steps = ["share", "network", "login"]
    private let problems = ["missingDevice", "timeout", "emptyShare"]
    private var expanded = Set<Int>()
    private var shareGuide = false
    private var preview = false
    private var copied = false
    private var reset: Task<Void, Never>?
    private var prompt: String { smbText("agentPrompt") }

    init(style: UITableView.Style, fromError: Bool = false) {
        self.fromError = fromError
        super.init(style: style)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        AnalyticsService.shared.remoteHelp(.open, fromError: fromError)
        title = smbText("help")
        navigationItem.largeTitleDisplayMode = .never
        tableView.sectionHeaderTopPadding = 0
        tableView.estimatedRowHeight = 64
        tableView.rowHeight = UITableView.automaticDimension
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 36
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = 32
        tableView.contentInset.bottom = 24
        tableView.register(RGSectionHeaderView.self, forHeaderFooterViewReuseIdentifier: RGSectionHeaderView.className)
        tableView.register(RGSectionFooterView.self, forHeaderFooterViewReuseIdentifier: RGSectionFooterView.className)
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
    }

    @objc private func languageChanged() {
        title = smbText("help")
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section.allCases[section] {
        case .connect: return steps.count
        case .problems: return problems.count
        case .agent: return preview ? 3 : 2
        }
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionHeaderView.className) as? RGSectionHeaderView
            ?? RGSectionHeaderView(reuseIdentifier: RGSectionHeaderView.className)
        header.text = smbText(["helpSteps", "helpProblems", "helpAgent"][section])
        return header
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        UITableView.automaticDimension
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == Section.agent.rawValue else { return UIView() }
        let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionFooterView.className) as? RGSectionFooterView
            ?? RGSectionFooterView(reuseIdentifier: RGSectionFooterView.className)
        footer.text = smbText("agentHint")
        return footer
    }

    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section == Section.agent.rawValue ? UITableView.automaticDimension : 12
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.directionalLayoutMargins.top = 9
        content.directionalLayoutMargins.bottom = 9
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        content.secondaryTextProperties.color = .secondaryLabel
        content.imageProperties.tintColor = .systemBlue
        content.imageProperties.reservedLayoutSize = CGSize(width: 26, height: 26)
        let i = path.row
        func disclosure(_ open: Bool) {
            let chevron = UIImageView(image: UIImage(systemName: open ? "chevron.up" : "chevron.down",
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small)))
            chevron.tintColor = .secondaryLabel
            cell.accessoryView = chevron
            cell.accessibilityValue = smbText(open ? "expanded" : "collapsed")
        }
        switch Section.allCases[path.section] {
        case .connect:
            content.image = UIImage(systemName: "\(i + 1).circle.fill")
            content.text = smbText("help_" + steps[i])
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.secondaryText = smbText("help_" + steps[i] + "_body")
            if i == 0 {
                disclosure(shareGuide)
                if shareGuide { content.secondaryText?.append("\n\n" + smbText("helpPlatforms")) }
            } else {
                cell.selectionStyle = .none
            }
        case .problems:
            let key = "help_" + problems[i]
            content.image = UIImage(systemName: ["network", "clock", "lock.open"][i])
            content.text = smbText(key)
            if expanded.contains(i) { content.secondaryText = smbText(key + "_body") }
            disclosure(expanded.contains(i))
        case .agent where i == 0:
            content.text = smbText(copied ? "promptCopied" : "copyPrompt")
            content.textProperties.color = copied ? .systemGreen : .systemBlue
            content.imageProperties.tintColor = content.textProperties.color
            content.image = UIImage(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
        case .agent where i == 1:
            content.text = smbText(preview ? "hidePrompt" : "showPrompt")
            content.image = UIImage(systemName: "text.alignleft")
            disclosure(preview)
        case .agent:
            content.text = prompt
            content.textProperties.font = .preferredFont(forTextStyle: .subheadline)
            content.imageProperties.reservedLayoutSize = .zero
            cell.selectionStyle = .none
        }
        cell.contentConfiguration = content
        if cell.selectionStyle != .none { cell.accessibilityTraits.insert(.button) }
        return cell
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt path: IndexPath) -> IndexPath? {
        switch Section.allCases[path.section] {
        case .connect: return path.row == 0 ? path : nil
        case .problems: return path
        case .agent: return path.row < 2 ? path : nil
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        Vibration.selection.vibrate()
        switch Section.allCases[path.section] {
        case .connect:
            shareGuide.toggle()
            tableView.reloadRows(at: [path], with: .automatic)
        case .problems:
            if !expanded.insert(path.row).inserted { expanded.remove(path.row) }
            tableView.reloadRows(at: [path], with: .automatic)
        case .agent where path.row == 0:
            UIPasteboard.general.string = prompt
            AnalyticsService.shared.remoteHelp(.copyPrompt, fromError: fromError)
            copied = true
            tableView.reloadRows(at: [path], with: .none)
            UIAccessibility.post(notification: .announcement, argument: smbText("promptCopied"))
            reset?.cancel()
            reset = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                self.copied = false
                self.tableView.reloadRows(at: [path], with: .none)
            }
        case .agent:
            preview.toggle()
            if preview { AnalyticsService.shared.remoteHelp(.previewPrompt, fromError: fromError) }
            tableView.reloadSections(IndexSet(integer: path.section), with: .automatic)
            if preview { tableView.scrollToRow(at: path, at: .top, animated: true) }
        }
    }
}
