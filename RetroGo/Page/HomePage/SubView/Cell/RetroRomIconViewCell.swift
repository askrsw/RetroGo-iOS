//
//  RetroRomIconViewCell.swift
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
import Combine
import YYText
import ObjcHelper
import RACoordinator

class RetroRomBaseIconViewCell: UICollectionViewCell {
    static let titleHeight: CGFloat = 40

    let imageView = RetroRomThumbnailView(frame: .zero)
    let imageViewHost = UIView(frame: .zero)
    fileprivate let titleLabel = TopAlignedLabel(frame: .zero)
    let infoLabel = UILabel(frame: .zero)

    private(set) var titleAttributes: [NSAttributedString.Key: Any]

    var useRecentsDisplayConfig: Bool {
        get { imageView.useRecentsDisplayConfig }
        set { imageView.useRecentsDisplayConfig = newValue }
    }

    var item: RetroRomBaseItem? {
        didSet {
            oldValue?.removeObserver(self, forKeyPath: "pulseText")

            item?.addObserver(self, forKeyPath: "pulseText", context: nil)

            imageView.bind(item)

            updateTitleLabel()
            updateInfoLabel()
        }
    }

    override init(frame: CGRect) {
        let paragraphStyle = NSParagraphStyle.default.mutableCopy() as! NSMutableParagraphStyle
        paragraphStyle.alignment = .center
        paragraphStyle.lineBreakMode = .byTruncatingTail
        self.titleAttributes = [
            .font: UIFont.systemFont(ofSize: UIFont.labelFontSize - 3),
            .foregroundColor: UIColor.label,
            .paragraphStyle: paragraphStyle,
        ]
        super.init(frame: frame)
        configUI()
        extensionObserver = RetroRomLibraryDisplayPreferences.shared.$showExtensions
            .dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateTitleLabel()
                self?.setNeedsLayout()
            }
    }

    private var extensionObserver: AnyCancellable?

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        item?.removeObserver(self, forKeyPath: "pulseText")
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == "pulseText" {
            updateTitleLabel()
            updateInfoLabel()
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        imageViewHost.frame = CGRect(x: 0, y: 0, width: width, height: height - Self.titleHeight)
        imageView.frame = imageViewHost.bounds

        if infoLabel.text != nil {
            titleLabel.numberOfLines = 1
            titleLabel.sizeToFit()
            titleLabel.frame = CGRect(x: 0, y: imageViewHost.maxY + 5, width: width, height: titleLabel.height)
            infoLabel.frame = CGRect(x: 0, y: titleLabel.maxY + 5, width: width, height: self.height - titleLabel.maxY - 5)
        } else {
            titleLabel.numberOfLines = 2

            let titleHeight = self.height - 5 - imageViewHost.maxY
            titleLabel.frame = CGRect(x: 0, y: imageViewHost.maxY + 5, width: width, height: titleHeight)
            infoLabel.frame = .zero
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        item = nil
    }

    func updateTitleLabel() {
        if let title = item?.libraryTitle {
            titleLabel.attributedText = NSAttributedString(string: title, attributes: titleAttributes)
        } else {
            titleLabel.attributedText = nil
        }
    }

    func updateInfoLabel() {
        guard let item = item else {
            infoLabel.text = nil
            return
        }

        if item.isSample {
            infoLabel.text = item.parent == "root" ? Bundle.localizedString(forKey: "sample_badge") : nil
            setNeedsLayout()
            return
        }
        switch RetroRomFolderPageState.shared.sortType {
            case .fileNameAsc, .fileNameDesc:
                infoLabel.text = nil
            case .addDateAsc, .addDateDesc:
                infoLabel.text = item.createAtSimpleString
            case .lastPlay:
                if let file = item as? RetroRomFileItem {
                    if file.lastPlayAt != nil {
                        infoLabel.text = file.lastPlayAtSimpleString
                    } else {
                        infoLabel.text = nil
                    }
                } else {
                    infoLabel.text = nil
                }
            case .playTime:
                if let file = item as? RetroRomFileItem {
                    if file.playTime > 0 {
                        infoLabel.text = file.playTimeString
                    } else {
                        infoLabel.text = nil
                    }
                } else {
                    infoLabel.text = nil
                }
        }

        if infoLabel.text != nil {
            titleLabel.numberOfLines = 1
            titleLabel.sizeToFit()
            titleLabel.frame = CGRect(x: 0, y: imageViewHost.maxY + 5, width: width, height: titleLabel.height)
            infoLabel.frame = CGRect(x: 0, y: titleLabel.maxY + 5, width: width, height: self.height - titleLabel.maxY - 5)
        } else {
            titleLabel.numberOfLines = 2
            titleLabel.sizeToFit()

            let titleHeight = titleLabel.height // self.height - 5 - imageViewHost.maxY
            titleLabel.frame = CGRect(x: 0, y: imageViewHost.maxY + 5, width: width, height: titleHeight)
            infoLabel.frame = .zero
        }
    }

}

extension RetroRomBaseIconViewCell {
    private func configUI() {
        contentView.addSubview(imageViewHost)

        imageViewHost.addSubview(imageView)

        titleLabel.numberOfLines = 2
        titleLabel.textAlignment = .center
        titleLabel.contentMode = .top
        contentView.addSubview(titleLabel)

        infoLabel.textAlignment = .center
        infoLabel.numberOfLines = 1
        infoLabel.font = UIFont.systemFont(ofSize: UIFont.smallSystemFontSize)
        infoLabel.textColor = UIColor(hex: 0x999999, alpha: 1.0)
        contentView.addSubview(infoLabel)
    }
}

final class RemoteIconCell: RetroRomBaseIconViewCell {
    private let mark = UIImageView()
    private let cacheBadge = UIImageView()
    private var entry: RemoteFileItem?

    func configure(_ entry: RemoteFileItem, game: RetroRomFileItem?, selected: Bool?) {
        self.entry = entry
        imageView.bindRemote(entry, volume: false, game: game)
        updateTitleLabel()
        updateInfoLabel()
        if mark.superview == nil { contentView.addSubview(mark) }
        mark.image = selected.flatMap { UIImage(systemName: $0 ? "checkmark.circle.fill" : "circle") }
        mark.backgroundColor = .systemBackground
        mark.layer.cornerRadius = 12
        mark.isHidden = selected == nil
        if cacheBadge.superview == nil { contentView.addSubview(cacheBadge) }
        cacheBadge.isHidden = !entry.downloading && entry.cached == nil
        cacheBadge.backgroundColor = .systemBackground
        cacheBadge.layer.cornerRadius = 10
        if entry.downloading {
            cacheBadge.image = UIImage(systemName: "arrow.down.circle.fill")
            cacheBadge.tintColor = .systemOrange
        } else if let cached = entry.cached {
            cacheBadge.image = UIImage(systemName: cached.retained ? "pin.circle.fill" : "checkmark.circle.fill")
            cacheBadge.tintColor = cached.retained ? .systemBlue : .systemGreen
        }
        infoLabel.accessibilityLabel = entry.sizeLabel
        accessibilityTraits = selected == true ? [.button, .selected] : .button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        mark.frame = CGRect(x: imageViewHost.frame.maxX - 26, y: imageViewHost.frame.maxY - 26, width: 24, height: 24)
        cacheBadge.frame = CGRect(x: imageViewHost.frame.minX + 3, y: imageViewHost.frame.minY + 3, width: 20, height: 20)
    }

    override func updateTitleLabel() {
        titleLabel.attributedText = entry.map { NSAttributedString(string: $0.name, attributes: titleAttributes) }
    }

    override func updateInfoLabel() {
        infoLabel.text = entry?.dateSubtitle ?? entry.flatMap { $0.directory ? nil : ByteCountFormatter.string(fromByteCount: $0.displaySize ?? $0.size, countStyle: .file) }
        setNeedsLayout()
    }
}

final class RetroRomNetworkIconViewCell: RetroRomBaseIconViewCell {
    static let reuseIdentifier = "RetroRomNetworkIconViewCell"

    func configure() {
        item = nil
        imageView.bindNetworkEntry()
        updateTitleLabel()
        updateInfoLabel()
    }

    override func updateTitleLabel() {
        titleLabel.attributedText = NSAttributedString(string: LibraryNetworkEntry.title, attributes: titleAttributes)
    }

    override func updateInfoLabel() {
        infoLabel.text = LibraryNetworkEntry.compactSubtitle
        setNeedsLayout()
    }
}

extension RemoteGameCacheBadgeState {
    var iconBadgeSymbolName: String? {
        switch self {
        case .none:     return nil
        case .pinned:   return "pin.circle.fill"
        case .cached:   return "checkmark.circle.fill"
        case .uncached: return "arrow.down.circle.fill"
        }
    }

    var iconBadgeTintColor: UIColor? {
        switch self {
        case .none:     return nil
        case .pinned:   return .systemBlue
        case .cached:   return .systemGreen
        case .uncached: return .secondaryLabel
        }
    }

    var listAccessorySymbolName: String? {
        switch self {
        case .none:     return nil
        case .pinned:   return "pin.fill"
        case .cached:   return "checkmark.circle.fill"
        case .uncached: return "arrow.down.circle"
        }
    }

    var listAccessoryTintColor: UIColor? {
        switch self {
        case .none:     return nil
        case .pinned:   return .systemBlue
        case .cached:   return .systemGreen
        case .uncached: return .secondaryLabel
        }
    }

    var accessibilityLabel: String? {
        switch self {
        case .none:     return nil
        case .pinned:   return Bundle.localizedString(forKey: "smb_pinned")
        case .cached:   return Bundle.localizedString(forKey: "smb_dataStatusCached")
        case .uncached: return Bundle.localizedString(forKey: "smb_dataStatusUncached")
        }
    }

    func applyToIconBadge(_ imageView: UIImageView) {
        guard let symbolName = iconBadgeSymbolName, let tintColor = iconBadgeTintColor else {
            imageView.isHidden = true
            imageView.image = nil
            imageView.accessibilityLabel = nil
            return
        }
        imageView.image = UIImage(systemName: symbolName)
        imageView.tintColor = tintColor
        imageView.accessibilityLabel = accessibilityLabel
        imageView.isHidden = false
    }
}

final class RetroRomFileIconViewCell: RetroRomBaseIconViewCell {
    var firstTag: RetroRomFileTag?
    private let remoteBadgeView = UIImageView()

    var remoteBadgeState: RemoteGameCacheBadgeState = .none {
        didSet {
            remoteBadgeState.applyToIconBadge(remoteBadgeView)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        remoteBadgeView.backgroundColor = .systemBackground
        remoteBadgeView.layer.cornerRadius = 10
        remoteBadgeView.clipsToBounds = true
        remoteBadgeView.contentMode = .scaleAspectFit
        remoteBadgeView.isUserInteractionEnabled = false
        remoteBadgeView.isHidden = true
        contentView.addSubview(remoteBadgeView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        remoteBadgeView.frame = CGRect(x: imageViewHost.frame.minX + 3, y: imageViewHost.frame.minY + 3, width: 20, height: 20)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        remoteBadgeState = .none
        if wrappedItem != nil { wrappedItem = nil }
    }

    var wrappedItem: RetroRomFileItemWrapper? {
        didSet {
            self.firstTag = wrappedItem?.tag
            super.item    = wrappedItem?.item
        }
    }

    override func updateTitleLabel() {
        guard let item = item as? RetroRomFileItem else {
            return super.updateTitleLabel()
        }

        let attributedTitle = NSAttributedString(string: item.libraryTitle, attributes: titleAttributes)

        let tagIdArray = item.tagIdArray
        var tags = RetroRomFileManager.shared.fileTags(in: tagIdArray)
        if tags.count == 0 {
            titleLabel.attributedText = attributedTitle
        } else {
            if let tag = firstTag {
                if let index = tags.firstIndex(where: { $0.id == tag.id }) {
                    tags.remove(at: index)
                    tags.insert(tag, at: 0)
                }
            }
            let font = UIFont.systemFont(ofSize: UIFont.labelFontSize - 3)
            let attributedTags = RetroRomFileTag.makeAttributedTagText(tags, attributes: titleAttributes, refFont: font)
            let attributedString = NSMutableAttributedString(attributedString: attributedTags)
            attributedString.append(attributedTitle)
            titleLabel.attributedText = attributedString
        }
    }
}

final class RetroRomFolderIconViewCell: RetroRomBaseIconViewCell {

}

/// Large-card icon cell used for game files when `GridColumnDensity` is `.large`.
final class RetroRomLargeCardIconViewCell: UICollectionViewCell {
    static let reuseIdentifier = "RetroRomLargeCardIconViewCell"
    static let infoAreaHeight: CGFloat = 60

    private let cardView = UIView(frame: .zero)
    private let imageView = RetroRomThumbnailView(frame: .zero)
    private let remoteBadgeView = UIImageView(frame: .zero)
    private let titleLabel = UILabel(frame: .zero)
    private let subtitleLabel = UILabel(frame: .zero)

    var remoteBadgeState: RemoteGameCacheBadgeState = .none {
        didSet {
            remoteBadgeState.applyToIconBadge(remoteBadgeView)
        }
    }

    var useRecentsDisplayConfig: Bool {
        get { imageView.useRecentsDisplayConfig }
        set { imageView.useRecentsDisplayConfig = newValue }
    }

    var item: RetroRomBaseItem? {
        didSet {
            oldValue?.removeObserver(self, forKeyPath: "pulseText")
            item?.addObserver(self, forKeyPath: "pulseText", context: nil)

            imageView.bind(item)
            updateTitleLabel()
            updateInfoLabel()
        }
    }

    var wrappedItem: RetroRomFileItemWrapper? {
        didSet {
            item = wrappedItem?.item
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureUI()
        extensionObserver = RetroRomLibraryDisplayPreferences.shared.$showExtensions
            .dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateTitleLabel()
                self?.setNeedsLayout()
            }
    }

    private var extensionObserver: AnyCancellable?

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        item?.removeObserver(self, forKeyPath: "pulseText")
    }

    override func observeValue(forKeyPath keyPath: String?,
                               of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        if keyPath == "pulseText" {
            updateTitleLabel()
            updateInfoLabel()
        } else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        remoteBadgeState = .none
        if wrappedItem != nil {
            wrappedItem = nil
        } else {
            item = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        cardView.frame = contentView.bounds

        let cardWidth = cardView.bounds.width
        let cardHeight = cardView.bounds.height
        let imageHeight = max(0, cardHeight - Self.infoAreaHeight)
        imageView.frame = CGRect(x: 0, y: 0, width: cardWidth, height: imageHeight)
        remoteBadgeView.frame = CGRect(x: 8, y: 8, width: 20, height: 20)

        let horizontalPadding: CGFloat = 10
        let contentWidth = max(0, cardWidth - horizontalPadding * 2)
        let titleHeight: CGFloat = 20
        let subtitleHeight: CGFloat = 16
        let topPadding: CGFloat = 10
        let lineSpacing: CGFloat = 4

        titleLabel.frame = CGRect(
            x: horizontalPadding,
            y: imageHeight + topPadding,
            width: contentWidth,
            height: titleHeight
        )
        subtitleLabel.frame = CGRect(
            x: horizontalPadding,
            y: titleLabel.frame.maxY + lineSpacing,
            width: contentWidth,
            height: subtitleHeight
        )
    }

    func updateTitleLabel() {
        titleLabel.text = item?.libraryTitle
    }

    func updateInfoLabel() {
        guard let item = item else {
            subtitleLabel.text = nil
            return
        }
        subtitleLabel.text = RetroRomItemSubtitleFormatter.subtitle(
            for: item,
            useRecentsDisplayConfig: useRecentsDisplayConfig
        )
    }

    private func configureUI() {
        cardView.backgroundColor = .secondarySystemGroupedBackground
        cardView.layer.cornerRadius = 12
        cardView.layer.cornerCurve = .continuous
        cardView.clipsToBounds = true
        cardView.layer.borderWidth = 0.5
        cardView.layer.borderColor = UIColor.separator.cgColor
        contentView.addSubview(cardView)

        imageView.suppressesArtworkBorder = true
        cardView.addSubview(imageView)

        remoteBadgeView.backgroundColor = .systemBackground
        remoteBadgeView.layer.cornerRadius = 10
        remoteBadgeView.clipsToBounds = true
        remoteBadgeView.contentMode = .scaleAspectFit
        remoteBadgeView.isUserInteractionEnabled = false
        remoteBadgeView.isHidden = true
        cardView.addSubview(remoteBadgeView)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textAlignment = .left
        cardView.addSubview(titleLabel)

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.textAlignment = .left
        cardView.addSubview(subtitleLabel)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (cell: RetroRomLargeCardIconViewCell, _) in
            cell.cardView.layer.borderColor = UIColor.separator.cgColor
        }
    }
}

fileprivate final class TopAlignedLabel: UILabel {
    override func drawText(in rect: CGRect) {
        if let attributedText = attributedText, numberOfLines == 2 {
            let size = attributedText.size()
            if size.width < rect.width {
                super.drawText(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: size.height))
            } else {
                super.drawText(in: rect)
            }
        } else {
            super.drawText(in: rect)
        }
    }
}

/// Shared subtitle formatter for list cells and large-card icon cells.
@MainActor
enum RetroRomItemSubtitleFormatter {

    static func subtitle(for item: RetroRomBaseItem, useRecentsDisplayConfig: Bool) -> String? {
        if let file = item as? RetroRomFileItem {
            return fileSubtitle(for: file, useRecentsDisplayConfig: useRecentsDisplayConfig)
        }
        if let folder = item as? RetroRomFolderItem {
            return folderSubtitle(for: folder)
        }
        return nil
    }

    private static func fileSubtitle(for file: RetroRomFileItem, useRecentsDisplayConfig: Bool) -> String? {
        if file.isSample {
            let coreName = SampleLibrary.shared.coreName(for: file)
            return joinParts([coreName, file.fileSizeString])
        }
        let coreName = RetroRomCoreManager.shared.getRunningCore(file)?.coreName
        let detail: String?

        if useRecentsDisplayConfig {
            detail = file.lastPlayAt.map(formatRecentsLastPlayDate)
        } else {
            switch RetroRomFolderPageState.shared.sortType {
            case .fileNameAsc, .fileNameDesc:
                detail = file.fileSizeString
            case .lastPlay:
                detail = file.lastPlayAt.map(formatLibraryLastPlayDate)
                    ?? Bundle.localizedString(forKey: "library_never_played")
            case .addDateAsc, .addDateDesc:
                detail = formatLocalizedDate(file.createAt)
            case .playTime:
                detail = file.playTime > 0
                    ? file.playTimeString
                    : Bundle.localizedString(forKey: "library_never_played")
            }
        }

        return joinParts([coreName, detail])
    }

    private static func folderSubtitle(for folder: RetroRomFolderItem) -> String? {
        let count = folder.subFolderKeys.count + folder.subFileKeys.count
        let countText: String
        if count == 1 {
            countText = Bundle.localizedString(forKey: "library_folder_item_count_one")
        } else {
            countText = String(format: Bundle.localizedString(forKey: "library_folder_item_count_other"), count)
        }

        if folder.isSample {
            if folder.parent == "root" {
                return joinParts([Bundle.localizedString(forKey: "sample_badge"), countText])
            }
            return countText
        }
        if let coreId = folder.preferCore, !coreId.isEmpty,
           let coreName = RetroRomCoreManager.shared.core(coreId)?.coreName, !coreName.isEmpty {
            return joinParts([coreName, countText])
        }
        return joinParts([countText, formatLocalizedDate(folder.createAt)])
    }

    private static func joinParts(_ parts: [String?]) -> String? {
        let filtered = parts.compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return filtered.isEmpty ? nil : filtered.joined(separator: " · ")
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let chineseDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func formatRecentsLastPlayDate(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) || calendar.isDateInYesterday(date) {
            return timeFormatter.string(from: date)
        }
        return formatLocalizedDate(date)
    }

    static func formatLibraryLastPlayDate(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return timeFormatter.string(from: date)
        }
        if calendar.isDateInYesterday(date) {
            return Bundle.localizedString(forKey: "homepage_yesterday")
        }
        return formatLocalizedDate(date)
    }

    static func formatLocalizedDate(_ date: Date) -> String {
        let lang = Bundle.currentLanguage()
        if lang.hasPrefix("zh") {
            return chineseDateFormatter.string(from: date)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: lang.isEmpty ? Locale.current.identifier : lang)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
