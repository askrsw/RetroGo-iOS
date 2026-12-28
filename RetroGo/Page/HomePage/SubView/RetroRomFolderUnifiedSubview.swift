//
//  RetroRomFolderUnifiedSubview.swift
//  RetroGo
//
//  Created by haharsw on 2026/5/27.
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
import Combine
import SnapKit
import ObjcHelper
import RACoordinator

final class RetroRomUnifiedSectionHeaderView: UICollectionReusableView {
    static func configure(_ section: NSCollectionLayoutSection, visible: Bool) {
        if visible {
            let headerSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(32)
            )
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            section.boundarySupplementaryItems = [header]
            section.contentInsets = .init(top: 4, leading: 0, bottom: 12, trailing: 0)
        } else {
            section.contentInsets = .init(top: 10, leading: 0, bottom: 10, trailing: 0)
        }
    }

    static let reuseIdentifier = "RetroRomUnifiedSectionHeaderView"

    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .secondaryLabel
        titleLabel.numberOfLines = 1
        addSubview(titleLabel)
        titleLabel.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(16)
            make.trailing.equalToSuperview().inset(16)
            make.top.equalToSuperview().offset(10)
            make.bottom.equalToSuperview().inset(4)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String?) {
        titleLabel.text = title
    }
}

/// Unified `RetroRomFolderSubview` that can render as either an icon grid
/// (iOS Files-like) or a list, selected at init via `Style`. Merges the
/// previously separate `RetroRomFolderIconSubview` and
/// `RetroRomFolderListSubview` — see those files for per-mode design notes.
///
/// Differences encapsulated by `Style`:
/// - layout: width-adaptive compositional grid vs compositional list (`.plain`)
/// - cells: `RetroRom{File,Folder}IconViewCell` vs `...ListViewCell`
/// - drag hover scale: 1.25 (icon) vs 1.05 (list, already full-width)
final class RetroRomFolderUnifiedSubview: UIView, RetroRomFolderSubview {

    // MARK: - Style

    enum Style {
        case icon
        case list
    }

    let style: Style

    // MARK: - RetroRomFolderSubview

    weak var delegate: RetroRomFolderSubviewDelegate?

    let folderKey: String

    var couldShowEmptyTip: Bool {
        if SampleLibrary.shared.enabled || showsNetworkEntry { return false }
        let folderCount = RetroRomPersistence.shared.getFolderCount() ?? 0
        let romCount    = RetroRomPersistence.shared.getRomFileCount() ?? 0
        return folderCount + romCount == 0
    }

    private var showsNetworkEntry: Bool {
        folderKey == "root" && LibraryNetworkEntry.isVisible
    }

    // MARK: - State

    private var items: [RetroRomBaseItem] = []
    private var folderItems: [RetroRomFolderItem] = []
    private var fileItems: [RetroRomFileItem] = []
    private var itemsByKey: [String: RetroRomBaseItem] = [:]
    private var isUsingLargeCard: Bool = false
    private var lastShownSectionHeaders: Bool = false

    private enum Section: Hashable {
        case main
        case folders
        case files

        var localizedTitle: String? {
            switch self {
            case .main:    return nil
            case .folders: return Bundle.localizedString(forKey: "homepage_section_folders")
            case .files:   return Bundle.localizedString(forKey: "homepage_section_games")
            }
        }
    }

    private var shouldShowSectionHeaders: Bool {
        style == .icon && (showsNetworkEntry || !folderItems.isEmpty) && !fileItems.isEmpty
    }

    private typealias DataSource = UICollectionViewDiffableDataSource<Section, String>
    private typealias Snapshot   = NSDiffableDataSourceSnapshot<Section, String>

    // MARK: - Views

    let collectionView: UICollectionView
    private var dataSource: DataSource!

    private var gridSubscription: AnyCancellable?

    private weak var blankInteractionHost: UIView?

    // MARK: - Drag & drop tracking

    private var draggingIndexPath: IndexPath?

    private var draggingOverIndexPath: IndexPath? {
        didSet {
            guard draggingOverIndexPath != oldValue else { return }

            let scale = style.dragHoverScale

            if let old = oldValue,
               let cell = collectionView.cellForItem(at: old),
               !isFileCell(cell) {
                UIView.animate(withDuration: 0.1) {
                    cell.transform = .identity
                }
            }

            if let new = draggingOverIndexPath,
               new != draggingIndexPath,
               let cell = collectionView.cellForItem(at: new),
               !isFileCell(cell) {
                UIView.animate(withDuration: 0.1) {
                    cell.transform = CGAffineTransform(scaleX: scale, y: scale)
                }
            }
        }
    }

    // MARK: - Init

    init(folderKey: String, style: Style) {
        self.folderKey = folderKey
        self.style = style
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewLayout())

        super.init(frame: .zero)
        if style == .icon {
            let folder = displayFolder
            self.isUsingLargeCard = RetroRomGridLayoutCalculator.usesLargeCard(for: folder)
        }
        configCollectionView()
        configDataSource()
        loadInitialItems()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Style helpers

private extension RetroRomFolderUnifiedSubview.Style {

    var dragHoverScale: CGFloat {
        switch self {
        case .icon: return 1.25
        case .list: return 1.05
        }
    }

    var fileCellID: String {
        switch self {
        case .icon: return "RetroRomFileIconViewCell"
        case .list: return "RetroRomFileListViewCell"
        }
    }

    var folderCellID: String {
        switch self {
        case .icon: return "RetroRomFolderIconViewCell"
        case .list: return "RetroRomFolderListViewCell"
        }
    }

    var fileCellClass: AnyClass {
        switch self {
        case .icon: return RetroRomFileIconViewCell.self
        case .list: return RetroRomFileListViewCell.self
        }
    }

    var folderCellClass: AnyClass {
        switch self {
        case .icon: return RetroRomFolderIconViewCell.self
        case .list: return RetroRomFolderListViewCell.self
        }
    }

    var networkCellID: String {
        switch self {
        case .icon: return RetroRomNetworkIconViewCell.reuseIdentifier
        case .list: return RetroRomNetworkListViewCell.reuseIdentifier
        }
    }

    var networkCellClass: AnyClass {
        switch self {
        case .icon: return RetroRomNetworkIconViewCell.self
        case .list: return RetroRomNetworkListViewCell.self
        }
    }
}

private extension RetroRomFolderUnifiedSubview {

    func isFileCell(_ cell: UICollectionViewCell) -> Bool {
        switch style {
        case .icon:
            return cell is RetroRomFileIconViewCell ||
                cell is RetroRomLargeCardIconViewCell ||
                cell is RetroRomNetworkIconViewCell
        case .list:
            return cell is RetroRomFileListViewCell ||
                cell is RetroRomNetworkListViewCell
        }
    }
}

// MARK: - Setup

private extension RetroRomFolderUnifiedSubview {

    var displayFolder: RetroRomFolderItem? {
        if folderKey.hasPrefix(RetroRomBaseItem.samplePrefix) {
            return SampleLibrary.shared.folder(folderKey)
        }
        return RetroRomFileManager.shared.folderItem(key: folderKey)
    }

    var displayItems: [RetroRomBaseItem] {
        if folderKey.hasPrefix(RetroRomBaseItem.samplePrefix) {
            return SampleLibrary.shared.children(folderKey)
        }
        var result = displayFolder?.subItems ?? []
        if folderKey == "root", let sample = SampleLibrary.shared.root { result.append(sample) }
        return result
    }

    func configCollectionView() {
        switch style {
        case .icon:
            let folder = displayFolder
            let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
                let sectionID = self?.dataSource?.sectionIdentifier(for: sectionIndex)
                let section: NSCollectionLayoutSection
                if sectionID == .folders {
                    section = RetroRomGridLayoutCalculator.section(
                        in: environment,
                        folder: folder,
                        aspectRatioOverride: .square,
                        usesLargeCard: false
                    )
                } else {
                    section = RetroRomGridLayoutCalculator.section(in: environment, folder: folder)
                }

                RetroRomUnifiedSectionHeaderView.configure(section, visible: self?.shouldShowSectionHeaders == true)
                return section
            }
            collectionView.collectionViewLayout = layout
            gridSubscription = RetroRomGridLayoutCalculator.observeChanges(for: folder) { [weak self] in
                guard let self else { return }
                let newLargeCard = RetroRomGridLayoutCalculator.usesLargeCard(for: folder)
                if newLargeCard != self.isUsingLargeCard {
                    self.isUsingLargeCard = newLargeCard
                    var snap = self.dataSource.snapshot()
                    let fileKeys = snap.sectionIdentifiers.contains(.files) ? snap.itemIdentifiers(inSection: .files) : []
                    if !fileKeys.isEmpty {
                        snap.reloadItems(fileKeys)
                        self.dataSource.apply(snap, animatingDifferences: false)
                    }
                }
                RetroRomGridLayoutCalculator.refresh(self.collectionView)
            }
        case .list:
            var listConfig = UICollectionLayoutListConfiguration(appearance: .plain)
            listConfig.backgroundColor = .systemBackground
            listConfig.headerMode = .none
            collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: listConfig)
        }

        collectionView.backgroundColor = .clear
        collectionView.delegate        = self
        collectionView.alwaysBounceVertical = true

        collectionView.dragDelegate = self
        collectionView.dropDelegate = self

        collectionView.register(style.fileCellClass,
                                forCellWithReuseIdentifier: style.fileCellID)
        collectionView.register(style.folderCellClass,
                                forCellWithReuseIdentifier: style.folderCellID)
        collectionView.register(style.networkCellClass,
                                forCellWithReuseIdentifier: style.networkCellID)
        if style == .icon {
            collectionView.register(RetroRomLargeCardIconViewCell.self,
                                    forCellWithReuseIdentifier: RetroRomLargeCardIconViewCell.reuseIdentifier)
            collectionView.register(
                RetroRomUnifiedSectionHeaderView.self,
                forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                withReuseIdentifier: RetroRomUnifiedSectionHeaderView.reuseIdentifier
            )
        }

        let blankHost = UIView()
        blankHost.backgroundColor = .clear
        blankHost.isUserInteractionEnabled = true
        blankHost.addInteraction(UIContextMenuInteraction(delegate: self))
        collectionView.backgroundView = blankHost
        self.blankInteractionHost = blankHost

        addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }

    func configDataSource() {
        dataSource = DataSource(collectionView: collectionView) {
            [weak self] cv, indexPath, key in
            guard let self = self else {
                return UICollectionViewCell()
            }

            if key == LibraryNetworkEntry.itemKey {
                let cell = cv.dequeueReusableCell(
                    withReuseIdentifier: self.style.networkCellID,
                    for: indexPath
                )
                switch self.style {
                case .icon:
                    (cell as? RetroRomNetworkIconViewCell)?.configure()
                case .list:
                    (cell as? RetroRomNetworkListViewCell)?.configure()
                }
                return cell
            }

            guard let item = self.itemsByKey[key] else {
                return UICollectionViewCell()
            }

            switch item.retroRomType {
            case .file:
                if self.style == .icon && self.isUsingLargeCard {
                    let cell = cv.dequeueReusableCell(
                        withReuseIdentifier: RetroRomLargeCardIconViewCell.reuseIdentifier,
                        for: indexPath
                    )
                    (cell as? RetroRomLargeCardIconViewCell)?.item = item
                    return cell
                }
                let cell = cv.dequeueReusableCell(
                    withReuseIdentifier: self.style.fileCellID,
                    for: indexPath
                )
                self.assignItem(item, to: cell)
                return cell

            case .folder:
                let cell = cv.dequeueReusableCell(
                    withReuseIdentifier: self.style.folderCellID,
                    for: indexPath
                )
                self.assignItem(item, to: cell)
                return cell

            case .none:
                return UICollectionViewCell()
            }
        }

        if style == .icon {
            dataSource.supplementaryViewProvider = { [weak self] cv, kind, indexPath in
                guard kind == UICollectionView.elementKindSectionHeader,
                      let self,
                      let section = self.dataSource.sectionIdentifier(for: indexPath.section) else {
                    return nil
                }
                let header = cv.dequeueReusableSupplementaryView(
                    ofKind: kind,
                    withReuseIdentifier: RetroRomUnifiedSectionHeaderView.reuseIdentifier,
                    for: indexPath
                ) as! RetroRomUnifiedSectionHeaderView
                header.configure(title: section.localizedTitle)
                return header
            }
        }
    }

    /// Routes the `item` assignment through whichever cell base type
    /// matches the current style. Keeps the data-source closure free of
    /// style-specific casts.
    func assignItem(_ item: RetroRomBaseItem, to cell: UICollectionViewCell) {
        switch style {
        case .icon:
            (cell as? RetroRomBaseIconViewCell)?.item = item
        case .list:
            (cell as? RetroRomBaseListViewCell)?.item = item
        }
    }

    func loadInitialItems() {
        items = displayItems
        sort()
        rebuildItemsByKey()
        applySnapshot(animated: false)
    }
}

// MARK: - Data refresh

private extension RetroRomFolderUnifiedSubview {

    func fullReload(animated: Bool) {
        items = displayItems
        sort()
        rebuildItemsByKey()
        applySnapshot(animated: animated)
        delegate?.subviewDidChangeContent(self)
    }

    func rebuildItemsByKey() {
        itemsByKey.removeAll(keepingCapacity: true)
        for item in items {
            itemsByKey[item.key] = item
        }
    }

    func applySnapshot(animated: Bool, completion: (() -> Void)? = nil) {
        folderItems = items.compactMap { $0 as? RetroRomFolderItem }
        fileItems   = items.compactMap { $0 as? RetroRomFileItem }

        let showsHeadersNow = shouldShowSectionHeaders
        let headersChanged = showsHeadersNow != lastShownSectionHeaders
        lastShownSectionHeaders = showsHeadersNow

        var snap = Snapshot()
        let showNetwork = showsNetworkEntry
        switch style {
        case .icon:
            var folderKeys = folderItems.map { $0.key }
            if showNetwork {
                folderKeys.insert(LibraryNetworkEntry.itemKey, at: 0)
            }
            if !folderKeys.isEmpty {
                snap.appendSections([.folders])
                snap.appendItems(folderKeys, toSection: .folders)
            }
            if !fileItems.isEmpty {
                snap.appendSections([.files])
                snap.appendItems(fileItems.map { $0.key }, toSection: .files)
            }
        case .list:
            var allKeys = items.map { $0.key }
            if showNetwork {
                allKeys.insert(LibraryNetworkEntry.itemKey, at: 0)
            }
            snap.appendSections([.main])
            snap.appendItems(allKeys, toSection: .main)
        }

        dataSource.apply(snap, animatingDifferences: animated) { [weak self] in
            if headersChanged {
                self?.collectionView.collectionViewLayout.invalidateLayout()
            }
            completion?()
        }
    }

    func appendImportedItems(_ newItems: [RetroRomBaseItem]) {
        let toAppend = newItems.filter { itemsByKey[$0.key] == nil }
        guard !toAppend.isEmpty else { return }

        items.append(contentsOf: toAppend)
        for item in toAppend {
            itemsByKey[item.key] = item
        }
        sort()

        let scrollKey = toAppend.last?.key
        applySnapshot(animated: true) { [weak self] in
            guard let self, let scrollKey,
                  let indexPath = self.dataSource.indexPath(for: scrollKey) else { return }
            self.collectionView.scrollToItem(at: indexPath, at: .bottom, animated: true)
        }

        delegate?.subviewDidChangeContent(self)
    }
}

// MARK: - RetroRomFolderSubview required hooks

extension RetroRomFolderUnifiedSubview {

    func reload() {
        fullReload(animated: false)
    }

    func languageChanged() {
        // The localized names also determine the order of a name-sorted sample folder.
        if folderKey.hasPrefix(RetroRomBaseItem.samplePrefix), SampleLibrary.shared.sort != .original {
            sort()
            applySnapshot(animated: false)
        }
        for cell in collectionView.visibleCells {
            if let networkCell = cell as? RetroRomNetworkIconViewCell {
                networkCell.configure()
                continue
            }
            if let networkCell = cell as? RetroRomNetworkListViewCell {
                networkCell.configure()
                continue
            }
            switch style {
            case .icon:
                (cell as? RetroRomBaseIconViewCell)?.updateInfoLabel()
                (cell as? RetroRomLargeCardIconViewCell)?.updateInfoLabel()
            case .list:
                (cell as? RetroRomBaseListViewCell)?.updateInfoLabel()
            }
        }
        if style == .icon {
            for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
                guard let header = collectionView.supplementaryView(
                    forElementKind: UICollectionView.elementKindSectionHeader,
                    at: indexPath
                ) as? RetroRomUnifiedSectionHeaderView,
                      let section = dataSource.sectionIdentifier(for: indexPath.section) else {
                    continue
                }
                header.configure(title: section.localizedTitle)
            }
        }
    }

    func sort() {
        if folderKey.hasPrefix(RetroRomBaseItem.samplePrefix) {
            items = SampleLibrary.shared.children(folderKey)
            return
        }
        switch RetroRomFolderPageState.shared.sortType {
        case .fileNameAsc:  items.sortByFileNameAscFolderFirst()
        case .fileNameDesc: items.sortByFileNameDescFolderFirst()
        case .lastPlay:     items.sortByLastPlayAtFolderFirst()
        case .addDateDesc:  items.sortByCreateDateDescFolderFirst()
        case .addDateAsc:   items.sortByCreateDateAscFolderFirst()
        case .playTime:     items.sortByPlayTimeFolderFirst()
        }
        if folderKey == "root", let index = items.firstIndex(where: { $0.isSample }) {
            let sample = items.remove(at: index)
            items.insert(sample, at: 0)
        }
    }

    func applyData(animated: Bool) {
        applySnapshot(animated: animated)
        for cell in collectionView.visibleCells {
            if let networkCell = cell as? RetroRomNetworkIconViewCell {
                networkCell.configure()
                continue
            }
            if let networkCell = cell as? RetroRomNetworkListViewCell {
                networkCell.configure()
                continue
            }
            switch style {
            case .icon:
                (cell as? RetroRomBaseIconViewCell)?.updateInfoLabel()
                (cell as? RetroRomLargeCardIconViewCell)?.updateInfoLabel()
            case .list:
                (cell as? RetroRomBaseListViewCell)?.updateInfoLabel()
            }
        }
    }
}

// MARK: - RetroRomFolderSubview optional hooks

extension RetroRomFolderUnifiedSubview {

    func fileItemImported(_ keys: [String]) {
        let newItems: [RetroRomBaseItem] = keys.compactMap { key in
            guard let file = RetroRomFileManager.shared.fileItem(key: key),
                  file.parent == folderKey else { return nil }
            return file
        }
        appendImportedItems(newItems)
    }

    func folderItemImported(folderKey importedFolderKey: String, itemKeys: [String]) {
        guard let folder = RetroRomFileManager.shared.folderItem(key: importedFolderKey),
              folder.parent == self.folderKey else { return }
        appendImportedItems([folder])
    }

    func itemDeleted(_ item: RetroRomBaseItem) {
        guard itemsByKey[item.key] != nil else { return }
        items.removeAll { $0.key == item.key }
        itemsByKey.removeValue(forKey: item.key)
        applySnapshot(animated: true)
        delegate?.subviewDidChangeContent(self)
    }

    func fileTagColorChanged(tagId: Int) {
        for cell in collectionView.visibleCells {
            let file: RetroRomFileItem?
            switch style {
            case .icon:
                file = (cell as? RetroRomBaseIconViewCell)?.item as? RetroRomFileItem
            case .list:
                file = (cell as? RetroRomBaseListViewCell)?.item as? RetroRomFileItem
            }
            guard let file = file,
                  file.tagIdArray.contains(tagId) else { continue }
            file.pulseText.toggle()
        }
    }

    func appendNewFolder(_ folder: RetroRomFolderItem) {
        appendImportedItems([folder])
    }

    func itemMovedIn(_ item: RetroRomBaseItem) {
        appendImportedItems([item])
    }
}

// MARK: - UICollectionViewDelegate

extension RetroRomFolderUnifiedSubview: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView,
                        didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)

        if dataSource.itemIdentifier(for: indexPath) == LibraryNetworkEntry.itemKey {
            Vibration.selection.vibrate()
            delegate?.subviewDidTapNetworkShares(self)
            return
        }

        guard let item = resolveItem(at: indexPath) else { return }

        Vibration.selection.vibrate()

        if let folder = item as? RetroRomFolderItem {
            delegate?.subview(self, didTapFolder: folder)
        } else if let file = item as? RetroRomFileItem {
            delegate?.subview(self, didTapFile: file)
        }
    }

    func collectionView(_ collectionView: UICollectionView,
                        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              let item = resolveItem(at: indexPath) else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) {
            [weak self] _ in
            guard let self = self else { return nil }
            return self.delegate?.subview(self, contextMenuForItem: item)
        }
    }
}

// MARK: - IndexPath → item resolution

private extension RetroRomFolderUnifiedSubview {

    func resolveItem(at indexPath: IndexPath) -> RetroRomBaseItem? {
        guard let key = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return itemsByKey[key]
    }
}

// MARK: - UICollectionViewDragDelegate

extension RetroRomFolderUnifiedSubview: UICollectionViewDragDelegate {

    func collectionView(_ collectionView: UICollectionView,
                        itemsForBeginning session: UIDragSession,
                        at indexPath: IndexPath) -> [UIDragItem] {
        guard let item = resolveItem(at: indexPath), !item.isSample else { return [] }
        draggingIndexPath = indexPath

        let provider = NSItemProvider(object: item.key as NSString)
        let dragItem = UIDragItem(itemProvider: provider)
        dragItem.localObject = item
        return [dragItem]
    }

    func collectionView(_ collectionView: UICollectionView,
                        dragSessionDidEnd session: UIDragSession) {
        draggingOverIndexPath = nil
        draggingIndexPath = nil
    }
}

// MARK: - UICollectionViewDropDelegate

extension RetroRomFolderUnifiedSubview: UICollectionViewDropDelegate {

    func collectionView(_ collectionView: UICollectionView,
                        dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        if let destinationIndexPath,
           dataSource.itemIdentifier(for: destinationIndexPath) == LibraryNetworkEntry.itemKey {
            return UICollectionViewDropProposal(operation: .cancel)
        }
        guard destinationIndexPath.flatMap({ resolveItem(at: $0) })?.isSample != true,
              session.localDragSession != nil,
              session.items.count == 1 else {
            return UICollectionViewDropProposal(operation: .cancel)
        }

        draggingOverIndexPath = destinationIndexPath

        return UICollectionViewDropProposal(operation: .move,
                                            intent: .insertIntoDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView,
                        dropSessionDidExit session: UIDropSession) {
        draggingOverIndexPath = nil
    }

    func collectionView(_ collectionView: UICollectionView,
                        performDropWith coordinator: UICollectionViewDropCoordinator) {
        guard let dstIndexPath = coordinator.destinationIndexPath,
              let srcIndexPath = draggingIndexPath,
              dstIndexPath != srcIndexPath,
              let srcItem = resolveItem(at: srcIndexPath),
              let dstFolder = resolveItem(at: dstIndexPath) as? RetroRomFolderItem else {
            return
        }

        delegate?.subview(self, didDropItem: srcItem, intoFolder: dstFolder)
    }
}

// MARK: - UIContextMenuInteractionDelegate (blank area)

extension RetroRomFolderUnifiedSubview: UIContextMenuInteractionDelegate {

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self = self else { return nil }
            return self.delegate?.subviewContextMenuForBlankArea(self)
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let host = interaction.view else { return nil }

        let tempView = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        tempView.backgroundColor = .clear

        let params = UIPreviewParameters()
        params.backgroundColor = .clear

        let target = UIPreviewTarget(container: host,
                                     center: interaction.location(in: host))
        return UITargetedPreview(view: tempView, parameters: params, target: target)
    }
}
