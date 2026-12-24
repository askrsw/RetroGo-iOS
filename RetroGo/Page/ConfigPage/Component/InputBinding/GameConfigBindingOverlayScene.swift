//
//  GameConfigBindingOverlayScene.swift
//  RetroGo
//
//  Created by haharsw on 2026/4/29.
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

final class GameConfigBindingOverlayScene: SKScene, GameOverlaySceneLayouting {
    private var dpad: GameOverlayDirectionPad?
    private var actionButtons: [GameOverlayActionButton] = []
    private var n64CButton: GameOverlayN64CButton?
    private var fastButton: GameOverLayFastButton?
    private var previewNodes: [GameOverlayElementLayout] = []
    private let bindingBubbleLayer = SKNode()
    private let previewCamera = SKCameraNode()
    private var bindingDisplayNames: [RetroArchJoypadCode: String] = [:]
    private var activeBinding: ActiveBinding?

    let config: GamePageOverlayConfig
    let playerIndex: Int
    let inputActionManager: RAInputActionManager
    let overlayTheme: GameOverlayTheme
    let isReadOnly: Bool
    let layoutData: GameOverlayLayoutData?

    var overlayLayoutResolver: GameOverlayLayoutResolver
    var usePolarLayout = true

    // A mode-only edit also needs persistence but does not remap a button.
    var onBindingEdited: ((AnalyticsEvent.MappingChange?) -> Void)?
    var shouldAllowBindingChange: (() -> Bool)?

    init(
        size: CGSize,
        config: GamePageOverlayConfig,
        playerIndex: Int,
        layoutData: GameOverlayLayoutData? = nil,
        overlayTheme: GameOverlayTheme = .bindingConfiguration,
        isReadOnly: Bool = false
    ) {
        let resolvedConfig = config.withCombos(from: layoutData)
        self.config = resolvedConfig
        self.layoutData = layoutData
        self.overlayLayoutResolver = GameOverlayLayoutResolver(config: resolvedConfig)
        self.overlayLayoutResolver.layoutData = layoutData
        self.playerIndex = playerIndex
        self.inputActionManager = RAInputActionManager.shared()
        self.overlayTheme = overlayTheme
        self.isReadOnly = isReadOnly
        super.init(size: size)

        backgroundColor = .clear
        scaleMode = .resizeFill
        anchorPoint = .zero

        let displayNames = inputActionManager.joypadBindingDisplayNames(forPort: Int32(playerIndex), useLock: true)
        bindingDisplayNames = displayNames.reduce(into: [:]) { result, item in
            guard let code = RetroArchJoypadCode(rawValue: item.key.int32Value) else { return }
            result[code] = item.value
        }

        updateOverlayLayout(for: size)
        bindingBubbleLayer.zPosition = 1000
        addChild(bindingBubbleLayer)
        addChild(previewCamera)
        camera = previewCamera
        buildNodes()

        if !isReadOnly {
            registerPhysicalSourcePressHandler()
        }
    }

    deinit {
        inputActionManager.physicalSourcePressHandler = nil
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateLayout(for size: CGSize) {
        updateOverlayLayout(for: size)
        layoutNodes()
    }

    /// Resolve at gameplay size, then scale the entire scene uniformly into the card.
    /// Resolving in a shorter/narrower viewport changes distances between edge-anchored
    /// custom controls and polar groups, even when their saved geometry is identical.
    func fitLayout(for referenceSize: CGSize, canvasWidth: CGFloat) -> CGFloat {
        updateLayout(for: referenceSize)
        let nodes: [GameOverlayElementLayout] = [dpad, n64CButton, fastButton].compactMap { $0 } + actionButtons + previewNodes
        var bounds = CGRect.null
        for node in nodes where !node.isHidden {
            let size = resolveOverlayRect(node.element).size
            let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            // Leave room for a waiting-for-input bubble on an unmapped button too.
            bounds = bounds.union(convert(rect, from: node).insetBy(dx: 0, dy: -32))
        }
        for bubble in bindingBubbleLayer.children where !bubble.isHidden {
            bounds = bounds.union(bubble.calculateAccumulatedFrame())
        }
        let scale = canvasWidth / referenceSize.width
        let height = bounds.isNull ? 80 : ceil(bounds.height * scale + 40)
        self.size = CGSize(width: canvasWidth, height: height)
        previewCamera.setScale(1 / scale)
        previewCamera.position = CGPoint(x: referenceSize.width / 2, y: bounds.isNull ? referenceSize.height / 2 : bounds.midY)
        return height
    }

    func resetToDefault() {
        guard !isReadOnly else { return }
        inputActionManager.resetBindingsToDefault(forPort: Int32(playerIndex), useLock: true)
        activeBinding = nil
        onBindingEdited?(.reset)
        reloadBindingDisplayNames()
        refreshBindingBubbles()
    }

    func exportBindingProfileForPersistence() -> RAInputBindingProfile? {
        inputActionManager.exportInputBindingProfileUseLock(true)
    }

    private var editableFastForwardActionIdentifier: String? {
        guard playerIndex == 0, !isReadOnly, let fastButton, !fastButton.isHidden,
              let actionId = fastButton.bindingActionIds().first else { return nil }
        return inputActionIdentifier(for: fastButton.element, actionId: actionId)
    }

    var fastForwardToggle: Bool? {
        guard let identifier = editableFastForwardActionIdentifier else { return nil }
        return inputActionManager.fastForwardToggle(forActionIdentifier: identifier, useLock: true)?.boolValue
    }

    func setFastForwardToggle(_ toggle: Bool) {
        guard let identifier = editableFastForwardActionIdentifier,
              shouldAllowBindingChange?() != false,
              inputActionManager.setFastForwardToggle(toggle, forActionIdentifier: identifier, useLock: true) else { return }
        onBindingEdited?(nil)
    }

    func resumeBindingCapture() {
        guard !isReadOnly else { return }
        activeBinding = nil
        registerPhysicalSourcePressHandler()
        reloadBindingDisplayNames()
        refreshBindingBubbles()
    }
}

private extension GameConfigBindingOverlayScene {
    struct BindingBubbleDisplay {
        let text: String
        let systemImageName: String?

        static func text(_ text: String) -> BindingBubbleDisplay {
            BindingBubbleDisplay(text: text, systemImageName: nil)
        }

        static func iconText(_ text: String, _ systemImageName: String) -> BindingBubbleDisplay {
            BindingBubbleDisplay(text: text, systemImageName: systemImageName)
        }
    }

    final class ActiveBinding {
        weak var presenter: (any GameConfigBindingSettingPresenting)?
        let actionId: String
        let target: BindingTarget

        init(presenter: any GameConfigBindingSettingPresenting, actionId: String, target: BindingTarget) {
            self.presenter = presenter
            self.actionId = actionId
            self.target = target
        }
    }

    enum BindingTarget {
        case joypad(RetroArchJoypadCode)
        case inputAction(RAInputActionDescriptor)
    }

    func buildNodes() {
        for element in config.elements {
            if let node = makeNode(for: element) {
                addChild(node)
            }
        }
    }

    func layoutNodes() {
        let nodes: [GameOverlayElementLayout] = [dpad, n64CButton, fastButton].compactMap({ $0 }) + actionButtons
        for node in nodes + previewNodes {
            let rect = resolveOverlayRect(node.element)
            if let button = node as? GameOverlayActionButton {
                button.usesFanStyle = overlayLayoutResolver.fanGroup(for: node.element) != nil
            }
            _ = node.updateRect(rect, shouldUpdatePosition: true)
            node.zRotation = resolveOverlayRotation(node.element, rotatesWithPolarLayout: node is GameOverlayActionButton || node is GameOverLayFastButton)
            node.isHidden = node.element.isHidden || overlayLayoutResolver.isHiddenByCustomLayout(node.element)
            if node.isUserInteractionEnabled { configureBindingBubbles(for: node) }
        }
    }

    func makeNode(for element: GamePageOverlayElement) -> SKNode? {
        let node: SKNode?
        switch element.type {
        case .dpad, .directional:
            let dpad = GameOverlayDirectionPad(element: element, allowsDiagonalInput: false, theme: overlayTheme) { [weak self] code, down in
                guard down else { return }
                Vibration.selection.vibrate()
                self?.activateBinding(elementId: element.id, joypadCode: code)
            }
            self.dpad = dpad
            node = dpad
        case .button, .combo, .macro:
            let button = GameOverlayActionButton(element: element, isTurboSupported: false, autoKeepTurbo: false, theme: overlayTheme) { [weak self] code, down in
                guard down else { return }
                Vibration.selection.vibrate()
                self?.activateBinding(elementId: element.id, joypadCode: code)
            }
            self.actionButtons.append(button)
            if element.type == .macro {
                button.onTap = { [weak self] in self?.activateBinding(elementId: element.id) }
            }
            node = button
        case .n64CButton:
            let button = GameOverlayN64CButton(element: element, theme: overlayTheme) { [weak self] code, down in
                guard down else { return }
                Vibration.selection.vibrate()
                self?.activateBinding(elementId: element.id, joypadCode: code)
            }
            self.n64CButton = button
            node = button
        case .fastButton:
            if playerIndex != 0 {
                return nil
            }
            let button = GameOverLayFastButton(element: element, theme: overlayTheme) { [weak self] _ in
                Vibration.selection.vibrate()
                self?.activateBinding(elementId: element.id)
            }
            self.fastButton = button
            node = button
        case .stick:
            let stick = GameOverlayThumbStick(element: element, theme: overlayTheme)
            stick.isUserInteractionEnabled = false
            previewNodes.append(stick)
            node = stick
        case .ndsLayoutButton:
            let button = GameOverlayNDSLayoutButton(element: element, theme: overlayTheme, digitalChangeHandler: nil)
            button.isUserInteractionEnabled = false
            previewNodes.append(button)
            node = button
        case .overlayCollapse:
            let button = GameOverlayCollapseButton(element: element, theme: overlayTheme, handler: nil)
            button.isUserInteractionEnabled = false
            previewNodes.append(button)
            node = button
        }

        return node
    }

    func activateBinding(elementId: String) {
        guard !isReadOnly else { return }
        let nodes: [GameOverlayElementLayout] = [dpad, n64CButton, fastButton].compactMap({ $0 }) + actionButtons
        guard let node = nodes.first(where: { $0.element.id == elementId }),
              let presenter = node as? GameConfigBindingSettingPresenting,
              let actionId = presenter.bindingActionIds().first,
              let target = bindingTarget(for: presenter, actionId: actionId) else {
            return
        }

        setActiveBinding(presenter: presenter, actionId: actionId, target: target)
    }

    func configureBindingBubbles(for node: GameOverlayElementLayout) {
        guard let presenter = node as? GameConfigBindingSettingPresenting else { return }
        for actionId in presenter.bindingActionIds() {
            updateBindingBubble(for: presenter, actionId: actionId)
            presenter.setBindingBubbleActive(isActiveBinding(presenter: presenter, actionId: actionId), for: actionId)
            presenter.configureBindingBubble(for: actionId, in: bindingBubbleLayer) { [weak self, weak presenter] in
                guard let self, let presenter, !self.isReadOnly, !presenter.isHidden,
                      let target = self.bindingTarget(for: presenter, actionId: actionId) else { return }
                Vibration.selection.vibrate()
                self.setActiveBinding(presenter: presenter, actionId: actionId, target: target)
            }
        }
    }

    func activateBinding(elementId: String, joypadCode: RetroArchJoypadCode) {
        guard !isReadOnly else { return }
        let nodes: [GameOverlayElementLayout] = [dpad, n64CButton, fastButton].compactMap({ $0 }) + actionButtons
        guard let node = nodes.first(where: { $0.element.id == elementId }),
              let presenter = node as? GameConfigBindingSettingPresenting else {
            return
        }

        guard let actionId = presenter.bindingActionIds().first(where: { presenter.bindingJoypadCode(for: $0) == joypadCode }) else {
            return
        }

        guard let target = bindingTarget(for: presenter, actionId: actionId) else {
            return
        }

        setActiveBinding(presenter: presenter, actionId: actionId, target: target)
    }

    func setActiveBinding(presenter: any GameConfigBindingSettingPresenting, actionId: String, target: BindingTarget) {
        if isActiveBinding(presenter: presenter, actionId: actionId) {
            return
        }

        if let oldBinding = activeBinding, let oldPresenter = oldBinding.presenter {
            setDefaultBindingBubble(for: oldPresenter, actionId: oldBinding.actionId)
            oldPresenter.setBindingBubbleActive(false, for: oldBinding.actionId)
        }

        activeBinding = ActiveBinding(presenter: presenter, actionId: actionId, target: target)
        refreshBindingBubbles()
    }

    func registerPhysicalSourcePressHandler() {
        inputActionManager.physicalSourcePressHandler = { [weak self] source in
            guard let self, source.playerIndex == self.playerIndex else { return false }
            if Thread.isMainThread {
                _ = MainActor.assumeIsolated { self.handlePhysicalSourcePress(source) }
                return true
            }
            DispatchQueue.main.async { [weak self] in _ = self?.handlePhysicalSourcePress(source) }
            return true
        }
    }

    func handlePhysicalSourcePress(_ source: RAInputPhysicalSource) -> Bool {
        guard !isReadOnly else { return false }
        guard source.playerIndex == playerIndex,
              let activeBinding,
              let presenter = activeBinding.presenter,
              !presenter.isHidden else {
            return false
        }

        if shouldAllowBindingChange?() == false {
            return true
        }

        let didBind: Bool
        switch activeBinding.target {
        case .joypad(let code):
            didBind = inputActionManager.bindJoypadCode(code, to: source, forPort: Int32(playerIndex), useLock: true)
        case .inputAction(let descriptor):
            inputActionManager.setActionDescriptor(descriptor, useLock: true)
            inputActionManager.bindPhysicalSource(source, toActionIdentifier: descriptor.identifier, useLock: true)
            didBind = true
        }
        guard didBind else { return false }

        switch activeBinding.target {
        case .joypad:
            onBindingEdited?(.buttonRemap)
        case .inputAction(let descriptor):
            if descriptor.turboEnabled {
                onBindingEdited?(.turboBinding)
            } else if descriptor.kind == .macro || descriptor.outputJoypadCodes.count > 1 {
                onBindingEdited?(.comboBinding)
            } else {
                onBindingEdited?(.buttonRemap)
            }
        }

        presenter.setBindingBubbleActive(false, for: activeBinding.actionId)
        self.activeBinding  = nil
        reloadBindingDisplayNames()
        refreshBindingBubbles()
        return true
    }

    func reloadBindingDisplayNames() {
        let displayNames = inputActionManager.joypadBindingDisplayNames(forPort: Int32(playerIndex), useLock: true)
        bindingDisplayNames = displayNames.reduce(into: [:]) { result, item in
            guard let code = RetroArchJoypadCode(rawValue: item.key.int32Value) else { return }
            result[code] = item.value
        }
    }

    func refreshBindingBubbles() {
        let nodes: [GameOverlayElementLayout] = [dpad, n64CButton, fastButton].compactMap({ $0 }) + actionButtons
        for node in nodes {
            configureBindingBubbles(for: node)
        }
    }


    func updateBindingBubble(for presenter: any GameConfigBindingSettingPresenting, actionId: String) {
        if !isReadOnly, isActiveBinding(presenter: presenter, actionId: actionId) {
            presenter.setBindingBubbleText(Bundle.localizedString(forKey: "configpage_press_button"), for: actionId)
        } else {
            setDefaultBindingBubble(for: presenter, actionId: actionId)
        }
    }

    func setDefaultBindingBubble(for presenter: any GameConfigBindingSettingPresenting, actionId: String) {
        guard let display = defaultBindingDisplay(for: presenter, actionId: actionId) else {
            presenter.setBindingBubbleText(nil, for: actionId)
            return
        }

        presenter.setBindingBubbleText(display.text, systemImageName: display.systemImageName, for: actionId)
    }

    func defaultBindingDisplay(for presenter: any GameConfigBindingSettingPresenting, actionId: String) -> BindingBubbleDisplay? {
        guard let node = presenter as? GameOverlayElementLayout else {
            return nil
        }

        return bindingDisplay(for: presenter, actionId: actionId, element: node.element)
    }

    func isActiveBinding(presenter: any GameConfigBindingSettingPresenting, actionId: String) -> Bool {
        guard let activeBinding,
              let activePresenter = activeBinding.presenter else {
            return false
        }

        return (activePresenter as AnyObject) === (presenter as AnyObject) && activeBinding.actionId == actionId
    }

    func bindingDisplay(for presenter: any GameConfigBindingSettingPresenting, actionId: String, element: GamePageOverlayElement) -> BindingBubbleDisplay? {
        if element.type == .n64CButton {
            let code = presenter.bindingJoypadCode(for: actionId)
            guard code != .none else { return nil }

            let codeName = bindingDisplayNames[code] ?? fallbackBindingDisplayName(for: code)
            let codeLabel = shortBindingDisplay(codeName, fallbackCode: code).text

            let modifierCode: RetroArchJoypadCode = .R2
            let modifierName = bindingDisplayNames[modifierCode] ?? fallbackBindingDisplayName(for: modifierCode)
            let modifierLabel = shortBindingDisplay(modifierName, fallbackCode: modifierCode).text

            return .text("\(modifierLabel)+\(codeLabel)")
        }

        if element.type == .ndsLayoutButton {
            guard let target = bindingTarget(for: presenter, actionId: actionId),
                  case .inputAction(let descriptor) = target else {
                return nil
            }

            // Bound to a physical key: show the physical key name
            if let displayName = inputActionManager.physicalSourceDisplayName(forActionIdentifier: descriptor.identifier, useLock: true) {
                return shortBindingDisplay(displayName, fallbackCode: .none)
            }

            // Unbound: show the combined meaning R2+R3
            let labels = element.binds
                .map(\.code)
                .filter { $0 != .none }
                .map { fallbackBindingDisplayName(for: $0) }

            if labels.isEmpty { return nil }
            return .text(labels.joined(separator: "+"))
        }

        if element.isNative || element.type == .dpad || element.type == .directional || element.type == .n64CButton || element.type == .ndsLayoutButton {
            let code = presenter.bindingJoypadCode(for: actionId)
            guard code != .none else { return nil }
            guard let displayName = bindingDisplayNames[code] else { return nil }
            return shortBindingDisplay(displayName, fallbackCode: code)
        }

        guard let target = bindingTarget(for: presenter, actionId: actionId),
              case .inputAction(let descriptor) = target else {
            return nil
        }

        if let displayName = inputActionManager.physicalSourceDisplayName(forActionIdentifier: descriptor.identifier, useLock: true) {
            return shortBindingDisplay(displayName, fallbackCode: presenter.bindingJoypadCode(for: actionId))
        }

        // fallback: default turbo X/Y when profile is nil or no explicit overlay action binding
        if element.isTurbo, let defaultSourceIdentifier = defaultPhysicalSourceIdentifier(for: element), !isPhysicalSourceUsedByNativeOverlayBindings(defaultSourceIdentifier), let displayName = inputActionManager.displayName(forPhysicalSourceIdentifier: defaultSourceIdentifier, useLock: true) {
            return shortBindingDisplay(displayName, fallbackCode: presenter.bindingJoypadCode(for: actionId))
        }

        return nil
    }

    func bindingTarget(for presenter: any GameConfigBindingSettingPresenting, actionId: String) -> BindingTarget? {
        guard let node = presenter as? GameOverlayElementLayout else {
            return nil
        }

        let element = node.element
        if element.type == .combo || element.type == .macro {
            return GameLayoutInputBindingStore.descriptor(elementId: element.id, port: playerIndex, data: layoutData)
                .map { .inputAction($0) }
        }
        let code = presenter.bindingJoypadCode(for: actionId)
        if element.isNative || element.type == .dpad || element.type == .directional || element.type == .n64CButton {
            guard code != .none else { return nil }
            return .joypad(code)
        }

        if element.type == .fastButton {
            if playerIndex == 0 {
                let descriptor = RAInputActionDescriptor.fastForwardAction(
                    withIdentifier: inputActionIdentifier(for: element, actionId: actionId),
                    displayName: element.title ?? actionId
                )
                return .inputAction(descriptor)
            } else {
                return nil
            }
        }

        if element.type == .ndsLayoutButton {
            let outputCodes = element.binds.map(\.code).filter { $0 != .none }
            guard !outputCodes.isEmpty else { return nil }

            let descriptor = RAInputActionDescriptor.joypadOutputAction(
                withIdentifier: inputActionIdentifier(for: element, actionId: actionId),
                displayName: element.title ?? actionId,
                outputJoypadCodes: outputCodes.map { NSNumber(value: $0.rawValue) },
                turboEnabled: false
            )
            return .inputAction(descriptor)
        }

        if element.isTurbo {
            let outputCodes = element.binds.map(\.code).filter({ $0 != .none })
            guard !outputCodes.isEmpty else { return nil }

            let descriptor = RAInputActionDescriptor.joypadOutputAction(
                withIdentifier: inputActionIdentifier(for: element, actionId: actionId),
                displayName: element.title ?? actionId,
                outputJoypadCodes: outputCodes.map({ NSNumber(value: $0.rawValue) }),
                turboEnabled: true
            )
            return .inputAction(descriptor)
        }

        return nil
    }

    func inputActionIdentifier(for element: GamePageOverlayElement, actionId: String) -> String {
        let normalizedActionId = actionId
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
        return "player:\(playerIndex):overlay:\(element.id):\(normalizedActionId)"
    }

    func defaultPhysicalSourceIdentifier(for element: GamePageOverlayElement) -> String? {
        guard element.type == .button, element.isTurbo,
              element.binds.count == 1 else {
            return nil
        }

        switch element.binds[0].code {
        case .A:
            return portScopedSourceIdentifier(joykey: RetroArchJoypadCode.X.rawValue)
        case .B:
            return portScopedSourceIdentifier(joykey: RetroArchJoypadCode.Y.rawValue)
        default:
            return nil
        }
    }

    func legacyDefaultPhysicalSourceIdentifier(for element: GamePageOverlayElement) -> String? {
        guard element.isTurbo,
              element.binds.count == 1 else {
            return nil
        }

        switch element.binds[0].code {
        case .A:
            return portScopedSourceIdentifier(joykey: RetroArchJoypadCode.Y.rawValue)
        case .B:
            return portScopedSourceIdentifier(joykey: RetroArchJoypadCode.X.rawValue)
        default:
            return nil
        }
    }

    func shouldApplyDefaultPhysicalSource(_ currentSourceIdentifier: String?, for element: GamePageOverlayElement) -> Bool {
        guard let currentSourceIdentifier else {
            guard let defaultSourceIdentifier = defaultPhysicalSourceIdentifier(for: element) else {
                return false
            }
            return !isPhysicalSourceUsedByNativeOverlayBindings(defaultSourceIdentifier)
        }

        return currentSourceIdentifier == legacyDefaultPhysicalSourceIdentifier(for: element)
            && !isPhysicalSourceUsedByNativeOverlayBindings(currentSourceIdentifier)
    }

    func isPhysicalSourceUsedByNativeOverlayBindings(_ sourceIdentifier: String) -> Bool {
        for element in config.elements where element.isNative || element.type == .dpad || element.type == .directional {
            for bind in element.binds {
                let code = bind.code
                guard code != .none else { continue }
                if inputActionManager.isPhysicalSourceIdentifier(sourceIdentifier, usedBy: code, forPort: Int32(playerIndex), useLock: true) {
                    return true
                }
            }
        }

        return false
    }

    func portScopedSourceIdentifier(joykey: Int32) -> String {
        "port:\(playerIndex):mfi:button:\(joykey)"
    }

    func shortBindingDisplay(_ displayName: String, fallbackCode: RetroArchJoypadCode) -> BindingBubbleDisplay {
        let primaryName = displayName
            .components(separatedBy: ",")
            .first?
            .replacingOccurrences(of: " (Auto)", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        switch primaryName {
        case "D-Pad Up":
            return .text("Up")
        case "D-Pad Right":
            return .text("Right")
        case "D-Pad Down":
            return .text("Down")
        case "D-Pad Left":
            return .text("Left")
        case "Menu/Start":
            return .text("Menu")
        case "Select/Share":
            return .text("Select")
        case "A/Cross":
            return .text("A")
        case "B/Circle":
            return .text("B")
        case "X/Square":
            return .text("X")
        case "Y/Triangle":
            return .text("Y")
        case "Left Trigger":
            return .text("L2")
        case "Right Trigger":
            return .text("R2")
        case "Left Stick Left":
            return .iconText("L", "arcade.stick.and.arrow.left")
        case "Left Stick Right":
            return .iconText("L", "arcade.stick.and.arrow.right")
        case "Left Stick Up":
            return .iconText("L", "arcade.stick.and.arrow.up")
        case "Left Stick Down":
            return .iconText("L", "arcade.stick.and.arrow.down")
        case "Right Stick Left":
            return .iconText("R", "arcade.stick.and.arrow.left")
        case "Right Stick Right":
            return .iconText("R", "arcade.stick.and.arrow.right")
        case "Right Stick Up":
            return .iconText("R", "arcade.stick.and.arrow.up")
        case "Right Stick Down":
            return .iconText("R", "arcade.stick.and.arrow.down")
        case "L2 Axis +", "L2 Axis -":
            return .text("L2")
        case "R2 Axis +", "R2 Axis -":
            return .text("R2")
        case "":
            return .text(fallbackBindingDisplayName(for: fallbackCode))
        default:
            return .text(primaryName)
        }
    }

    func fallbackBindingDisplayName(for code: RetroArchJoypadCode) -> String {
        switch code {
        case .up:
            return "Up"
        case .right:
            return "Right"
        case .down:
            return "Down"
        case .left:
            return "Left"
        case .A:
            return "A"
        case .B:
            return "B"
        case .X:
            return "X"
        case .Y:
            return "Y"
        case .select:
            return "Select"
        case .start:
            return "Menu"
        case .L1:
            return "L1"
        case .R1:
            return "R1"
        case .L2:
            return "L2"
        case .R2:
            return "R2"
        case .L3:
            return "L3"
        case .R3:
            return "R3"
        default:
            return "Default"
        }
    }
}
