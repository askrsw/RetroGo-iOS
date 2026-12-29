//
//  VersionHistoryViewController.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/29.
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

import ObjcHelper
import SwiftUI
import os

final class VersionHistoryViewController: UIViewController {
    static func open(in navigationController: UINavigationController?) {
        Vibration.selection.vibrate()
        AnalyticsService.shared.use(.versionHistory)
        navigationController?.pushViewController(VersionHistoryViewController(), animated: true)
    }

    private let state = VersionHistoryState()
    private var host: UIHostingController<VersionHistoryTimeline>?

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemGroupedBackground
        NotificationCenter.default.addObserver(self, selector: #selector(loadHistory), name: .languageChanged, object: nil)
        loadHistory()
    }

    @objc private func loadHistory() {
        let title = Bundle.localizedString(forKey: "appsetting_version_history")
        navigationItem.title = title
        let icon = IconRender.shared.settingsIcon(symbol: "clock.fill", background: .systemIndigo,
                                                 size: CGSize(width: 22, height: 22))
        navigationItem.titleView = Self.makeIconTitleView(title, icon: icon)

        let language = Bundle.currentSimpleLanguageKey()
        guard let document = VersionHistoryDocument.bundled(for: language) else {
            host?.view.isHidden = true
            navigationItem.rightBarButtonItem = nil
            var empty = UIContentUnavailableConfiguration.empty()
            empty.text = Bundle.localizedString(forKey: "version_history_unavailable")
            empty.image = UIImage(systemName: "clock")
            contentUnavailableConfiguration = empty
            return
        }

        contentUnavailableConfiguration = nil
        let index = UIBarButtonItem(image: UIImage(systemName: "list.bullet"), primaryAction: UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.state.showsIndex = true
        })
        index.accessibilityLabel = Bundle.localizedString(forKey: "version_history_index")
        navigationItem.rightBarButtonItem = index

        let page = VersionHistoryTimeline(document: document, languageKey: language, state: state) { [weak self] feature in
            Vibration.selection.vibrate()
            let detail = RetroGoFeatureDetailViewController(feature: feature)
            self?.navigationController?.pushViewController(detail, animated: true)
        }
        if let host {
            host.rootView = page
            host.view.isHidden = false
            return
        }
        let controller = UIHostingController(rootView: page)
        addChild(controller)
        controller.view.backgroundColor = .systemGroupedBackground
        controller.view.frame = view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(controller.view)
        controller.didMove(toParent: self)
        host = controller
    }
}

extension VersionHistoryDocument {
    static func bundled(for language: String) -> Self? {
        readDocument(language) ?? (language == "en" ? nil : readDocument("en"))
    }

    private static func readDocument(_ language: String) -> Self? {
        guard let url = Bundle.main.url(forResource: "version", withExtension: "xml",
                                        subdirectory: "Data/xmls/\(language)") else {
            RetroGoLogger.general.fault("Missing version history for language \(language, privacy: .public)")
            return nil
        }
        do {
            return try VersionHistoryDocument.parse(data: Data(contentsOf: url))
        } catch {
            RetroGoLogger.general.fault("Unable to load version history for \(language, privacy: .public): \(error.localizedDescription)")
            return nil
        }
    }
}
