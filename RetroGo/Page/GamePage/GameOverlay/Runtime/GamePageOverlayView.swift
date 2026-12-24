//
//  GamePageOverlayView.swift
//  RetroGo
//
//  Created by haharsw on 2026/3/15.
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

import SpriteKit
import ObjcHelper
import RACoordinator

final class GamePageOverlayView: SKView {
    private(set) var coreInfoItem: EmuCoreInfoItem
    private(set) var overlayScene: GamePageOverlayScene?
    /// Shown instead of the game controls while a layout is being edited.
    private(set) var editorScene: GameOverlayLayoutEditorScene?
    /// The game whose layout choice applies; nil uses the platform choice.
    let game: RetroRomFileItem?
    private(set) var layoutSession: GameOverlayLayoutSession
    private var hasEndedGame = false
    private(set) var usesCustomLayout = false {
        didSet {
            if usesCustomLayout { AnalyticsService.shared.mark(\.used_custom_overlay) }
        }
    }

    init(coreInfoItem: EmuCoreInfoItem, game: RetroRomFileItem?) {
        self.coreInfoItem = coreInfoItem
        self.game = game
        self.layoutSession = GameOverlayLayoutSession(core: coreInfoItem, game: game)
        super.init(frame: .zero)
        applyCoreMode(coreInfoItem)

        NotificationCenter.default.addObserver(self, selector: #selector(handleOverlayLayoutChanged(_:)), name: .overlayLayoutChanged, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateCoreInfoItem(_ coreInfoItem: EmuCoreInfoItem) {
        guard self.coreInfoItem.coreId != coreInfoItem.coreId else {
            return
        }
        self.coreInfoItem = coreInfoItem
        self.layoutSession = GameOverlayLayoutSession(core: coreInfoItem, game: game)
        applyCoreMode(coreInfoItem)
    }

    /// Re-reads which custom layout applies and shows it in place.
    func reloadCustomLayout() {
        guard !hasEndedGame else { return }
        if overlayScene?.isMahjongPanel != layoutSession.usesMahjongPanel {
            applyCoreMode(coreInfoItem)
            setNeedsLayout()
        } else if !layoutSession.usesMahjongPanel {
            let layout = layoutSession.resolvedLayout().item?.data
            usesCustomLayout = layout != nil && overlayScene != nil
            overlayScene?.applyLayoutData(layout)
        }
        GamePageViewController.instance?.configSession.refreshInputBindingProfile(apply: true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !hasEndedGame else { return }
        if let editorScene {
            if scene !== editorScene {
                presentScene(editorScene)
            }
            editorScene.updateLayout(for: size)
            return
        }
        if scene !== overlayScene {
            presentScene(overlayScene)
        }
        overlayScene?.updateLayout(for: size)
    }

    /// Retire callbacks now rather than waiting for UIKit to release the old page.
    func endGame() {
        guard !hasEndedGame else { return }
        hasEndedGame = true
        NotificationCenter.default.removeObserver(self)
        presentScene(nil)
        editorScene = nil
        overlayScene = nil
        isUserInteractionEnabled = false
        isPaused = true
    }

    /// Replaces the game controls with an editor of `layoutData`; nil when this core has no overlay.
    @discardableResult
    func beginEditing(layoutData: GameOverlayLayoutData) -> GameOverlayLayoutEditorScene? {
        guard overlayScene != nil, !layoutSession.usesMahjongPanel else { return nil }
        let config = GamePageOverlayConfig.loadOverlayConfig(coreInfoItem.overlayName)
        let editor = GameOverlayLayoutEditorScene(size: bounds.size, config: config,
                                                  supportsAnalog: overlaySupportsAnalog, layoutData: layoutData)
        editorScene = editor
        presentScene(editor)
        editor.updateLayout(for: bounds.size)
        return editor
    }

    /// Back to the game controls, showing `layoutData` (nil = the layout this game resolves to)
    func endEditing(showing layoutData: GameOverlayLayoutData?) {
        guard editorScene != nil else { return }
        editorScene = nil
        presentScene(overlayScene)
        overlayScene?.updateLayout(for: bounds.size)
        if let layoutData {
            usesCustomLayout = overlayScene != nil
            overlayScene?.applyLayoutData(layoutData)
        } else {
            reloadCustomLayout()
        }
        GamePageViewController.instance?.configSession.refreshInputBindingProfile(apply: true)
    }
}

extension GamePageOverlayView {
    /// Whether the on-screen stick sends analog values. A port set to a pad without
    /// sticks (the PS1 standard controller) ignores them, so the stick works as a D-pad.
    private var overlaySupportsAnalog: Bool {
        let portDevice = GamePageViewController.instance?.configSession.getPortDevice()
        return coreInfoItem.supportsAnalog && (portDevice?.analog ?? true)
    }

    @objc private func handleOverlayLayoutChanged(_ notification: Notification) {
        guard notification.object as? String == layoutSession.templateId, editorScene == nil else { return }
        reloadCustomLayout()
    }

    private func applyCoreMode(_ coreInfoItem: EmuCoreInfoItem) {
        if coreInfoItem.coreId != "dosbox-pure" {
            allowsTransparency = true
            backgroundColor = .clear
            ignoresSiblingOrder = true
            isMultipleTouchEnabled = true
            isUserInteractionEnabled = true
            isHidden = false
            isPaused = false

            let mahjong = layoutSession.usesMahjongPanel
            let overlayConfig = GamePageOverlayConfig.loadOverlayConfig(mahjong ? "mame-mahjong" : coreInfoItem.overlayName)
            let layoutData = mahjong ? nil : layoutSession.resolvedLayout().item?.data
            let scene = GamePageOverlayScene(size: .zero, config: overlayConfig, supportsAnalog: overlaySupportsAnalog,
                                             layoutData: layoutData)
            overlayScene = scene
            usesCustomLayout = layoutData != nil
        } else {
            usesCustomLayout = false
            isHidden = true
            isUserInteractionEnabled = false
            isPaused = true
            overlayScene = nil
            if scene != nil {
                presentScene(nil)
            }
        }
    }
}

#if DEBUG
extension GamePageOverlayView {
    /// Computes the bounding rect in `self`'s coordinate space covering all currently
    /// visible on-screen controls, expanded by `padding` and clamped to `bounds`.
    /// Traverses the node hierarchy explicitly so hidden subtrees (e.g. hidden buttons
    /// inside `overlayCollapseSupportNode` or inactive d-pad/stick nodes) are excluded.
    func debugControlsCaptureFrame(padding: CGFloat = 16) -> CGRect {
        guard let scene = overlayScene else { return bounds }

        var unionSceneRect = CGRect.null

        func collectVisibleRects(under container: SKNode) {
            for node in container.children {
                guard !node.isHidden, node.alpha > 0.01 else { continue }

                let localFrame = node.frame
                if !localFrame.isNull, localFrame.width > 0, localFrame.height > 0 {
                    let corners = [
                        CGPoint(x: localFrame.minX, y: localFrame.minY),
                        CGPoint(x: localFrame.maxX, y: localFrame.minY),
                        CGPoint(x: localFrame.minX, y: localFrame.maxY),
                        CGPoint(x: localFrame.maxX, y: localFrame.maxY)
                    ].map { scene.convert($0, from: container) }

                    let minX = corners.map(\.x).min() ?? 0
                    let maxX = corners.map(\.x).max() ?? 0
                    let minY = corners.map(\.y).min() ?? 0
                    let maxY = corners.map(\.y).max() ?? 0
                    let sceneRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                    if sceneRect.width > 0, sceneRect.height > 0 {
                        unionSceneRect = unionSceneRect.isNull ? sceneRect : unionSceneRect.union(sceneRect)
                    }
                }

                if !node.children.isEmpty {
                    collectVisibleRects(under: node)
                }
            }
        }

        collectVisibleRects(under: scene)
        guard !unionSceneRect.isNull else { return bounds }

        let topLeft = convert(CGPoint(x: unionSceneRect.minX, y: unionSceneRect.maxY), from: scene)
        let bottomRight = convert(CGPoint(x: unionSceneRect.maxX, y: unionSceneRect.minY), from: scene)
        let viewRect = CGRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(bottomRight.x - topLeft.x),
            height: abs(bottomRight.y - topLeft.y)
        )
        let padded = viewRect.insetBy(dx: -padding, dy: -padding).intersection(bounds)
        return padded.isNull || padded.isEmpty ? bounds : padded
    }
}
#endif
