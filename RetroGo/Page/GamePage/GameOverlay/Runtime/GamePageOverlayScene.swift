//
//  GamePageOverlayScene.swift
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
import RACoordinator

protocol GameOverlayElementLayout: SKNode {
    var element: GamePageOverlayElement { get }
    func updateRect(_ rect: CGRect, shouldUpdatePosition: Bool) -> CGPoint
}

typealias GameOverlayButtonDigitalChanged = (RetroArchJoypadCode, Bool) -> Void
typealias GameOverlayDirectionAnalogChanged = (CGFloat, CGFloat) -> Void
typealias GameOverlaySwitchHandler = (GameOverlayDpadStickSwitch.`Type`) -> Void
typealias GameOverlayFastStateChanged = (Bool) -> Void

final class GamePageOverlayScene: SKScene, GameOverlaySceneLayouting {
    /// The overlay JSON; `config` adds the combos of the custom layout.
    private let baseConfig: GamePageOverlayConfig
    var isMahjongPanel: Bool { baseConfig.platformId == "mame-mahjong" }
    private var mahjongViewport = CGRect.zero
    private var config: GamePageOverlayConfig
    private let supportsAnalog: Bool
    private let theme: GameOverlayTheme

    var overlayLayoutResolver: GameOverlayLayoutResolver
    var usePolarLayout = true
    var hidesPCEExtraButtons = false {
        didSet {
            if hidesPCEExtraButtons != oldValue { applyNodeVisibility() }
        }
    }

    private var dpad: GameOverlayDirectionPad?
    private var stick: GameOverlayThumbStick?
    private var directionalControl: GameOverlayDirectionalControl?
    private var overlayCollapseButton: GameOverlayCollapseButton?
    private var actionButtons: [GameOverlayActionButton] = [] {
        didSet { turboButtons.set(actionButtons) }
    }
    /// What the emulator frame callback updates; it runs on the game logic thread with the thread runner.
    private let turboButtons = GameOverlayLockedValue<[GameOverlayActionButton]>([])
    private let inputMixer = GameOverlayInputMixer()
    private(set) lazy var macroPlayer = GameOverlayMacroPlayer(mixer: inputMixer)
    private let hapticHandler: GameOverlayHapticHandler = { GameHapticEngine.shared.impact() }
    private var fastButton: GameOverLayFastButton?
    private var n64CButton: GameOverlayN64CButton?
    private var ndsLayoutButton: GameOverlayNDSLayoutButton?
    private var emuFrameActionToken: String?

    private struct CollapseVisualState {
        var position: CGPoint
        let xScale: CGFloat
        let yScale: CGFloat
        let alpha: CGFloat
    }

    private lazy var overlayCollapseSupportNode = SKNode()
    private var overlayCollapsed: Bool?
    private var collapseVisualStates: [ObjectIdentifier: CollapseVisualState] = [:]
    private var isAnimatingCollapse = false

    init(size: CGSize, config: GamePageOverlayConfig, supportsAnalog: Bool, layoutData: GameOverlayLayoutData? = nil,
         theme: GameOverlayTheme = .default) {
        self.baseConfig = config
        self.config = config.withCombos(from: layoutData)
        self.supportsAnalog = supportsAnalog
        self.theme = theme
        self.overlayLayoutResolver = GameOverlayLayoutResolver(config: self.config)
        self.overlayLayoutResolver.layoutData = layoutData
        super.init(size: size)
        backgroundColor = .clear
        scaleMode = .resizeFill
        anchorPoint = .zero

        updateOverlayLayout(for: size)
        buildNodes()
        applyNodeVisibility()
        updateEmuFrameCallbackRegistration()

        NotificationCenter.default.addObserver(self, selector: #selector(cancelMacros), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelMacros), name: .overlayMacroCancel, object: nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTurboTapLatchChanged),
            name: .overlayTurboTapLatchChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTurboSpeedChanged),
            name: .overlayTurboSpeedChanged,
            object: nil
        )
    }

    deinit {
        if let emuFrameActionToken {
            RetroArchX.shared().removeEmuPrevFrameAction(forToken: emuFrameActionToken)
        }
        NotificationCenter.default.removeObserver(self)
    }

    @objc func cancelMacros() {
        macroPlayer.cancel()
        if isMahjongPanel {
            actionButtons.forEach { $0.cancelActiveInput() }
            RetroArchX.shared().cancelMahjongKeys()
        }
    }

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        if emuFrameActionToken == nil { updateEmuFrameCallbackRegistration() }
    }

    override func willMove(from view: SKView) {
        macroPlayer.cancel()
        actionButtons.forEach { $0.cancelActiveInput() }
        if isMahjongPanel { RetroArchX.shared().cancelMahjongKeys() }
        inputMixer.reset()
        if let emuFrameActionToken {
            RetroArchX.shared().removeEmuPrevFrameAction(forToken: emuFrameActionToken)
            self.emuFrameActionToken = nil
        }
        super.willMove(from: view)
    }

    @objc private func handleTurboTapLatchChanged() {
        let enabled = turboTapLatchEnabled
        actionButtons.forEach { $0.setAutoKeepTurbo($0.isTurboSupported && enabled) }
    }

    @objc private func handleTurboSpeedChanged() {
        let speed = currentTurboSpeed
        actionButtons.forEach { $0.setTurboTiming(period: speed.period, duty: speed.duty) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateLayout(for size: CGSize) {
        let wasPortrait = overlayLayoutResolver.mode == .portrait
        updateOverlayLayout(for: size)
        // Each orientation has its own custom layout, so what is hidden may change.
        if wasPortrait != (overlayLayoutResolver.mode == .portrait) {
            if isMahjongPanel { cancelMacros() }
            applyNodeVisibility()
        }
        layoutNodes()
    }

    /// Switches to another custom layout (nil = built-in) in place; only the combos that changed are rebuilt.
    func applyLayoutData(_ layoutData: GameOverlayLayoutData?) {
        guard overlayLayoutResolver.layoutData != layoutData || !(layoutData?.macros?.isEmpty ?? true) else { return }
        macroPlayer.cancel()
        overlayLayoutResolver.layoutData = layoutData
        updateComboNodes(baseConfig.withCombos(from: layoutData))
        applyNodeVisibility()
        layoutNodes()
    }

    func setUsePolarLayout(_ enabled: Bool) {
        guard usePolarLayout != enabled else { return }
        usePolarLayout = enabled

        // Only button-like nodes participate in polar layout, so only they need to be re-laid out when toggling.
        let basePostion: CGPoint?
        if let overlayCollapseButton {
            let rect = resolveOverlayRect(overlayCollapseButton.element)
            basePostion = overlayCollapseButton.updateRect(rect, shouldUpdatePosition: true)
        } else {
            basePostion = nil
        }

        let shouldUpdatePosition = !(overlayCollapsed ?? false)
        let polarNodes: [GameOverlayElementLayout] = actionButtons
        layout(nodes: polarNodes, shouldUpdatePosition: shouldUpdatePosition, basePostion: basePostion)
    }
}

extension GamePageOverlayScene {
    private func buildNodes() {
        for element in config.elements {
            let node = makeNode(for: element)
            addChild(node)
        }

        if let overlayCollapseButton {
            children.forEach({
                if $0 != overlayCollapseButton {
                    $0.move(toParent: overlayCollapseSupportNode)
                }
            })
            addChild(overlayCollapseSupportNode)
        }
    }

    private func layoutNodes() {
        let basePostion: CGPoint?
        if let overlayCollapseButton {
            let rect = resolveOverlayRect(overlayCollapseButton.element)
            basePostion = overlayCollapseButton.updateRect(rect, shouldUpdatePosition: true)
        } else {
            basePostion = nil
        }

        let shouldUpdatePosition = !(overlayCollapsed ?? false)
        let nodes: [GameOverlayElementLayout] = [directionalControl, dpad, stick, ndsLayoutButton, n64CButton, fastButton].compactMap({ $0 }) + actionButtons
        layout(nodes: nodes, shouldUpdatePosition: shouldUpdatePosition, basePostion: basePostion)
    }

    private func layout(nodes: [GameOverlayElementLayout], shouldUpdatePosition: Bool, basePostion: CGPoint?) {
        for node in nodes {
            let element = node.element
            let tileRect = mahjongTileRect(element)
            let rect = tileRect ?? resolveOverlayRect(element)
            if let actionButton = node as? GameOverlayActionButton {
                if isMahjongPanel { actionButton.setTileHotspot(tileRect != nil) }
                let group = overlayLayoutResolver.fanGroup(for: element)
                actionButton.usesFanStyle = group != nil
            }
            let newPosition = node.updateRect(rect, shouldUpdatePosition: shouldUpdatePosition)

            // Only button-like nodes use polar layout; other overlay elements keep zero rotation.
            let rotatesWithPolarLayout = node is GameOverlayActionButton || node is GameOverLayFastButton
            node.zRotation = resolveOverlayRotation(element, rotatesWithPolarLayout: rotatesWithPolarLayout)

            if !shouldUpdatePosition, let basePostion {
                node.position = basePostion
            }

            let key = ObjectIdentifier(node)
            if var state = collapseVisualStates[key] {
                state.position = newPosition
                collapseVisualStates[key] = state
            } else if !shouldUpdatePosition {
                // A combo added while collapsed expands to its own place.
                collapseVisualStates[key] = CollapseVisualState(position: newPosition, xScale: 1, yScale: 1, alpha: 1)
            }
        }
    }

    /// Apply runtime visibility without changing the template or saved layout.
    override func update(_ currentTime: TimeInterval) {
        super.update(currentTime)
        guard isMahjongPanel, overlayLayoutResolver.mode == .landscape,
              let view, view.isUserInteractionEnabled else { return }
        let rect = RetroArchX.shared().gameViewport(in: view)
        let origin = convertPoint(fromView: CGPoint(x: rect.minX, y: rect.maxY))
        let viewport = CGRect(origin: origin, size: rect.size)
        if viewport != mahjongViewport {
            mahjongViewport = viewport
            layoutNodes()
        }
    }

    private func mahjongTileRect(_ element: GamePageOverlayElement) -> CGRect? {
        guard overlayLayoutResolver.mode == .landscape, !mahjongViewport.isEmpty,
              case .int(let slot) = element.meta?["tile_index"] else { return nil }
        // A–M share a pitch. The drawn tile N has a separate slot on the right.
        let center = slot == 13 ? 1183.0 : 149.0 + 76.6 * Double(slot)
        let width = mahjongViewport.width
        return CGRect(x: mahjongViewport.minX + (center - 38) / 1290 * width,
                      y: mahjongViewport.minY, width: 76 / 1290 * width,
                      height: mahjongViewport.height * 0.17)
    }

    private func applyNodeVisibility() {
        for button in actionButtons {
            let element = button.element
            let hidden = element.isHidden
                || overlayLayoutResolver.isHiddenByCustomLayout(element)
                || (hidesPCEExtraButtons && GamePageOverlayConfig.pceSixButtonOnlyElementIDs.contains(element.id))
            if hidden && !button.isHidden {
                button.cancelActiveInput()
            }
            button.isHidden = hidden
        }
    }

    /// Builds, rebuilds or removes combo nodes so they match `newConfig`; other controls stay as they are.
    private func updateComboNodes(_ newConfig: GamePageOverlayConfig) {
        let previousResolver = overlayLayoutResolver
        overlayLayoutResolver = GameOverlayLayoutResolver(config: newConfig)
        overlayLayoutResolver.update(size: previousResolver.size, contentOffset: previousResolver.contentOffset)
        overlayLayoutResolver.layoutData = previousResolver.layoutData
        let oldCombos = Dictionary(uniqueKeysWithValues: config.elements.filter { $0.type == .combo || $0.type == .macro }.map { ($0.id, $0) })
        let newCombos = newConfig.elements.filter { $0.type == .combo || $0.type == .macro }
        config = newConfig
        let kept = Set(newCombos.filter { oldCombos[$0.id] == $0 }.map(\.id))
        guard kept.count != oldCombos.count || kept.count != newCombos.count else { return }

        let removed = actionButtons.filter { ($0.element.type == .combo || $0.element.type == .macro) && !kept.contains($0.element.id) }
        for button in removed {
            // Releases what the combo holds before it goes.
            button.cancelActiveInput()
            button.removeFromParent()
            collapseVisualStates[ObjectIdentifier(button)] = nil
        }
        actionButtons.removeAll { button in removed.contains { $0 === button } }

        let parent: SKNode = overlayCollapseButton == nil ? self : overlayCollapseSupportNode
        for element in newCombos where !kept.contains(element.id) {
            parent.addChild(makeButtonNode(element: element))
        }
        if emuFrameActionToken == nil {
            updateEmuFrameCallbackRegistration()
        }
    }

    private func makeNode(for element: GamePageOverlayElement) -> SKNode {
        switch element.type {
        case .dpad:
            return makeDPadNode(element: element)
        case .stick:
            return makeStickNode(element: element)
        case .directional:
            return makeDirectionalNode(element: element)
        case .button, .combo, .macro:
            return makeButtonNode(element: element)
        case .fastButton:
            return makeFastButtonNode(element: element)
        case .overlayCollapse:
            return makeOverlayCollapseNode(element: element)
        case .n64CButton:
            return makeN64CButtonNode(element: element)
        case .ndsLayoutButton:
            return makeNDSLayoutButtonNode(element: element)
        }
    }

    private func makeDPadNode(element: GamePageOverlayElement) -> SKNode {
        let node = GameOverlayDirectionPad(element: element, theme: theme, digitalHandler: inputMixer.handler())
        node.hapticHandler = hapticHandler
        self.dpad = node
        return node
    }

    private func makeStickNode(element: GamePageOverlayElement) -> SKNode {
        let node: GameOverlayThumbStick
        if supportsAnalog {
            node = GameOverlayThumbStick(element: element, theme: theme, analogHandler: { x, y in
                RetroArchX.shared().send(.leftX, value: x)
                RetroArchX.shared().send(.leftY, value: y)
            })
        } else {
            node = GameOverlayThumbStick(element: element, theme: theme, digitalHandler: inputMixer.handler())
        }
        node.hapticHandler = hapticHandler
        self.stick = node
        return node
    }

    private func makeDirectionalNode(element: GamePageOverlayElement) -> SKNode {
        let node = GameOverlayDirectionalControl(
            element: element,
            supportsAnalog: supportsAnalog,
            theme: theme,
            digitalHandler: inputMixer.handler(),
            analogHandler: { x, y in
                RetroArchX.shared().send(.leftX, value: x)
                RetroArchX.shared().send(.leftY, value: y)
            }
        )
        node.hapticHandler = hapticHandler
        self.directionalControl = node
        return node
    }

    private func makeButtonNode(element: GamePageOverlayElement) -> SKNode {
        // All turbo buttons follow the same game-level tap-latch setting.
        let autoKeep = element.isTurbo && turboTapLatchEnabled
        let speed = currentTurboSpeed
        let node = GameOverlayActionButton(element: element, isTurboSupported: element.isTurbo, autoKeepTurbo: autoKeep, turboPeriod: speed.period, turboDuty: speed.duty, theme: theme,
                                           digitalChangeHandler: inputMixer.handler())
        node.hapticHandler = hapticHandler
        if case .string(let id) = element.meta?["macro_id"] {
            node.onTap = { [weak self] in
                guard let self, let macro = self.overlayLayoutResolver.layoutData?.macros?.first(where: { $0.id == id }) else { return }
                self.macroPlayer.toggle(macro)
            }
        }
        if case .int(let code) = element.meta?["retro_key"] {
            node.keyboardChangeHandler = { RetroArchX.shared().setMahjongKey(UInt32(code), down: $0) }
        }
        self.actionButtons.append(node)
        return node
    }

    private var turboTapLatchEnabled: Bool {
        GamePageViewController.instance?.configSession.getOverlayTurboTapLatch() ?? false
    }

    private var currentTurboSpeed: TurboSpeed {
        GamePageViewController.instance?.configSession.getOverlayTurboSpeed() ?? .default
    }

    private func makeFastButtonNode(element: GamePageOverlayElement) -> SKNode {
        let node = GameOverLayFastButton(element: element, theme: theme) { enabled in
            guard let requestedMultiplier = GamePageViewController.instance?.configSession.getFastForwardMultiplier() else {
                return
            }
            let multiplier = enabled
                ? AppStoreProFeatureGate.effectiveFastForwardMultiplierForRuntime(requestedMultiplier)
                : requestedMultiplier
            if enabled && multiplier > 1 {
                MainActor.assumeIsolated { AnalyticsService.shared.mark(\.used_fast_forward) }
            }
            RetroArchX.shared().setFastForwardEnabled(enabled, multiplier: multiplier)
        }
        node.hapticHandler = hapticHandler
        // Fast-forward needs Pro; the button and its speed picker say so instead.
        node.shouldTurnOn = {
            MainActor.assumeIsolated { AppStoreProFeatureGate.shared.requirePro(feature: .fastForward) }
        }
        node.longPressHandler = { [weak self, weak node] in
            guard let self, let node else { return }
            guard MainActor.assumeIsolated({ AppStoreProFeatureGate.shared.requirePro(feature: .fastForward) }) else { return }
            presentFastSpeedPicker(from: node)
        }
        self.fastButton = node
        return node
    }

    /// Long-press on the fast-forward button: pick the speed in place. Writes the
    /// same value as the in-game settings page and turns fast-forward on at it.
    private func presentFastSpeedPicker(from node: GameOverLayFastButton) {
        guard let session = GamePageViewController.instance?.configSession,
              let skView = view, let window = skView.window, let parent = node.parent else { return }

        let frame = node.calculateAccumulatedFrame()
        let corners = [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.maxY)].map {
            skView.convert(convertPoint(toView: convert($0, from: parent)), to: window)
        }
        let sourceRect = CGRect(x: min(corners[0].x, corners[1].x), y: min(corners[0].y, corners[1].y),
                                width: abs(corners[1].x - corners[0].x), height: abs(corners[1].y - corners[0].y))

        let bubble = GameOverlayFastSpeedBubble(options: GameConfigSession.fastForwardMultiplierOptions,
                                                selected: session.getFastForwardMultiplier()) { [weak node] multiplier in
            session.setFastForwardMultiplier(value: multiplier)
            RetroArchX.shared().setFastForwardMultiplier(multiplier)
            node?.enableFastForward()
        }
        bubble.shouldSelect = { _ in
            MainActor.assumeIsolated { AppStoreProFeatureGate.shared.requirePro(feature: .fastForward) }
        }
        bubble.present(pointingAt: sourceRect)
    }

    private func makeOverlayCollapseNode(element: GamePageOverlayElement) -> SKNode {
        let node = GameOverlayCollapseButton(element: element, theme: theme) { [weak self] collapsed in
            guard let self else { return }
            overlayCollapsed = collapsed
            setOverlayCollapsed(collapsed, animated: true)
        }
        node.applyCollapsed(overlayCollapsed ?? false, animated: false)
        node.hapticHandler = hapticHandler
        self.overlayCollapseButton = node
        return node
    }

    private func makeN64CButtonNode(element: GamePageOverlayElement) -> SKNode {
        let node = GameOverlayN64CButton(element: element, theme: theme, digitalHandler: inputMixer.handler())
        node.hapticHandler = hapticHandler
        self.n64CButton = node
        return node
    }

    private func makeNDSLayoutButtonNode(element: GamePageOverlayElement) -> SKNode {
        let node = GameOverlayNDSLayoutButton(element: element, theme: theme, digitalChangeHandler: inputMixer.handler())
        node.hapticHandler = hapticHandler
        self.ndsLayoutButton = node
        return node
    }

    private func setOverlayCollapsed(_ collapsed: Bool, animated: Bool) {
        overlayCollapseButton?.applyCollapsed(collapsed, animated: animated)

        guard let overlayCollapseButton else {
            overlayCollapseSupportNode.isHidden = collapsed
            return
        }

        if isAnimatingCollapse {
            overlayCollapseSupportNode.removeAllActions()
            overlayCollapseSupportNode.children.forEach { $0.removeAllActions() }
            isAnimatingCollapse = false
        }

        let collapsibleNodes = overlayCollapseSupportNode.children
        guard collapsibleNodes.isEmpty == false else {
            overlayCollapseSupportNode.isHidden = collapsed
            return
        }

        let targetPosition = overlayCollapseSupportNode.convert(overlayCollapseButton.position, from: self)
        let duration: TimeInterval = animated ? 0.2 : 0.0

        if collapsed {
            refreshCollapseVisualStates()
            overlayCollapseSupportNode.isHidden = false
            applyCollapseAnimation(to: collapsibleNodes, targetPosition: targetPosition, animated: animated, duration: duration) { [weak self] in
                guard let self else { return }
                self.overlayCollapseSupportNode.isHidden = true
                collapsibleNodes.forEach { node in
                    let state = self.collapseVisualStates[ObjectIdentifier(node)]
                    node.alpha = state?.alpha ?? 1.0
                }
                self.isAnimatingCollapse = false
            }
        } else {
            overlayCollapseSupportNode.isHidden = false
            collapsibleNodes.forEach { node in
                node.alpha = 0.0
                if duration == 0.0 {
                    node.removeAllActions()
                }
            }
            applyExpandAnimation(to: collapsibleNodes, animated: animated, duration: duration) { [weak self] in
                self?.isAnimatingCollapse = false
            }
        }
    }

    private func refreshCollapseVisualStates() {
        for node in overlayCollapseSupportNode.children {
            let key = ObjectIdentifier(node)
            collapseVisualStates[key] = CollapseVisualState(position: node.position, xScale: node.xScale, yScale: node.yScale, alpha: node.alpha)
        }
    }

    private func applyCollapseAnimation(to nodes: [SKNode], targetPosition: CGPoint, animated: Bool, duration: TimeInterval, completion: @escaping () -> Void) {
        isAnimatingCollapse = true
        let targetSize = overlayCollapseButton?.calculateAccumulatedFrame().size ?? .zero

        for node in nodes {
            let targetScale = collapseScale(for: node, targetSize: targetSize)
            if animated {
                let group = SKAction.group([
                    .move(to: targetPosition, duration: duration),
                    .scaleX(to: targetScale.x, duration: duration),
                    .scaleY(to: targetScale.y, duration: duration),
                    .fadeAlpha(to: 0.0, duration: duration)
                ])
                node.run(group)
            } else {
                node.position = targetPosition
                node.xScale = targetScale.x
                node.yScale = targetScale.y
                node.alpha = 0.0
            }
        }

        if animated {
            run(.sequence([.wait(forDuration: duration), .run(completion)]), withKey: "overlay-collapse")
        } else {
            completion()
        }
    }

    private func applyExpandAnimation(to nodes: [SKNode], animated: Bool, duration: TimeInterval, completion: @escaping () -> Void) {
        isAnimatingCollapse = true

        for node in nodes {
            let key = ObjectIdentifier(node)
            let state = collapseVisualStates[key] ?? CollapseVisualState(position: node.position, xScale: 1.0, yScale: 1.0, alpha: 1.0)

            if animated {
                let group = SKAction.group([
                    .move(to: state.position, duration: duration),
                    .scaleX(to: state.xScale, duration: duration),
                    .scaleY(to: state.yScale, duration: duration),
                    .fadeAlpha(to: state.alpha, duration: duration)
                ])
                node.run(group)
            } else {
                node.position = state.position
                node.xScale = state.xScale
                node.yScale = state.yScale
                node.alpha = state.alpha
            }
        }

        if animated {
            run(.sequence([.wait(forDuration: duration), .run(completion)]), withKey: "overlay-expand")
        } else {
            completion()
        }
    }

    private func collapseScale(for node: SKNode, targetSize: CGSize) -> (x: CGFloat, y: CGFloat) {
        let sourceSize = node.calculateAccumulatedFrame().size
        guard sourceSize.width > 0.001,
              sourceSize.height > 0.001,
              targetSize.width > 0.001,
              targetSize.height > 0.001 else {
            return (1.0, 1.0)
        }

        let widthScale = targetSize.width / sourceSize.width
        let heightScale = targetSize.height / sourceSize.height
        return (widthScale, heightScale)
    }

    private func updateEmuFrameCallbackRegistration() {
        if let emuFrameActionToken {
            RetroArchX.shared().removeEmuPrevFrameAction(forToken: emuFrameActionToken)
            self.emuFrameActionToken = nil
        }

        guard actionButtons.isEmpty == false else {
            return
        }

        let turboButtons = self.turboButtons
        let macroPlayer = self.macroPlayer
        emuFrameActionToken = RetroArchX.shared().addEmuPrevFrameAction {
            turboButtons.get().forEach { $0.updateTurboFrameOutput() }
            macroPlayer.engine.advanceFrame()
        }
    }
}
