//
//  RetroRomCoverEditViewController.swift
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
import PhotosUI
import ObjcHelper
import RACoordinator
import SnapKit

final class RetroRomCoverEditViewController: UITableViewController {
    private enum SectionKind {
        case cover
        case info
        case saveStates
    }

    private enum Row {
        case featured
        case chooseFromPhotos
        case searchOnline
        case preferSnapshotOnly
        case retryAutomatic
        case restoreDefault
        case infoName
        case infoCore
        case infoFileSize
        case infoPlayTime
        case infoLastPlayed
        case infoDateAdded
        case infoLocation
        case saveState(RetroRomGameStateItem)
    }

    private struct SectionModel {
        let kind: SectionKind
        let title: String
        let rows: [Row]
    }

    private let item: RetroRomFileItem
    var remoteLocation: String?
    private let fromRecents: Bool
    private var matching = false
    private var manualStates: [RetroRomGameStateItem] = []
    private var stateThumbnails: [String: UIImage] = [:]
    private var previewTask: Task<Void, Never>?
    private var isSaving = false

    private let headerContainer = UIView()
    private let previewFrame = UIView()
    private let previewImageView = UIImageView()
    private let placeholderImageView = UIImageView()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let sourceLabel = UILabel()
    private var previewWidthConstraint: Constraint?
    private var previewHeightConstraint: Constraint?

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

    private static let stateDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    init(item: RetroRomFileItem, fromRecents: Bool = false) {
        self.fromRecents = fromRecents
        self.item = item
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        previewTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        let title = Bundle.localizedString(forKey: "library_game_info_title")
        navigationItem.title = title
        navigationItem.titleView = makeTitleView(title: title)

        // Non-semantic opaque color + backgroundView prevents iOS 26 partial sheets from glassifying the table background.
        view.backgroundColor = Self.opaqueSheetBackground
        tableView.backgroundColor = Self.opaqueSheetBackground
        let bgView = UIView()
        bgView.backgroundColor = Self.opaqueSheetBackground
        tableView.backgroundView = bgView
        tableView.tintColor = .mainColor
        tableView.estimatedRowHeight = 52
        tableView.rowHeight = UITableView.automaticDimension

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFileCoreAssigned(_:)),
            name: .fileCoreAssigned,
            object: nil
        )

        setupPreviewHeader()
        if !item.isSample { loadManualSaveStates() }
        reloadPreview()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeaderLayout()
    }

    func makeSheet() -> UINavigationController {
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            Vibration.selection.vibrate()
            self?.dismiss(animated: true)
        })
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
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            sheet.prefersEdgeAttachedInCompactHeight = true
        }
        return navigation
    }

    private func makeTitleView(title: String) -> UIView? {
        let icon = IconRender.shared.settingsIcon(
            symbol: "info.circle.fill",
            background: .systemBlue,
            size: CGSize(width: 28, height: 28)
        )
        return Self.makeIconTitleView(title, icon: icon)
    }

    @objc private func handleFileCoreAssigned(_ notification: Notification) {
        if let assignedItem = notification.object as? RetroRomFileItem,
           assignedItem.key != item.key {
            return
        }
        if let assignedKey = notification.object as? String,
           assignedKey != item.key {
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.tableView.reloadData()
            self?.reloadPreview()
        }
    }

    private func loadManualSaveStates() {
        let all = RetroRomPersistence.shared.getGameStateItems(romKey: item.key, order: true) ?? []
        manualStates = all.filter { !$0.isAutoSaved }
        stateThumbnails.removeAll()
        for state in manualStates {
            if let image = UIImage(contentsOfFile: state.pngPath) {
                stateThumbnails[state.rawName] = image
            }
        }
    }

    // MARK: - Preview Header

    private func setupPreviewHeader() {
        previewFrame.backgroundColor = Self.opaqueCardBackground
        previewFrame.layer.cornerRadius = 14
        previewFrame.layer.cornerCurve = .continuous
        previewFrame.layer.borderWidth = 1.0 / UIScreen.main.scale
        previewFrame.layer.borderColor = UIColor.separator.withAlphaComponent(0.35).cgColor
        previewFrame.clipsToBounds = true

        previewImageView.contentMode = .scaleAspectFit
        previewImageView.clipsToBounds = true

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 52, weight: .regular)
        placeholderImageView.image = UIImage(systemName: "gamecontroller.fill", withConfiguration: symbolConfig)
        placeholderImageView.tintColor = .tertiaryLabel
        placeholderImageView.contentMode = .scaleAspectFit
        placeholderImageView.isHidden = true

        loadingIndicator.hidesWhenStopped = true

        previewFrame.addSubview(previewImageView)
        previewFrame.addSubview(placeholderImageView)
        previewFrame.addSubview(loadingIndicator)

        previewImageView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        placeholderImageView.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }
        loadingIndicator.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }

        titleLabel.text = item.libraryTitle
        let baseTitleFont = UIFont.preferredFont(forTextStyle: .title3)
        let boldDesc = baseTitleFont.fontDescriptor.withSymbolicTraits(.traitBold) ?? baseTitleFont.fontDescriptor
        titleLabel.font = UIFont(descriptor: boldDesc, size: baseTitleFont.pointSize)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2

        sourceLabel.font = .preferredFont(forTextStyle: .footnote)
        sourceLabel.adjustsFontForContentSizeCategory = true
        sourceLabel.textColor = .secondaryLabel
        sourceLabel.textAlignment = .center
        sourceLabel.numberOfLines = 1

        headerContainer.addSubview(previewFrame)
        headerContainer.addSubview(titleLabel)
        headerContainer.addSubview(sourceLabel)

        previewFrame.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(20)
            make.centerX.equalToSuperview()
            previewWidthConstraint = make.width.equalTo(200).constraint
            previewHeightConstraint = make.height.equalTo(200).constraint
        }
        titleLabel.snp.makeConstraints { make in
            make.top.equalTo(previewFrame.snp.bottom).offset(14)
            make.leading.equalToSuperview().offset(24)
            make.trailing.equalToSuperview().inset(24)
        }
        sourceLabel.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(6)
            make.leading.equalToSuperview().offset(24)
            make.trailing.equalToSuperview().inset(24)
            make.bottom.equalToSuperview().inset(14).priority(.high)
        }

        headerContainer.frame = CGRect(x: 0, y: 0, width: 320, height: 300)
        tableView.tableHeaderView = headerContainer
    }

    private func updateHeaderLayout() {
        let width = tableView.bounds.width
        guard width > 0 else { return }
        headerContainer.frame.size.width = width
        let targetSize = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let height = headerContainer.systemLayoutSizeFitting(
            targetSize,
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        if abs(headerContainer.frame.height - height) > 0.5 {
            headerContainer.frame = CGRect(x: 0, y: 0, width: width, height: height)
            tableView.tableHeaderView = headerContainer
        }
    }

    private func updatePreviewSize(for image: UIImage?) {
        let maxWidth: CGFloat = 220
        let maxHeight: CGFloat = 220
        let minSide: CGFloat = 120
        let targetSize: CGSize
        if let image, image.size.width > 0, image.size.height > 0 {
            let ratio = image.size.width / image.size.height
            if ratio >= 1 {
                let w = maxWidth
                let h = max(minSide, min(maxHeight, w / ratio))
                targetSize = CGSize(width: w, height: h.rounded())
            } else {
                let h = maxHeight
                let w = max(minSide, min(maxWidth, h * ratio))
                targetSize = CGSize(width: w.rounded(), height: h)
            }
        } else {
            targetSize = CGSize(width: 180, height: 180)
        }
        previewWidthConstraint?.update(offset: targetSize.width)
        previewHeightConstraint?.update(offset: targetSize.height)
        updateHeaderLayout()
    }

    private func reloadPreview() {
        previewTask?.cancel()
        loadingIndicator.startAnimating()
        previewTask = Task { [weak self] in
            guard let self else { return }
            let priority = self.fromRecents ? RetroRomLibraryDisplayPreferences.shared.effectiveRecentsIconPriority() : nil
            let (image, source) = await RetroRomCoverResolver.shared.resolveImageAndSource(
                for: self.item, priorityOverride: priority
            ) { [weak self] snapshot in
                guard !Task.isCancelled, let self else { return }
                self.previewImageView.image = snapshot
                self.placeholderImageView.isHidden = true
                self.sourceLabel.text = String(format: Bundle.localizedString(forKey: "library_cover_source_fmt"),
                                               Self.sourceTitle(for: .snapshot))
                self.updatePreviewSize(for: snapshot)
            }
            guard !Task.isCancelled else { return }
            self.loadingIndicator.stopAnimating()
            self.previewImageView.image = image
            self.placeholderImageView.isHidden = (image != nil)
            self.sourceLabel.text = String(
                format: Bundle.localizedString(forKey: "library_cover_source_fmt"),
                Self.sourceTitle(for: source)
            )
            self.updatePreviewSize(for: image)
        }
    }

    private static func sourceTitle(for source: RetroRomCoverSource) -> String {
        switch source {
        case .custom:      return Bundle.localizedString(forKey: "library_cover_source_custom")
        case .autoMatched: return Bundle.localizedString(forKey: "library_cover_source_auto")
        case .snapshot:    return Bundle.localizedString(forKey: "library_cover_source_snapshot")
        case .defaultIcon: return Bundle.localizedString(forKey: "library_cover_source_default")
        }
    }

    private func parentFolderDisplayPath() -> String {
        if let remoteLocation { return remoteLocation }
        if item.remoteOnly {
            guard let source = try? RemoteGameSource.locations(for: item.key, in: RetroRomPersistence.sqlite).first else {
                return smbText("title")
            }
            let server = AppSettings.shared.networkServers.first { $0.id == source.server }?.name ?? smbText("title")
            return [server, source.share, source.folder].filter { !$0.isEmpty }.joined(separator: " / ")
        }
        var components: [String] = []
        var cursor = item.parentFolderItem
        var guardCount = 0
        while let folder = cursor, guardCount < 64 {
            guardCount += 1
            if folder.isRoot {
                break
            }
            components.append(folder.itemName)
            cursor = folder.parentFolderItem
        }
        if components.isEmpty {
            return "/"
        }
        return "/" + components.reversed().joined(separator: "/")
    }

    // MARK: - Table Data

    private var sections: [SectionModel] {
        var coverRows: [Row] = [.featured, .chooseFromPhotos, .searchOnline]
        if item.isSample {
            if SampleLibrary.shared.hasCustomCover(item) { coverRows.append(.restoreDefault) }
            return [SectionModel(kind: .cover, title: Bundle.localizedString(forKey: "sample_game"), rows: coverRows)]
        }
        coverRows.append(.preferSnapshotOnly)
        if item.coverInfo?.customFileName != nil || item.coverInfo?.preferSnapshotOnly == true {
            coverRows.append(.restoreDefault)
        } else {
            coverRows.append(.retryAutomatic)
        }

        let infoRows: [Row] = [
            .infoName,
            .infoCore,
            .infoFileSize,
            .infoPlayTime,
            .infoLastPlayed,
            .infoDateAdded,
            .infoLocation,
        ]

        var list: [SectionModel] = [
            SectionModel(
                kind: .cover,
                title: Bundle.localizedString(forKey: "library_game_info_section_cover"),
                rows: coverRows
            ),
            SectionModel(
                kind: .info,
                title: Bundle.localizedString(forKey: "library_game_info_section_info"),
                rows: infoRows
            ),
        ]

        if !manualStates.isEmpty {
            list.append(
                SectionModel(
                    kind: .saveStates,
                    title: Bundle.localizedString(forKey: "library_game_info_section_states"),
                    rows: manualStates.map { .saveState($0) }
                )
            )
        }

        return list
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        switch row {
        case .featured, .chooseFromPhotos, .searchOnline, .preferSnapshotOnly, .retryAutomatic, .restoreDefault:
            return makeCoverCell(for: row)
        case .infoName, .infoCore, .infoFileSize, .infoPlayTime, .infoLastPlayed, .infoDateAdded, .infoLocation:
            return makeInfoCell(for: row)
        case .saveState(let state):
            return makeSaveStateCell(for: state)
        }
    }

    private func makeCoverCell(for row: Row) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.backgroundColor = Self.opaqueCardBackground
        var content = cell.defaultContentConfiguration()
        content.directionalLayoutMargins.top = 13
        content.directionalLayoutMargins.bottom = 13

        switch row {
        case .featured:
            content.text = Bundle.localizedString(forKey: "library_featured_covers")
            content.image = UIImage(systemName: "sparkles")
            content.imageProperties.tintColor = .mainColor
            cell.accessoryType = .disclosureIndicator
        case .chooseFromPhotos:
            content.text = Bundle.localizedString(forKey: "library_cover_choose_photos")
            content.image = UIImage(systemName: "photo.on.rectangle")
            content.imageProperties.tintColor = .mainColor
            cell.accessoryType = .disclosureIndicator
        case .searchOnline:
            content.text = Bundle.localizedString(forKey: "library_cover_search_online")
            content.image = UIImage(systemName: "magnifyingglass")
            content.imageProperties.tintColor = .mainColor
            cell.accessoryType = .disclosureIndicator
        case .preferSnapshotOnly:
            content.text = Bundle.localizedString(forKey: "library_game_info_prefer_snapshot")
            content.image = UIImage(systemName: "camera.viewfinder")
            content.imageProperties.tintColor = .mainColor
            let toggle = UISwitch()
            toggle.isOn = item.coverInfo?.preferSnapshotOnly == true
            toggle.onTintColor = .mainColor
            toggle.addTarget(self, action: #selector(preferSnapshotSwitchChanged(_:)), for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        case .retryAutomatic:
            content.text = Bundle.localizedString(forKey: matching ? "library_auto_matching" : "library_auto_retry")
            content.image = UIImage(systemName: "arrow.clockwise")
            content.imageProperties.tintColor = .mainColor
        case .restoreDefault:
            content.text = Bundle.localizedString(forKey: "library_cover_restore_default")
            content.textProperties.color = .systemRed
            content.textProperties.alignment = .center
            cell.accessoryType = .none
        default:
            break
        }

        cell.contentConfiguration = content
        return cell
    }

    private func makeInfoCell(for row: Row) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.backgroundColor = Self.opaqueCardBackground
        var content = cell.defaultContentConfiguration()
        content.directionalLayoutMargins.top = 12
        content.directionalLayoutMargins.bottom = 12
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 1
        content.prefersSideBySideTextAndSecondaryText = true

        switch row {
        case .infoName:
            content.text = Bundle.localizedString(forKey: "library_game_info_name")
            content.secondaryText = item.itemName
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        case .infoCore:
            content.text = Bundle.localizedString(forKey: "library_game_info_core")
            if let coreName = RetroRomCoreManager.shared.getRunningCore(item)?.coreName, !coreName.isEmpty {
                content.secondaryText = coreName
            } else {
                content.secondaryText = Bundle.localizedString(forKey: "library_game_info_core_not_set")
            }
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        case .infoFileSize:
            content.text = Bundle.localizedString(forKey: "library_game_info_file_size")
            content.secondaryText = item.fileSizeString ?? "-"
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .infoPlayTime:
            content.text = Bundle.localizedString(forKey: "library_game_info_play_time")
            content.secondaryText = item.playTime > 0
                ? item.playTimeString
                : Bundle.localizedString(forKey: "library_never_played")
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .infoLastPlayed:
            content.text = Bundle.localizedString(forKey: "library_game_info_last_played")
            content.secondaryText = item.lastPlayAt.map(RetroRomItemSubtitleFormatter.formatLibraryLastPlayDate)
                ?? Bundle.localizedString(forKey: "library_never_played")
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .infoDateAdded:
            content.text = Bundle.localizedString(forKey: "library_game_info_date_added")
            content.secondaryText = RetroRomItemSubtitleFormatter.formatLocalizedDate(item.createAt)
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .infoLocation:
            content.text = Bundle.localizedString(forKey: "library_game_info_location")
            content.secondaryText = parentFolderDisplayPath()
            if remoteLocation != nil || item.remoteOnly {
                content.prefersSideBySideTextAndSecondaryText = false
                content.secondaryTextProperties.numberOfLines = 0
            }
            content.secondaryTextProperties.lineBreakMode = .byTruncatingHead
            cell.accessoryType = .none
            cell.selectionStyle = .none
        default:
            break
        }

        cell.contentConfiguration = content
        return cell
    }

    private func makeSaveStateCell(for state: RetroRomGameStateItem) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = Self.opaqueCardBackground
        var content = cell.defaultContentConfiguration()
        content.directionalLayoutMargins.top = 10
        content.directionalLayoutMargins.bottom = 10
        content.text = state.itemName
        content.textProperties.numberOfLines = 1
        content.secondaryText = Self.stateDateFormatter.string(from: state.createAt)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)

        if let thumb = stateThumbnails[state.rawName] {
            content.image = thumb
        } else {
            content.image = UIImage(systemName: "photo")
            content.imageProperties.tintColor = .tertiaryLabel
        }
        content.imageProperties.maximumSize = CGSize(width: 56, height: 42)
        content.imageProperties.reservedLayoutSize = CGSize(width: 56, height: 42)
        content.imageProperties.cornerRadius = 6

        cell.accessoryType = .disclosureIndicator
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !isSaving else { return }

        let row = sections[indexPath.section].rows[indexPath.row]
        switch row {
        case .featured:
            Vibration.selection.vibrate()
            let picker = FeaturedCoverPickerViewController(item: item) { [weak self] in
                self?.reloadPreview()
                self?.tableView.reloadData()
            }
            navigationController?.pushViewController(picker, animated: true)
        case .chooseFromPhotos:
            Vibration.selection.vibrate()
            presentPhotoPicker()
        case .searchOnline:
            Vibration.selection.vibrate()
            let searchVC = RetroRomCoverOnlineSearchViewController(item: item) { [weak self] in
                self?.reloadPreview()
                self?.tableView.reloadData()
            }
            navigationController?.pushViewController(searchVC, animated: true)
        case .preferSnapshotOnly:
            break
        case .retryAutomatic:
            guard !matching else { return }
            Vibration.selection.vibrate()
            matching = true
            tableView.reloadData()
            Task { [weak self, item] in
                let success = await RetroRomCoverResolver.shared.matchIfNeeded(for: item, force: true)
                guard let self else { return }
                self.matching = false
                self.tableView.reloadData()
                if success { self.reloadPreview() }
                let key = success ? "library_auto_success" : "library_auto_not_found"
                AppToastManager.shared.toast(Bundle.localizedString(forKey: key), context: .ui,
                                             level: success ? .success : .info)
            }
        case .restoreDefault:
            Vibration.selection.vibrate()
            restoreDefaultCover()
        case .infoName:
            Vibration.selection.vibrate()
            presentRenameAlert()
        case .infoCore:
            Vibration.selection.vibrate()
            presentCoreSelector()
        case .infoFileSize, .infoPlayTime, .infoLastPlayed, .infoDateAdded, .infoLocation:
            break
        case .saveState(let state):
            Vibration.selection.vibrate()
            launchGame(with: state)
        }
    }

    // MARK: - Actions

    @objc private func preferSnapshotSwitchChanged(_ sender: UISwitch) {
        Vibration.selection.vibrate()
        let enabled = sender.isOn
        guard RetroRomCoverResolver.shared.setPreferSnapshotOnly(enabled, for: item) else {
            sender.setOn(!enabled, animated: true)
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "library_cover_save_failed"),
                context: .ui,
                level: .error
            )
            return
        }
        reloadPreview()
        tableView.reloadData()
    }

    private func presentPhotoPicker() {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func restoreDefaultCover() {
        guard RetroRomCoverResolver.shared.removeCustomCover(for: item) else {
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "library_cover_save_failed"),
                context: .ui,
                level: .error
            )
            return
        }
        if item.isSample {
            AnalyticsService.shared.sampleLibrary(.editCover, target: .cover(.restore))
        } else {
            AnalyticsService.shared.coverEdit(.clearCover)
        }
        reloadPreview()
        tableView.reloadData()
        AppToastManager.shared.toast(
            Bundle.localizedString(forKey: "library_cover_restored"),
            context: .ui,
            level: .success
        )
    }

    private func applyPickedImage(_ image: UIImage) {
        isSaving = true
        loadingIndicator.startAnimating()
        Task { [weak self] in
            guard let self else { return }
            let ok = await RetroRomCoverResolver.shared.saveCustomCover(image, for: self.item)
            self.isSaving = false
            self.loadingIndicator.stopAnimating()
            if ok {
                if self.item.isSample {
                    AnalyticsService.shared.sampleLibrary(.editCover, target: .cover(.photo))
                } else {
                    AnalyticsService.shared.coverEdit(.customPhoto)
                }
                self.reloadPreview()
                self.tableView.reloadData()
                AppToastManager.shared.toast(
                    Bundle.localizedString(forKey: "library_cover_saved"),
                    context: .ui,
                    level: .success
                )
            } else {
                AppToastManager.shared.toast(
                    Bundle.localizedString(forKey: "library_cover_save_failed"),
                    context: .ui,
                    level: .error
                )
            }
        }
    }

    private func presentRenameAlert() {
        let currentName = item.itemName
        let title = Bundle.localizedString(forKey: "homepage_rename")
        let alert = UIAlertController(title: title, message: currentName, preferredStyle: .alert)

        alert.addTextField { tf in
            tf.text = currentName
            tf.clearButtonMode = .whileEditing
            tf.autocorrectionType = .no
            tf.autocapitalizationType = .none
            tf.returnKeyType = .done
            tf.font = .systemFont(ofSize: 17)
        }

        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "cancel"), style: .cancel) { _ in
            Vibration.light.vibrate()
        })

        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "ok"), style: .default) { [weak self, weak alert] _ in
            Vibration.selection.vibrate()
            guard let self, let tf = alert?.textFields?.first else { return }
            let newName = (tf.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self.commitRename(newName: newName, original: currentName)
        })

        alert.view.tintColor = .label
        present(alert, animated: true) {
            guard let tf = alert.textFields?.first else { return }
            let nsText = (tf.text ?? "") as NSString
            let dotRange = nsText.range(of: ".")
            let endOffset = dotRange.location == NSNotFound ? nsText.length : dotRange.location
            guard endOffset > 0,
                  let endPos = tf.position(from: tf.beginningOfDocument, offset: endOffset) else { return }
            tf.selectedTextRange = tf.textRange(from: tf.beginningOfDocument, to: endPos)
        }
    }

    private func commitRename(newName: String, original: String) {
        guard !newName.isEmpty else {
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "homepage_rename_empty"),
                context: .ui,
                level: .error
            )
            return
        }
        guard newName != original else { return }

        if item.updateShowName(newName) {
            titleLabel.text = item.libraryTitle
            updateHeaderLayout()
            tableView.reloadData()
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "homepage_rename_success"),
                context: .ui,
                level: .success
            )
        } else {
            AppToastManager.shared.toast(
                Bundle.localizedString(forKey: "homepage_rename_failed"),
                context: .ui,
                level: .error
            )
        }
    }

    private func presentCoreSelector() {
        let picker = RetroRomCoreSelectViewController(action: .assignCoreForFile(item: item))
        let nav = UINavigationController(rootViewController: picker)
        present(nav, animated: true)
    }

    private func launchGame(with state: RetroRomGameStateItem) {
        let core = RetroRomCoreManager.shared.core(state.coreId)
            ?? RetroRomCoreManager.shared.getRunningCore(item)
        guard let core else {
            presentCoreSelector()
            return
        }
        let romItem = item
        dismiss(animated: true) {
            RetroArchX.playGame(romItem: romItem, core: core, initialState: state)
        }
    }
}

extension RetroRomCoverEditViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.canLoadObject(ofClass: UIImage.self) else {
            return
        }
        isSaving = true
        loadingIndicator.startAnimating()
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    RetroGoLogger.library.error("Failed to load picked photo: \(error.localizedDescription)")
                }
                guard let image = object as? UIImage else {
                    self.isSaving = false
                    self.loadingIndicator.stopAnimating()
                    AppToastManager.shared.toast(
                        Bundle.localizedString(forKey: "library_cover_save_failed"),
                        context: .ui,
                        level: .error
                    )
                    return
                }
                self.applyPickedImage(image)
            }
        }
    }
}
