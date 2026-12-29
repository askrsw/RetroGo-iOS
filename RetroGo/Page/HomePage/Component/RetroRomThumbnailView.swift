//
//  RetroRomThumbnailView.swift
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

import UIKit
import Combine
import Kingfisher

/// Shared by the icon grid and all list rows, including outline and recent items.
final class RetroRomThumbnailView: UIImageView {
    // Show a recent result immediately on a rapid scroll back, then revalidate it.
    // Observe the item even while it is off screen so a new snapshot invalidates the preview.
    private final class Preview {
        let image: UIImage
        let priority: IconDisplayPriority
        let observation: NSKeyValueObservation

        init(image: UIImage, priority: IconDisplayPriority, file: RetroRomFileItem,
             cache: NSCache<RetroRomFileItem, Preview>) {
            self.image = image
            self.priority = priority
            observation = file.observe(\.pulseImage, options: [.new]) { [weak cache] file, _ in
                cache?.removeObject(forKey: file)
            }
        }
    }

    private static let previews: NSCache<RetroRomFileItem, Preview> = {
        let cache = NSCache<RetroRomFileItem, Preview>()
        cache.totalCostLimit = 16 * 1024 * 1024
        cache.countLimit = 64
        return cache
    }()

    static func clearPreviews() {
        previews.removeAllObjects()
    }

    static func clearPreview(for file: RetroRomFileItem) {
        previews.removeObject(forKey: file)
    }

    /// When true, omits the thumbnail's own corner radius and border so an outer card container can clip it cleanly.
    var suppressesArtworkBorder: Bool = false
    /// When true, resolves icon priority from Recents display preferences instead of the item's parent folder.
    var useRecentsDisplayConfig: Bool = false

    private let placeholderView = UIImageView(image: UIImage(systemName: "gamecontroller.fill"))
    private weak var item: RetroRomBaseItem?
    private var imageTask: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()
    private var renderedSize: CGSize = .zero
    private var needsRefreshOnWindow = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        placeholderView.tintColor = .tertiaryLabel
        placeholderView.contentMode = .scaleAspectFit
        placeholderView.isHidden = true
        addSubview(placeholderView)
        layer.borderColor = UIColor.gray.withAlphaComponent(0.5).cgColor
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) {
            (view: RetroRomThumbnailView, _) in
            view.refreshFolder()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        imageTask?.cancel()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil, let file = item as? RetroRomFileItem, !file.isSample,
           file.coverInfo?.hasMatch != true, file.coverInfo?.customFileName == nil,
           file.coverInfo?.preferSnapshotOnly != true {
            needsRefreshOnWindow = true
        }
        if window != nil, needsRefreshOnWindow {
            needsRefreshOnWindow = false
            refresh()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholderView.bounds.size = CGSize(width: bounds.width * 0.64, height: bounds.height * 0.64)
        placeholderView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        if bounds.size != renderedSize { refreshFolder() }
    }

    private var remoteItem: RemoteFileItem?

    // Remote rows have no owning local folder snapshot. Retain the visible model
    // so pulses from the shared cover editor reach this thumbnail.
    private var remoteGame: RetroRomFileItem?

    func bindRemote(_ entry: RemoteFileItem, volume: Bool, game: RetroRomFileItem?) {
        if let game {
            bind(game)
            remoteGame = game
            return
        }
        bind(nil)
        if volume {
            image = UIImage(systemName: "externaldrive.fill")
            tintColor = .label
        } else {
            remoteItem = entry
            setArtworkStyle(false)
            refreshFolder()
        }
    }

    func bindNetworkEntry() {
        bind(nil)
        contentMode = .scaleAspectFit
        let config = UIImage.SymbolConfiguration(pointSize: 64, weight: .regular)
        image = UIImage(systemName: "externaldrive.fill.badge.wifi", withConfiguration: config)?
            .withRenderingMode(.alwaysTemplate)
    }

    func bind(_ newItem: RetroRomBaseItem?) {
        guard item !== newItem || newItem == nil else { return }
        cancelLoad()
        subscriptions.removeAll()
        remoteItem = nil
        remoteGame = nil
        item = newItem
        image = nil
        setArtworkStyle(false)
        guard let newItem else { return }

        newItem.publisher(for: \.pulseImage, options: [.new])
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)

        if let file = newItem as? RetroRomFileItem {
            if file.isSample {
                NotificationCenter.default.publisher(for: .gameCoverCacheDidClear)
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.refresh() }
                    .store(in: &subscriptions)
                refresh()
                return
            }
            let preferences = RetroRomLibraryDisplayPreferences.shared
            let priority = effectivePriority(for: file)
            if let preview = Self.previews.object(forKey: file), preview.priority == priority {
                image = preview.image
                setArtworkStyle(true)
            }
            preferences.$iconPriority
                .removeDuplicates()
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &subscriptions)

            if useRecentsDisplayConfig {
                preferences.$recentsConfig
                    .map(\.?.iconPriority)
                    .removeDuplicates()
                    .dropFirst()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.refresh() }
                    .store(in: &subscriptions)
            } else {
                file.parentFolderItem?.$displayConfig
                    .map(\.?.iconPriority)
                    .removeDuplicates()
                    .dropFirst()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.refresh() }
                    .store(in: &subscriptions)
            }

            NotificationCenter.default.publisher(for: .gameCoverCacheDidClear)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self else { return }
                    self.cancelLoad()
                    self.image = nil
                    self.setArtworkStyle(false)
                    if self.window != nil {
                        self.needsRefreshOnWindow = false
                        self.refresh()
                    } else {
                        self.needsRefreshOnWindow = true
                    }
                }
                .store(in: &subscriptions)

            // The first visible rows can be configured before the initial ODR install finishes.
            let ready = OnDemandResourceLoader.shared.publisher(for: \.rdbReady, options: [.new])
                .filter { $0 }.map { _ in () }
            NotificationCenter.default.publisher(for: .activeLanguagePackDidChange)
                .map { _ in () }
                .merge(with: ready)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self, let file = self.item as? RetroRomFileItem,
                          file.coverInfo?.hasMatch != true else { return }
                    self.refresh()
                }
                .store(in: &subscriptions)
        }
        refresh()
    }

    private func cancelLoad() {
        imageTask?.cancel()
        imageTask = nil
        kf.cancelDownloadTask()
    }

    private func effectivePriority(for file: RetroRomFileItem) -> IconDisplayPriority {
        let preferences = RetroRomLibraryDisplayPreferences.shared
        return useRecentsDisplayConfig
            ? preferences.effectiveRecentsIconPriority()
            : preferences.effectiveIconPriority(for: file.parentFolderItem)
    }

    private func refresh() {
        guard let file = item as? RetroRomFileItem else {
            refreshFolder()
            return
        }
        cancelLoad()
        if file.isSample {
            image = nil
            setArtworkStyle(false)
            guard window != nil else {
                needsRefreshOnWindow = true
                return
            }
            imageTask = Task { [weak self] in
                let (image, _) = await SampleLibrary.shared.image(for: file)
                guard !Task.isCancelled, let self, self.item === file else { return }
                self.image = image
                self.setArtworkStyle(image != nil)
            }
            return
        }
        let key = file.key
        let priority = effectivePriority(for: file)
        imageTask = RetroRomCoverResolver.shared.resolveImage(
            for: file, into: self, keepCurrentImage: image != nil, priorityOverride: priority
        ) { [weak self] image in
            guard let self, self.item?.key == key else { return }
            self.setArtworkStyle(image != nil)
            if let image, let cgImage = image.cgImage {
                let preview = Preview(image: image, priority: priority, file: file, cache: Self.previews)
                Self.previews.setObject(preview, forKey: file, cost: cgImage.bytesPerRow * cgImage.height)
            } else {
                Self.previews.removeObject(forKey: file)
            }
        }
    }

    private func refreshFolder() {
        let folder = item as? RetroRomFolderItem
        guard folder != nil || remoteItem?.directory == true else { return }
        renderedSize = bounds.size
        image = RetroRomFolderIconRenderer.image(symbolName: folder?.displayConfig?.folderSymbolName,
                                                size: bounds.size, traits: traitCollection)
    }

    private func setArtworkStyle(_ hasArtwork: Bool) {
        contentMode = hasArtwork ? .scaleAspectFill : .scaleAspectFit
        let isFile = item is RetroRomFileItem || remoteItem?.directory == false
        placeholderView.isHidden = !isFile || hasArtwork
        backgroundColor = placeholderView.isHidden ? .clear : .secondarySystemGroupedBackground
        layer.cornerRadius = (isFile && !suppressesArtworkBorder) ? 6 : 0
        layer.borderWidth = (isFile && !suppressesArtworkBorder) ? 0.5 : 0
    }
}
