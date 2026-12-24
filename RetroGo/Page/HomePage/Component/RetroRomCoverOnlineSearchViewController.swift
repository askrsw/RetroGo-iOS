//
//  RetroRomCoverOnlineSearchViewController.swift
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
import RACoordinator
import SnapKit

final class RetroRomCoverOnlineSearchViewController: UIViewController {
    private let item: RetroRomFileItem
    private let onCoverUpdated: () -> Void

    private var platforms: [RAPlatformItem] = []
    private var selectedPlatform: RAPlatformItem?
    private var allFilenames: [String] = []
    private var filteredFilenames: [String] = []
    private var listLoadFailed = false
    private var isLoadingList = false
    private var isSavingSelection = false

    private var fetchTask: Task<Void, Never>?
    private var filterTask: Task<Void, Never>?
    private var reportedFilter = false

    private let platformButton = UIButton(type: .system)
    private let searchBar = UISearchBar()
    private var collectionView: UICollectionView!
    private let stateStack = UIStackView()
    private let stateIndicator = UIActivityIndicatorView(style: .medium)
    private let stateLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let savingOverlay = UIView()
    private let savingIndicator = UIActivityIndicatorView(style: .large)

    private static let opaqueSheetBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0, green: 0, blue: 0, alpha: 1)
            : UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
    }

    private static let opaqueCardBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
            : .white
    }

    init(item: RetroRomFileItem, onCoverUpdated: @escaping () -> Void) {
        self.item = item
        self.onCoverUpdated = onCoverUpdated
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        fetchTask?.cancel()
        filterTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = Bundle.localizedString(forKey: "library_cover_search_online")
        view.backgroundColor = Self.opaqueSheetBackground

        platforms = RAGameRDBManager.shared().allPlatforms()
        let inferred = RetroRomCoverResolver.shared.inferredRdbName(for: item)
        selectedPlatform = platforms.first(where: { $0.rdbName == inferred }) ?? platforms.first

        setupViews()
        updatePlatformButton()

        if item.isSample {
            searchBar.text = SampleLibrary.shared.onlineCover(for: item)?.gameName.map { RetroRomCoverResolver.cleanName($0) }
        } else {
            let file = (item.rawName as NSString).lastPathComponent
            searchBar.text = RetroRomCoverResolver.cleanName((file as NSString).deletingPathExtension)
        }

        loadCurrentPlatformList()
    }

    // MARK: - Setup

    private func setupViews() {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = Self.opaqueCardBackground
        config.baseForegroundColor = .label
        config.cornerStyle = .medium
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        config.imagePlacement = .trailing
        config.imagePadding = 6
        config.titleLineBreakMode = .byTruncatingTail
        platformButton.configuration = config
        platformButton.contentHorizontalAlignment = .leading
        platformButton.showsMenuAsPrimaryAction = true
        platformButton.addAction(UIAction { _ in
            Vibration.selection.vibrate()
        }, for: .touchDown)

        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = Bundle.localizedString(forKey: "library_cover_search_placeholder")
        searchBar.delegate = self
        searchBar.autocapitalizationType = .none
        searchBar.autocorrectionType = .no
        searchBar.returnKeyType = .search
        searchBar.enablesReturnKeyAutomatically = false

        let headerStack = UIStackView(arrangedSubviews: [platformButton, searchBar])
        headerStack.axis = .vertical
        headerStack.spacing = 4
        view.addSubview(headerStack)
        headerStack.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide).offset(8)
            make.leading.equalToSuperview().offset(16)
            make.trailing.equalToSuperview().inset(16)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeGridLayout())
        collectionView.backgroundColor = Self.opaqueSheetBackground
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.register(
            RetroRomCoverOnlineSearchCell.self,
            forCellWithReuseIdentifier: RetroRomCoverOnlineSearchCell.reuseIdentifier
        )
        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.top.equalTo(headerStack.snp.bottom).offset(4)
            make.leading.trailing.bottom.equalToSuperview()
        }

        stateIndicator.hidesWhenStopped = true
        stateLabel.font = .preferredFont(forTextStyle: .subheadline)
        stateLabel.textColor = .secondaryLabel
        stateLabel.textAlignment = .center
        stateLabel.numberOfLines = 0

        var retryConfig = UIButton.Configuration.tinted()
        retryConfig.title = Bundle.localizedString(forKey: "library_cover_search_retry")
        retryConfig.cornerStyle = .capsule
        retryButton.configuration = retryConfig
        retryButton.isHidden = true
        retryButton.addAction(UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.loadCurrentPlatformList()
        }, for: .touchUpInside)

        stateStack.axis = .vertical
        stateStack.alignment = .center
        stateStack.spacing = 12
        stateStack.addArrangedSubview(stateIndicator)
        stateStack.addArrangedSubview(stateLabel)
        stateStack.addArrangedSubview(retryButton)
        stateStack.isHidden = true
        view.addSubview(stateStack)
        stateStack.snp.makeConstraints { make in
            make.center.equalTo(collectionView)
            make.leading.greaterThanOrEqualToSuperview().offset(32)
            make.trailing.lessThanOrEqualToSuperview().inset(32)
        }

        savingOverlay.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        savingOverlay.isHidden = true
        savingIndicator.color = .white
        savingOverlay.addSubview(savingIndicator)
        savingIndicator.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }
        view.addSubview(savingOverlay)
        savingOverlay.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }

    private func makeGridLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { _, environment in
            let horizontalInset: CGFloat = 16
            let spacing: CGFloat = 10
            let columns = 3
            let availableWidth = max(environment.container.effectiveContentSize.width - horizontalInset * 2 - spacing * CGFloat(columns - 1), 120)
            let itemWidth = floor(availableWidth / CGFloat(columns))
            let imageHeight = itemWidth
            let labelHeight: CGFloat = 34
            let itemHeight = imageHeight + 6 + labelHeight

            let itemSize = NSCollectionLayoutSize(
                widthDimension: .absolute(itemWidth),
                heightDimension: .absolute(itemHeight)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .absolute(itemHeight)
            )
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])
            group.interItemSpacing = .fixed(spacing)

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 12
            section.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: horizontalInset, bottom: 20, trailing: horizontalInset)
            return section
        }
    }

    private func updatePlatformButton() {
        var config = platformButton.configuration ?? .filled()
        let platformTitle = selectedPlatform?.displayName
            ?? Bundle.localizedString(forKey: "library_cover_select_platform")
        config.title = platformTitle
        let chevronConfig = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        config.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: chevronConfig)
        platformButton.configuration = config

        let actions = platforms.map { platform in
            UIAction(
                title: platform.displayName,
                state: platform.rdbName == selectedPlatform?.rdbName ? .on : .off
            ) { [weak self] _ in
                Vibration.selection.vibrate()
                self?.selectPlatform(platform)
            }
        }
        platformButton.menu = UIMenu(title: "", children: actions)
    }

    private func selectPlatform(_ platform: RAPlatformItem) {
        guard platform.rdbName != selectedPlatform?.rdbName else { return }
        selectedPlatform = platform
        updatePlatformButton()
        loadCurrentPlatformList()
    }

    // MARK: - Data Loading & Filtering

    private func loadCurrentPlatformList() {
        fetchTask?.cancel()
        filterTask?.cancel()
        reportedFilter = false
        allFilenames = []
        filteredFilenames = []
        listLoadFailed = false
        collectionView.reloadData()

        guard let platform = selectedPlatform else {
            isLoadingList = false
            updateEmptyState()
            return
        }

        isLoadingList = true
        updateEmptyState()

        let rdbName = platform.rdbName
        fetchTask = Task { [weak self] in
            let files = await GameCoverService.shared.fetchFileList(for: rdbName)
            guard !Task.isCancelled, let self else { return }
            self.isLoadingList = false
            if files.isEmpty {
                self.listLoadFailed = true
                self.allFilenames = []
                self.filteredFilenames = []
                self.collectionView.reloadData()
                self.updateEmptyState()
            } else {
                self.listLoadFailed = false
                self.allFilenames = files
                self.applyFilter(immediate: true)
            }
        }
    }

    private func applyFilter(immediate: Bool = false) {
        filterTask?.cancel()
        let query = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let source = allFilenames
        let platformId = selectedPlatform?.platformId

        filterTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
            }

            let hasHan = query.range(of: #"\p{Han}"#, options: .regularExpression) != nil
            var englishQueries: [String] = []
            if hasHan,
               let platformId,
               OnDemandResourceLoader.shared.rdbReady,
               OnDemandResourceLoader.shared.activeLanguagePackPath != nil {
                let entries: [RAGameEntry] = await withCheckedContinuation { continuation in
                    RAGameRDBManager.shared().searchGames(withKeyword: query, platformId: platformId) { games, _ in
                        continuation.resume(returning: games)
                    }
                }
                guard !Task.isCancelled else { return }
                var seen = Set<String>()
                for entry in entries {
                    let cleaned = RetroRomCoverResolver.cleanName(entry.name)
                    let key = cleaned.lowercased()
                    guard !key.isEmpty, seen.insert(key).inserted else { continue }
                    englishQueries.append(cleaned)
                    if englishQueries.count >= 12 { break }
                }
            }

            let result = await Task.detached(priority: .userInitiated) { () -> [String] in
                guard !query.isEmpty else {
                    return Array(source.prefix(120))
                }
                let candidateQueries = hasHan ? englishQueries : [query]
                guard !candidateQueries.isEmpty else { return [] }

                var matched: [String] = []
                var seenFiles = Set<String>()
                matched.reserveCapacity(64)
                for candidate in candidateQueries {
                    let tokens = candidate.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
                    guard !tokens.isEmpty else { continue }
                    for file in source {
                        let lower = file.lowercased()
                        if tokens.allSatisfy({ lower.contains($0) }), seenFiles.insert(file).inserted {
                            matched.append(file)
                            if matched.count >= 150 { return matched }
                        }
                    }
                }
                return matched
            }.value
            guard !Task.isCancelled, let self else { return }
            if !query.isEmpty, !source.isEmpty, !self.reportedFilter {
                self.reportedFilter = true
                if self.item.isSample {
                    AnalyticsService.shared.sampleLibrary(.editCover, target: .cover(.onlineSearch))
                } else {
                    AnalyticsService.shared.coverEdit(.onlineSearch, results: result.count, platform: self.selectedPlatform)
                }
            }
            self.filteredFilenames = result
            self.collectionView.reloadData()
            self.updateEmptyState()
        }
    }

    private func updateEmptyState() {
        if isLoadingList {
            stateStack.isHidden = false
            stateIndicator.startAnimating()
            stateLabel.text = Bundle.localizedString(forKey: "library_cover_search_loading")
            retryButton.isHidden = true
        } else if listLoadFailed {
            stateStack.isHidden = false
            stateIndicator.stopAnimating()
            stateLabel.text = Bundle.localizedString(forKey: "library_cover_search_failed")
            retryButton.isHidden = false
        } else if filteredFilenames.isEmpty {
            stateStack.isHidden = false
            stateIndicator.stopAnimating()
            let query = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasHan = query.range(of: #"\p{Han}"#, options: .regularExpression) != nil
            let key = hasHan ? "library_cover_search_empty_chinese_hint" : "library_cover_search_empty"
            stateLabel.text = Bundle.localizedString(forKey: key)
            retryButton.isHidden = true
        } else {
            stateStack.isHidden = true
            stateIndicator.stopAnimating()
            retryButton.isHidden = true
        }
    }

    private func selectCover(filename: String) {
        guard !isSavingSelection, let platform = selectedPlatform else { return }
        let rdbName = platform.rdbName
        let resultCount = filteredFilenames.count
        isSavingSelection = true
        savingOverlay.isHidden = false
        savingIndicator.startAnimating()

        Task { [weak self] in
            guard let self else { return }
            let image = await GameCoverService.downloadCoverImage(rdbName: rdbName, filename: filename)
            guard !Task.isCancelled else { return }
            guard let image else {
                self.isSavingSelection = false
                self.savingOverlay.isHidden = true
                self.savingIndicator.stopAnimating()
                AppToastManager.shared.toast(
                    Bundle.localizedString(forKey: "library_cover_download_failed"),
                    context: .ui,
                    level: .error
                )
                return
            }
            let saved = await RetroRomCoverResolver.shared.saveCustomCover(image, for: self.item)
            self.isSavingSelection = false
            self.savingOverlay.isHidden = true
            self.savingIndicator.stopAnimating()
            if saved {
                if self.item.isSample {
                    AnalyticsService.shared.sampleLibrary(.editCover, target: .cover(.onlineSelect))
                } else {
                    AnalyticsService.shared.coverEdit(.onlineSelect, results: resultCount, platform: platform)
                }
                self.onCoverUpdated()
                AppToastManager.shared.toast(
                    Bundle.localizedString(forKey: "library_cover_saved"),
                    context: .ui,
                    level: .success
                )
                self.navigationController?.popViewController(animated: true)
            } else {
                AppToastManager.shared.toast(
                    Bundle.localizedString(forKey: "library_cover_save_failed"),
                    context: .ui,
                    level: .error
                )
            }
        }
    }
}

// MARK: - UISearchBarDelegate

extension RetroRomCoverOnlineSearchViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        reportedFilter = false
        applyFilter()
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        applyFilter(immediate: true)
    }
}

// MARK: - UICollectionViewDataSource & Delegate

extension RetroRomCoverOnlineSearchViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        filteredFilenames.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: RetroRomCoverOnlineSearchCell.reuseIdentifier,
            for: indexPath
        ) as! RetroRomCoverOnlineSearchCell
        let filename = filteredFilenames[indexPath.item]
        let rdbName = selectedPlatform?.rdbName ?? ""
        cell.configure(rdbName: rdbName, filename: filename)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard indexPath.item < filteredFilenames.count else { return }
        Vibration.selection.vibrate()
        searchBar.resignFirstResponder()
        selectCover(filename: filteredFilenames[indexPath.item])
    }
}

// MARK: - Grid Cell

private final class RetroRomCoverOnlineSearchCell: UICollectionViewCell {
    static let reuseIdentifier = "RetroRomCoverOnlineSearchCell"

    private let imageContainer = UIView()
    private let imageView = UIImageView()
    private let indicator = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private var loadTask: Task<Void, Never>?
    private var currentToken: String?

    private static let cardBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
            : .white
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        imageContainer.backgroundColor = Self.cardBackground
        imageContainer.layer.cornerRadius = 10
        imageContainer.layer.cornerCurve = .continuous
        imageContainer.layer.borderWidth = 1.0 / UIScreen.main.scale
        imageContainer.layer.borderColor = UIColor.separator.withAlphaComponent(0.3).cgColor
        imageContainer.clipsToBounds = true

        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true

        indicator.hidesWhenStopped = true

        imageContainer.addSubview(imageView)
        imageContainer.addSubview(indicator)
        imageView.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(4)
        }
        indicator.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }

        titleLabel.font = .preferredFont(forTextStyle: .caption2)
        titleLabel.textColor = .secondaryLabel
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        contentView.addSubview(imageContainer)
        contentView.addSubview(titleLabel)
        imageContainer.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
            make.height.equalTo(imageContainer.snp.width)
        }
        titleLabel.snp.makeConstraints { make in
            make.top.equalTo(imageContainer.snp.bottom).offset(6)
            make.leading.trailing.equalToSuperview()
            make.bottom.lessThanOrEqualToSuperview()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        currentToken = nil
        imageView.image = nil
        indicator.stopAnimating()
    }

    func configure(rdbName: String, filename: String) {
        loadTask?.cancel()
        let token = "\(rdbName)|\(filename)"
        currentToken = token
        titleLabel.text = filename.hasSuffix(".png") ? String(filename.dropLast(4)) : filename
        imageView.image = nil
        indicator.startAnimating()

        loadTask = Task { [weak self] in
            let image = await GameCoverService.downloadCoverImage(rdbName: rdbName, filename: filename)
            guard !Task.isCancelled, let self, self.currentToken == token else { return }
            self.indicator.stopAnimating()
            self.imageView.image = image
        }
    }
}
