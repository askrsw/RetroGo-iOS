//
//  AboutViewController.swift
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
import SafariServices
import SwiftUI
import XMLTextRenderKit
import os

final class AboutViewController: UIViewController {
    private var host: UIHostingController<AboutPage>?

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemGroupedBackground
        NotificationCenter.default.addObserver(self, selector: #selector(reloadPage), name: .languageChanged, object: nil)
        reloadPage()
    }

    @objc private func reloadPage() {
        let title = Bundle.localizedString(forKey: "appsetting_about")
        navigationItem.title = title
        let icon = IconRender.shared.settingsIcon(symbol: "info.circle.fill", background: .systemBlue,
                                                 size: CGSize(width: 22, height: 22))
        navigationItem.titleView = Self.makeIconTitleView(title, icon: icon)

        let language = Bundle.currentSimpleLanguageKey()
        let history = VersionHistoryDocument.bundled(for: language)
        let page = AboutPage(language: language, version: AppConfig.versionAndBuild,
                             months: Array((history?.months ?? []).suffix(12))) { [weak self] destination in
            self?.open(destination)
        }
        if let host {
            host.rootView = page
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

    private func open(_ destination: AboutPage.Destination) {
        switch destination {
        case .history:
            VersionHistoryViewController.open(in: navigationController)
        case .license:
            Vibration.selection.vibrate()
            let viewer = RetroRomCoreLicenseViewController(showName: "GNU GPLv3", fileName: "gpl-3.0.txt")
            navigationController?.pushViewController(viewer, animated: true)
        case .acknowledgments:
            Vibration.selection.vibrate()
            showAcknowledgments()
        case .website(let site):
            Vibration.selection.vibrate()
            guard let url = URL(string: site.rawValue) else { return }
            present(SFSafariViewController(url: url), animated: true)
        }
    }

    private func showAcknowledgments() {
        let language = Bundle.currentSimpleLanguageKey()
        func document(_ language: String) -> URL? {
            Bundle.main.url(forResource: "acknowledgments", withExtension: "xml", subdirectory: "Data/xmls/\(language)")
        }
        guard let url = document(language) ?? document("en") else {
            RetroGoLogger.general.fault("Missing acknowledgments for language \(language, privacy: .public)")
            AppToastManager.shared.toast(Bundle.localizedString(forKey: "about_acknowledgments_unavailable"),
                                         context: .ui, level: .error)
            return
        }
        let config = XMLRenderConfig()
        config.mainColor = .mainColor
        let icon = IconRender.shared.settingsIcon(symbol: "heart.fill", background: .systemPink,
                                                 size: CGSize(width: 22, height: 22))
        let viewer = XMLTextRenderViewController(xmlUrl: url, title: Bundle.localizedString(forKey: "appsetting_acknowledgments"),
                                                 icon: icon, config: config, usesDynamicType: true)
        navigationController?.pushViewController(viewer, animated: true)
    }
}
