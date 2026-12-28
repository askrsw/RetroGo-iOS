//
//  RemoteCachedGamesController.swift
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
import RACoordinator

/// Listing is local. Only a missing copy at launch can trigger a reconnect.
final class RemoteCachedGamesController: UICollectionViewController, UISearchResultsUpdating {
    private typealias Row = (game: RetroRomFileItem, copy: RemoteGameCache.Copy)
    private struct CopyID: Hashable {
        let key: String
        let generation: UUID
    }

    private var rows = [Row]()
    private var allRows = [Row]()
    private let search = UISearchController(searchResultsController: nil)
    private var loading: Task<Void, Never>?
    private var selecting = false
    private var chosen = Set<String>()
    private var updating = false

    init() {
        let layout = UICollectionViewCompositionalLayout.list(using: .init(appearance: .plain))
        super.init(collectionViewLayout: layout)
        title = smbText("cached")
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        search.searchBar.placeholder = smbText("searchCached")
        search.searchBar.autocorrectionType = .no
        search.searchBar.autocapitalizationType = .none
        search.obscuresBackgroundDuringPresentation = false
        search.searchResultsUpdater = self
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: .romCountChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        collectionView.register(RetroRomFileListViewCell.self, forCellWithReuseIdentifier: "game")
        updateNavigationItems()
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
        search.searchBar.placeholder = smbText("searchCached")
        updateNavigationItems()
        updateSearchResults(for: search)
    }

    private func reload() {
        loading?.cancel()
        loading = Task { [weak self] in
            do {
                let copies = try await RemoteGameCache.shared.reconcile()
                try Task.checkCancellation()
                let games = await Task.detached(priority: .userInitiated) {
                    RetroRomPersistence.shared.getFileItems(in: copies.map(\.key), includeRemote: true)
                }.value
                guard !Task.isCancelled, let self else { return }
                guard let games else { throw RemoteGameCache.Failure.incomplete }
                let byKey = Dictionary(games.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
                allRows = copies.reversed().compactMap { copy in
                    guard let game = byKey[copy.key], game.remoteOrigin else { return nil }
                    return (game, copy)
                }
                chosen.formIntersection(Set(allRows.map(\.game.key)))
                if allRows.isEmpty && selecting {
                    selecting = false
                }
                updateSearchResults(for: search)
            } catch {
                if !Task.isCancelled { self?.activePresenter.smbAlert(error.localizedDescription) }
            }
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let terms = (searchController.searchBar.text ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init)
        rows = terms.isEmpty ? allRows : allRows.filter { row in
            terms.allSatisfy { row.game.rawName.localizedStandardContains($0) || row.game.itemName.localizedStandardContains($0) }
        }
        collectionView.reloadData()
        updateNavigationItems()
        let empty = UILabel()
        empty.text = smbText(terms.isEmpty ? "empty" : "noMatches")
        empty.textColor = .secondaryLabel
        empty.textAlignment = .center
        collectionView.backgroundView = rows.isEmpty ? empty : nil
    }

    private func navAction(_ title: String, _ symbol: String? = nil, destructive: Bool = false,
                           _ handler: @escaping (RemoteCachedGamesController) -> Void) -> UIAction {
        UIAction(title: title, image: symbol.flatMap { UIImage(systemName: $0) },
                 attributes: destructive ? .destructive : []) { [weak self] _ in
            Vibration.selection.vibrate()
            if let self { handler(self) }
        }
    }

    private func updateNavigationItems() {
        collectionView.isUserInteractionEnabled = !updating
        search.searchBar.isUserInteractionEnabled = !updating
        if selecting {
            title = chosen.isEmpty ? smbText("cached") : String(format: smbText("selected"), chosen.count)
            let done = UIBarButtonItem(primaryAction: navAction(smbText("done")) { $0.endSelection() })
            done.isEnabled = !updating

            let visibleKeys = Set(rows.map(\.game.key))
            let allSelected = !visibleKeys.isEmpty && visibleKeys.isSubset(of: chosen)
            let toggleAll = UIBarButtonItem(primaryAction: navAction(smbText(allSelected ? "deselectAll" : "selectAll")) { controller in
                if allSelected {
                    controller.chosen.subtract(visibleKeys)
                } else {
                    controller.chosen.formUnion(visibleKeys)
                }
                controller.collectionView.reloadData()
                controller.updateNavigationItems()
            })
            toggleAll.isEnabled = !updating && !visibleKeys.isEmpty

            let menu = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: batchMenu())
            menu.accessibilityLabel = smbText("options")
            menu.isEnabled = !updating && !chosen.isEmpty

            navigationItem.rightBarButtonItems = [menu, toggleAll, done]
        } else {
            title = smbText("cached")
            if !allRows.isEmpty {
                let select = UIBarButtonItem(primaryAction: navAction(smbText("select")) { controller in
                    controller.search.searchBar.resignFirstResponder()
                    controller.selecting = true
                    controller.collectionView.reloadData()
                    controller.updateNavigationItems()
                })
                select.isEnabled = !updating
                navigationItem.rightBarButtonItems = [select]
            } else {
                navigationItem.rightBarButtonItems = nil
            }
        }
    }

    private func endSelection() {
        selecting = false
        chosen.removeAll()
        collectionView.reloadData()
        updateNavigationItems()
    }

    private func selectedRows() -> [Row] {
        allRows.filter { chosen.contains($0.game.key) }
    }

    private func batchMenu() -> UIMenu {
        let selected = selectedRows()
        var actions = [UIAction]()

        let remoteOnlyGames = selected.map(\.game).filter(\.remoteOnly)
        if !remoteOnlyGames.isEmpty {
            let remoteOnlyKeys = remoteOnlyGames.map(\.key)
            let source: RetroRomLocationSelector.SourceCard
            if remoteOnlyGames.count == 1, let game = remoteOnlyGames.first {
                source = RemoteLibraryDestinationController.sourceCard(for: game)
            } else {
                let title = Bundle.localizedString(forKey: "homepage_location_selector_item_count", count: remoteOnlyGames.count)
                source = RemoteLibraryDestinationController.sourceCard(title: title, symbolName: "square.stack.3d.up.fill")
            }
            actions.append(navAction(smbText("copy"), "square.and.arrow.down") { controller in
                controller.endSelection()
                RemoteLibraryDestinationController.show(from: controller.activePresenter, source: source, cachedKeys: remoteOnlyKeys)
            })
        }

        let unpinnedCopies = selected.map(\.copy).filter { !$0.retained }
        if !unpinnedCopies.isEmpty {
            actions.append(navAction(smbText("keepOffline"), "pin") { controller in
                controller.batchSetRetained(true, copies: unpinnedCopies)
            })
        }

        let pinnedCopies = selected.map(\.copy).filter { $0.retained }
        if !pinnedCopies.isEmpty {
            actions.append(navAction(smbText("cancelKeepOffline"), "pin.slash") { controller in
                controller.batchSetRetained(false, copies: pinnedCopies)
            })
        }

        let uniqueCopies = deduplicatedCopies(selected.map(\.copy))
        if !uniqueCopies.isEmpty {
            actions.append(navAction(smbText("removeCache"), "trash", destructive: true) { controller in
                controller.confirmBatchRemove(uniqueCopies)
            })
        }

        return UIMenu(children: actions)
    }

    private func deduplicatedCopies(_ copies: [RemoteGameCache.Copy]) -> [RemoteGameCache.Copy] {
        var seen = Set<CopyID>()
        return copies.filter { seen.insert(CopyID(key: $0.key, generation: $0.generation)).inserted }
    }

    private func confirmBatchRemove(_ copies: [RemoteGameCache.Copy]) {
        guard !updating, !copies.isEmpty else { return }
        let alert = UIAlertController(title: String(format: smbText("removeCount"), copies.count),
                                      message: smbText("removeHint"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("removeCache"), style: .destructive) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.batchRemove(copies)
        })
        activePresenter.present(alert, animated: true)
    }

    private func batchRemove(_ copies: [RemoteGameCache.Copy]) {
        guard !updating else { return }
        updating = true
        updateNavigationItems()
        Task { [weak self] in
            var skipped = 0
            var failure: Error?
            let cache = RemoteGameCache.shared
            for copy in copies {
                do {
                    try await cache.remove(key: copy.key, generation: copy.generation)
                } catch RemoteGameCache.Failure.busy {
                    skipped += 1
                } catch {
                    if failure == nil { failure = error }
                }
            }
            guard let self else { return }
            updating = false
            endSelection()
            if let failure {
                activePresenter.smbAlert(failure.localizedDescription)
            } else if skipped > 0 {
                activePresenter.smbAlert(smbText("protected"))
            }
            reload()
        }
    }

    private func batchSetRetained(_ retained: Bool, copies: [RemoteGameCache.Copy]) {
        guard !updating else { return }
        let unique = deduplicatedCopies(copies)
        guard !unique.isEmpty else { return }
        updating = true
        updateNavigationItems()
        Task { [weak self] in
            var skipped = 0
            var failure: Error?
            let cache = RemoteGameCache.shared
            for copy in unique {
                do {
                    try await cache.setRetained(retained, key: copy.key, generation: copy.generation)
                } catch RemoteGameCache.Failure.busy {
                    skipped += 1
                } catch {
                    if failure == nil { failure = error }
                }
            }
            if !retained {
                do {
                    try await cache.trim()
                } catch {
                    if failure == nil { failure = error }
                }
            }
            guard let self else { return }
            updating = false
            endSelection()
            if let failure {
                activePresenter.smbAlert(failure.localizedDescription)
            } else if skipped > 0 {
                activePresenter.smbAlert(smbText("protected"))
            }
            reload()
        }
    }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        rows.count
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "game", for: indexPath) as! RetroRomFileListViewCell
        let row = rows[indexPath.item]
        cell.cachedBytes = row.copy.bytes
        cell.item = row.game
        var accessories = [UICellAccessory]()
        if selecting {
            let selected = chosen.contains(row.game.key)
            let mark = UIImageView(image: UIImage(systemName: selected ? "checkmark.circle.fill" : "circle"))
            accessories.append(.customView(configuration: .init(customView: mark, placement: .leading())))
            cell.accessibilityTraits = selected ? [.button, .selected] : .button
        } else {
            cell.accessibilityTraits = .button
        }
        if row.copy.retained {
            let pin = UIImageView(image: UIImage(systemName: "pin.fill"))
            pin.accessibilityLabel = smbText("pinned")
            accessories.append(.customView(configuration: .init(customView: pin, placement: .trailing())))
        }
        cell.accessories = accessories
        return cell
    }

    // UISearchController owns the presentation context while filtering.
    private var activePresenter: UIViewController {
        presentedViewController === search ? search : self
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        Vibration.selection.vibrate()
        if selecting {
            let key = rows[indexPath.item].game.key
            if !chosen.insert(key).inserted { chosen.remove(key) }
            collectionView.reloadItems(at: [indexPath])
            updateNavigationItems()
            return
        }
        if RetroArchX.shared().canRunOnThisDevice() {
            RetroArchX.playRemoteGame(key: rows[indexPath.item].game.key, from: activePresenter, entry: .remoteCached)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard !selecting, !updating, let index = indexPaths.first else { return nil }
        let (game, copy) = rows[index.item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let pin = UIAction(title: smbText(copy.retained ? "unpin" : "retain"),
                               image: UIImage(systemName: copy.retained ? "pin.slash" : "pin")) { [weak self] _ in
                Vibration.selection.vibrate()
                self?.update(copy, remove: false)
            }
            let info = UIAction(title: Bundle.localizedString(forKey: "library_game_info_title"),
                                image: UIImage(systemName: "info.circle")) { [weak self] _ in
                Vibration.selection.vibrate()
                let page = RetroRomCoverEditViewController(item: game, fromRecents: false)
                self?.activePresenter.present(page.makeSheet(), animated: true)
            }
            let remove = UIAction(title: smbText("removeCache"), image: UIImage(systemName: "trash"),
                                  attributes: .destructive) { [weak self] _ in
                Vibration.selection.vibrate()
                let sheet = UIAlertController(title: game.itemName, message: smbText("removeHint"), preferredStyle: .alert)
                sheet.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
                sheet.addAction(UIAlertAction(title: smbText("removeCache"), style: .destructive) { [weak self] _ in
                    Vibration.selection.vibrate()
                    self?.update(copy, remove: true)
                })
                self?.activePresenter.present(sheet, animated: true)
            }
            let settings = UIAction(title: Bundle.localizedString(forKey: "configpage_rom_setting"),
                                    image: UIImage(systemName: "gear")) { [weak self] _ in
                Vibration.selection.vibrate()
                self?.activePresenter.showRemoteSettings(game)
            }
            var actions = [pin, settings, info, remove]
            if game.remoteOnly {
                actions.insert(UIAction(title: smbText("copy"), image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
                    Vibration.selection.vibrate()
                    guard let self else { return }
                    let source = RemoteLibraryDestinationController.sourceCard(for: game)
                    RemoteLibraryDestinationController.show(from: activePresenter, source: source) { update in
                        try await RemoteGameDownloads.shared.restore(key: game.key, allowOversize: true, update: update)
                    }
                }, at: 1)
            }
            return UIMenu(children: actions)
        }
    }

    private func update(_ copy: RemoteGameCache.Copy, remove: Bool) {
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
                self?.activePresenter.smbAlert(smbText("busy"))
            } catch {
                self?.activePresenter.smbAlert(error.localizedDescription)
            }
            self?.reload()
        }
    }
}

/// Manages personal data (SRAM, save states, cheats, covers, settings) for remote-only games.
final class RemoteGameDataController: UICollectionViewController, UISearchResultsUpdating {
    private struct Row {
        let game: RetroRomFileItem
        let record: RemoteGameCache.PersonalDataRecord
    }

    private var rows = [Row]()
    private var allRows = [Row]()
    private let search = UISearchController(searchResultsController: nil)
    private var loading: Task<Void, Never>?
    private var selecting = false
    private var chosen = Set<String>()
    private var updating = false

    init() {
        let layout = UICollectionViewCompositionalLayout.list(using: .init(appearance: .plain))
        super.init(collectionViewLayout: layout)
        title = smbText("gameData")
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        search.searchBar.placeholder = smbText("searchGameData")
        search.searchBar.autocorrectionType = .no
        search.searchBar.autocapitalizationType = .none
        search.obscuresBackgroundDuringPresentation = false
        search.searchResultsUpdater = self
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged), name: .romCountChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        collectionView.register(RetroRomFileListViewCell.self, forCellWithReuseIdentifier: "game")
        updateNavigationItems()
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
        search.searchBar.placeholder = smbText("searchGameData")
        updateNavigationItems()
        updateSearchResults(for: search)
    }

    private func reload() {
        loading?.cancel()
        loading = Task { [weak self] in
            do {
                let records = try await RemoteGameCache.shared.remotePersonalDataRecords()
                try Task.checkCancellation()
                let games = await Task.detached(priority: .userInitiated) {
                    RetroRomPersistence.shared.getFileItems(in: records.map(\.key), includeRemote: true)
                }.value
                guard !Task.isCancelled, let self else { return }
                guard let games else { throw RemoteGameCache.Failure.incomplete }
                let byKey = Dictionary(games.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
                allRows = records.compactMap { record in
                    guard let game = byKey[record.key], game.remoteOnly else { return nil }
                    return Row(game: game, record: record)
                }
                chosen.formIntersection(Set(allRows.map(\.game.key)))
                if allRows.isEmpty && selecting {
                    selecting = false
                }
                updateSearchResults(for: search)
            } catch {
                if !Task.isCancelled { self?.activePresenter.smbAlert(error.localizedDescription) }
            }
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let terms = (searchController.searchBar.text ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init)
        rows = terms.isEmpty ? allRows : allRows.filter { row in
            terms.allSatisfy { row.game.rawName.localizedStandardContains($0) || row.game.itemName.localizedStandardContains($0) }
        }
        collectionView.reloadData()
        updateNavigationItems()
        let empty = UILabel()
        empty.text = smbText(terms.isEmpty ? "empty" : "noMatches")
        empty.textColor = .secondaryLabel
        empty.textAlignment = .center
        collectionView.backgroundView = rows.isEmpty ? empty : nil
    }

    private func navAction(_ title: String, _ symbol: String? = nil, destructive: Bool = false,
                           _ handler: @escaping (RemoteGameDataController) -> Void) -> UIAction {
        UIAction(title: title, image: symbol.flatMap { UIImage(systemName: $0) },
                 attributes: destructive ? .destructive : []) { [weak self] _ in
            Vibration.selection.vibrate()
            if let self { handler(self) }
        }
    }

    private var uncachedKeys: [String] {
        allRows.filter { !$0.record.hasCache }.map(\.game.key)
    }

    private var visibleUncachedKeys: Set<String> {
        Set(rows.filter { !$0.record.hasCache }.map(\.game.key))
    }

    private func updateNavigationItems() {
        collectionView.isUserInteractionEnabled = !updating
        search.searchBar.isUserInteractionEnabled = !updating
        if selecting {
            title = chosen.isEmpty ? smbText("gameData") : String(format: smbText("selected"), chosen.count)
            let done = UIBarButtonItem(primaryAction: navAction(smbText("done")) { $0.endSelection() })
            done.isEnabled = !updating

            let visibleKeys = Set(rows.map(\.game.key))
            let allSelected = !visibleKeys.isEmpty && visibleKeys.isSubset(of: chosen)
            let toggleAll = UIBarButtonItem(primaryAction: navAction(smbText(allSelected ? "deselectAll" : "selectAll")) { controller in
                if allSelected {
                    controller.chosen.subtract(visibleKeys)
                } else {
                    controller.chosen.formUnion(visibleKeys)
                }
                controller.collectionView.reloadData()
                controller.updateNavigationItems()
            })
            toggleAll.isEnabled = !updating && !visibleKeys.isEmpty

            let menuActions = batchMenuActions()
            let menu = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: menuActions))
            menu.accessibilityLabel = smbText("options")
            menu.isEnabled = !updating && !menuActions.isEmpty

            navigationItem.rightBarButtonItems = [menu, toggleAll, done]
        } else {
            title = smbText("gameData")
            if !allRows.isEmpty {
                let select = UIBarButtonItem(primaryAction: navAction(smbText("select")) { controller in
                    controller.search.searchBar.resignFirstResponder()
                    controller.selecting = true
                    controller.collectionView.reloadData()
                    controller.updateNavigationItems()
                })
                select.isEnabled = !updating
                let uncached = uncachedKeys
                if !uncached.isEmpty {
                    let clearUncached = navAction(smbText("clearUncachedData"), "trash", destructive: true) { controller in
                        controller.confirmDelete(keys: controller.uncachedKeys, onlyUncached: true)
                    }
                    let menu = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [clearUncached]))
                    menu.accessibilityLabel = smbText("options")
                    menu.isEnabled = !updating
                    navigationItem.rightBarButtonItems = [menu, select]
                } else {
                    navigationItem.rightBarButtonItems = [select]
                }
            } else {
                navigationItem.rightBarButtonItems = nil
            }
        }
    }

    private func endSelection() {
        selecting = false
        chosen.removeAll()
        collectionView.reloadData()
        updateNavigationItems()
    }

    private func batchMenuActions() -> [UIAction] {
        var actions = [UIAction]()

        let visibleUncached = visibleUncachedKeys
        if !visibleUncached.isEmpty {
            actions.append(navAction(smbText("selectUncached"), "checkmark.circle") { controller in
                controller.chosen.formUnion(controller.visibleUncachedKeys)
                controller.collectionView.reloadData()
                controller.updateNavigationItems()
            })
        }

        if !chosen.isEmpty {
            let selectedKeys = allRows.map(\.game.key).filter { chosen.contains($0) }
            actions.append(navAction(smbText("deleteSelectedData"), "trash", destructive: true) { controller in
                controller.confirmDelete(keys: selectedKeys, onlyUncached: false)
            })
        }

        if !uncachedKeys.isEmpty {
            actions.append(navAction(smbText("clearUncachedData"), "trash.slash", destructive: true) { controller in
                controller.confirmDelete(keys: controller.uncachedKeys, onlyUncached: true)
            })
        }

        return actions
    }

    private func confirmDeleteSingle(_ game: RetroRomFileItem) {
        guard !updating else { return }
        let alert = UIAlertController(
            title: String(format: smbText("deleteGameDataSingleTitle"), game.itemName),
            message: smbText("deleteGameDataWarning"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("deleteGameDataConfirm"), style: .destructive) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.performDelete(keys: [game.key], single: true)
        })
        activePresenter.present(alert, animated: true)
    }

    private func confirmDelete(keys: [String], onlyUncached: Bool) {
        guard !updating, !keys.isEmpty else { return }
        let titleKey = onlyUncached ? "clearUncachedDataTitle" : "deleteGameDataCountTitle"
        let title = String(format: smbText(titleKey), keys.count)
        let alert = UIAlertController(title: title, message: smbText("deleteGameDataWarning"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: smbText("cancel"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("deleteGameDataConfirm"), style: .destructive) { [weak self] _ in
            Vibration.selection.vibrate()
            self?.performDelete(keys: keys, single: false, onlyUncached: onlyUncached)
        })
        activePresenter.present(alert, animated: true)
    }

    private func performDelete(keys: [String], single: Bool, onlyUncached: Bool = false) {
        guard !updating, !keys.isEmpty else { return }
        updating = true
        updateNavigationItems()
        Task { [weak self] in
            var skipped = 0
            var failure: Error?
            do {
                if single, let key = keys.first {
                    try await RemoteGameCache.shared.deleteRemoteGameData(key: key)
                } else {
                    skipped = try await RemoteGameCache.shared.deleteRemoteGameData(keys: keys, onlyUncached: onlyUncached)
                }
            } catch RemoteGameCache.Failure.busy where single {
                failure = RemoteGameCache.Failure.busy
            } catch {
                failure = error
            }
            guard let self else { return }
            updating = false
            if selecting { endSelection() } else { updateNavigationItems() }
            if failure is RemoteGameCache.CleanupPending {
                showPendingCleanup()
            } else if let failure {
                activePresenter.smbAlert(failure.localizedDescription)
            } else {
                let deleted = max(0, keys.count - skipped)
                if deleted > 0 {
                    AnalyticsService.shared.remoteStorage(.deleteGameData, value: AnalyticsEvent.importCountBucket(deleted))
                }
                if skipped > 0 {
                    activePresenter.smbAlert(smbText(onlyUncached ? "uncachedSkipped" : "protected"))
                }
            }
            reload()
        }
    }

    private func showPendingCleanup() {
        let alert = UIAlertController(title: smbText("gameData"), message: smbText("cleanupPending"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: smbText("close"), style: .cancel) { _ in Vibration.selection.vibrate() })
        alert.addAction(UIAlertAction(title: smbText("retry"), style: .default) { [weak self] _ in
            Vibration.selection.vibrate()
            Task { [weak self] in
                do {
                    try await RemoteGameCache.shared.retryPendingCleanup()
                    self?.reload()
                } catch {
                    self?.activePresenter.smbAlert(smbText("cleanupPending"))
                }
            }
        })
        activePresenter.present(alert, animated: true)
    }

    private func subtitle(for row: Row) -> String {
        let status = smbText(row.record.hasCache ? "dataStatusCached" : "dataStatusUncached")
        let sizeText = ByteCountFormatter.string(fromByteCount: row.record.dataBytes, countStyle: .file)
        let stateText: String? = row.record.stateCount > 0
            ? String(format: smbText(row.record.stateCount == 1 ? "dataStateOne" : "dataStateMany"), row.record.stateCount)
            : nil
        let core = RetroRomCoreManager.shared.getRunningCore(row.game)?.coreName
        return [status, sizeText, stateText, core].compactMap { $0 }.joined(separator: " · ")
    }

    // UISearchController owns the presentation context while filtering.
    private var activePresenter: UIViewController {
        presentedViewController === search ? search : self
    }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        rows.count
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "game", for: indexPath) as! RetroRomFileListViewCell
        let row = rows[indexPath.item]
        cell.customSubtitle = subtitle(for: row)
        cell.item = row.game
        var accessories = [UICellAccessory]()
        if selecting {
            let selected = chosen.contains(row.game.key)
            let mark = UIImageView(image: UIImage(systemName: selected ? "checkmark.circle.fill" : "circle"))
            accessories.append(.customView(configuration: .init(customView: mark, placement: .leading())))
            cell.accessibilityTraits = selected ? [.button, .selected] : .button
        } else {
            cell.accessibilityTraits = .button
        }
        cell.accessories = accessories
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        Vibration.selection.vibrate()
        let row = rows[indexPath.item]
        if selecting {
            let key = row.game.key
            if !chosen.insert(key).inserted { chosen.remove(key) }
            collectionView.reloadItems(at: [indexPath])
            updateNavigationItems()
            return
        }
        let page = RetroRomCoverEditViewController(item: row.game, fromRecents: false)
        activePresenter.present(page.makeSheet(), animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard !selecting, !updating, let index = indexPaths.first else { return nil }
        let row = rows[index.item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let info = UIAction(title: Bundle.localizedString(forKey: "library_game_info_title"),
                                image: UIImage(systemName: "info.circle")) { [weak self] _ in
                Vibration.selection.vibrate()
                let page = RetroRomCoverEditViewController(item: row.game, fromRecents: false)
                self?.activePresenter.present(page.makeSheet(), animated: true)
            }
            let delete = UIAction(title: smbText("deleteGameData"), image: UIImage(systemName: "trash"),
                                  attributes: .destructive) { [weak self] _ in
                Vibration.selection.vibrate()
                self?.confirmDeleteSingle(row.game)
            }
            return UIMenu(children: [info, delete])
        }
    }
}
