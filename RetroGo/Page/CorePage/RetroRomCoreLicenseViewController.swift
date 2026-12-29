//
//  RetroRomCoreLicenseViewController.swift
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

final class RetroRomCoreLicenseViewController: UIViewController {
    let textView = UITextView(frame: .zero)

    let showName: String
    let fileName: String

    init(showName: String, fileName: String) {
        self.showName = showName
        self.fileName = fileName
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.title = showName
        navigationItem.largeTitleDisplayMode = .never
        // Core details present a sheet. About pushes onto the existing navigation stack.
        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "xmark.circle"), style: .plain, target: self, action: #selector(close))
        }
        view.backgroundColor = .systemBackground

        setupTextView()
        loadLicenseContent()
    }

    @objc
    private func close() {
        Vibration.selection.vibrate()
        navigationController?.dismiss(animated: true)
    }

    private func setupTextView() {
        view.addSubview(textView)
        textView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        // Native UITextView setup
        // 1. Monospaced font, suited to code/license text
        textView.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedSystemFont(ofSize: 13, weight: .regular))
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = .label

        // 2. Interaction
        textView.isEditable = false       // Read-only
        textView.isSelectable = true      // Selectable for copying

        // 3. Layout
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 32, right: 16)
        textView.showsVerticalScrollIndicator = true
        textView.backgroundColor = .clear // Follows self.view

        // 4. Auto-detect links (built in)
        textView.dataDetectorTypes = .link
    }

    private func loadLicenseContent() {
        guard let url = Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "Data/licenses") else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            textView.text = text
        } catch {
            textView.text = "Error reading license file:\n\(error.localizedDescription)"
            textView.textColor = .systemRed
        }
    }
}
