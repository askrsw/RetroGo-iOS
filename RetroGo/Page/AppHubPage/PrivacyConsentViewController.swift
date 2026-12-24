//
//  PrivacyConsentViewController.swift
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
import SafariServices
import ObjcHelper

final class PrivacyConsentViewController: UIViewController {
    private let onConsent: () -> Void

    init(onConsent: @escaping () -> Void) {
        self.onConsent = onConsent
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        isModalInPresentation = true
        overrideUserInterfaceStyle = .dark
        sheetPresentationController?.preferredCornerRadius = 24
        sheetPresentationController?.detents = [.large()]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let scroll = UIScrollView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 20
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)

        let icon = UIImageView(image: UIImage(systemName: "hand.raised.fill"))
        icon.contentMode = .scaleAspectFit
        icon.tintColor = .mainColor
        icon.heightAnchor.constraint(equalToConstant: 56).isActive = true
        stack.addArrangedSubview(icon)
        let title = label("privacy_consent_title", style: .title1)
        title.accessibilityTraits.insert(.header)
        title.textAlignment = .center
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(label("privacy_consent_summary"))
        stack.addArrangedSubview(label("privacy_consent_exclusions"))

        var policy = UIButton.Configuration.plain()
        policy.title = Bundle.localizedString(forKey: "privacy_consent_policy")
        policy.image = UIImage(systemName: "safari")
        policy.imagePadding = 8
        policy.buttonSize = .large
        let link = UIButton(configuration: policy, primaryAction: UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            guard let url = URL(string: "https://matrix4x4.com/retrogo/policy") else { return }
            self?.present(SFSafariViewController(url: url), animated: true)
        })
        stack.addArrangedSubview(link)

        var agree = UIButton.Configuration.filled()
        agree.title = Bundle.localizedString(forKey: "privacy_consent_agree")
        agree.baseBackgroundColor = .mainColor
        agree.cornerStyle = .capsule
        agree.buttonSize = .large
        let button = UIButton(configuration: agree, primaryAction: UIAction { [weak self] _ in
            guard let self, !AppPrivacyConsent.isGranted else { return }
            Vibration.selection.vibrate()
            AppPrivacyConsent.grant()
            dismiss(animated: true, completion: onConsent)
        })
        stack.addArrangedSubview(button)

        let content = scroll.contentLayoutGuide
        let frame = scroll.frameLayoutGuide
        let center = stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        center.priority = .defaultHigh
        let fit = content.heightAnchor.constraint(equalTo: frame.heightAnchor)
        fit.priority = .defaultLow
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(greaterThanOrEqualTo: content.topAnchor, constant: 32),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -24),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            center, fit
        ])
    }

    private func label(_ key: String, style: UIFont.TextStyle = .body) -> UILabel {
        let label = UILabel()
        label.text = Bundle.localizedString(forKey: key)
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }
}
