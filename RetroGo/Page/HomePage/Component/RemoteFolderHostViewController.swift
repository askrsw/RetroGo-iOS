//
//  RemoteFolderHostViewController.swift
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
import RACoordinator
import ObjcHelper

extension RemoteFileItem {
    var sizeLabel: String? {
        guard !directory else { return dateSubtitle }
        let label = [dateSubtitle, ByteCountFormatter.string(fromByteCount: displaySize ?? size, countStyle: .file)].compactMap { $0 }.joined(separator: " · ")
        if downloading { return smbText("downloading") + " · " + label }
        guard let cached else { return label }
        return smbText(cached.retained ? "pinned" : "cachedBadge") + " · " + label
    }

    var playable: Bool {
        guard !directory else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return RetroArchX.shared().allExtensionsSet.contains(ext) ||
            RetroRomCoreManager.shared.extensionCores[ext]?.isEmpty == false
    }
}

private struct RemoteDisplay: Equatable {
    enum Sort: String, CaseIterable { case name, size, modified }
    var layout: RetroRomViewLayout
    var sort: Sort
    var descending: Bool
    var showHidden: Bool
    var supportedOnly: Bool

    init(_ settings: AppSettings = .shared) {
        layout = settings.remoteLayout.flatMap(RetroRomViewLayout.init(rawValue:))
            ?? RetroRomFolderPageState.shared.viewLayout
        sort = Sort(rawValue: settings.remoteSort ?? "") ?? .name
        descending = settings.remoteDescending
        showHidden = settings.remoteShowHidden
        supportedOnly = settings.remoteSupportedOnly
    }

    func save(_ settings: AppSettings = .shared) {
        settings.remoteLayout = layout.rawValue
        settings.remoteSort = sort.rawValue
        settings.remoteDescending = descending
        settings.remoteShowHidden = showHidden
        settings.remoteSupportedOnly = supportedOnly
    }

    func sortedEntries(_ entries: [RemoteFileItem], members: [String: Set<String>] = [:],
                       independent: Set<String> = []) -> [RemoteFileItem] {
        let candidates = entries.filter { (showHidden || !$0.isHidden) && ($0.directory || !supportedOnly || $0.playable) }
        var grouped = Set<String>()
        var memberMap = [String: Set<String>]()
        var sizesByName = [String: Int64]()
        if !showHidden {
            let files = candidates.filter { !$0.directory }
            let names = Set(files.map(\.name))
            for file in files { sizesByName[file.name] = file.size }
            for name in names {
                var siblings = Set(RetroRomImportGroupBuilder.knownSiblings(of: name, in: names))
                if let known = members[name] { siblings.formUnion(known) }
                siblings.subtract(independent)
                siblings.remove(name)
                if !siblings.isEmpty {
                    grouped.formUnion(siblings)
                    memberMap[name] = siblings
                }
            }
        }
        return candidates.filter { !grouped.contains($0.name) }.map { item in
            var copy = item
            if !copy.directory, let siblings = memberMap[copy.name], !siblings.isEmpty {
                copy.displaySize = copy.size + siblings.reduce(Int64(0)) { $0 + (sizesByName[$1] ?? 0) }
            }
            return copy
        }.sorted { a, b in
            if a.directory != b.directory { return a.directory }
            let (lhs, rhs) = descending ? (b, a) : (a, b)
            switch sort {
            case .size where !lhs.directory && (lhs.displaySize ?? lhs.size) != (rhs.displaySize ?? rhs.size):
                return (lhs.displaySize ?? lhs.size) < (rhs.displaySize ?? rhs.size)
            case .modified where lhs.modified != rhs.modified:
                guard let left = lhs.modified, let right = rhs.modified else { return a.modified != nil }
                return left < right
            default: return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    static func filteredSections(_ sorted: [RemoteFileItem], query: String) -> [[RemoteFileItem]] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let visible = terms.isEmpty ? sorted : sorted.filter { item in
            terms.allSatisfy { item.name.localizedStandardContains($0) }
        }
        guard let split = visible.firstIndex(where: { !$0.directory }), split > 0 else {
            return visible.isEmpty ? [] : [visible]
        }
        return [Array(visible[..<split]), Array(visible[split...])]
    }
}

private final class RemotePathHeaderView: UICollectionReusableView {
    static let elementKind = "RemotePathHeaderElementKind"
    static let reuseIdentifier = "RemotePathHeaderView"

    private let stackView = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        spinner.hidesWhenStopped = true
        spinner.transform = CGAffineTransform(scaleX: 0.75, y: 0.75)
        spinner.setContentHuggingPriority(.required, for: .horizontal)
        spinner.setContentCompressionResistancePriority(.required, for: .horizontal)

        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.lineBreakMode = .byTruncatingMiddle
        label.textAlignment = .center
        label.numberOfLines = 2
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .vertical)

        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(spinner)
        stackView.addArrangedSubview(label)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            stackView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(text: String?, loading: Bool) {
        label.text = text
        if loading {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
    }
}

final class RemoteFolderHostViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate, UISearchResultsUpdating, UISearchBarDelegate {
    private let client: any RemoteFileProvider
    private let destination: String
    private let serverName: String
    private let share: String?
    private let path: String
    private let currentFolder: RemoteFileItem?
    private var shortcutID: UUID?
    private var entries = [RemoteFileItem]()
    private var sortedRows = [RemoteFileItem]()
    private var visibleNames = Set<String>()
    private var sections = [[RemoteFileItem]]()
    private var display = RemoteDisplay()
    private var icons: Bool { share != nil && display.layout == .icon }
    private var selecting = false
    private var chosen = Set<String>()
    var onFirstAccess: (() throws -> Void)?
    var onFirstAccessFailure: ((Error) -> Void)?
    private var operation: Task<Void, Never>?
    private var transfer: Progress?
    private var activityView: RetroRomActivityView?
    var hasPendingWork: Bool { operation != nil || selecting }
    private let titleView = SMBNavigationTitleView(symbol: "network", title: nil)
    private let searchController = UISearchController(searchResultsController: nil)
    private var lastSearchQuery = ""
    private var statusTask: Task<Void, Never>?
    private var index = RemoteGameCache.Directory()
    private var cached: [String: RemoteFileItem.Cached] { index.copies }
    private var downloading = Set<String>()
    private var searchTask: Task<Void, Never>?
    private let models = NSCache<NSString, RetroRomFileItem>()
    private var headerMode: Bool?
    private var gridMode: Bool?
    private var location: String { [serverName, share, path].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / ") }

    override var title: String? {
        didSet {
            titleView.title = title
        }
    }

    // UISearchController owns the presentation context while active.
    private var activePresenter: UIViewController {
        presentedViewController === searchController ? searchController : self
    }

    private func model(_ key: String) -> RetroRomFileItem? {
        if let game = models.object(forKey: key as NSString) { return game }
        guard let game = RetroRomPersistence.shared.getFileItem(key: key), game.remoteOrigin else { return nil }
        models.setObject(game, forKey: key as NSString)
        return game
    }
    private var headerText: String?
    private var headerLoading = false
    private let refresh = UIRefreshControl()
    private let collection = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())

    init(client: any RemoteFileProvider, destination: String, serverName: String, share: String?,
         path: String = "", currentFolder: RemoteFileItem? = nil, shortcut: SMBShortcut? = nil) {
        self.client = client
        self.destination = destination
        self.serverName = serverName
        self.share = share
        self.path = path
        self.currentFolder = currentFolder
        self.shortcutID = shortcut?.id
        if let raw = shortcut?.layout, let layout = RetroRomViewLayout(rawValue: raw) { display.layout = layout }
        super.init(nibName: nil, bundle: nil)
        title = shortcut?.name ?? currentFolder?.name ?? share ?? serverName
        navigationItem.titleView = titleView
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        collection.backgroundColor = .systemBackground
        collection.alwaysBounceVertical = true
        collection.contentInsetAdjustmentBehavior = .automatic
        collection.dataSource = self
        collection.delegate = self
        collection.register(RemoteIconCell.self, forCellWithReuseIdentifier: "icon")
        collection.register(RemoteListCell.self, forCellWithReuseIdentifier: "list")
        collection.register(RemotePathHeaderView.self,
                            forSupplementaryViewOfKind: RemotePathHeaderView.elementKind,
                            withReuseIdentifier: RemotePathHeaderView.reuseIdentifier)
        collection.register(RetroRomUnifiedSectionHeaderView.self,
                            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                            withReuseIdentifier: RetroRomUnifiedSectionHeaderView.reuseIdentifier)
        refresh.addTarget(self, action: #selector(reload), for: .valueChanged)
        collection.refreshControl = refresh
        collection.keyboardDismissMode = .onDrag
        collection.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collection)
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: view.topAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        setContentScrollView(collection, for: .top)
        setContentScrollView(collection, for: .bottom)

        searchController.searchBar.placeholder = smbText("find")
        searchController.searchBar.autocorrectionType = .no
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchResultsUpdater = self
        definesPresentationContext = true
        if share != nil {
            navigationItem.searchController = searchController
            navigationItem.hidesSearchBarWhenScrolling = true
        }
        models.countLimit = 96
        NotificationCenter.default.addObserver(self, selector: #selector(activityChanged),
                                               name: RemoteGameDownloads.activityChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged),
                                               name: .romCountChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(coverChanged(_:)),
                                               name: .gameCoverDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged),
                                               name: .languageChanged, object: nil)
        rebuild()
        reload()
    }

    @objc private func languageChanged() {
        searchController.searchBar.placeholder = smbText("find")
        controls()
        collection.reloadData()
        refreshStatus()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        models.removeAllObjects()
        refreshStatus()
        var preferences = RemoteDisplay()
        if let shortcutID, let raw = AppSettings.shared.networkShortcuts.first(where: { $0.id == shortcutID })?.layout,
           let layout = RetroRomViewLayout(rawValue: raw) { preferences.layout = layout }
        if preferences != display && operation == nil && !selecting {
            display = preferences
            rebuild()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.topViewController !== self ||
            tabBarController?.selectedViewController !== navigationController {
            transfer?.cancel()
            operation?.cancel()
            dismissActivity(animated: false)
        }
    }

    private func scrollToTop() {
        collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard query != lastSearchQuery else { return }
        lastSearchQuery = query
        guard operation == nil else { return }
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 160_000_000) }
            guard !Task.isCancelled, let self, operation == nil else { return }
            rebuild(filterOnly: true)
            scrollToTop()
        }
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchTask?.cancel()
        searchBar.resignFirstResponder()
        lastSearchQuery = searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        rebuild(filterOnly: true)
        scrollToTop()
    }

    @objc nonisolated private func activityChanged() {
        Task { @MainActor [weak self] in
            guard let self, viewIfLoaded?.window != nil, share != nil else { return }
            refreshStatus()
        }
    }

    @objc nonisolated private func libraryChanged() {
        Task { @MainActor [weak self] in
            guard let self, share != nil else { return }
            models.removeAllObjects()
            guard viewIfLoaded?.window != nil else { return }
            refreshStatus(invalidateModels: true)
        }
    }

    @objc nonisolated private func coverChanged(_ notification: Notification) {
        let key = notification.object as? String
        Task { @MainActor [weak self] in
            guard let self, share != nil else { return }
            if let key {
                if let old = models.object(forKey: key as NSString) {
                    RetroRomThumbnailView.clearPreview(for: old)
                    models.removeObject(forKey: key as NSString)
                }
                guard viewIfLoaded?.window != nil else { return }
                let matchingNames = Set(index.games.compactMap { $0.value == key ? $0.key : nil })
                guard !matchingNames.isEmpty else {
                    refreshStatus()
                    return
                }
                var paths = [IndexPath]()
                for (sectionIndex, rows) in sections.enumerated() {
                    for (itemIndex, row) in rows.enumerated() where matchingNames.contains(row.name) {
                        paths.append(IndexPath(item: itemIndex, section: sectionIndex))
                    }
                }
                guard !paths.isEmpty else { return }
                let valid = collection.numberOfSections == sections.count && paths.allSatisfy {
                    $0.section < self.collection.numberOfSections && $0.item < self.collection.numberOfItems(inSection: $0.section)
                }
                if valid {
                    collection.reloadItems(at: paths)
                } else {
                    collection.reloadData()
                }
            } else {
                models.removeAllObjects()
                RetroRomThumbnailView.clearPreviews()
                if viewIfLoaded?.window != nil {
                    collection.reloadData()
                }
            }
        }
    }

    private func refreshStatus(invalidateModels: Bool = false) {
        guard let share else { return }
        statusTask?.cancel()
        statusTask = Task { [weak self, client, path, entries] in
            guard let result = try? await RemoteGameCache.shared.directoryIndex(server: client.serverID, share: share,
                                                                                folder: path, entries: entries) else { return }
            let active = await RemoteGameDownloads.shared.downloading(server: client.serverID, share: share, folder: path, games: result.games)
            guard !Task.isCancelled, let self else { return }
            if invalidateModels {
                models.removeAllObjects()
            } else {
                let changedNames = Set(index.games.keys).union(result.games.keys)
                    .union(index.copies.keys).union(result.copies.keys)
                    .filter { name in
                        self.index.games[name] != result.games[name] || self.index.copies[name] != result.copies[name]
                    }
                for name in changedNames {
                    for key in [index.games[name], result.games[name]].compactMap({ $0 }) {
                        if let old = models.object(forKey: key as NSString) {
                            RetroRomThumbnailView.clearPreview(for: old)
                            models.removeObject(forKey: key as NSString)
                        }
                    }
                }
            }
            let regroup = index.members != result.members || index.games != result.games
            index = result
            downloading = active
            if regroup && !selecting && operation == nil { rebuild() }
            else {
                collection.reloadData()
                if selecting && operation == nil { controls() }
            }
        }
    }

    private func rebuild(filterOnly: Bool = false) {
        let query = searchController.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lastSearchQuery = query
        if !filterOnly {
            sortedRows = display.sortedEntries(entries, members: index.members, independent: Set(index.games.keys))
        }
        sections = RemoteDisplay.filteredSections(sortedRows, query: query)
        visibleNames = Set(sections.joined().map(\.name))
        let headers = sections.count > 1
        defer {
            collection.reloadData()
            controls()
        }
        guard headerMode != headers || gridMode != icons else { return }
        gridMode = icons
        headerMode = headers
        let layoutConfig = UICollectionViewCompositionalLayoutConfiguration()
        let pathHeader = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0),
                                               heightDimension: .estimated(32)),
            elementKind: RemotePathHeaderView.elementKind,
            alignment: .top
        )
        layoutConfig.boundarySupplementaryItems = [pathHeader]
        if icons {
            collection.collectionViewLayout = UICollectionViewCompositionalLayout(sectionProvider: { _, environment in
                let section = RetroRomGridLayoutCalculator.section(in: environment, folder: nil,
                                                                   aspectRatioOverride: .square, usesLargeCard: false)
                RetroRomUnifiedSectionHeaderView.configure(section, visible: headers)
                return section
            }, configuration: layoutConfig)
        } else {
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = .systemBackground
            collection.collectionViewLayout = UICollectionViewCompositionalLayout(sectionProvider: { _, environment in
                let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
                RetroRomUnifiedSectionHeaderView.configure(section, visible: headers)
                return section
            }, configuration: layoutConfig)
        }
    }

    private func updateHeader(text: String?, loading: Bool = false) {
        let changed = headerText != text || headerLoading != loading
        headerText = text
        headerLoading = loading
        guard changed else { return }
        let visible = collection.visibleSupplementaryViews(ofKind: RemotePathHeaderView.elementKind)
        for case let header as RemotePathHeaderView in visible {
            header.configure(text: text, loading: loading)
        }
        if !visible.isEmpty, !refresh.isRefreshing {
            collection.collectionViewLayout.invalidateLayout()
        }
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].count
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        if kind == RemotePathHeaderView.elementKind {
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: RemotePathHeaderView.reuseIdentifier,
                for: indexPath
            ) as! RemotePathHeaderView
            header.configure(text: headerText, loading: headerLoading)
            return header
        }
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind,
            withReuseIdentifier: RetroRomUnifiedSectionHeaderView.reuseIdentifier, for: indexPath) as! RetroRomUnifiedSectionHeaderView
        header.configure(title: indexPath.section == 0 ? Bundle.localizedString(forKey: "homepage_section_folders") : smbText("files"))
        return header
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        var row = sections[indexPath.section][indexPath.item]
        row.cached = cached[row.name]
        row.downloading = downloading.contains(row.name)
        if display.sort == .modified || (!icons && row.directory) {
            row.dateSubtitle = row.modified.map(RetroRomItemSubtitleFormatter.formatLocalizedDate)
        }
        let game = index.games[row.name].flatMap { model($0) }
        let selected = selecting ? chosen.contains(row.name) : nil
        if icons {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "icon", for: indexPath) as! RemoteIconCell
            cell.configure(row, game: game, selected: selected)
            return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "list", for: indexPath) as! RemoteListCell
        cell.configure(row, game: game, volume: share == nil, selected: selected)
        return cell
    }

    private func action(_ title: String, _ symbol: String? = nil, checked: Bool = false,
                        _ handler: @escaping (RemoteFolderHostViewController) -> Void) -> UIAction {
        UIAction(title: title, image: symbol.flatMap { UIImage(systemName: $0) },
                 state: checked ? .on : .off) { [weak self] _ in
            Vibration.selection.vibrate()
            if let self { handler(self) }
        }
    }

    private func options() -> UIMenu {
        var items = [UIMenuElement]()
        if share != nil {
            let layouts = RetroRomViewLayout.allCases.map { style in
                action(Bundle.localizedString(forKey: style == .icon ? "homepage_config_icon" : "homepage_config_list"),
                       style == .icon ? "square.grid.2x2" : "list.bullet", checked: style == display.layout) {
                    $0.change { $0.layout = style }
                }
            }
            let sorts = RemoteDisplay.Sort.allCases.map { sort in
                let active = display.sort == sort
                return action(smbText(sort.rawValue), active ? (display.descending ? "chevron.down" : "chevron.up") : nil,
                              checked: active) { host in
                    host.change {
                        $0.descending = active ? !$0.descending : false
                        $0.sort = sort
                    }
                }
            }
            items.append(UIMenu(options: .displayInline, children: layouts))
            items.append(UIMenu(options: .displayInline, children: sorts))
            items.append(action(smbText("supported"), checked: display.supportedOnly) { $0.change { $0.supportedOnly.toggle() } })
        }
        items.append(action(smbText("hidden"), checked: display.showHidden) { $0.change { $0.showHidden.toggle() } })
        items.append(action(smbText("refresh"), "arrow.clockwise") { $0.reload() })
        if let share {
            items.append(action(smbText("bookmark"), "folder.badge.plus") {
                $0.bookmark(share: share, path: $0.path)
            })
        }
        if let currentFolder {
            items.append(action(smbText("current"), "square.and.arrow.down") { $0.confirmFolder(currentFolder) })
        }
        items.append(action(smbText("return"), "arrow.uturn.backward") { $0.returnToLibrary() })
        return UIMenu(children: items)
    }

    private func change(_ edit: (inout RemoteDisplay) -> Void) {
        searchController.searchBar.resignFirstResponder()
        edit(&display)
        display.save()
        if let shortcutID, var item = AppSettings.shared.networkShortcuts.first(where: { $0.id == shortcutID }) {
            item.layout = display.layout.rawValue
            try? AppSettings.shared.storeShortcut(item)
        }
        rebuild()
        collection.layoutIfNeeded()
        scrollToTop()
    }

    private func returnToLibrary() {
        guard let nav = navigationController,
              let host = nav.viewControllers.compactMap({ $0 as? RetroRomFolderHostViewController })
                .last(where: { $0.folderKey == destination }) else { return }
        nav.popToViewController(host, animated: true)
    }

    private func showActivity(title: String, message: String) {
        searchTask?.cancel()
        searchController.searchBar.resignFirstResponder()
        if let existing = activityView {
            existing.updateProgress(nil, detail: nil, message: message, title: title)
            return
        }
        let view = RetroRomActivityView(mainTitle: title,
                                        keepScreenAwake: true,
                                        cancelTitle: smbText("cancel")) { [weak self] in
            self?.cancelActiveWork()
        }
        view.activeMessage(message, title: title)
        view.install()
        activityView = view
    }

    private func cancelActiveWork() {
        transfer?.cancel()
        operation?.cancel()
        dismissActivity(animated: true)
    }

    private func dismissActivity(animated: Bool = false) {
        guard let view = activityView else { return }
        activityView = nil
        view.dismiss(animated: animated)
    }

    private func controls() {
        let busy = transfer != nil || activityView != nil
        collection.isUserInteractionEnabled = !busy
        refresh.isEnabled = !busy && !selecting
        searchController.searchBar.isUserInteractionEnabled = !busy
        if !selecting {
            titleView.title = title
        }
        if busy {
            searchTask?.cancel()
            searchController.searchBar.resignFirstResponder()
            return
        }
        if selecting {
            let cancel = UIBarButtonItem(primaryAction: action(smbText("cancel")) {
                $0.endSelection()
            })
            let visible = visibleNames
            let allSelected = !visible.isEmpty && visible.isSubset(of: chosen)
            let all = UIBarButtonItem(primaryAction: action(smbText(allSelected ? "deselectAll" : "selectAll")) { host in
                if allSelected { host.chosen.subtract(visible) } else { host.chosen.formUnion(visible) }
                host.collection.reloadData()
                host.controls()
            })
            all.isEnabled = !visible.isEmpty
            let selected = entries.filter { chosen.contains($0.name) }
            let copy = action(smbText("copy"), "square.and.arrow.down") { host in
                let rows = selected
                if rows.contains(where: { $0.directory || $0.playable }) {
                    host.endSelection()
                    host.copyGames(rows)
                } else {
                    host.receive(rows)
                }
            }
            let offline = action(smbText("retain"), "arrow.down.circle") { host in
                host.keepOffline(selected)
            }
            var actions = [copy]
            if selected.contains(where: { $0.directory || ($0.playable && cached[$0.name]?.retained != true) }) { actions.append(offline) }
            let downloads = selected.flatMap { row in
                row.directory ? index.folders[row.name] ?? [] : [cached[row.name]].compactMap { $0 }
            }
            if !downloads.isEmpty {
                actions.append(action(smbText("removeCache"), "trash") { host in
                    host.removeDownloads(downloads)
                })
            }
            let menu = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: actions))
            menu.accessibilityLabel = smbText("options")
            menu.isEnabled = !chosen.isEmpty
            let selectedSummary = String(format: smbText("selected"), chosen.count)
            titleView.title = selectedSummary
            var headerSummary = selectedSummary
            let outside = chosen.subtracting(visible).count
            if outside > 0 { headerSummary.append(String(format: smbText("outside"), outside)) }
            updateHeader(text: headerSummary)
            navigationItem.rightBarButtonItems = [menu, all, cancel]
        } else {
            let text = sections.isEmpty ? smbText(searchController.searchBar.text?.isEmpty == false ? "noMatches" : "empty") : location
            updateHeader(text: text)
            let menu = UIBarButtonItem(image: UIImage(systemName: "slider.horizontal.3"), menu: options())
            menu.accessibilityLabel = smbText("options")
            var buttons = [menu]
            if share != nil && !sections.isEmpty {
                buttons.append(UIBarButtonItem(primaryAction: action(smbText("select")) {
                    $0.searchController.searchBar.resignFirstResponder()
                    $0.selecting = true
                    $0.collection.reloadData()
                    $0.controls()
                }))
            }
            navigationItem.rightBarButtonItems = buttons
        }
    }

    private func bookmark(share: String, path: String) {
        let name = path.isEmpty ? share : (path as NSString).lastPathComponent
        let item = SMBShortcut(server: client.serverID, share: share, path: path, name: name, layout: display.layout.rawValue)
        activePresenter.editNetworkShortcut(item)
    }

    private func confirmFolder(_ folder: RemoteFileItem) {
        copyGames([folder], base: (path as NSString).deletingLastPathComponent)
    }

    @objc private func reload() {
        guard operation == nil, !selecting else { refresh.endRefreshing(); return }
        updateHeader(text: smbText("loading"), loading: !refresh.isRefreshing)
        collection.allowsSelection = false
        searchController.searchBar.isUserInteractionEnabled = false
        navigationItem.rightBarButtonItems = []
        operation = Task { [weak self, client, share, path] in
            do {
                let rows = try await client.entries(share: share, path: path)
                guard let self else { return }
                try Task.checkCancellation()
                try onFirstAccess?()
                onFirstAccess = nil
                onFirstAccessFailure = nil
                AppSettings.shared.markAccessed(client.serverID)
                entries = rows
                finish()
                rebuild()
            } catch {
                guard let self else { return }
                finish()
                if !Task.isCancelled {
                    onFirstAccessFailure?(error)
                    onFirstAccessFailure = nil
                    onFirstAccess = nil
                }
                if !Task.isCancelled && view.window != nil {
                    show(error) { [weak self] in self?.reload() }
                }
            }
        }
    }

    private func finish() {
        operation = nil
        transfer = nil
        dismissActivity(animated: false)
        refresh.endRefreshing()
        collection.allowsSelection = true
        controls()
        refreshStatus()
    }

    private func show(_ error: Error, retry: @escaping () -> Void) {
        let ns = error as NSError
        let message = ns.domain == NSPOSIXErrorDomain && ns.code == Int(POSIXErrorCode.ENOSPC.rawValue)
            ? smbText("space") : error.localizedDescription
        activePresenter.smbAlert(message, retry: retry)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        Vibration.selection.vibrate()
        searchController.searchBar.resignFirstResponder()
        collectionView.deselectItem(at: indexPath, animated: true)
        let row = sections[indexPath.section][indexPath.item]
        if selecting {
            if !chosen.insert(row.name).inserted { chosen.remove(row.name) }
            collectionView.reloadItems(at: [indexPath])
            controls()
        } else if row.directory {
            openFolder(row)
        } else if row.playable {
            play(row)
        } else {
            let sheet = UIAlertController(title: row.name, message: nil,
                                          preferredStyle: .actionSheet)
            sheet.addAction(UIAlertAction(title: smbText("import"), style: .default) { [weak self] _ in
                Vibration.selection.vibrate()
                self?.receive([row])
            })
            sheet.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
            sheet.popoverPresentationController?.sourceView = collectionView.cellForItem(at: indexPath)
            activePresenter.present(sheet, animated: true)
        }
    }

    private func openFolder(_ row: RemoteFileItem) {
        let child = path.isEmpty ? row.name : path + "/" + row.name
        let page = RemoteFolderHostViewController(client: client, destination: destination, serverName: serverName,
                                                  share: share ?? row.name, path: share == nil ? "" : child,
                                                  currentFolder: share == nil ? nil : row)
        navigationController?.pushViewController(page, animated: true)
    }

    private func showFolderInfo(_ row: RemoteFileItem) {
        var details = [location + " / " + row.name]
        if let date = row.modified {
            details.append(smbText("modified") + " · " + DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short))
        }
        let count = Set((index.folders[row.name] ?? []).map(\.generation)).count
        if count > 0 { details.append(String(format: smbText("folderCopies"), count)) }
        let sheet = UIAlertController(title: row.name, message: details.joined(separator: "\n\n"), preferredStyle: .alert)
        sheet.addAction(UIAlertAction(title: smbText("closeInfo"), style: .default) { _ in Vibration.selection.vibrate() })
        activePresenter.present(sheet, animated: true)
    }

    private enum Purpose { case launch, retain, refresh, settings, details }

    private func inspect(_ row: RemoteFileItem, purpose: Purpose) {
        guard let share, operation == nil else { return }
        let source = RemoteGameSource(server: client.serverID, share: share, path: path.isEmpty ? row.name : path + "/" + row.name)
        do {
            if let key = try source.key(in: RetroRomPersistence.sqlite),
               try !source.changed(row, in: RetroRomPersistence.sqlite), let game = model(key) {
                presentGame(game, purpose: purpose)
                return
            }
            confirm(String(format: smbText("prepareInfo"), row.name, ByteCountFormatter.string(fromByteCount: row.size, countStyle: .file))) { [weak self] in
                self?.play(row, purpose: purpose, refreshCopy: true)
            }
        } catch { activePresenter.smbAlert(error.localizedDescription) }
    }

    private func presentGame(_ game: RetroRomFileItem, purpose: Purpose) {
        if purpose == .settings { activePresenter.showRemoteSettings(game); return }
        let page = RetroRomCoverEditViewController(item: game, fromRecents: false)
        page.remoteLocation = location
        activePresenter.present(page.makeSheet(), animated: true)
    }

    private func unpin(_ copy: RemoteFileItem.Cached) {
        guard operation == nil else { return }
        operation = Task {
            defer { finish() }
            do {
                try await RemoteGameCache.shared.setRetained(false, key: copy.key, generation: copy.generation)
                try await RemoteGameCache.shared.trim()
            } catch { if isCurrent { activePresenter.smbAlert(error.localizedDescription) } }
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let index = indexPaths.first, operation == nil, !selecting else { return nil }
        let row = sections[index.section][index.item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            var items = [UIAction]()
            if row.directory {
                items.append(action(smbText("openFolder"), "folder") { $0.openFolder(row) })
                items.append(action(smbText("folderInfo"), "info.circle") { $0.showFolderInfo(row) })
                items.append(action(smbText("bookmark"), "folder.badge.plus") { host in
                    let child = host.path.isEmpty ? row.name : host.path + "/" + row.name
                    host.bookmark(share: host.share ?? row.name, path: host.share == nil ? "" : child)
                })
                if share == nil { return UIMenu(children: items) }
                items.append(action(smbText("retain"), "arrow.down.circle") { $0.keepOffline([row]) })
                if let copies = self.index.folders[row.name] {
                    items.append(action(smbText("removeCache"), "trash") { $0.removeDownloads(copies) })
                }
            }
            if row.playable {
                items.append(action(Bundle.localizedString(forKey: "homepage_play"), "play") { $0.play(row) })
                items.append(action(Bundle.localizedString(forKey: "configpage_rom_setting"), "gear") { $0.inspect(row, purpose: .settings) })
                items.append(action(Bundle.localizedString(forKey: "library_game_info_title"), "info.circle") { $0.inspect(row, purpose: .details) })
                if let download = cached[row.name], download.retained {
                    items.append(action(smbText("unpin"), "pin.slash") { $0.unpin(download) })
                } else {
                    items.append(action(smbText("retain"), "arrow.down.circle") { $0.play(row, purpose: .retain) })
                }
                if let download = cached[row.name] {
                    items.append(action(smbText("refreshCopy"), "arrow.triangle.2.circlepath") {
                        $0.play(row, purpose: download.retained ? .retain : .refresh, refreshCopy: true)
                    })
                    items.append(action(smbText("removeCache"), "trash") { $0.removeDownloads([download]) })
                }
            }
            if row.playable || row.directory {
                items.append(action(smbText("copy"), "square.and.arrow.down") { $0.copyGames([row]) })
            } else {
                items.append(action(smbText("import"), "square.and.arrow.down") {
                    $0.receive([row])
                })
            }
            return UIMenu(children: items)
        }
    }

    private func copyGames(_ rows: [RemoteFileItem], base: String? = nil) {
        guard let share else { return }
        let walk = RemoteGameWalk(provider: client, share: share, base: base ?? path,
                                  rows: rows, includeHidden: display.showHidden)
        let source: RetroRomLocationSelector.SourceCard
        if rows.count == 1, let row = rows.first {
            if row.directory {
                source = RemoteLibraryDestinationController.sourceCard(title: row.name, symbolName: "folder.fill")
            } else if let key = index.games[row.name],
                      let game = RetroRomPersistence.shared.getFileItem(key: key) {
                source = RemoteLibraryDestinationController.sourceCard(for: game)
            } else {
                source = RemoteLibraryDestinationController.sourceCard(title: row.name, symbolName: "gamecontroller.fill")
            }
        } else {
            let title = Bundle.localizedString(forKey: "homepage_location_selector_item_count", count: rows.count)
            source = RemoteLibraryDestinationController.sourceCard(title: title, symbolName: "square.stack.3d.up.fill")
        }
        RemoteLibraryDestinationController.show(from: activePresenter, source: source, selected: destination, walk: walk)
    }

    private func endSelection() {
        selecting = false
        chosen.removeAll()
        rebuild()
    }

    private func removeDownloads(_ downloads: [RemoteFileItem.Cached]) {
        guard operation == nil, !downloads.isEmpty else { return }
        let count = Set(downloads.map(\.generation)).count
        let alert = UIAlertController(title: String(format: smbText("removeCount"), count),
                                      message: smbText("removeHint"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("removeCache"), style: .destructive) { [weak self] _ in
            Vibration.selection.vibrate()
            guard let self else { return }
            endSelection()
            operation = Task {
                defer { self.finish() }
                do {
                    let skipped = try await RemoteGameCache.shared.remove(downloads)
                    if skipped > 0 { self.activePresenter.smbAlert(smbText("protected")) }
                } catch { self.activePresenter.smbAlert(error.localizedDescription) }
            }
        })
        activePresenter.present(alert, animated: true)
    }

    private func keepOffline(_ selection: [RemoteFileItem]) {
        guard operation == nil, let share else { return }
        transfer = Progress(totalUnitCount: 0)
        showActivity(title: smbText("retain"), message: smbText("estimating"))
        controls()
        operation = Task { [weak self] in
            guard let self else { return }
            let walk = RemoteGameWalk(provider: client, share: share, base: path,
                                      rows: selection, includeHidden: display.showHidden)
            func estimate(_ count: Int, _ size: Int64) -> String {
                String(format: smbText("estimate"), count, ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            }
            do {
                let totals = try await walk.estimate(playable: { $0.playable }) { count, size in
                    self.activityView?.updateProgress(nil, detail: nil, message: estimate(count, size))
                }
                try Task.checkCancellation()
                finish()
                guard isCurrent else { return }
                guard totals.games > 0 else { activePresenter.smbAlert(smbText("noGames")); return }
                let message = estimate(totals.games, totals.bytes) + "\n\n" + smbText("retainMany")
                confirm(message) { [weak self] in self?.retainSelection(selection) }
            } catch {
                finish()
                guard !Task.isCancelled, isCurrent else { return }
                show(error) { [weak self] in self?.keepOffline(selection) }
            }
        }
    }

    private func retainSelection(_ selection: [RemoteFileItem]) {
        guard operation == nil, let share else { return }
        selecting = false
        chosen.removeAll()
        collection.reloadData()
        let progress = Progress(totalUnitCount: 0)
        transfer = progress
        showActivity(title: smbText("retain"), message: smbText("loading"))
        controls()
        operation = Task { [weak self] in
            guard let self else { return }
            var kept = Set<String>()
            var failures = 0
            var canRetry = false
            var detail: String?
            let cache = RemoteGameCache.shared
            let walk = RemoteGameWalk(provider: client, share: share, base: path,
                                      rows: selection, includeHidden: display.showHidden)
            while !Task.isCancelled {
                do {
                    guard let entry = try await walk.next() else { break }
                    let row = entry.item
                    guard row.playable else { walk.advance(); continue }
                    let source = RemoteGameSource(server: client.serverID, share: share, path: walk.remotePath(entry))
                    let lease: RemoteGameCache.Lease
                    let changed = try source.changed(row, in: RetroRomPersistence.sqlite)
                    if !changed, let hit = try await cache.cachedKey(source: source) {
                        try await cache.setRetained(true, key: hit)
                        guard let local = try await cache.acquire(key: hit) else { throw RemoteGameCache.Failure.incomplete }
                        lease = local
                    } else {
                        let meter = RemoteTransferMeter()
                        let downloadStart = ProcessInfo.processInfo.systemUptime
                        let downloadBytes = row.displaySize ?? row.size
                        do {
                            lease = try await RemoteGameDownloads.shared.fetch(source, client: client, item: row,
                                retained: true, forceRefresh: changed) { [weak self] name, bytes, total in
                                DispatchQueue.main.async {
                                    guard let self, self.transfer === progress else { return }
                                    let fraction: Float? = total > 0 ? Float(bytes) / Float(total) : nil
                                    self.activityView?.updateProgress(fraction, detail: meter.progress(bytes, total), message: name)
                                }
                            }
                            let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - downloadStart) * 1000)
                            let observedBytes = max(meter.maxTotal, downloadBytes)
                            AnalyticsService.shared.remoteDownloadResult(trigger: .keepOffline, result: .completed,
                                                                         bytes: observedBytes, durationMs: elapsedMs)
                        } catch {
                            let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - downloadStart) * 1000)
                            let observedBytes = max(meter.maxTotal, downloadBytes)
                            if Task.isCancelled || error is CancellationError {
                                AnalyticsService.shared.remoteDownloadResult(trigger: .keepOffline, result: .cancelled,
                                                                             bytes: observedBytes, durationMs: elapsedMs)
                            } else if !(error is RemoteMameDependencies.SupportArchive) {
                                let reason = (error as? RemoteGameDownloads.Pending)?.reason ?? error
                                AnalyticsService.shared.remoteDownloadResult(trigger: .keepOffline, result: .failed,
                                                                             bytes: observedBytes, durationMs: elapsedMs,
                                                                             errorKind: .classify(reason))
                            }
                            throw error
                        }
                    }
                    kept.insert(lease.key)
                    let files = RetroRomPersistence.shared.getGameFileSubItems(key: lease.key) ?? []
                    walk.advance(members: files.filter { $0.fileRole != .entry }.map(\.rawName) + lease.dependencies.keys)
                } catch is CancellationError { break }
                catch is RemoteMameDependencies.SupportArchive { walk.advance() }
                catch {
                    failures += 1
                    let reason = (error as? RemoteGameDownloads.Pending)?.reason ?? error
                    if !(reason is RemoteMameDependencies.Missing) { canRetry = true }
                    if detail == nil { detail = (walk.current?.path ?? "") + "\n" + reason.localizedDescription }
                    if case SMBFailure.space = error { break }
                    walk.advance()
                }
            }
            finish()
            guard !Task.isCancelled, isCurrent else { return }
            let summary = String(format: smbText("retainReport"), kept.count, failures)
            let retry: (() -> Void)? = canRetry ? { [weak self] in self?.retainSelection(selection) } : nil
            activePresenter.smbAlert([summary, detail].compactMap { $0 }.joined(separator: "\n\n"), retry: retry)
        }
    }

    private func receive(_ selection: [RemoteFileItem], source: String? = nil) {
        guard operation == nil, !selection.isEmpty, let share else { return }
        let plan = RemoteImportPlan(selection)
        let sourcePath = source ?? path
        selecting = false
        chosen.removeAll()
        collection.reloadData()
        operation = Task { [weak self] in
            guard let self else { return }

            let count = plan.groups.count
            let report = await plan.run { index, group in
                guard RetroRomFileManager.shared.folderItem(key: self.destination)?.fullPath != nil else {
                    throw RemoteTransferError.target
                }
                let prefix = count > 1 ? "\(index + 1)/\(count)  " : ""
                let batch = try await self.download(group, share: share, path: sourcePath, prefix: prefix)
                return try await RetroRomFileManager.shared.importGame(batch: batch, rootParent: self.destination)
            }
            finish()
            guard isCurrent else { return }
            let retry: (() -> Void)? = report.retry.isEmpty ? nil : { [weak self] in
                self?.receive(report.retry, source: sourcePath)
            }
            if count == 1, let error = report.error, let retry {
                show(error, retry: retry)
                return
            }
            var messages = report.notices.map { name, message in
                count == 1 ? message : (name ?? smbText("files")) + "\n" + message
            }
            if report.cancelled {
                let cancellation = Bundle.localizedString(forKey: "homepage_import_cancelled")
                if report.notices.last?.message != cancellation { messages.append(cancellation) }
            }
            if count > 1 || messages.isEmpty || report.failed > 0 {
                messages.insert(String(format: smbText("summary"), report.imported, report.failed), at: 0)
            }
            activePresenter.smbAlert(messages.joined(separator: "\n\n"), retry: retry)
        }
    }

    private var isCurrent: Bool {
        viewIfLoaded?.window != nil && navigationController?.topViewController === self
    }

    private func download(_ group: [RemoteFileItem], share: String, path: String,
                          prefix: String) async throws -> RomTransferBatch {
        try Task.checkCancellation()
        guard isCurrent else { throw CancellationError() }
        let progress = Progress(totalUnitCount: 0)
        transfer = progress
        showActivity(title: smbText("import"), message: prefix + smbText("loading"))
        controls()
        let meter = RemoteTransferMeter()
        let batch = try await client.receive(share: share, path: path, selection: group,
                                             includeHidden: display.showHidden, progress: progress) { [weak self] name, bytes, total in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.transfer === progress else { return }
                let fraction: Float? = total > 0 ? Float(bytes) / Float(total) : nil
                self.activityView?.updateProgress(fraction, detail: meter.progress(bytes, total), message: prefix + name)
            }
        }
        try Task.checkCancellation()
        guard isCurrent else { throw CancellationError() }
        return batch
    }

    private func play(_ row: RemoteFileItem, purpose: Purpose = .launch, refreshCopy: Bool = false,
                      preferCached: Bool = false, staged: RomTransferBatch? = nil,
                      allowOversize: Bool = false, replacing confirmed: String? = nil) {
        let retainOnly = purpose == .retain
        guard operation == nil, let share, purpose != .launch || RetroArchX.shared().canRunOnThisDevice() else { return }
        let source = RemoteGameSource(server: client.serverID, share: share,
                                      path: path.isEmpty ? row.name : path + "/" + row.name)
        operation = Task { [weak self] in
            guard let self else { return }
            let cache = RemoteGameCache.shared
            var pending = staged
            do {
                let lease: RemoteGameCache.Lease?
                if !refreshCopy, !preferCached, staged == nil,
                   try source.changed(row, in: RetroRomPersistence.sqlite),
                   try await cache.cachedKey(source: source) != nil {
                    finish()
                    guard isCurrent else { return }
                    let sheet = UIAlertController(title: row.name, message: smbText("checkUpdate"), preferredStyle: .alert)
                    sheet.addAction(UIAlertAction(title: smbText("useCache"), style: .default) { [weak self] _ in
                        Vibration.selection.vibrate()
                        self?.play(row, purpose: purpose, preferCached: true)
                    })
                    sheet.addAction(UIAlertAction(title: smbText("update"), style: .default) { [weak self] _ in
                        Vibration.selection.vibrate()
                        self?.play(row, purpose: purpose, refreshCopy: true)
                    })
                    sheet.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
                    activePresenter.present(sheet, animated: true)
                    return
                }
                if retainOnly && !refreshCopy, let key = try await cache.cachedKey(source: source) {
                    try await cache.setRetained(true, key: key)
                    lease = nil
                } else if !retainOnly && !refreshCopy, let hit = try await cache.acquire(source: source) {
                    lease = hit
                } else {
                    let progress = Progress(totalUnitCount: 0)
                    transfer = progress
                    let activityTitle: String
                    switch purpose {
                    case .retain: activityTitle = smbText("retain")
                    case .refresh: activityTitle = smbText("refreshCopy")
                    case .launch, .settings, .details: activityTitle = smbText("downloading")
                    }
                    showActivity(title: activityTitle, message: smbText("loading"))
                    controls()
                    let meter = RemoteTransferMeter()
                    let trackDownload = pending == nil
                    let downloadStart = ProcessInfo.processInfo.systemUptime
                    let downloadTrigger: AnalyticsEvent.RemoteDownloadTrigger = refreshCopy ? .redownload : (retainOnly ? .keepOffline : .play)
                    let downloadBytes = row.displaySize ?? row.size
                    let result: RemoteGameCache.Lease
                    do {
                        result = try await RemoteGameDownloads.shared.fetch(source, client: client, item: row,
                            retained: retainOnly, forceRefresh: refreshCopy,
                            allowOversize: allowOversize, replacing: confirmed, staged: pending) {
                                [weak self] name, bytes, total in
                            DispatchQueue.main.async {
                                guard let self, self.transfer === progress else { return }
                                let fraction: Float? = total > 0 ? Float(bytes) / Float(total) : nil
                                self.activityView?.updateProgress(fraction, detail: meter.progress(bytes, total), message: name)
                            }
                        }
                        if trackDownload {
                            let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - downloadStart) * 1000)
                            let observedBytes = max(meter.maxTotal, downloadBytes)
                            AnalyticsService.shared.remoteDownloadResult(trigger: downloadTrigger, result: .completed,
                                                                         bytes: observedBytes, durationMs: elapsedMs)
                        }
                    } catch {
                        if trackDownload {
                            let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - downloadStart) * 1000)
                            let observedBytes = max(meter.maxTotal, downloadBytes)
                            if Task.isCancelled || error is CancellationError {
                                AnalyticsService.shared.remoteDownloadResult(trigger: downloadTrigger, result: .cancelled,
                                                                             bytes: observedBytes, durationMs: elapsedMs)
                            } else if !(error is RemoteGameDownloads.Pending) {
                                AnalyticsService.shared.remoteDownloadResult(trigger: downloadTrigger, result: .failed,
                                                                             bytes: observedBytes, durationMs: elapsedMs,
                                                                             errorKind: .classify(error))
                            }
                        }
                        throw error
                    }
                    lease = retainOnly ? nil : result
                }
                try Task.checkCancellation()
                dismissActivity(animated: false)
                if let lease, isCurrent {
                    if purpose == .launch {
                        updateHeader(text: smbText("detect"), loading: true)
                        try await RetroArchX.startRemoteGame(lease, from: activePresenter, entry: .remoteBrowser)
                    } else if purpose == .details || purpose == .settings {
                        guard let game = model(lease.key) else { throw RemoteGameCache.Failure.incomplete }
                        presentGame(game, purpose: purpose)
                    }
                }
                finish()
                if retainOnly && isCurrent { activePresenter.smbAlert(smbText("retained")) }
            } catch {
                finish()
                guard !Task.isCancelled, isCurrent else { return }
                let retryable = error as? RemoteGameDownloads.Pending
                if let retryable, retryable.source != source {
                    show(RemoteGameCache.Failure.conflict) { [weak self] in
                        self?.play(row, purpose: purpose, refreshCopy: true)
                    }
                    return
                }
                if let retryable { pending = retryable.batch }
                let reason: Error = retryable.map { $0.reason as Error } ?? error
                switch reason {
                case RemoteGameCache.Failure.exceedsLimit:
                    confirm(smbText("oversize")) { [weak self, pending] in
                        self?.play(row, purpose: purpose, refreshCopy: refreshCopy, staged: pending, allowOversize: true, replacing: confirmed)
                    }
                case RemoteGameCache.Failure.sourceChanged(let key):
                    confirm(smbText("versionChanged")) { [weak self, pending] in
                        self?.play(row, purpose: purpose, refreshCopy: refreshCopy, staged: pending, allowOversize: allowOversize, replacing: key)
                    }
                case RemoteGameCache.Failure.conflict:
                    activePresenter.smbAlert(smbText("conflict"))
                case RemoteGameCache.Failure.busy:
                    activePresenter.smbAlert(smbText("busy"))
                case RemoteGameCache.Failure.incomplete:
                    activePresenter.smbAlert(smbText("incomplete"))
                case is RemoteMameDependencies.Missing, SMBFailure.missing:
                    activePresenter.smbAlert(reason.localizedDescription)
                default:
                    show(error) { [weak self] in self?.play(row, purpose: purpose, refreshCopy: refreshCopy) }
                }
            }
        }
    }

    private func confirm(_ message: String, proceed: @escaping () -> Void) {
        let sheet = UIAlertController(title: smbText("title"), message: message, preferredStyle: .alert)
        sheet.addAction(UIAlertAction(title: smbText("continue"), style: .default) { _ in
            Vibration.selection.vibrate()
            proceed()
        })
        sheet.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        activePresenter.present(sheet, animated: true)
    }
}

extension UIViewController {
    func showRemoteSettings(_ game: RetroRomFileItem) {
        let core = RetroRomCoreManager.shared.getRunningCore(game)
        let session = GameConfigSession(scope: .game, core: core, game: game)
        let page = GameConfigViewController(session: session, applyInputBinding: true, showCloseButton: true)
        present(UINavigationController(rootViewController: page), animated: true)
    }
}

@MainActor
final class RemoteTransferMeter {
    private var start = ProcessInfo.processInfo.systemUptime
    private var previous: Int64 = 0
    private(set) var maxTotal: Int64 = 0

    func message(_ name: String, _ bytes: Int64, _ total: Int64) -> String {
        guard let detail = progress(bytes, total) else { return name }
        return name + "\n" + detail
    }

    func progress(_ bytes: Int64, _ total: Int64) -> String? {
        guard total > 0 else { return nil }
        if total > maxTotal { maxTotal = total }
        let now = ProcessInfo.processInfo.systemUptime
        if bytes < previous { start = now }
        previous = bytes
        func size(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
        let speed = Int64(Double(bytes) / max(0.1, now - start))
        return size(bytes) + " / " + size(total) + " · " + size(speed) + "/s"
    }
}

extension RetroArchX {
    @MainActor
    static func playRemoteGame(key: String, from presenter: UIViewController, entry: AnalyticsEvent.Entry,
                               core: EmuCoreInfoItem? = nil, initialState: RetroRomGameStateItem? = nil,
                               staged: RemoteGameDownloads.Pending? = nil) {
        guard shared().canRunOnThisDevice(), presenter.presentedViewController == nil else { return }
        Task { [weak presenter] in
            guard let presenter else { return }
            do {
                let lease: RemoteGameCache.Lease
                if let hit = try await RemoteGameCache.shared.acquire(key: key) {
                    lease = hit
                } else {
                    guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
                    lease = try await recover(key, from: presenter, staged: staged)
                }
                try await startRemoteGame(lease, from: presenter, entry: entry, core: core, initialState: initialState)
            } catch is CancellationError {
                return
            } catch {
                guard presenter.viewIfLoaded?.window != nil else { return }
                if let pending = error as? RemoteGameDownloads.Pending, case .exceedsLimit = pending.reason {
                    let sheet = UIAlertController(title: smbText("title"), message: smbText("oversize"), preferredStyle: .alert)
                    sheet.addAction(UIAlertAction(title: smbText("continue"), style: .default) { [weak presenter] _ in
                        Vibration.selection.vibrate()
                        if let presenter { playRemoteGame(key: key, from: presenter, entry: entry, core: core,
                                                          initialState: initialState, staged: pending) }
                    })
                    sheet.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
                    presenter.present(sheet, animated: true)
                    return
                }
                let message: String
                switch error {
                case RemoteGameCache.Failure.sourceChanged, RemoteGameCache.Failure.conflict:
                    message = smbText("restoreChanged")
                case RemoteGameCache.Failure.incomplete: message = smbText("cacheMissing")
                case is RemoteMameDependencies.Missing, SMBFailure.missing:
                    presenter.smbAlert(error.localizedDescription)
                    return
                default: message = error.localizedDescription
                }
                presenter.smbAlert(message, retry: { [weak presenter] in
                    if let presenter { playRemoteGame(key: key, from: presenter, entry: entry, core: core, initialState: initialState) }
                })
            }
        }
    }

    @MainActor
    private static func recover(_ key: String, from presenter: UIViewController,
                                staged: RemoteGameDownloads.Pending?) async throws -> RemoteGameCache.Lease {
        let meter = RemoteTransferMeter()
        var task: Task<RemoteGameCache.Lease, Error>?
        let activity = RetroRomActivityView(mainTitle: smbText("recover"),
                                            keepScreenAwake: true,
                                            cancelTitle: smbText("cancel")) {
            task?.cancel()
        }
        activity.activeMessage(smbText("loading"), title: smbText("recover"))
        activity.install()

        let trackDownload = staged == nil
        let downloadStart = ProcessInfo.processInfo.systemUptime
        let fallbackBytes: Int64 = Int64(RetroRomPersistence.shared.getFileItem(key: key)?.fileSize ?? 0)
        let downloadTask = Task { [weak activity] in
            try await RemoteGameDownloads.shared.restore(key: key, allowOversize: staged != nil, staged: staged) {
                [weak activity] name, bytes, total in
                DispatchQueue.main.async {
                    let fraction: Float? = total > 0 ? Float(bytes) / Float(total) : nil
                    activity?.updateProgress(fraction, detail: meter.progress(bytes, total), message: name)
                }
            }
        }
        task = downloadTask
        let result = await downloadTask.result
        activity.dismiss(animated: false)
        let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - downloadStart) * 1000)
        let observedBytes = max(meter.maxTotal, fallbackBytes)
        if downloadTask.isCancelled {
            if trackDownload {
                AnalyticsService.shared.remoteDownloadResult(trigger: .recover, result: .cancelled,
                                                             bytes: observedBytes, durationMs: elapsedMs)
            }
            throw CancellationError()
        }
        do {
            let lease = try result.get()
            if trackDownload {
                AnalyticsService.shared.remoteDownloadResult(trigger: .recover, result: .completed,
                                                             bytes: observedBytes, durationMs: elapsedMs)
            }
            return lease
        } catch {
            if trackDownload && !(error is RemoteGameDownloads.Pending) {
                AnalyticsService.shared.remoteDownloadResult(trigger: .recover, result: .failed,
                                                             bytes: observedBytes, durationMs: elapsedMs,
                                                             errorKind: .classify(error))
            }
            throw error
        }
    }

    @MainActor
    static func startRemoteGame(_ lease: RemoteGameCache.Lease, from presenter: UIViewController,
                                entry: AnalyticsEvent.Entry, core requested: EmuCoreInfoItem? = nil,
                                initialState: RetroRomGameStateItem? = nil) async throws {
        guard let item = RetroRomPersistence.shared.getFileItem(key: lease.key, lease: lease), item.remoteOrigin,
              initialState == nil || initialState?.romKey == item.key else { throw RemoteGameCache.Failure.incomplete }
        var core = requested ?? RetroRomCoreManager.shared.getRunningCore(item)
        if core == nil, RetroRomAutoCoreDetector.isAmbiguousFile(item) {
            core = await Task.detached(priority: .userInitiated) {
                RetroRomAutoCoreDetector.detectCore(atPath: lease.entry.path)
            }.value
            if let core { _ = item.assignCore(core) }
        }
        try Task.checkCancellation()
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil,
              GamePageViewController.instance == nil, !shared().gameTransitionInProgress else { return }
        if let core {
            playGame(romItem: item, core: core, initialState: initialState, entry: entry)
        } else {
            let picker = RetroRomCoreSelectViewController(action: .runRomWithItem(item: item))
            picker.launchEntry = entry
            presenter.present(UINavigationController(rootViewController: picker), animated: true)
        }
    }
}
