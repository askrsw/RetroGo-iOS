//
//  AppSettingViewController.swift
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
import MessageUI
import ObjcHelper
import RACoordinator
import GameController
import XMLTextRenderKit

final class AppSettingViewController: UIViewController {
    private lazy var tableView  = self.configUI()
    private lazy var dataSource = self.configDS()
    private lazy var proButton = AppSettingProButton(target: self, action: #selector(purchaseAction(_:)))
    private var entitlementRefreshTask: Task<Void, Never>?

    deinit {
        entitlementRefreshTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground
        navigationItem.title = Bundle.localizedString(forKey: "settings_main_title")

        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always

        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: proButton)

        _ = tableView
        _ = dataSource

        applySnapshot(animated: false)

        proButton.reloadPurchaseState()
        NotificationCenter.default.addObserver(self, selector: #selector(purchaseStateDidChange(_:)), name: .appStorePurchaseStateDidChange, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        proButton.reloadPurchaseState()
        refreshPurchaseState()
    }
}

extension AppSettingViewController {
    typealias DataSource = UITableViewDiffableDataSource<Section, Item>
    typealias Snapshot   = NSDiffableDataSourceSnapshot<Section, Item>

    enum Section: Hashable {
        case main, game, about
    }

    enum Item: Hashable {

        // main section
        case systemHomepage // System home page switch
        case languageFollowSystem // Follow system language switch
        case language(String, String) // Language option (key, displayName)
        case uiHaptic

        // game section
        case globalGameSettings
        case defaultCores
        case libraryAppearance
        case remoteCache
        case odrResources

        // about
        case about
        case versionHistory
        case contactUs
        case rattingApp
    }

    private func configUI() -> UITableView {
        let tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.delegate = self
        tableView.estimatedRowHeight = 50
        tableView.tintColor = .mainColor
        view.addSubview(tableView)
        // Extend edge-to-edge so the scroll view passes UNDER the nav bar.
        // UIKit needs an under-bar scroll view to drive the large-title
        // collapse animation; clipping to `safeAreaLayoutGuide` would leave
        // the bar with nothing to track and the small-title fallback would
        // never appear. Content inset is adjusted automatically via the
        // default `contentInsetAdjustmentBehavior = .automatic`.
        tableView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        tableView.tableFooterView = makeVersionFooterView()
        return tableView
    }

    private func makeVersionFooterView() -> UIView {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? ""
        let build = (info?["CFBundleVersion"] as? String) ?? ""
        let text: String
        if !version.isEmpty && !build.isEmpty {
            text = "RetroGo \(version) (\(build))"
        } else if !version.isEmpty {
            text = "RetroGo \(version)"
        } else {
            text = "RetroGo"
        }

        let footer = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 48))
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .tertiaryLabel
        label.textAlignment = .center
        label.isUserInteractionEnabled = true
        label.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(handleVersionLongPress(_:))))
        footer.addSubview(label)
        label.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview().offset(16).priority(.high)
            make.trailing.lessThanOrEqualToSuperview().offset(-16).priority(.high)
        }
        return footer
    }

    @objc private func handleVersionLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        Vibration.selection.vibrate()
        UIPasteboard.general.string = AnalyticsKeychain.installID.uuidString
        AppToastManager.shared.toast(
            Bundle.localizedString(forKey: "appsetting_install_id_copied"),
            context: .ui,
            level: .info
        )
    }

    private func configDS() -> DataSource {
        let ds = DataSource(tableView: tableView) { [weak self] tableView, indexPath, item in
            guard let self = self else { return nil }

            let cellBuilder = {
                if let cell = tableView.dequeueReusableCell(withIdentifier: "UITableViewCell") {
                    return cell
                } else {
                    return UITableViewCell(style: .default, reuseIdentifier: "UITableViewCell")
                }
            }

            // Shared geometry for every leading icon on this page. Using
            // the same size for the squircle icons and the language-row
            // dot keeps the text leading edge aligned across all rows.
            // Color semantics follow `12_ui_design_system.md`
            // (AppSetting color convention).
            let iconSize = CGSize(width: 28, height: 28)

            switch item {
            case .systemHomepage:
                let switchControl = UISwitch()
                switchControl.isOn = AppSettings.shared.systemHomePage
                switchControl.onTintColor = .mainColor
                switchControl.addTarget(self, action: #selector(systemHomepageChanged(_:)), for: .valueChanged)
                let cell = cellBuilder()
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "house.fill",
                    background: .systemBlue,
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_use_system_homepage")
                cell.accessoryView = switchControl
                return cell
            case .uiHaptic:
                let switchControl = UISwitch()
                switchControl.isOn = AppSettings.shared.isUIFeedbackEnabled
                switchControl.onTintColor = .mainColor
                switchControl.addTarget(self, action: #selector(uiHapticChanged(_:)), for: .valueChanged)
                let cell = cellBuilder()
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "hand.tap.fill",
                    background: .systemPink,
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_ui_haptic_feedback")
                cell.accessoryView = switchControl
                return cell
            case .languageFollowSystem:
                let switchControl = UISwitch()
                switchControl.isOn = AppSettings.shared.languageFollowSystem
                switchControl.onTintColor = .mainColor
                switchControl.addTarget(self, action: #selector(languageFollowSystemChanged(_:)), for: .valueChanged)
                let cell = cellBuilder()
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "globe",
                    background: .systemIndigo,
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_language_follow_system")
                cell.accessoryView = switchControl
                return cell
            case .language(let key, let displayName):
                // Sub-row radio selection — intentionally keeps the small
                // dot pattern (not a colored squircle) per design doc.
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.dotImage(size: iconSize, color: .mainColor)
                cell.textLabel?.text = displayName
                cell.accessoryType = Bundle.currentLanguage() == key ? .checkmark : .none
                return cell

            case .globalGameSettings:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "slider.horizontal.3",
                    background: .mainColor,
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "configpage_global_setting")
                cell.accessoryType = .disclosureIndicator
                return cell
            case .defaultCores:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "cpu.fill",
                    background: .systemOrange,
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_default_cores")
                cell.accessoryType = .disclosureIndicator
                return cell
            case .libraryAppearance:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "rectangle.3.group.fill", background: .systemIndigo, size: iconSize)
                cell.textLabel?.text = Bundle.localizedString(forKey: "library_appearance")
                cell.accessoryType = .disclosureIndicator
                return cell
            case .remoteCache:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "externaldrive.connected.to.line.below", background: .systemBlue, size: iconSize)
                cell.textLabel?.text = smbText("storage")
                cell.accessoryType = .disclosureIndicator
                return cell
            case .odrResources:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "externaldrive.fill",
                    background: .systemTeal,
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_odr_resources")
                cell.accessoryType = .disclosureIndicator
                return cell
            case .versionHistory:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "clock.fill",
                    background: .systemIndigo,
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_version_history")
                cell.accessoryType = .disclosureIndicator
                return cell
            case .about:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "info.circle.fill",
                    background: .systemBlue,
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_about")
                cell.accessoryType = .disclosureIndicator
                return cell
            case .contactUs:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "envelope.fill",
                    background: UIColor(red: 0.11, green: 0.56, blue: 0.91, alpha: 1.0),
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_contact_us")
                cell.accessoryType = .disclosureIndicator
                return cell
            case .rattingApp:
                let cell = cellBuilder()
                cell.accessoryView = nil
                cell.imageView?.image = IconRender.shared.settingsIcon(
                    symbol: "star.bubble.fill",
                    background: UIColor(red: 0.78, green: 0.56, blue: 0.06, alpha: 1.0),
                    size: iconSize
                )
                cell.textLabel?.text = Bundle.localizedString(forKey: "appsetting_rating_app")
                cell.accessoryType = .disclosureIndicator
                return cell
            }
        }
        return ds
    }

    private func applySnapshot(animated: Bool) {
        var snapshot = Snapshot()
        snapshot.appendSections([.main, .game, .about])

        var mainItems: [Item] = [.systemHomepage, .uiHaptic, .languageFollowSystem]
        if !AppSettings.shared.languageFollowSystem {
            let languageItems = Bundle.languages().map { Item.language($0[0], $0[1]) }
            mainItems.append(contentsOf: languageItems)
        }
        snapshot.appendItems(mainItems, toSection: .main)

        let gameItems: [Item] = [.globalGameSettings, .defaultCores, .libraryAppearance, .remoteCache, .odrResources]
        snapshot.appendItems(gameItems, toSection: .game)

        let aboutItems: [Item] = [.about, .versionHistory, .contactUs, .rattingApp]
        snapshot.appendItems(aboutItems, toSection: .about)

        dataSource.apply(snapshot, animatingDifferences: animated)
    }
}

extension AppSettingViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        50
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        switch item {
        case .language: return true
        case .globalGameSettings, .defaultCores, .libraryAppearance, .remoteCache, .odrResources: return true
        case .about, .versionHistory, .contactUs, .rattingApp: return true
        default: return false
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }

        switch item {
        case .language(let key, _): changeLanguage(key: key)
        case .globalGameSettings: showGlobalGameSettings()
        case .defaultCores: showDefaultCores()
        case .libraryAppearance:
            Vibration.selection.vibrate()
            let controller = RetroRomLibraryAppearanceViewController(scope: .global, showCacheManagement: true)
            navigationController?.pushViewController(controller, animated: true)
        case .remoteCache:
            Vibration.selection.vibrate()
            navigationController?.pushViewController(RemoteCacheSettingsController(), animated: true)
        case .odrResources: showODRResources()
        case .about: showAbout()
        case .versionHistory: showVersionHistory()
        case .contactUs: emailToHaharsw()
        case .rattingApp: openAppStoreReview()
        default: break
        }
    }
}

extension AppSettingViewController {
    private func openAppStoreReview() {
        AnalyticsService.shared.use(.rateApp)
        let urlString = "itms-apps://itunes.apple.com/app/id\(6758611562)?action=write-review"
        if let url = URL(string: urlString), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    private func showVersionHistory() {
        Vibration.selection.vibrate()

        let languageKey = Bundle.currentSimpleLanguageKey()
        if let url = Bundle.main.url(forResource: "version", withExtension: "xml", subdirectory: "Data/xmls/\(languageKey)") {
            AnalyticsService.shared.use(.versionHistory)
            let title = Bundle.localizedString(forKey: "appsetting_version_history")
            let config = XMLRenderConfig()
            config.mainColor = .mainColor
            let icon = IconRender.shared.settingsIcon(symbol: "clock.fill", background: .systemIndigo, size: CGSize(width: 22, height: 22))
            let controller = XMLTextRenderViewController(xmlUrl: url, title: title, icon: icon, config: config)
            navigationController?.pushViewController(controller, animated: true)
        }
    }

    private func showGlobalGameSettings() {
        Vibration.selection.vibrate()
        let session = GameConfigSession(scope: .global, core: nil, game: nil)
        let controller = GameConfigViewController(session: session, applyInputBinding: false, showCloseButton: false)
        navigationController?.pushViewController(controller, animated: true)
    }

    private func showDefaultCores() {
        Vibration.selection.vibrate()
        let controller = PlatformDefaultCoreViewController()
        navigationController?.pushViewController(controller, animated: true)
    }

    private func showODRResources() {
        Vibration.selection.vibrate()
        let controller = ODRResourceViewController()
        navigationController?.pushViewController(controller, animated: true)
    }

    private func showAbout() {
        Vibration.selection.vibrate()

        let languageKey = Bundle.currentSimpleLanguageKey()
        if let url = Bundle.main.url(forResource: "about", withExtension: "xml", subdirectory: "Data/xmls/\(languageKey)") {
            AnalyticsService.shared.use(.about)
            let title = Bundle.localizedString(forKey: "appsetting_about")
            let config = XMLRenderConfig()
            config.mainColor = .mainColor
            let icon =  IconRender.shared.settingsIcon(symbol: "info.circle.fill", background: .systemBlue, size: CGSize(width: 22, height: 22))
            let controller = XMLTextRenderViewController(xmlUrl: url, title: title, icon: icon, config: config, commandHandlers: [
                "openAcknowledgments": {
                    guard let activeController = UIViewController.currentActive() else { return }
                    guard let url = Bundle.main.url(forResource: "acknowledgments", withExtension: "xml", subdirectory: "Data/xmls/\(languageKey)") else { return }
                    let title = Bundle.localizedString(forKey: "appsetting_acknowledgments")
                    let c = XMLTextRenderViewController(xmlUrl: url, title: title, config: config)
                    activeController.navigationController?.pushViewController(c, animated: true)
                }
            ])
            navigationController?.pushViewController(controller, animated: true)
        }
    }

    private static let feedbackAddress = "askrsw@163.com"

    private func emailToHaharsw() {
        let appVersion  = Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? ""
        let subject = "RetroGo \(Bundle.localizedString(forKey: "appsetting_mail_subject")) - \(appVersion)"

        guard MFMailComposeViewController.canSendMail() else {
            // No account in the system Mail app (or Mail removed, or the Simulator):
            // hand the mail to the default mail app, and say so when there is none.
            openMailtoOrExplain(subject: subject)
            return
        }

        let mailCompose = MFMailComposeViewController()
        mailCompose.setSubject(subject)
        mailCompose.setToRecipients([Self.feedbackAddress])
        mailCompose.setMessageBody(feedbackEmailBody(), isHTML: false)
        mailCompose.mailComposeDelegate = self
        present(mailCompose, animated: true, completion: nil)
    }

    private func openMailtoOrExplain(subject: String) {
        // queryItems leaves & = + unescaped, which would cut the subject or body short.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        func encode(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        let link = "mailto:\(Self.feedbackAddress)?subject=\(encode(subject))&body=\(encode(feedbackEmailBody()))"
        guard let url = URL(string: link) else {
            showCannotSendMailAlert()
            return
        }
        UIApplication.shared.open(url) { [weak self] opened in
            if !opened {
                self?.showCannotSendMailAlert()
            }
        }
    }

    private func showCannotSendMailAlert() {
        let address = Self.feedbackAddress
        let alert = UIAlertController(
            title: Bundle.localizedString(forKey: "appsetting_notlogin_mailbox"),
            message: String(format: Bundle.localizedString(forKey: "appsetting_no_mail_app_fmt"), address),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "appsetting_copy_email"), style: .default) { _ in
            UIPasteboard.general.string = address
            AppToastManager.shared.toast(Bundle.localizedString(forKey: "appsetting_email_copied"), context: .ui, level: .success)
        })
        present(alert, animated: true)
    }

    /// Builds a plain-text email body pre-filled with app and device diagnostics
    /// so feedback is immediately actionable without asking the user to
    /// copy-paste details manually.
    private func feedbackEmailBody() -> String {
        // ── App ──────────────────────────────────────────────
        let appVersion  = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"]            as? String ?? "—"
        let appLanguage = Bundle.currentLanguage()

        // ── Device ───────────────────────────────────────────
        let iosVersion  = UIDevice.current.systemVersion
        let deviceModel = Self.hardwareModelIdentifier()  // e.g. "iPhone17,1"
        let ramGB       = Self.formatBytes(ProcessInfo.processInfo.physicalMemory)

        // ── Screen ───────────────────────────────────────────
        let screen      = UIScreen.main
        let bounds      = screen.bounds
        let screenInfo  = String(format: "%.0f×%.0f @%.0fx",
                                 bounds.width, bounds.height, screen.scale)

        // ── Storage ──────────────────────────────────────────
        let freeStorage = Self.freeStorageString()

        // ── Locale / Time zone ───────────────────────────────
        let locale      = Locale.current.identifier          // e.g. "en_US"
        let timeZone    = TimeZone.current.identifier        // e.g. "America/New_York"

        // ── Controllers ──────────────────────────────────────
        let controllers = GCController.controllers()
        let controllerInfo: String
        if controllers.isEmpty {
            controllerInfo = "None"
        } else {
            controllerInfo = controllers
                .map { $0.vendorName ?? "Unknown" }
                .joined(separator: ", ")
        }

        let diagnosticHint = Bundle.localizedString(forKey: "appsetting_email_diagnostic_hint")

        return """



        \(diagnosticHint)
        ———————————————————
        App Version  : \(appVersion) (\(buildNumber))
        App Language : \(appLanguage)
        ———————————————————
        iOS Version  : \(iosVersion)
        Device       : \(deviceModel)
        RAM          : \(ramGB)
        Screen       : \(screenInfo)
        Free Storage : \(freeStorage)
        Locale       : \(locale)
        Time Zone    : \(timeZone)
        Controllers  : \(controllerInfo)
        ———————————————————
        """
    }

    /// Returns the raw hardware model identifier via `uname` syscall,
    /// e.g. "iPhone17,1" or "arm64" when running on Simulator.
    private static func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { bytes in
            bytes.compactMap { $0 == 0 ? nil : String(UnicodeScalar($0)) }.joined()
        }
    }

    /// Formats a byte count into a human-readable string (GB or MB).
    private static func formatBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 1 {
            return String(format: "%.0f GB", gb.rounded())
        }
        let mb = Double(bytes) / 1_048_576
        return String(format: "%.0f MB", mb.rounded())
    }

    /// Returns the device's available disk space using the iOS-recommended
    /// "important usage" capacity key (accounts for purgeable space).
    private static func freeStorageString() -> String {
        guard let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).last,
              let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let capacity = values.volumeAvailableCapacityForImportantUsage
        else { return "—" }
        return formatBytes(UInt64(capacity))
    }

    private func updateText() {
        navigationItem.title = Bundle.localizedString(forKey: "settings_main_title")
        proButton.reloadPurchaseState()
    }

    private func changeLanguage(key: String) {
        Vibration.selection.vibrate()

        if key != Bundle.currentLanguage() {
            Bundle.setLanguage(key, storeKey: true)
            updateText()

            var snapshot = dataSource.snapshot()
            let allItems = snapshot.itemIdentifiers
            snapshot.reconfigureItems(allItems)
            dataSource.apply(snapshot, animatingDifferences: false)

            NotificationCenter.default.post(name: .languageChanged, object: nil)
            offerLanguagePackIfNeeded()
        }
    }

    @objc
    private func systemHomepageChanged(_ sender: UISwitch) {
        guard let sceneDelegate = UIApplication.shared.sceneDelegate else {
            return
        }
        AppSettings.shared.systemHomePage = sender.isOn
        sceneDelegate.switchSystemHomepageController()
    }

    @objc
    private func uiHapticChanged(_ sender: UISwitch) {
        AppSettings.shared.isUIFeedbackEnabled = sender.isOn
    }

    @objc
    private func languageFollowSystemChanged(_ sender: UISwitch) {
        let updateLanguage = Bundle.systemLanguage() != Bundle.currentLanguage()
        AppSettings.shared.languageFollowSystem = sender.isOn
        if sender.isOn {
            Bundle.setLanguageFollowSystem()
        } else {
            Bundle.setLanguage(Bundle.systemLanguage(), storeKey: true)
        }

        applySnapshot(animated: true)

        if updateLanguage {
            updateText()
            var snapshot = dataSource.snapshot()
            let allItems = snapshot.itemIdentifiers
            snapshot.reconfigureItems(allItems)
            dataSource.apply(snapshot, animatingDifferences: false)
            NotificationCenter.default.post(name: .languageChanged, object: nil)
            offerLanguagePackIfNeeded()
        }
    }

    @objc
    private func purchaseAction(_ sender: Any) {
        Vibration.selection.vibrate()
        let controller = AppStorePurchaseViewController(origin: .settings)
        let naviController = UINavigationController(rootViewController: controller)
        present(naviController, animated: true)
    }

    @objc
    private func purchaseStateDidChange(_ notification: Notification) {
        proButton.reloadPurchaseState()
    }

    private func refreshPurchaseState() {
        entitlementRefreshTask?.cancel()
        entitlementRefreshTask = Task { @MainActor [weak self] in
            try? await AppStorePurchaseManager.shared.loadProducts()
            await AppStorePurchaseManager.shared.refreshEntitlements(allowClearingActiveEntitlement: true)
            guard !Task.isCancelled else { return }
            self?.proButton.reloadPurchaseState()
        }
    }
}

private final class AppSettingProButton: UIControl {
    private let effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let iconView = UIImageView(image: UIImage(systemName: "crown.fill"))
    private let statusBadgeView = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
    private let titleLabel = UILabel()
    private var currentTitle = "Pro"

    init(target: Any?, action: Selector) {
        super.init(frame: .zero)
        configUI()
        reloadPurchaseState()
        frame.size = intrinsicContentSize
        addTarget(target, action: action, for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
                self.alpha = self.isHighlighted ? 0.82 : 1.0
            }
        }
    }

    override var intrinsicContentSize: CGSize {
        let iconWidth: CGFloat = 20
        let spacing: CGFloat = 6
        let horizontalPadding: CGFloat = 20
        let titleWidth = ceil((currentTitle as NSString).size(withAttributes: [.font: titleLabel.font as Any]).width)
        return CGSize(width: iconWidth + spacing + titleWidth + horizontalPadding, height: 38)
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let radius = bounds.height / 2
        layer.cornerRadius = radius
        effectView.layer.cornerRadius = radius
    }

    func reloadPurchaseState() {
        apply(entitlement: AppStorePurchaseManager.shared.activeProEntitlement)
    }

    private func configUI() {
        accessibilityLabel = "RetroGo Pro"
        accessibilityTraits = .button

        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.10).cgColor
        clipsToBounds = true

        effectView.isUserInteractionEnabled = false
        effectView.clipsToBounds = true
        addSubview(effectView)
        effectView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        iconView.tintColor = UIColor(hex: 0xFFD700, alpha: 1.0)
        iconView.contentMode = .scaleAspectFit

        titleLabel.font = .systemFont(ofSize: UIFont.labelFontSize, weight: .semibold)
        titleLabel.text = currentTitle

        statusBadgeView.tintColor = .systemGreen
        statusBadgeView.contentMode = .scaleAspectFit
        statusBadgeView.isHidden = true

        let iconContainer = UIView()
        iconContainer.isUserInteractionEnabled = false
        iconContainer.addSubview(iconView)
        iconContainer.addSubview(statusBadgeView)

        let stackView = UIStackView(arrangedSubviews: [iconContainer, titleLabel])
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 6
        stackView.isUserInteractionEnabled = false
        addSubview(stackView)

        iconContainer.snp.makeConstraints { make in
            make.size.equalTo(22)
        }

        iconView.snp.makeConstraints { make in
            make.size.equalTo(20)
            make.center.equalToSuperview()
        }

        statusBadgeView.snp.makeConstraints { make in
            make.size.equalTo(11)
            make.top.equalToSuperview().offset(-1)
            make.trailing.equalToSuperview().offset(1)
        }

        stackView.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.leading.equalToSuperview().offset(10)
            make.trailing.equalToSuperview().offset(-10)
        }
    }

    private func apply(entitlement: AppStoreProEntitlementInfo?) {
        if let entitlement {
            if entitlement.isInFreeTrial {
                currentTitle = Bundle.localizedString(forKey: "iap_trial_status")
                titleLabel.text = currentTitle
                titleLabel.textColor = UIColor(hex: 0xFFD700, alpha: 1.0)
                statusBadgeView.isHidden = true
                effectView.contentView.backgroundColor = UIColor(hex: 0xFFD700, alpha: 0.08)
                layer.borderColor = UIColor(hex: 0xFFD700, alpha: 0.32).cgColor
                accessibilityLabel = "RetroGo Pro Trial"
            } else {
                currentTitle = "Pro"
                titleLabel.text = currentTitle
                titleLabel.textColor = UIColor(hex: 0xFFD700, alpha: 1.0)
                statusBadgeView.isHidden = false
                effectView.contentView.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.08)
                layer.borderColor = UIColor(hex: 0xFFD700, alpha: 0.36).cgColor
                accessibilityLabel = "RetroGo Pro Active"
            }
        } else {
            currentTitle = "Pro"
            titleLabel.text = currentTitle
            titleLabel.textColor = .mainColor
            statusBadgeView.isHidden = true
            effectView.contentView.backgroundColor = UIColor.clear
            layer.borderColor = UIColor.white.withAlphaComponent(0.10).cgColor
            accessibilityLabel = "RetroGo Pro"
        }

        invalidateIntrinsicContentSize()
        frame.size = intrinsicContentSize
        setNeedsLayout()
        layoutIfNeeded()
    }
}

extension AppSettingViewController: MFMailComposeViewControllerDelegate {
    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
        controller.dismiss(animated: true, completion: nil)
        switch result {
            case .cancelled: break
            case .saved: break
            case .sent:
                let info = Bundle.localizedString(forKey: "appsetting_send_succ")
                AppToastManager.shared.toast(info, context: .ui, level: .success)
            case .failed:
                let info = Bundle.localizedString(forKey: "appsetting_send_fail")
                AppToastManager.shared.toast(info, context: .ui, level: .error)
            default: break
        }
    }
}

// MARK: - Language pack offer

extension AppSettingViewController {
    /// After a language switch: when the new App language has a language pack
    /// that is not installed, ask before downloading it. Declining is
    /// remembered, so it is not downloaded automatically later either.
    fileprivate func offerLanguagePackIfNeeded() {
        let loader = OnDemandResourceLoader.shared
        guard let pack = loader.languagePackToOffer(), let name = pack.nativeName else { return }
        let size = ByteCountFormatter.string(fromByteCount: pack.approxByteSize, countStyle: .file)
        let alert = UIAlertController(
            title: String(format: Bundle.localizedString(forKey: "langpack_offer_title_fmt"), name),
            message: String(format: Bundle.localizedString(forKey: "langpack_offer_msg_fmt"), size),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "langpack_offer_later"), style: .cancel) { _ in
            loader.declineLanguagePack(pack)
        })
        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "langpack_offer_download"), style: .default) { _ in
            Self.downloadLanguagePack(pack, title: name)
        })
        present(alert, animated: true)
    }

    private static func downloadLanguagePack(_ pack: ODRResource, title: String) {
        let activity = RetroRomActivityView(mainTitle: title)
        activity.install()
        let progressText: (Double) -> String = { fraction in
            String(format: Bundle.localizedString(forKey: "odr_downloading_fmt"), Int((fraction * 100).rounded()))
        }
        activity.activeMessage(progressText(0), title: title)
        OnDemandResourceLoader.shared.startDownload(pack, progress: { [weak activity] p in
            activity?.activeMessage(progressText(p), title: title)
        }, completion: { [weak activity] ok, error in
            if ok {
                activity?.successMessage(Bundle.localizedString(forKey: "odr_download_done"), title: title, canDismiss: true)
            } else {
                let message = Bundle.localizedString(forKey: "odr_download_failed")
                    + (error.map { "\n\($0.localizedDescription)" } ?? "")
                activity?.errorMessage(message, title: title, canDismiss: true)
            }
        })
    }
}
