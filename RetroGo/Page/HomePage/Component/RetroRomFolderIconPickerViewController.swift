//
//  RetroRomFolderIconPickerViewController.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/12.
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

import os
import UIKit
import ObjcHelper
import SnapKit

// MARK: - SF Symbols Catalog Model

private struct SFSymbolsCatalog {
    struct Variant: Decodable {
        let id: String
        let name: String
        let ios: String
    }

    struct SymbolEntry: Decodable {
        let ios: String
        let variants: [Variant]?
    }

    struct RawCategory: Decodable {
        let id: String
        let icon: String
        let symbols: [String]
    }

    struct RawCatalog: Decodable {
        let sfSymbolsVersion: String
        let categories: [RawCategory]
        let symbols: [String: SymbolEntry]
    }

    struct Category {
        let id: String
        let icon: String
        let symbols: [String]
    }

    let categories: [Category]
    let variantsByBase: [String: [Variant]]
    let baseAndVariantByFullName: [String: (base: String, variantId: String?)]

    static let shared: SFSymbolsCatalog = load()

    private static func load() -> SFSymbolsCatalog {
        guard let url = Bundle.main.url(forResource: "sf_symbols_catalog",
                                        withExtension: "json",
                                        subdirectory: "Data/jsons") else {
            RetroGoLogger.library.fault("Missing sf_symbols_catalog.json in bundle Data/jsons")
            return SFSymbolsCatalog(categories: [], variantsByBase: [:], baseAndVariantByFullName: [:])
        }

        do {
            let data = try Data(contentsOf: url)
            let raw = try JSONDecoder().decode(RawCatalog.self, from: data)
            let currentVersion = ProcessInfo.processInfo.operatingSystemVersion

            var variantsByBase: [String: [Variant]] = [:]
            var baseAndVariantByFullName: [String: (base: String, variantId: String?)] = [:]
            var supportedBases = Set<String>()

            for (name, entry) in raw.symbols {
                guard isVersionSupported(entry.ios, current: currentVersion) else { continue }
                supportedBases.insert(name)
                baseAndVariantByFullName[name] = (base: name, variantId: nil)

                let validVariants = (entry.variants ?? []).filter {
                    isVersionSupported($0.ios, current: currentVersion)
                }
                if !validVariants.isEmpty {
                    variantsByBase[name] = validVariants
                    for variant in validVariants {
                        baseAndVariantByFullName[variant.name] = (base: name, variantId: variant.id)
                    }
                }
            }

            let categories: [Category] = raw.categories.compactMap { rawCat in
                let filtered = rawCat.symbols.filter { supportedBases.contains($0) }
                guard !filtered.isEmpty else { return nil }
                return Category(id: rawCat.id, icon: rawCat.icon, symbols: filtered)
            }

            return SFSymbolsCatalog(
                categories: categories,
                variantsByBase: variantsByBase,
                baseAndVariantByFullName: baseAndVariantByFullName
            )
        } catch {
            RetroGoLogger.library.error("Failed to decode sf_symbols_catalog.json: \(error.localizedDescription, privacy: .public)")
            return SFSymbolsCatalog(categories: [], variantsByBase: [:], baseAndVariantByFullName: [:])
        }
    }

    private static func isVersionSupported(_ required: String, current: OperatingSystemVersion) -> Bool {
        let parts = required.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return true }
        let reqMajor = parts[0]
        let reqMinor = parts.count > 1 ? parts[1] : 0
        let reqPatch = parts.count > 2 ? parts[2] : 0

        if current.majorVersion != reqMajor {
            return current.majorVersion > reqMajor
        }
        if current.minorVersion != reqMinor {
            return current.minorVersion > reqMinor
        }
        return current.patchVersion >= reqPatch
    }

    static func localizedCategoryTitle(for id: String) -> String {
        Bundle.localizedString(forKey: "sf_symbol_category_\(id)")
    }

    static func localizedVariantTitle(for id: String) -> String {
        switch id {
        case "fill":        return Bundle.localizedString(forKey: "sf_symbol_variant_fill")
        case "circle":      return Bundle.localizedString(forKey: "sf_symbol_variant_circle")
        case "circle.fill": return Bundle.localizedString(forKey: "sf_symbol_variant_circle_fill")
        case "square":      return Bundle.localizedString(forKey: "sf_symbol_variant_square")
        case "square.fill": return Bundle.localizedString(forKey: "sf_symbol_variant_square_fill")
        case "slash":       return Bundle.localizedString(forKey: "sf_symbol_variant_slash")
        case "slash.fill":  return Bundle.localizedString(forKey: "sf_symbol_variant_slash_fill")
        default:            return id
        }
    }
}

// MARK: - Picker View Controller

final class RetroRomFolderIconPickerViewController: UIViewController {
    private let folder: RetroRomFolderItem?
    private let onSelect: ((String?) -> Void)?
    private let catalog = SFSymbolsCatalog.shared
    private static let recentKey = "library.recentFolderSymbols"
    private static let keywords = [
        "gamecontroller": "游戏手柄控制器", "arcade.stick": "街机摇杆", "dpad": "方向键十字键",
        "dice": "骰子", "trophy": "奖杯", "crown": "皇冠王冠", "puzzlepiece": "拼图益智",
        "medal": "奖牌勋章", "star": "星星收藏五角星", "heart": "爱心喜欢", "flame": "火焰",
        "bolt": "闪电", "sparkles": "闪耀星光", "bookmark": "书签", "tag": "标签",
        "pin": "图钉置顶", "flag": "旗帜", "pawprint": "爪印脚印", "cat": "猫咪", "dog": "小狗",
        "bird": "小鸟", "fish": "小鱼", "hare": "兔子", "tortoise": "乌龟", "leaf": "树叶",
        "tree": "树木", "car": "汽车赛车", "airplane": "飞机飞行", "ferry": "轮船渡轮",
        "bicycle": "自行车单车", "train.side.front.car": "火车列车", "sailboat": "帆船航海",
        "sun.max": "太阳", "moon": "月亮", "cloud": "云朵", "snowflake": "雪花",
        "rainbow": "彩虹", "umbrella": "雨伞", "soccerball": "足球", "basketball": "篮球",
        "tennisball": "网球", "baseball": "棒球", "figure.run": "跑步运动", "headphones": "耳机",
        "guitars": "吉他音乐", "tv": "电视显示器", "opticaldisc": "光盘", "cpu": "芯片处理器",
        "globe": "地球世界", "film": "胶片电影", "paintpalette": "调色板绘画",
        "eye": "眼睛", "figure.indoor.soccer": "踢足球", "figure.2.and.child.holdinghands": "家庭一家三口",
        "rectangle.fill.on.rectangle.fill": "双屏"
    ]

    private var categories: [SFSymbolsCatalog.Category] {
        let recent = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
        let valid = recent.filter { catalog.baseAndVariantByFullName[$0] != nil }
        guard !valid.isEmpty else { return catalog.categories }
        return [.init(id: "recent", icon: "clock", symbols: Array(valid.prefix(5)))] + catalog.categories
    }

    private var filteredCategories: [SFSymbolsCatalog.Category] = []
    private var selectedBaseSymbol: String?
    private var selectedVariantId: String?
    private var currentVariants: [SFSymbolsCatalog.Variant] = []

    private let headerContainer = UIView()
    private let headerStack = UIStackView()
    private let previewImageView = UIImageView()
    private let clearButton = UIButton(type: .system)
    private let variantSegmentedControl = UISegmentedControl()
    private let searchBar = UISearchBar()
    private let separatorView = UIView()
    private var collectionView: UICollectionView!

    private static let opaqueSheetBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
            : UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
    }

    private var currentEffectiveSymbolName: String? {
        guard let base = selectedBaseSymbol else { return nil }
        if let variantId = selectedVariantId,
           let match = currentVariants.first(where: { $0.id == variantId }) {
            return match.name
        }
        return base
    }

    init(folder: RetroRomFolderItem) {
        self.folder = folder
        self.onSelect = nil
        super.init(nibName: nil, bundle: nil)
        configureInitialSelection(folder.displayConfig?.folderSymbolName)
    }

    init(initialSymbol: String?, onSelect: @escaping (String?) -> Void) {
        self.folder = nil
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)
        configureInitialSelection(initialSymbol)
    }

    private func configureInitialSelection(_ existing: String?) {
        if let existing, !existing.isEmpty {
            if let mapped = catalog.baseAndVariantByFullName[existing] {
                selectedBaseSymbol = mapped.base
                selectedVariantId = mapped.variantId
            } else {
                selectedBaseSymbol = existing
                selectedVariantId = nil
            }
        }
        filteredCategories = categories
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = Bundle.localizedString(forKey: "library_set_folder_icon")
        view.backgroundColor = Self.opaqueSheetBackground

        setupNavigationItems()
        setupHeader()
        setupCollectionView()
        refreshVariantControl()
        refreshPreview()
    }

    func makeSheet() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.view.backgroundColor = Self.opaqueSheetBackground
        let barAppearance = UINavigationBarAppearance()
        barAppearance.configureWithOpaqueBackground()
        barAppearance.backgroundColor = Self.opaqueSheetBackground
        barAppearance.shadowColor = .clear
        navigation.navigationBar.standardAppearance = barAppearance
        navigation.navigationBar.scrollEdgeAppearance = barAppearance
        navigation.navigationBar.compactAppearance = barAppearance
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
            sheet.prefersEdgeAttachedInCompactHeight = true
        }
        return navigation
    }

    // MARK: - Setup

    private func setupNavigationItems() {
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.saveAndDismiss()
        })
    }

    private func setupHeader() {
        headerContainer.backgroundColor = Self.opaqueSheetBackground
        view.addSubview(headerContainer)
        headerContainer.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide)
            make.leading.trailing.equalToSuperview()
        }

        headerStack.axis = .vertical
        headerStack.alignment = .fill
        headerStack.spacing = 10
        headerContainer.addSubview(headerStack)
        headerStack.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(8)
            make.leading.trailing.equalToSuperview().inset(16)
            make.bottom.equalToSuperview().offset(-8)
        }

        // Preview row: centered large folder preview + clear button on the trailing side
        let previewRow = UIView()
        headerStack.addArrangedSubview(previewRow)
        previewRow.snp.makeConstraints { make in
            make.height.equalTo(88)
        }

        previewImageView.contentMode = .scaleAspectFit
        previewImageView.tintColor = .systemBlue
        previewRow.addSubview(previewImageView)
        previewImageView.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.size.equalTo(84)
        }

        var clearConfig = UIButton.Configuration.tinted()
        clearConfig.title = Bundle.localizedString(forKey: "library_plain_folder")
        clearConfig.cornerStyle = .capsule
        clearConfig.buttonSize = .small
        clearConfig.baseForegroundColor = .secondaryLabel
        clearConfig.baseBackgroundColor = .tertiarySystemFill
        clearButton.configuration = clearConfig
        clearButton.addAction(UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.clearSelection()
        }, for: .touchUpInside)
        previewRow.addSubview(clearButton)
        clearButton.snp.makeConstraints { make in
            make.trailing.equalToSuperview()
            make.centerY.equalToSuperview()
        }

        variantSegmentedControl.addAction(UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.variantChanged()
        }, for: .valueChanged)
        headerStack.addArrangedSubview(variantSegmentedControl)

        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = Bundle.localizedString(forKey: "library_folder_icon_search_placeholder")
        searchBar.delegate = self
        searchBar.autocapitalizationType = .none
        searchBar.autocorrectionType = .no
        headerStack.addArrangedSubview(searchBar)

        separatorView.backgroundColor = .separator
        headerContainer.addSubview(separatorView)
        separatorView.snp.makeConstraints { make in
            make.leading.trailing.bottom.equalToSuperview()
            make.height.equalTo(1.0 / UIScreen.main.scale)
        }
    }

    private func setupCollectionView() {
        let layout = makeCollectionViewLayout()
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = Self.opaqueSheetBackground
        collectionView.keyboardDismissMode = .onDrag
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(SymbolCell.self, forCellWithReuseIdentifier: SymbolCell.reuseIdentifier)
        collectionView.register(SectionHeaderView.self,
                                forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: SectionHeaderView.reuseIdentifier)
        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.top.equalTo(headerContainer.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }
    }

    private func makeCollectionViewLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { _, environment in
            let width = environment.container.effectiveContentSize.width
            let horizontalInset: CGFloat = 16
            let spacing: CGFloat = 8
            let minItemSize: CGFloat = 48
            let available = max(1, width - horizontalInset * 2)
            let columns = max(5, Int((available + spacing) / (minItemSize + spacing)))

            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .absolute(48)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)

            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .absolute(48)
            )
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])
            group.interItemSpacing = .fixed(spacing)

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: horizontalInset, bottom: 16, trailing: horizontalInset)

            let headerSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(34)
            )
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            section.boundarySupplementaryItems = [header]
            return section
        }
    }

    // MARK: - State & Actions

    private func refreshPreview() {
        let symbolName = currentEffectiveSymbolName
        previewImageView.image = RetroRomFolderIconRenderer.image(symbolName: symbolName)
        clearButton.isHidden = (symbolName == nil)
    }

    private func refreshVariantControl() {
        variantSegmentedControl.removeAllSegments()
        guard let base = selectedBaseSymbol,
              let variants = catalog.variantsByBase[base],
              !variants.isEmpty else {
            currentVariants = []
            variantSegmentedControl.isHidden = true
            return
        }

        currentVariants = variants
        variantSegmentedControl.isHidden = false
        variantSegmentedControl.insertSegment(
            withTitle: Bundle.localizedString(forKey: "sf_symbol_variant_default"),
            at: 0,
            animated: false
        )
        for (index, variant) in variants.enumerated() {
            variantSegmentedControl.insertSegment(
                withTitle: SFSymbolsCatalog.localizedVariantTitle(for: variant.id),
                at: index + 1,
                animated: false
            )
        }

        if let variantId = selectedVariantId,
           let idx = variants.firstIndex(where: { $0.id == variantId }) {
            variantSegmentedControl.selectedSegmentIndex = idx + 1
        } else {
            selectedVariantId = nil
            variantSegmentedControl.selectedSegmentIndex = 0
        }
    }

    private func variantChanged() {
        let index = variantSegmentedControl.selectedSegmentIndex
        if index <= 0 || index - 1 >= currentVariants.count {
            selectedVariantId = nil
        } else {
            selectedVariantId = currentVariants[index - 1].id
        }
        refreshPreview()
        reloadVisibleCells(affectedSymbols: [])
    }

    private func clearSelection() {
        let previous = selectedBaseSymbol
        selectedBaseSymbol = nil
        selectedVariantId = nil
        refreshVariantControl()
        refreshPreview()
        reloadVisibleCells(affectedSymbols: [previous].compactMap { $0 })
    }

    private func selectBaseSymbol(_ symbol: String) {
        let previous = selectedBaseSymbol
        selectedBaseSymbol = symbol
        // Preserve current variant if the newly selected symbol supports it; otherwise fall back to default.
        if let variantId = selectedVariantId,
           let variants = catalog.variantsByBase[symbol],
           variants.contains(where: { $0.id == variantId }) {
            // keep selectedVariantId
        } else {
            selectedVariantId = nil
        }
        refreshVariantControl()
        refreshPreview()
        reloadVisibleCells(affectedSymbols: [previous, symbol].compactMap { $0 })
    }

    private func reloadVisibleCells(affectedSymbols: [String]) {
        let affected = Set(affectedSymbols)
        for indexPath in collectionView.indexPathsForVisibleItems {
            let symbol = filteredCategories[indexPath.section].symbols[indexPath.item]
            let recent = filteredCategories[indexPath.section].id == "recent"
            if recent || affected.contains(symbol),
               let cell = collectionView.cellForItem(at: indexPath) as? SymbolCell {
                cell.setSelectedState(recent ? symbol == currentEffectiveSymbolName : symbol == selectedBaseSymbol)
            }
        }
    }

    private func applySearchFilter(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty {
            filteredCategories = categories
        } else {
            filteredCategories = catalog.categories.compactMap { cat in
                let matched = cat.symbols.filter { symbol in
                    if symbol.lowercased().contains(query) || Self.keywords[symbol]?.contains(query) == true { return true }
                    if let variants = catalog.variantsByBase[symbol] {
                        return variants.contains { $0.name.lowercased().contains(query) }
                    }
                    return false
                }
                guard !matched.isEmpty else { return nil }
                return SFSymbolsCatalog.Category(id: cat.id, icon: cat.icon, symbols: matched)
            }
        }
        collectionView.reloadData()
    }

    private func saveAndDismiss() {
        let selectedSymbol = currentEffectiveSymbolName
        if let onSelect {
            if let name = selectedSymbol, !name.isEmpty {
                var recent = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
                recent.removeAll { $0 == name }
                UserDefaults.standard.set(Array(([name] + recent).prefix(5)), forKey: Self.recentKey)
            }
            onSelect(selectedSymbol)
            dismiss(animated: true)
            return
        }
        guard let folder else {
            dismiss(animated: true)
            return
        }
        var config = folder.displayConfig ?? RetroRomFolderDisplayConfig()
        let changed = config.folderSymbolName != selectedSymbol
        config.folderSymbolName = selectedSymbol
        guard folder.updateDisplayConfig(config) else {
            let message = Bundle.localizedString(forKey: "library_appearance_save_failed")
            AppToastManager.shared.toast(message, context: .ui, level: .error)
            return
        }
        if changed, let name = config.folderSymbolName, !name.isEmpty {
            var recent = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
            recent.removeAll { $0 == name }
            UserDefaults.standard.set(Array(([name] + recent).prefix(5)), forKey: Self.recentKey)
        }
        if changed {
            if folder.isSample {
                AnalyticsService.shared.sampleLibrary(.editFolder, target: .folderEdit(.folderIcon))
            } else {
                AnalyticsService.shared.appearance(.folder, .folderIcon, config.folderSymbolName == nil ? .default : .symbol)
            }
        }
        dismiss(animated: true)
    }
}

// MARK: - UISearchBarDelegate

extension RetroRomFolderIconPickerViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        applySearchFilter(searchText)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }
}

// MARK: - UICollectionViewDataSource & Delegate

extension RetroRomFolderIconPickerViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        filteredCategories.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        filteredCategories[section].symbols.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: SymbolCell.reuseIdentifier, for: indexPath) as! SymbolCell
        let symbol = filteredCategories[indexPath.section].symbols[indexPath.item]
        let selected = filteredCategories[indexPath.section].id == "recent"
            ? symbol == currentEffectiveSymbolName : symbol == selectedBaseSymbol
        cell.configure(symbolName: symbol, isSelectedSymbol: selected)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView,
                        viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: SectionHeaderView.reuseIdentifier,
            for: indexPath
        ) as! SectionHeaderView
        let category = filteredCategories[indexPath.section]
        header.configure(title: SFSymbolsCatalog.localizedCategoryTitle(for: category.id))
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        Vibration.selection.vibrate()
        let symbol = filteredCategories[indexPath.section].symbols[indexPath.item]
        if filteredCategories[indexPath.section].id == "recent",
           let entry = catalog.baseAndVariantByFullName[symbol] {
            selectedVariantId = entry.variantId
            selectBaseSymbol(entry.base)
        } else {
            selectBaseSymbol(symbol)
        }
    }
}

// MARK: - CollectionView Subviews

private final class SymbolCell: UICollectionViewCell {
    static let reuseIdentifier = "RetroRomFolderIconSymbolCell"

    private let imageView = UIImageView()
    private static let symbolConfig = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 10
        contentView.layer.borderColor = UIColor.mainColor.cgColor

        imageView.contentMode = .scaleAspectFit
        imageView.tintColor = .label
        contentView.addSubview(imageView)
        imageView.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.size.lessThanOrEqualTo(30)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(symbolName: String, isSelectedSymbol: Bool) {
        let image = UIImage(systemName: symbolName, withConfiguration: Self.symbolConfig)
        imageView.image = image
        accessibilityLabel = image?.accessibilityLabel ?? symbolName
        isAccessibilityElement = true
        setSelectedState(isSelectedSymbol)
    }

    func setSelectedState(_ selected: Bool) {
        if selected {
            contentView.backgroundColor = UIColor.mainColor.withAlphaComponent(0.18)
            contentView.layer.borderWidth = 1.5
            imageView.tintColor = .mainColor
            accessibilityTraits.insert(.selected)
        } else {
            contentView.backgroundColor = .secondarySystemGroupedBackground
            contentView.layer.borderWidth = 0
            imageView.tintColor = .label
            accessibilityTraits.remove(.selected)
        }
    }
}

private final class SectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "RetroRomFolderIconSectionHeader"

    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .secondaryLabel
        addSubview(titleLabel)
        titleLabel.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(4)
            make.top.equalToSuperview().offset(10)
            make.bottom.equalToSuperview().offset(-4)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String) {
        titleLabel.text = title
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: weight]
        ])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}
