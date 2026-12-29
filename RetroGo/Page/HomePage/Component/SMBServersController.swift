//
//  SMBServersController.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/24.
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
import Network
import os
import Security
import Defaults
import ObjcHelper
import RACoordinator

@MainActor
enum SMBConnections {
    private static let sessions = NSMapTable<NSUUID, SMBClientSession>.strongToWeakObjects()

    static func remember(_ client: SMBClientSession) {
        sessions.setObject(client, forKey: client.serverID as NSUUID)
    }

    static func forget(_ id: UUID) {
        sessions.removeObject(forKey: id as NSUUID)
    }

    static func reconnect(_ source: RemoteGameSource) async throws -> SMBClientSession {
        let servers = AppSettings.shared.networkServers
        guard let server = servers.first(where: { $0.id == source.server }) else {
            throw RemoteReconnectError.server
        }
        if let share = try server.endpoint().share, share != source.share { throw RemoteReconnectError.server }
        if let client = sessions.object(forKey: server.id as NSUUID) { return try await client.independentSession() }
        let password = SMBPasswords.read(server.id)
        guard server.user.isEmpty || password != nil else { throw RemoteReconnectError.credentials }
        let client = try SMBClientSession(server: server, password: password ?? "")
        remember(client)
        return client
    }
}

enum RemoteReconnectError: LocalizedError {
    case server, credentials
    var errorDescription: String? { smbText(self == .server ? "noServer" : "noPassword") }
}

private enum SMBPasswords {
    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: AppConfig.shared.smbKeychainService,
         kSecAttrAccount as String: id.uuidString]
    }

    static func read(_ id: UUID) -> String? {
        var attributes = query(id)
        attributes[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ password: String?, for id: UUID) throws {
        var attributes = query(id)
        let status: OSStatus
        if let password {
            let data = [kSecValueData as String: Data(password.utf8),
                        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String: Any]
            let update = SecItemUpdate(attributes as CFDictionary, data as CFDictionary)
            attributes.merge(data) { _, new in new }
            status = update == errSecItemNotFound ? SecItemAdd(attributes as CFDictionary, nil) : update
        } else {
            status = SecItemDelete(attributes as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

extension UIViewController {
    func smbAlert(_ message: String, settings: Bool = false, help: Bool = false, retry: (() -> Void)? = nil) {
        let alert = UIAlertController(title: smbText("title"), message: message, preferredStyle: .alert)
        if let retry {
            alert.addAction(UIAlertAction(title: smbText("retry"), style: .default) { _ in
                Vibration.selection.vibrate()
                retry()
            })
        }
        if help || settings || retry != nil { addSMBHelp(to: alert) }
        if settings {
            alert.addAction(UIAlertAction(title: smbText("settings"), style: .default) { _ in
                Vibration.selection.vibrate()
                UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
            })
        }
        alert.addAction(UIAlertAction(title: smbText("close"), style: .cancel) { _ in Vibration.selection.vibrate() })
        present(alert, animated: true)
    }

    func smbDestination(_ key: String) -> String {
        var folder = RetroRomFileManager.shared.folderItem(key: key)
        var names = [String]()
        while let current = folder, current.key != "root" {
            names.append(current.itemName)
            folder = current.parentFolderItem
        }
        return String(format: smbText("destination"), (["RetroGo"] + names.reversed()).joined(separator: " / "))
    }
}

extension UIViewController {
    func editNetworkShortcut(_ shortcut: SMBShortcut, completion: (() -> Void)? = nil) {
        let existing = AppSettings.shared.networkShortcuts.contains { $0.id == shortcut.id }
        let alert = UIAlertController(title: smbText(existing ? "rename" : "bookmark"),
                                      message: ([shortcut.share, shortcut.path].filter { !$0.isEmpty }).joined(separator: " / "),
                                      preferredStyle: .alert)
        alert.addTextField { $0.text = shortcut.name; $0.clearButtonMode = .whileEditing }
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("save"), style: .default) { [weak alert, weak self] _ in
            Vibration.selection.vibrate()
            var updated = shortcut
            if let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                updated.name = name
            }
            do {
                try AppSettings.shared.storeShortcut(updated)
                if !existing {
                    AnalyticsService.shared.remoteShortcut(.add)
                }
                completion?()
            } catch { self?.smbAlert(error.localizedDescription) }
        })
        present(alert, animated: true)
    }
}

private enum SMBReachability {
    case unknown
    case online
    case offline
}

private func probeTCPReachability(host: String, port: Int, timeout: TimeInterval = 1.5) async -> Bool {
    guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
    return await withCheckedContinuation { continuation in
        let queue = DispatchQueue(label: "com.retrogo.smb.probe", qos: .utility)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let finished = OSAllocatedUnfairLock(initialState: false)

        @Sendable func finish(_ reachable: Bool) {
            let first = finished.withLock { done in
                guard !done else { return false }
                done = true
                return true
            }
            guard first else { return }
            connection.stateUpdateHandler = nil
            connection.cancel()
            continuation.resume(returning: reachable)
        }

        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                finish(true)
            case .failed, .cancelled:
                finish(false)
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) {
            finish(false)
        }
    }
}

private func statusTitle(_ text: String, state: SMBReachability, font: UIFont, alignment: NSTextAlignment = .left) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = .byTruncatingTail
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: UIColor.label,
        .paragraphStyle: paragraph
    ]
    let base = NSMutableAttributedString()
    if state != .unknown {
        let dotColor: UIColor = state == .online ? .systemGreen : .tertiaryLabel
        let diameter: CGFloat = 8
        let image = UIGraphicsImageRenderer(size: CGSize(width: diameter, height: diameter)).image { _ in
            dotColor.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: diameter, height: diameter)).fill()
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        let y = ((font.capHeight - diameter) * 0.5).rounded()
        attachment.bounds = CGRect(x: 0, y: y, width: diameter, height: diameter)
        base.append(NSAttributedString(attachment: attachment))
        base.append(NSAttributedString(string: " ", attributes: attributes))
    }
    base.append(NSAttributedString(string: text, attributes: attributes))
    return base
}

final class SMBNavigationTitleView: UIView {
    private let iconSize: CGFloat = 22
    private let iconToTitlePadding: CGFloat = 8

    private let leadingIconView: UIImageView = {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFit
        iv.tintColor = .mainColor
        return iv
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        label.textColor = .label
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }()

    var title: String? {
        didSet {
            guard title != oldValue else { return }
            titleLabel.text = title
            invalidateIntrinsicContentSize()
            sizeToFit()
        }
    }

    init(symbol: String, title: String?) {
        self.title = title
        super.init(frame: .zero)
        leadingIconView.image = UIImage(systemName: symbol)
        titleLabel.text = title

        leadingIconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leadingIconView)
        addSubview(titleLabel)
        NSLayoutConstraint.activate([
            leadingIconView.leadingAnchor.constraint(equalTo: leadingAnchor),
            leadingIconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            leadingIconView.widthAnchor.constraint(equalToConstant: iconSize),
            leadingIconView.heightAnchor.constraint(equalToConstant: iconSize),
            titleLabel.leadingAnchor.constraint(equalTo: leadingIconView.trailingAnchor, constant: iconToTitlePadding),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(equalTo: topAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        sizeToFit()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let textWidth: CGFloat = {
            guard let text = title, !text.isEmpty else { return 0 }
            let attrs: [NSAttributedString.Key: Any] = [.font: titleLabel.font!]
            return (text as NSString).size(withAttributes: attrs).width.rounded(.up)
        }()
        return CGSize(width: iconSize + iconToTitlePadding + textWidth, height: iconSize)
    }
}

private final class SMBCardBackgroundView: UICollectionReusableView {
    static let elementKind = "SMBCardBackgroundView"

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }
}

private final class SMBSectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "SMBSectionHeaderView"

    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    private let tapGesture = UITapGestureRecognizer()

    var onToggle: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        detailLabel.font = .systemFont(ofSize: 13)
        detailLabel.textColor = .secondaryLabel
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chevronView.tintColor = .tertiaryLabel
        chevronView.contentMode = .scaleAspectFit
        chevronView.setContentHuggingPriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [titleLabel, UIView(), detailLabel, chevronView])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            chevronView.widthAnchor.constraint(equalToConstant: 12),
            chevronView.heightAnchor.constraint(equalToConstant: 14)
        ])

        tapGesture.addTarget(self, action: #selector(handleTap))
        addGestureRecognizer(tapGesture)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        onToggle = nil
    }

    @objc private func handleTap() {
        guard let onToggle else { return }
        Vibration.selection.vibrate()
        onToggle()
    }

    func configure(title: String, detail: String?, expanded: Bool, collapsible: Bool) {
        titleLabel.text = title
        detailLabel.text = detail
        detailLabel.isHidden = detail == nil
        chevronView.isHidden = !collapsible
        chevronView.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        tapGesture.isEnabled = collapsible
    }
}

private final class SMBSectionFooterView: UICollectionReusableView {
    static let reuseIdentifier = "SMBSectionFooterView"
    private static let font = UIFont.systemFont(ofSize: 13)
    private static let horizontalInset: CGFloat = 20
    private static let topInset: CGFloat = 8
    private static let bottomInset: CGFloat = 16

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        label.font = Self.font
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.horizontalInset),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.horizontalInset),
            label.topAnchor.constraint(equalTo: topAnchor, constant: Self.topInset),
            label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -Self.bottomInset)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String) {
        label.text = text
    }

    static func height(for text: String, containerWidth: CGFloat) -> CGFloat {
        let availableWidth = max(1, containerWidth - horizontalInset * 2)
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: availableWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return ceil(rect.height) + topInset + bottomInset + 1
    }
}

private final class CachedGameIconCell: RetroRomBaseIconViewCell {
    static let reuseIdentifier = "CachedGameIconCell"

    private let pinBadge = UIImageView(image: UIImage(systemName: "pin.circle.fill"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        pinBadge.tintColor = .systemBlue
        pinBadge.backgroundColor = .systemBackground
        pinBadge.layer.cornerRadius = 10
        pinBadge.isHidden = true
        contentView.addSubview(pinBadge)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        pinBadge.isHidden = true
    }

    func configure(game: RetroRomFileItem, copy: RemoteGameCache.Copy) {
        item = game
        pinBadge.isHidden = !copy.retained
        updateInfoLabel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pinBadge.frame = CGRect(x: imageViewHost.frame.minX + 3, y: imageViewHost.frame.minY + 3, width: 20, height: 20)
    }

    override func updateInfoLabel() {
        infoLabel.text = nil
        setNeedsLayout()
    }
}

private final class SMBTopAlignedLabel: UILabel {
    override func drawText(in rect: CGRect) {
        let fitted = textRect(forBounds: rect, limitedToNumberOfLines: numberOfLines)
        super.drawText(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(fitted.height, rect.height)))
    }
}

private final class NetworkTile: UICollectionViewCell {
    private static let titleFont = UIFont.systemFont(ofSize: UIFont.labelFontSize - 3)

    private let iconHost = UIView()
    private let icon = UIImageView()
    private let name = SMBTopAlignedLabel(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        icon.contentMode = .scaleAspectFit
        iconHost.addSubview(icon)
        contentView.addSubview(iconHost)

        name.font = Self.titleFont
        name.numberOfLines = 2
        name.textAlignment = .center
        name.contentMode = .top
        contentView.addSubview(name)

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { contentView.alpha = isHighlighted ? 0.5 : 1 } }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconAreaHeight = max(0, bounds.height - RetroRomBaseIconViewCell.titleHeight)
        iconHost.frame = CGRect(x: 0, y: 0, width: bounds.width, height: iconAreaHeight)
        icon.frame = iconHost.bounds.insetBy(dx: 2, dy: 2)
        let titleTop = iconHost.frame.maxY + 5
        name.frame = CGRect(x: 0, y: titleTop, width: bounds.width, height: max(0, bounds.height - titleTop))
    }

    func display(_ title: String, _ symbol: String, tint: UIColor, reachability: SMBReachability = .unknown) {
        let config = UIImage.SymbolConfiguration(pointSize: 72, weight: .regular)
        let image = (UIImage(systemName: symbol, withConfiguration: config)
            ?? UIImage(systemName: "server.rack", withConfiguration: config))?.withRenderingMode(.alwaysTemplate)
        display(title, image: image, tint: tint, reachability: reachability)
    }

    func displayHierarchical(_ title: String, _ symbol: String, color: UIColor, reachability: SMBReachability = .unknown) {
        let config = UIImage.SymbolConfiguration(pointSize: 72, weight: .regular)
            .applying(UIImage.SymbolConfiguration(hierarchicalColor: color))
        let image = UIImage(systemName: symbol, withConfiguration: config)
            ?? UIImage(systemName: "server.rack", withConfiguration: config)
        display(title, image: image, tint: color, reachability: reachability)
    }

    func display(_ title: String, image: UIImage?, tint: UIColor?, reachability: SMBReachability = .unknown) {
        icon.image = image
        icon.tintColor = tint
        name.attributedText = statusTitle(title, state: reachability, font: Self.titleFont, alignment: .center)
        accessibilityLabel = title
    }
}

final class SMBServersController: UICollectionViewController, NetServiceBrowserDelegate, NetServiceDelegate {
    private enum Group: String { case shortcuts, cached, saved, nearby, notice }
    private typealias CachedRow = (game: RetroRomFileItem, copy: RemoteGameCache.Copy)

    private var groups = [Group]()
    private var collapsedSections = AppSettings.shared.smbHomeCollapsedSections
    private var shortcuts = [SMBShortcut]()
    private var cachedRows = [CachedRow]()
    private var cacheTotals = (count: 0, bytes: Int64(0))
    private var cacheSummary: String? {
        guard cacheTotals.count > 0 else { return nil }
        return String(format: smbText("cacheSummary"), cacheTotals.count,
                      ByteCountFormatter.string(fromByteCount: cacheTotals.bytes, countStyle: .file))
    }
    private var grid: Bool
    private var iconColumns: Int = 4
    private let destination: String
    private let entry: AnalyticsEvent.RemoteHomeEntry
    private var saved = [SMBServer]()
    private var services = [NetService]()
    private var nearby = [SMBServer]()
    private var bonjourServerIDs = Set<UUID>()
    private var reachability = [UUID: SMBReachability]()
    private var browser: NetServiceBrowser?
    private var discoveryError: String?
    private var cacheRefresh: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?

    init(destination: String, entry: AnalyticsEvent.RemoteHomeEntry = .libraryRoot) {
        self.destination = destination
        self.entry = entry
        let layout = AppSettings.shared.smbHomeLayout.flatMap(RetroRomViewLayout.init(rawValue:))
            ?? AppSettings.shared.remoteLayout.flatMap(RetroRomViewLayout.init(rawValue:))
            ?? RetroRomFolderPageState.shared.viewLayout
        grid = layout == .icon
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        title = smbText("title")
        navigationItem.titleView = SMBNavigationTitleView(symbol: "externaldrive.fill.badge.wifi", title: smbText("title"))
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func iconColumnCount(for containerWidth: CGFloat) -> Int {
        let width = max(1, containerWidth)
        return width < 500 ? 4 : max(4, Int((width * 4 / 430).rounded()))
    }

    private var maxVisibleCachedGames: Int {
        grid ? max(1, iconColumns * 3) : 6
    }

    private var showsCachedViewAll: Bool {
        cacheTotals.count > maxVisibleCachedGames || cacheTotals.count > cachedRows.count
    }

    private var visibleCachedGameCount: Int {
        let capacity = maxVisibleCachedGames - (grid && showsCachedViewAll ? 1 : 0)
        return min(capacity, cachedRows.count)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.register(NetworkTile.self, forCellWithReuseIdentifier: "tile")
        collectionView.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "row")
        collectionView.register(CachedGameIconCell.self, forCellWithReuseIdentifier: CachedGameIconCell.reuseIdentifier)
        collectionView.register(RetroRomFileListViewCell.self, forCellWithReuseIdentifier: "cachedRow")
        collectionView.register(SMBSectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: SMBSectionHeaderView.reuseIdentifier)
        collectionView.register(SMBSectionFooterView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: SMBSectionFooterView.reuseIdentifier)
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: .romCountChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        applyLayout()
    }

    @objc private func languageChanged() {
        let pageTitle = smbText("title")
        title = pageTitle
        (navigationItem.titleView as? SMBNavigationTitleView)?.title = pageTitle
        applyLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let nextColumns = Self.iconColumnCount(for: collectionView.bounds.width)
        if nextColumns != iconColumns {
            iconColumns = nextColumns
            if grid, let idx = groups.firstIndex(of: .cached), !isCollapsed(.cached) {
                UIView.performWithoutAnimation {
                    collectionView.reloadSections(IndexSet(integer: idx))
                }
                reloadCachedGames()
            }
        }
    }

    @objc nonisolated private func libraryChanged() {
        Task { @MainActor [weak self] in
            guard let self, viewIfLoaded?.window != nil else { return }
            reloadCachedGames()
        }
    }

    private func action(_ key: String, _ symbol: String?, checked: Bool = false,
                        destructive: Bool = false, _ perform: @escaping (SMBServersController) -> Void) -> UIAction {
        UIAction(title: smbText(key), image: symbol.flatMap { UIImage(systemName: $0) },
                 attributes: destructive ? .destructive : [], state: checked ? .on : .off) { [weak self] _ in
            Vibration.selection.vibrate()
            if let self { perform(self) }
        }
    }

    private func applyLayout() {
        let choices = [true, false].map { icons in
            action(icons ? "icons" : "list", icons ? "square.grid.2x2" : "list.bullet", checked: grid == icons) { page in
                page.grid = icons
                AppSettings.shared.smbHomeLayout = (icons ? RetroRomViewLayout.icon : .list).rawValue
                page.applyLayout()
                page.reloadCachedGames()
            }
        }
        let storage = action("storage", "internaldrive") { $0.navigationController?.pushViewController(RemoteCacheSettingsController(), animated: true) }
        let menu = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"),
            menu: UIMenu(children: [UIMenu(options: .displayInline, children: choices), storage]))
        menu.accessibilityLabel = smbText("options")
        let add = UIBarButtonItem(systemItem: .add, primaryAction: action("add", nil) { $0.edit(SMBServer()) })
        add.accessibilityLabel = smbText("add")
        let help = UIBarButtonItem(image: UIImage(systemName: "questionmark.circle"), primaryAction: action("help", nil) { $0.openSMBHelp() })
        help.accessibilityLabel = smbText("help")
        navigationItem.rightBarButtonItems = [menu, add, help]

        let headerHeight: CGFloat = 40
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, self.groups.indices.contains(index) else { return nil }
            let type = self.groups[index]
            let collapsed = self.isCollapsed(type)
            let showsCacheFooter = type == .cached && !collapsed
            let containerWidth = environment.container.effectiveContentSize.width
            let footerHeight = showsCacheFooter
                ? SMBSectionFooterView.height(for: smbText("cacheFooter"), containerWidth: containerWidth)
                : 0
            let section: NSCollectionLayoutSection
            if self.grid && type != .notice {
                let width = containerWidth
                let columns = Self.iconColumnCount(for: width)
                let interItem: CGFloat = 12
                let innerWidth = max(1, width - 56) // 16 outer card inset + 12 inner card padding per side
                let itemWidth = (innerWidth - interItem * CGFloat(columns - 1)) / CGFloat(columns)
                let itemHeight = itemWidth + RetroRomBaseIconViewCell.titleHeight
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                    widthDimension: .absolute(itemWidth),
                    heightDimension: .fractionalHeight(1)
                ))
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1),
                        heightDimension: .absolute(itemHeight)
                    ),
                    repeatingSubitem: item,
                    count: columns
                )
                group.interItemSpacing = .fixed(interItem)
                section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 12
                if collapsed {
                    section.contentInsets = .init(top: 0, leading: 16, bottom: 12, trailing: 16)
                } else {
                    section.contentInsets = .init(top: 14, leading: 28, bottom: showsCacheFooter ? 12 : 32, trailing: 28)
                    let background = NSCollectionLayoutDecorationItem.background(elementKind: SMBCardBackgroundView.elementKind)
                    background.contentInsets = .init(top: headerHeight, leading: 16, bottom: showsCacheFooter ? footerHeight : 20, trailing: 16)
                    section.decorationItems = [background]
                }
            } else {
                var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
                config.backgroundColor = .clear
                section = .list(using: config, layoutEnvironment: environment)
                section.contentInsets.top = collapsed ? 0 : 4
                section.contentInsets.bottom = collapsed ? 12 : (showsCacheFooter ? 0 : 22)
                section.contentInsets.leading = 16
                section.contentInsets.trailing = 16
            }
            let headerSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .absolute(headerHeight)
            )
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            var supplementaries = [header]
            if showsCacheFooter {
                let footerSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1.0),
                    heightDimension: .absolute(footerHeight)
                )
                let footer = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: footerSize,
                    elementKind: UICollectionView.elementKindSectionFooter,
                    alignment: .bottom
                )
                supplementaries.append(footer)
            }
            section.supplementaryContentInsetsReference = .none
            section.boundarySupplementaryItems = supplementaries
            return section
        }
        layout.register(SMBCardBackgroundView.self, forDecorationViewOfKind: SMBCardBackgroundView.elementKind)
        collectionView.collectionViewLayout = layout
        collectionView.reloadData()
    }

    private func heading(_ type: Group) -> String {
        switch type {
        case .cached: return smbText("cached")
        case .shortcuts: return smbText("shortcuts")
        case .saved: return smbText("saved")
        case .nearby, .notice: return smbText("nearby")
        }
    }

    private func sectionDetail(_ type: Group) -> String? {
        switch type {
        case .cached: return cacheSummary
        case .shortcuts: return "\(shortcuts.count)"
        case .saved: return "\(saved.count)"
        case .nearby: return "\(nearby.count)"
        case .notice: return nil
        }
    }

    private func isCollapsed(_ type: Group) -> Bool {
        type != .notice && collapsedSections.contains(type.rawValue)
    }

    private func toggleSection(_ type: Group) {
        guard type != .notice, let sectionIndex = groups.firstIndex(of: type) else { return }
        if collapsedSections.contains(type.rawValue) {
            collapsedSections.remove(type.rawValue)
        } else {
            collapsedSections.insert(type.rawValue)
        }
        AppSettings.shared.smbHomeCollapsedSections = collapsedSections
        collectionView.reloadSections(IndexSet(integer: sectionIndex))
        if type == .cached && !isCollapsed(type) { reloadCachedGames() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        iconColumns = Self.iconColumnCount(for: collectionView.bounds.width > 0 ? collectionView.bounds.width : view.bounds.width)
        saved = AppSettings.shared.networkServers
        shortcuts = AppSettings.shared.networkShortcuts
        AnalyticsService.shared.remoteOpenHome(entry: entry, savedServers: saved.count, shortcuts: shortcuts.count)
        reloadCachedGames()
        let discovery = NetServiceBrowser()
        discovery.delegate = self
        browser = discovery
        discoveryError = nil
        let config = AppConfig.shared
        discovery.searchForServices(ofType: config.smbDiscoveryService, inDomain: config.smbDiscoveryDomain)
        refreshServers()
        probeSavedServers()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cacheRefresh?.cancel()
        probeTask?.cancel()
        browser?.delegate = nil
        browser?.stop()
        browser = nil
        services.forEach { $0.delegate = nil; $0.stop() }
        services.removeAll()
    }

    private func reloadCachedGames() {
        cacheRefresh?.cancel()
        let limit = isCollapsed(.cached) ? 0 : maxVisibleCachedGames
        cacheRefresh = Task { [weak self] in
            do {
                let preview = try await RemoteGameCache.shared.homePreview(limit: limit)
                let copies = preview.copies
                try Task.checkCancellation()
                let games = await Task.detached(priority: .userInitiated) {
                    RetroRomPersistence.shared.getFileItems(in: copies.map(\.key), includeRemote: true)
                }.value
                guard !Task.isCancelled, let self, let games else { return }
                let byKey = Dictionary(games.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
                let rows: [CachedRow] = copies.compactMap { copy in
                    guard let game = byKey[copy.key], game.remoteOrigin else { return nil }
                    return (game, copy)
                }
                cachedRows = rows
                cacheTotals = (preview.count, preview.bytes)
                refreshServers()
            } catch {
                // Keep previous snapshot on cancellation or transient failure.
            }
        }
    }

    private func probeSavedServers() {
        probeTask?.cancel()
        let targets = saved.compactMap { server -> (UUID, String, Int)? in
            if reachability[server.id] == .online { return nil }
            guard let endpoint = try? server.endpoint(), let host = endpoint.url.host, !host.isEmpty else { return nil }
            let port = endpoint.url.port ?? AppConfig.shared.smbDefaultPort
            return (server.id, host, port)
        }
        guard !targets.isEmpty else { return }
        probeTask = Task { [weak self] in
            await withTaskGroup(of: (UUID, Bool).self) { group in
                for (id, host, port) in targets {
                    group.addTask {
                        let ok = await probeTCPReachability(host: host, port: port)
                        return (id, ok)
                    }
                }
                for await (id, ok) in group {
                    guard !Task.isCancelled, let self else { return }
                    // Never downgrade a server already confirmed online by Bonjour.
                    if self.reachability[id] == .online && !ok { continue }
                    let next: SMBReachability = ok ? .online : .offline
                    if self.reachability[id] != next {
                        self.reachability[id] = next
                        self.reloadReachabilitySections()
                    }
                }
            }
        }
    }

    private func reloadReachabilitySections() {
        var indices = IndexSet()
        if let idx = groups.firstIndex(of: .shortcuts), !isCollapsed(.shortcuts) { indices.insert(idx) }
        if let idx = groups.firstIndex(of: .saved), !isCollapsed(.saved) { indices.insert(idx) }
        guard !indices.isEmpty else { return }
        UIView.performWithoutAnimation {
            collectionView.reloadSections(indices)
        }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard !services.contains(service) else { return }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: AppConfig.shared.smbDiscoveryTimeout)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
        refreshServers()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        // DNSService policy denial is distinct from missing Bonjour configuration.
        discoveryError = errorDict[NetService.errorCode]?.intValue == -65570 ? "denied" : "discoveryFailed"
        refreshServers()
    }

    func netServiceDidResolveAddress(_ sender: NetService) { refreshServers() }

    private func refreshServers() {
        var known = Set<String>()
        var changed = false
        nearby = services.compactMap { service in
            guard let host = service.hostName?.trimmingCharacters(in: CharacterSet(charactersIn: ".")),
                  !host.isEmpty else { return nil }
            let port = service.port
            let model = service.txtRecordData().flatMap { NetService.dictionary(fromTXTRecord: $0)["model"] }
                .flatMap { String(data: $0, encoding: .utf8) }
            let addresses = (service.addresses ?? []).compactMap { data -> String? in
                var output = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let code = data.withUnsafeBytes { bytes -> Int32 in
                    guard bytes.count >= MemoryLayout<sockaddr>.size, let raw = bytes.baseAddress else { return -1 }
                    return getnameinfo(raw.assumingMemoryBound(to: sockaddr.self), socklen_t(bytes.count),
                                       &output, socklen_t(output.count), nil, 0, NI_NUMERICHOST)
                }
                guard code == 0 else { return nil }
                return String(decoding: output.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
            let aliases = Set(([host] + addresses).map { $0.lowercased() + ":\(port)" })
            guard known.isDisjoint(with: aliases) else { return nil }
            known.formUnion(aliases)
            var matched = false
            for i in saved.indices {
                guard let endpoint = try? saved[i].endpoint(), let name = endpoint.url.host else { continue }
                let key = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".[]"))
                    + ":\(endpoint.url.port ?? AppConfig.shared.smbDefaultPort)"
                guard aliases.contains(key) else { continue }
                matched = true
                bonjourServerIDs.insert(saved[i].id)
                reachability[saved[i].id] = .online
                let hint = model ?? service.name
                if SMBDevice.identify(hint) != .server, saved[i].model != hint {
                    saved[i].model = hint
                    changed = true
                }
            }
            guard !matched else { return nil }
            return SMBServer(name: service.name, address: port == AppConfig.shared.smbDefaultPort ? host : "\(host):\(port)", model: model)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if changed { AppSettings.shared.networkServers = saved }
        groups = []
        if !shortcuts.isEmpty { groups.append(.shortcuts) }
        if cacheTotals.count > 0 { groups.append(.cached) }
        if !saved.isEmpty { groups.append(.saved) }
        if !nearby.isEmpty { groups.append(.nearby) }
        if discoveryError != nil || groups.isEmpty { groups.append(.notice) }
        collectionView.reloadData()
    }

    override func numberOfSections(in collectionView: UICollectionView) -> Int { groups.count }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        let type = groups[section]
        if isCollapsed(type) { return 0 }
        switch type {
        case .shortcuts: return shortcuts.count
        case .cached: return visibleCachedGameCount + (showsCachedViewAll ? 1 : 0)
        case .saved: return saved.count
        case .nearby: return nearby.count
        case .notice: return 1
        }
    }

    override func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                                 at indexPath: IndexPath) -> UICollectionReusableView {
        if kind == UICollectionView.elementKindSectionFooter {
            let footer = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: SMBSectionFooterView.reuseIdentifier,
                for: indexPath
            ) as! SMBSectionFooterView
            footer.configure(text: smbText("cacheFooter"))
            return footer
        }
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: SMBSectionHeaderView.reuseIdentifier,
            for: indexPath
        ) as! SMBSectionHeaderView
        let type = groups[indexPath.section]
        header.configure(
            title: heading(type),
            detail: sectionDetail(type),
            expanded: !isCollapsed(type),
            collapsible: type != .notice
        )
        header.onToggle = type == .notice ? nil : { [weak self] in
            self?.toggleSection(type)
        }
        return header
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let type = groups[indexPath.section]
        if type == .cached {
            let isViewAll = showsCachedViewAll && indexPath.item == visibleCachedGameCount
            if isViewAll {
                if grid {
                    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "tile", for: indexPath) as! NetworkTile
                    cell.display(smbText("viewAll"), "square.grid.2x2", tint: .systemBlue)
                    return cell
                }
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "row", for: indexPath) as! UICollectionViewListCell
                var config = UIListContentConfiguration.cell()
                config.text = smbText("viewAll")
                config.textProperties.color = .systemBlue
                config.image = UIImage(systemName: "square.grid.2x2")
                config.imageProperties.tintColor = .systemBlue
                config.imageProperties.reservedLayoutSize = CGSize(width: 32, height: 32)
                cell.contentConfiguration = config
                cell.accessories = [.disclosureIndicator()]
                return cell
            }

            let row = cachedRows[indexPath.item]
            if grid {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: CachedGameIconCell.reuseIdentifier,
                    for: indexPath
                ) as! CachedGameIconCell
                cell.configure(game: row.game, copy: row.copy)
                return cell
            }
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "cachedRow", for: indexPath) as! RetroRomFileListViewCell
            cell.cachedBytes = row.copy.bytes
            cell.item = row.game
            if row.copy.retained {
                let pin = UIImageView(image: UIImage(systemName: "pin.fill"))
                pin.accessibilityLabel = smbText("pinned")
                cell.accessories = [.customView(configuration: .init(customView: pin, placement: .trailing()))]
            } else {
                cell.accessories = []
            }
            return cell
        }

        let title: String, subtitle: String?, symbol: String
        var shortcutSymbol: String?
        var state: SMBReachability = .unknown
        switch type {
        case .shortcuts:
            let item = shortcuts[indexPath.item]
            title = item.name
            if let server = saved.first(where: { $0.id == item.server }) {
                subtitle = server.name
                state = reachability[server.id] ?? .unknown
            } else {
                subtitle = smbText("rebind")
            }
            shortcutSymbol = Self.normalizedShortcutSymbol(item.symbol)
            symbol = shortcutSymbol ?? "folder.fill"
        case .saved:
            let server = saved[indexPath.item]
            (title, subtitle, symbol) = (server.name, server.address, server.resolvedDevice.symbol)
            state = reachability[server.id] ?? .unknown
        case .nearby:
            let server = nearby[indexPath.item]
            (title, subtitle, symbol) = (server.name, server.address, server.resolvedDevice.symbol)
        case .notice:
            (title, subtitle, symbol) = (smbText(discoveryError ?? "search"), nil, "network")
        case .cached:
            (title, subtitle, symbol) = ("", nil, "gamecontroller.fill")
        }
        if grid && type != .notice {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "tile", for: indexPath) as! NetworkTile
            if type == .shortcuts {
                let image = RetroRomFolderIconRenderer.image(symbolName: shortcutSymbol)?.withRenderingMode(.alwaysTemplate)
                cell.display(title, image: image, tint: .systemBlue, reachability: state)
            } else {
                cell.displayHierarchical(title, symbol, color: .mainColor, reachability: state)
            }
            return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "row", for: indexPath) as! UICollectionViewListCell
        var config = UIListContentConfiguration.subtitleCell()
        config.attributedText = statusTitle(title, state: state, font: config.textProperties.font)
        config.secondaryText = subtitle
        config.secondaryTextProperties.color = .secondaryLabel
        if type == .shortcuts {
            config.image = RetroRomFolderIconRenderer.image(symbolName: shortcutSymbol)?.withRenderingMode(.alwaysTemplate)
            config.imageProperties.tintColor = .systemBlue
            config.imageProperties.maximumSize = CGSize(width: 32, height: 32)
        } else if type == .saved || type == .nearby {
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
                .applying(UIImage.SymbolConfiguration(hierarchicalColor: .mainColor))
            config.image = UIImage(systemName: symbol, withConfiguration: symbolConfig)
                ?? UIImage(systemName: "server.rack", withConfiguration: symbolConfig)
            config.imageProperties.maximumSize = CGSize(width: 32, height: 32)
        } else {
            config.image = UIImage(systemName: symbol) ?? UIImage(systemName: "server.rack")
            config.imageProperties.tintColor = .label
        }
        config.imageProperties.reservedLayoutSize = CGSize(width: 32, height: 32)
        cell.contentConfiguration = config
        cell.accessories = type == .notice ? [] : [.disclosureIndicator()]
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        Vibration.selection.vibrate()
        switch groups[indexPath.section] {
        case .cached:
            if showsCachedViewAll && indexPath.item == visibleCachedGameCount {
                navigationController?.pushViewController(RemoteCachedGamesController(), animated: true)
                return
            }
            if RetroArchX.shared().canRunOnThisDevice() {
                RetroArchX.playRemoteGame(key: cachedRows[indexPath.item].game.key, from: self, entry: .remoteCached)
            }
        case .saved:
            let server = saved[indexPath.item]
            open(server, usedBonjour: bonjourServerIDs.contains(server.id))
        case .nearby:
            edit(nearby[indexPath.item], usedBonjour: true)
        case .notice:
            if discoveryError == "denied" { smbAlert(smbText("denied"), settings: true) }
            else if discoveryError != nil { smbAlert(smbText("discoveryFailed"), help: true) }
            else { edit(SMBServer()) }
        case .shortcuts:
            let item = shortcuts[indexPath.item]
            guard let server = saved.first(where: { $0.id == item.server }) else { rebind(item); return }
            AnalyticsService.shared.remoteShortcut(.open)
            open(server, shortcut: item, usedBonjour: bonjourServerIDs.contains(server.id))
        }
    }

    private func open(_ server: SMBServer, shortcut: SMBShortcut? = nil, usedBonjour: Bool = false) {
        let password = SMBPasswords.read(server.id)
        if let password { connect(server, password, shortcut: shortcut, usedBonjour: usedBonjour) }
        else if server.user.isEmpty { connect(server, "", shortcut: shortcut, usedBonjour: usedBonjour) }
        else { edit(server, shortcut: shortcut, usedBonjour: usedBonjour) }
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt paths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = paths.first else { return nil }
        switch groups[path.section] {
        case .cached:
            if showsCachedViewAll && path.item == visibleCachedGameCount { return nil }
            let row = cachedRows[path.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.cachedGameMenu(row.game, copy: row.copy)
            }
        case .saved:
            let server = saved[path.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.serverMenu(server)
            }
        case .shortcuts:
            let shortcut = shortcuts[path.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.shortcutMenu(shortcut)
            }
        default: return nil
        }
    }

    private func cachedGameMenu(_ game: RetroRomFileItem, copy: RemoteGameCache.Copy) -> UIMenu {
        let pin = UIAction(title: smbText(copy.retained ? "unpin" : "retain"),
                           image: UIImage(systemName: copy.retained ? "pin.slash" : "pin")) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.updateCachedGame(copy, remove: false)
        }
        let settings = UIAction(title: Bundle.localizedString(forKey: "configpage_rom_setting"),
                                image: UIImage(systemName: "gear")) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.showRemoteSettings(game)
        }
        let info = UIAction(title: Bundle.localizedString(forKey: "library_game_info_title"),
                            image: UIImage(systemName: "info.circle")) { [weak self] _ in
            Vibration.selection.vibrate()
            let page = RetroRomCoverEditViewController(item: game, fromRecents: false)
            self?.present(page.makeSheet(), animated: true)
        }
        let remove = UIAction(title: smbText("removeCache"), image: UIImage(systemName: "trash"),
                              attributes: .destructive) { [weak self] _ in
            Vibration.selection.vibrate()
            let sheet = UIAlertController(title: game.itemName, message: smbText("removeHint"), preferredStyle: .alert)
            sheet.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
            sheet.addAction(UIAlertAction(title: smbText("removeCache"), style: .destructive) { [weak self] _ in
                Vibration.selection.vibrate()
                self?.updateCachedGame(copy, remove: true)
            })
            self?.present(sheet, animated: true)
        }
        var actions = [pin, settings, info, remove]
        if game.remoteOnly {
            actions.insert(UIAction(title: smbText("copy"), image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
                Vibration.selection.vibrate()
                guard let self else { return }
                let source = RemoteLibraryDestinationController.sourceCard(for: game)
                RemoteLibraryDestinationController.show(from: self, source: source) { update in
                    try await RemoteGameDownloads.shared.restore(key: game.key, allowOversize: true, update: update)
                }
            }, at: 1)
        }
        return UIMenu(title: game.itemName, children: actions)
    }

    private func updateCachedGame(_ copy: RemoteGameCache.Copy, remove: Bool) {
        Task { [weak self] in
            do {
                let cache = RemoteGameCache.shared
                if remove {
                    try await cache.remove(key: copy.key, generation: copy.generation)
                } else {
                    try await cache.setRetained(!copy.retained, key: copy.key, generation: copy.generation)
                    if copy.retained { try await cache.trim() }
                }
            } catch RemoteGameCache.Failure.busy {
                self?.smbAlert(smbText("busy"))
            } catch {
                self?.smbAlert(error.localizedDescription)
            }
            self?.reloadCachedGames()
        }
    }

    private func serverMenu(_ server: SMBServer) -> UIMenu {
        let icons = ([nil] + SMBDevice.allCases.map(Optional.some)).map { device in
            action(device?.rawValue ?? "autoIcon", device?.symbol ?? "wand.and.stars",
                   checked: server.device == device?.rawValue) { page in
                guard let i = page.saved.firstIndex(where: { $0.id == server.id }) else { return }
                page.saved[i].device = device?.rawValue
                page.persist()
            }
        }
        return UIMenu(title: server.name, children: [
            action("edit", "pencil") { $0.edit(server) },
            UIMenu(title: smbText("device"), image: UIImage(systemName: "desktopcomputer"), children: icons),
            action("forget", "trash", destructive: true) { page in
                page.confirmRemoval(server.name, hint: "forgetHint") { page in
                    do {
                        try SMBPasswords.set(nil, for: server.id)
                        SMBConnections.forget(server.id)
                        page.reachability.removeValue(forKey: server.id)
                        page.saved.removeAll { $0.id == server.id }
                        page.persist()
                    } catch { page.smbAlert(error.localizedDescription) }
                }
            }
        ])
    }

    private static func normalizedShortcutSymbol(_ symbol: String?) -> String? {
        guard let symbol, !symbol.isEmpty, symbol != "folder.fill" else { return nil }
        return symbol
    }

    private func shortcutMenu(_ item: SMBShortcut) -> UIMenu {
        var actions: [UIMenuElement] = [
            action("rename","pencil") { page in
                page.editNetworkShortcut(item) { [weak page] in page?.refreshShortcuts() }
            },
            action("shortcutIcon", "folder") { page in
                let picker = RetroRomFolderIconPickerViewController(initialSymbol: Self.normalizedShortcutSymbol(item.symbol)) { [weak page] symbol in
                    guard let page else { return }
                    var updated = item
                    updated.symbol = symbol
                    page.save(updated)
                }
                page.present(picker.makeSheet(), animated: true)
            },
            action("rebind", "server.rack") { $0.rebind(item) }
        ]
        if let index = shortcuts.firstIndex(where: { $0.id == item.id }) {
            for delta in [-1, 1] where shortcuts.indices.contains(index + delta) {
                actions.append(action(delta < 0 ? "up" : "down", delta < 0 ? "arrow.up" : "arrow.down") { page in
                    guard let i = page.shortcuts.firstIndex(where: { $0.id == item.id }),
                          page.shortcuts.indices.contains(i + delta) else { return }
                    page.shortcuts.swapAt(i, i + delta)
                    AppSettings.shared.networkShortcuts = page.shortcuts
                    page.refreshServers()
                })
            }
        }
        actions.append(action("removeShortcut","trash",destructive: true) { page in
            page.confirmRemoval(item.name, hint: "shortcutHint") { page in
                page.shortcuts.removeAll { $0.id == item.id }
                AppSettings.shared.networkShortcuts = page.shortcuts
                AnalyticsService.shared.remoteShortcut(.remove)
                page.refreshServers()
            }
        })
        return UIMenu(title: item.name, children: actions)
    }

    private func confirmRemoval(_ name: String, hint: String, perform: @escaping (SMBServersController) -> Void) {
        let alert = UIAlertController(title: name, message: smbText(hint), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("remove"), style: .destructive) { [weak self] _ in
            Vibration.selection.vibrate()
            if let self { perform(self) }
        })
        present(alert, animated: true)
    }

    private func rebind(_ item: SMBShortcut) {
        let alert = UIAlertController(title: smbText("rebind"), message: item.share + "/" + item.path, preferredStyle: .actionSheet)
        for server in saved where supports(server, shortcut: item) {
            alert.addAction(UIAlertAction(title: server.name, style: .default) { [weak self] _ in
                Vibration.selection.vibrate()
                var updated = item
                updated.server = server.id
                self?.save(updated)
            })
        }
        guard !alert.actions.isEmpty else { smbAlert(smbText("noServer")); return }
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
        present(alert, animated: true)
    }

    private func supports(_ server: SMBServer, shortcut: SMBShortcut) -> Bool {
        guard shortcut.valid, let endpoint = try? server.endpoint() else { return false }
        return endpoint.share == nil || endpoint.share == shortcut.share
    }

    private func save(_ item: SMBShortcut) {
        do {
            try AppSettings.shared.storeShortcut(item)
            refreshShortcuts()
        } catch { smbAlert(error.localizedDescription) }
    }

    private func refreshShortcuts() {
        shortcuts = AppSettings.shared.networkShortcuts
        refreshServers()
    }

    private func persist() {
        AppSettings.shared.networkServers = saved
        refreshServers()
        probeSavedServers()
    }

    private func edit(_ server: SMBServer, shortcut: SMBShortcut? = nil, usedBonjour: Bool = false) {
        let form = SMBConnectionController(style: .insetGrouped)
        form.configure(server, usedBonjour: usedBonjour) { [weak self, weak form] server, password, remember in
            guard let self else { return }
            form?.dismiss(animated: true) {
                self.connect(server, password, shortcut: shortcut, remember: remember, usedBonjour: usedBonjour)
            }
        }
        present(UINavigationController(rootViewController: form), animated: true)
    }

    private func connect(_ server: SMBServer, _ password: String, shortcut: SMBShortcut? = nil,
                         remember: Bool? = nil, usedBonjour: Bool = false) {
        if let shortcut, !supports(server, shortcut: shortcut) { rebind(shortcut); return }
        let deviceType = server.resolvedDevice.analyticsDeviceType
        let authMode: AnalyticsEvent.RemoteAuthMode = server.user.isEmpty ? .guest : .account
        let encrypted = server.encrypted
        do {
            let client = try SMBClientSession(server: server, password: password)
            let page = RemoteFolderHostViewController(client: client, destination: destination,
                                                      serverName: server.name, share: try shortcut?.share ?? server.endpoint().share,
                                                      path: shortcut?.path ?? "", shortcut: shortcut)
            // Validate the listing before replacing a working connection or its credentials.
            page.onFirstAccess = {
                AnalyticsService.shared.remoteConnectResult(.success, deviceType: deviceType, authMode: authMode,
                                                            encrypted: encrypted, usedBonjour: usedBonjour)
                if let remember {
                    try SMBPasswords.set(remember && !server.user.isEmpty ? password : nil, for: server.id)
                    var stored = AppSettings.shared.networkServers
                    stored.removeAll { $0.id == server.id }
                    var verified = server
                    verified.visited = true
                    stored.insert(verified, at: 0)
                    AppSettings.shared.networkServers = stored
                }
                SMBConnections.remember(client)
            }
            page.onFirstAccessFailure = { error in
                AnalyticsService.shared.remoteConnectResult(.failed, deviceType: deviceType, authMode: authMode,
                                                            encrypted: encrypted, usedBonjour: usedBonjour,
                                                            errorKind: .classify(error))
            }
            navigationController?.pushViewController(page, animated: true)
        } catch {
            AnalyticsService.shared.remoteConnectResult(.failed, deviceType: deviceType, authMode: authMode,
                                                        encrypted: encrypted, usedBonjour: usedBonjour,
                                                        errorKind: .classify(error))
            smbAlert(error.localizedDescription, help: true)
        }
    }
}

private final class SMBConnectionController: UITableViewController {
    private let fields = (0..<4).map { _ in UITextField() }
    private let remember = UISwitch()
    private let encrypted = UISwitch()

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = 32
        tableView.register(RGSectionFooterView.self, forHeaderFooterViewReuseIdentifier: RGSectionFooterView.className)
    }

    func configure(_ server: SMBServer, usedBonjour: Bool = false, submit: @escaping (SMBServer, String, Bool) -> Void) {
        title = smbText("add")
        let password = SMBPasswords.read(server.id)
        remember.isOn = true
        encrypted.isOn = server.encrypted
        for (i, field) in fields.enumerated() {
            field.placeholder = smbText(["address", "displayName", "user", "password"][i])
            field.accessibilityLabel = field.placeholder
            field.text = [server.address, server.name, server.user, password ?? ""][i]
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.clearButtonMode = .whileEditing
        }
        fields[0].keyboardType = .URL
        fields[2].textContentType = .username
        fields[3].isSecureTextEntry = true
        fields[3].textContentType = .password
        // Never send a saved password to a different host or account.
        for i in [0, 2] {
            fields[i].addAction(UIAction { [weak self] _ in self?.fields[3].text = nil }, for: .editingChanged)
        }
        for toggle in [remember, encrypted] {
            toggle.addAction(UIAction { _ in Vibration.selection.vibrate() }, for: .valueChanged)
        }
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: smbText("connect"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            Vibration.selection.vibrate()
            var value = server
            value.address = fields[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            value.name = fields[1].text ?? ""
            value.user = fields[2].text ?? ""
            value.encrypted = encrypted.isOn
            if value.address != server.address {
                value.visited = nil
                value.model = nil
            }
            do {
                let endpoint = try value.endpoint()
                if value.name.isEmpty { value.name = endpoint.url.host ?? value.address }
                submit(value, fields[3].text ?? "", remember.isOn)
            } catch {
                let authMode: AnalyticsEvent.RemoteAuthMode = value.user.isEmpty ? .guest : .account
                AnalyticsService.shared.remoteConnectResult(.failed, deviceType: value.resolvedDevice.analyticsDeviceType,
                                                            authMode: authMode, encrypted: value.encrypted,
                                                            usedBonjour: usedBonjour, errorKind: .classify(error))
                smbAlert(error.localizedDescription, help: true)
            }
        })
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? 2 : 4 }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionFooterView.className) as? RGSectionFooterView
            ?? RGSectionFooterView(reuseIdentifier: RGSectionFooterView.className)
        footer.text = smbText(section == 0 ? "addressHint" : "guest")
        return footer
    }

    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        UITableView.automaticDimension
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        let i = indexPath.section * 2 + indexPath.row
        if i < fields.count {
            let field = fields[i]
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(field)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([field.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                                         field.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
                                         field.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor)])
        } else {
            let isRemember = i == 4
            let titleLabel = UILabel()
            titleLabel.text = smbText(isRemember ? "remember" : "encrypt")
            titleLabel.font = .preferredFont(forTextStyle: .body)
            titleLabel.textColor = .label

            let helpKey = isRemember ? "rememberHelp" : "encryptHelp"
            let helpButton = UIButton(type: .system)
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            helpButton.setImage(UIImage(systemName: "questionmark.circle", withConfiguration: symbolConfig), for: .normal)
            helpButton.tintColor = .secondaryLabel
            helpButton.accessibilityLabel = smbText("help")
            helpButton.addAction(UIAction { [weak helpButton] _ in
                Vibration.selection.vibrate()
                guard let helpButton else { return }
                GameConfigDescView(desc: smbText(helpKey)).install(source: helpButton.imageView ?? helpButton)
            }, for: .touchUpInside)

            let stack = UIStackView(arrangedSubviews: [titleLabel, helpButton])
            stack.axis = .horizontal
            stack.alignment = .center
            stack.spacing = 6
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: margins.trailingAnchor),
                stack.centerYAnchor.constraint(equalTo: cell.contentView.centerYAnchor),
                helpButton.widthAnchor.constraint(equalToConstant: 28),
                helpButton.heightAnchor.constraint(equalToConstant: 28)
            ])
            cell.accessoryView = isRemember ? remember : encrypted
        }
        return cell
    }
}
