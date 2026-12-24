//
//  GameControllerInputBindingConfigurator.swift
//  RetroGo
//
//  Created by haharsw on 2026/5/8.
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
import SpriteKit
import RACoordinator
import ObjcHelper
import os

final class GameControllerInputBindingConfigurator: UITableViewController {
    private let skView = SKView()
    private var overlayView: GameConfigBindingOverlayScene?
    private var resetBarButton: UIBarButtonItem?
    private var selectedLayoutId: String?
    private var didRestoreOnExit = false
    private var canvasHeight: CGFloat = 440
    private var canvasReferenceSize: CGSize = .zero
    private var canvasFittingWidth: CGFloat = 0
    private var fastForwardToggle: Bool?
    private let manager = RAInputActionManager.shared()

    let session: GameConfigSession?
    let playerIndex: Int
    private let editingLayout: GameOverlayLayoutGameChoice
    private lazy var layouts = GameOverlayLayoutSession(
        templateId: GamePageOverlayConfig.resolvedOverlayName(session?.core?.overlayName),
        game: session?.game, coreId: session?.core?.coreId
    )

    init(session: GameConfigSession?, playerIndex: Int, editingLayout: GameOverlayLayoutGameChoice = .followPlatform) {
        self.session = session
        self.playerIndex = playerIndex
        self.editingLayout = editingLayout
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private var isReadOnly: Bool { session?.core?.coreId.lowercased() == "mupen64plus-next" }
    private var selectedLayout: GameOverlayLayoutItem? { selectedLayoutId.flatMap { layouts.layout(id: $0) } }
    private var bindings: GameLayoutInputBindingStore {
        .init(templateId: layouts.templateId, idiom: layouts.idiom, layoutId: selectedLayoutId)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.title = Bundle.localizedString(forKey: "configpage_button_mapping")
        let reset = UIBarButtonItem(image: UIImage(systemName: "arrow.clockwise"), style: .plain,
                                   target: self, action: #selector(resetBindings))
        #if DEBUG
        if AppConfig.isDebugToolsEnabled {
            let capture = UIBarButtonItem(image: UIImage(systemName: "camera.viewfinder"), style: .plain,
                                          target: self, action: #selector(debugCaptureBindingScreenshot))
            navigationItem.rightBarButtonItems = [reset, capture]
        } else {
            navigationItem.rightBarButtonItem = reset
        }
        #else
        navigationItem.rightBarButtonItem = reset
        #endif
        resetBarButton = reset

        tableView.separatorStyle = .none
        tableView.allowsSelection = false
        tableView.alwaysBounceVertical = true
        tableView.estimatedRowHeight = 500
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 40
        tableView.estimatedSectionFooterHeight = 80
        tableView.register(RGSectionHeaderView.self, forHeaderFooterViewReuseIdentifier: RGSectionHeaderView.className)
        tableView.register(RGSectionFooterView.self, forHeaderFooterViewReuseIdentifier: RGSectionFooterView.className)
        skView.backgroundColor = .clear
        skView.allowsTransparency = true
        skView.ignoresSiblingOrder = true
        skView.isMultipleTouchEnabled = true
        switch editingLayout {
        case .followPlatform: selectedLayoutId = try? session?.inputBindingLayoutId(for: playerIndex)
        case .builtIn: selectedLayoutId = nil
        case .custom(let id): selectedLayoutId = id
        }
        showSelectedLayout()
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
    }

    @objc private func languageChanged() {
        navigationItem.title = Bundle.localizedString(forKey: "configpage_button_mapping")
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 2 && fastForwardToggle == nil ? 0 : 1
    }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        if section == 2, fastForwardToggle != nil { return UIView() }
        guard section == 1 else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionHeaderView.className) as! RGSectionHeaderView
        header.text = Bundle.localizedString(forKey: "configpage_button_mapping")
        header.topInset = 22
        return header
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if section == 1 { return UITableView.automaticDimension }
        if section == 2, fastForwardToggle != nil { return 20 }
        return .leastNormalMagnitude
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let key: String
        switch section {
        case 0: key = "configpage_binding_layout_instructions"
        case 1: key = "configpage_binding_layout_upgrade"
        case 2 where fastForwardToggle != nil: key = "configpage_binding_fast_forward_footer"
        default: return nil
        }
        let footer = tableView.dequeueReusableHeaderFooterView(withIdentifier: RGSectionFooterView.className) as! RGSectionFooterView
        footer.text = Bundle.localizedString(forKey: key)
        return footer
    }

    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        indexPath.section == 1 ? canvasHeight + 16 : UITableView.automaticDimension
    }

    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section == 2 && fastForwardToggle == nil ? .leastNormalMagnitude : UITableView.automaticDimension
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        if indexPath.section == 0 {
            configureLayoutCell(cell)
            return cell
        }
        if indexPath.section == 2 {
            configureFastForwardCell(cell)
            return cell
        }
        cell.selectionStyle = .none
        let content = skView
        cell.contentView.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        let inset: CGFloat = 8
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: inset),
            content.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -inset),
            content.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: inset),
            content.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -inset)
        ])
        return cell
    }

    private func configureLayoutCell(_ cell: UITableViewCell) {
        var content = cell.defaultContentConfiguration()
        content.text = String(format: Bundle.localizedString(forKey: "configpage_binding_current_layout"),
                              selectedLayout?.name ?? Bundle.localizedString(forKey: "overlay_layout_builtin"))
        content.textProperties.color = .label
        cell.contentConfiguration = content
        cell.accessoryType = .none
        cell.selectionStyle = .none
    }

    private func configureFastForwardCell(_ cell: UITableViewCell) {
        let title = Bundle.localizedString(forKey: "configpage_binding_fast_forward_mode")
        var content = cell.defaultContentConfiguration()
        content.text = title
        cell.contentConfiguration = content
        cell.selectionStyle = .none

        let control = UISegmentedControl(items: [
            Bundle.localizedString(forKey: "configpage_binding_fast_forward_hold"),
            Bundle.localizedString(forKey: "configpage_binding_fast_forward_toggle")
        ])
        control.accessibilityLabel = title
        control.selectedSegmentIndex = fastForwardToggle == true ? 1 : 0
        control.addTarget(self, action: #selector(fastForwardModeChanged(_:)), for: .valueChanged)
        cell.accessoryView = control
    }

    @objc private func fastForwardModeChanged(_ control: UISegmentedControl) {
        Vibration.selection.vibrate()
        overlayView?.setFastForwardToggle(control.selectedSegmentIndex == 1)
        control.selectedSegmentIndex = fastForwardToggle == true ? 1 : 0
    }

    private func updateFastForwardMode() {
        let toggle = overlayView?.fastForwardToggle
        let needsReload = (toggle == nil) != (fastForwardToggle == nil)
        fastForwardToggle = toggle
        if needsReload {
            tableView.reloadSections(IndexSet(integer: 2), with: .none)
        } else if let control = tableView.cellForRow(at: IndexPath(row: 0, section: 2))?.accessoryView as? UISegmentedControl {
            control.selectedSegmentIndex = toggle == true ? 1 : 0
        }
    }


    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard skView.bounds.width > 0, let overlayView else { return }
        let referenceSize = mappingReferenceSize()
        guard canvasReferenceSize != referenceSize || canvasFittingWidth != skView.bounds.width else { return }
        canvasReferenceSize = referenceSize
        canvasFittingWidth = skView.bounds.width
        let height = overlayView.fitLayout(for: referenceSize, canvasWidth: canvasFittingWidth)
        guard abs(canvasHeight - height) > 0.5 else { return }
        canvasHeight = height
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            UIView.performWithoutAnimation {
                self.tableView.beginUpdates()
                self.tableView.endUpdates()
            }
        }
    }

    private func mappingReferenceSize() -> CGSize {
        if let window = view.window, let overlay = GamePageViewController.instance?.myOverlayView,
           overlay.window === window, overlay.bounds.width > 0, overlay.bounds.height > 0 {
            return overlay.bounds.size
        }
        let bounds = view.window?.bounds ?? view.bounds
        let safeArea = view.window?.safeAreaInsets ?? view.safeAreaInsets
        // Match RAGameViewController: safe horizontal edges, below its 44pt toolbar,
        // extending to the bottom of the window (including the home indicator area).
        return CGSize(width: max(1, bounds.width - safeArea.left - safeArea.right),
                      height: max(1, bounds.height - safeArea.top - 44))
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        AnalyticsService.shared.use(.controllerMapping)
        if didRestoreOnExit { showSelectedLayout() }
        didRestoreOnExit = false
        overlayView?.resumeBindingCapture()
        if overlayView == nil { showSaveError() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        manager.physicalSourcePressHandler = nil
        let leaving = isMovingFromParent || isBeingDismissed || (navigationController?.isBeingDismissed ?? false)
        guard leaving, !didRestoreOnExit else { return }
        if let coordinator = transitionCoordinator, coordinator.initiallyInteractive,
           coordinator.animate(alongsideTransition: nil, completion: { context in
               if !context.isCancelled { self.restoreBindingsAfterExit() }
           }) {
            return
        }
        restoreBindingsAfterExit()
    }

    private func restoreBindingsAfterExit() {
        guard !didRestoreOnExit else { return }
        didRestoreOnExit = true
        // Restore the game's chosen scheme once the editor has actually left.
        (GamePageViewController.instance?.configSession ?? session)?.refreshInputBindingProfile(apply: true)
    }

    private func updateLayoutCell() {
        if let cell = tableView.cellForRow(at: IndexPath(row: 0, section: 0)) {
            configureLayoutCell(cell)
        }
    }


    private func showSelectedLayout() {
        let data = selectedLayout?.data
        if selectedLayoutId != nil && data == nil { selectedLayoutId = nil }
        manager.physicalSourcePressHandler = nil
        overlayView?.onBindingEdited = nil
        skView.presentScene(nil)
        overlayView = nil
        resetBarButton?.isEnabled = false
        do {
            session?.refreshInputBindingProfile()
            let preview = GameLayoutInputBindingStore.replacingPlayer(in: session?.config.inputBindingProfile,
                with: try bindings.runtimeProfile(data: data), port: playerIndex)
            manager.apply(preview, coreCapabilities: session?.config.coreCaps, useLock: true)
        } catch {
            // Never overwrite an unreadable profile with a blank mapping.
            showSaveError()
            updateLayoutCell()
            updateFastForwardMode()
            return
        }
        let scene = GameConfigBindingOverlayScene(size: skView.bounds.size,
            config: .loadOverlayConfig(layouts.templateId), playerIndex: playerIndex,
            layoutData: data, isReadOnly: isReadOnly)
        overlayView = scene
        canvasReferenceSize = .zero
        scene.shouldAllowBindingChange = { [weak self] in
            guard let self, self.viewIfLoaded?.window != nil, self.presentedViewController == nil,
                  self.navigationController?.visibleViewController === self else { return false }
            return AppStoreProFeatureGate.shared.requirePro(feature: .controllerMapping, presentation: .alert, from: self)
        }
        scene.onBindingEdited = { [weak self] change in
            self?.persistChanges(change)
        }
        skView.presentScene(scene)
        view.setNeedsLayout()
        updateLayoutCell()
        updateResetButton()
        updateFastForwardMode()
    }

    // Compare the edited port only. Archive bytes and entry order can change
    // without a remap. User actions are stored by local identifier.
    private struct Mapping: Hashable {
        let sourceKind: Int
        let sourceCode: Int
        let action: String
        let kind: Int
        let codes: [Int]
        let turbo: Bool
        let systemAction: Int
    }

    private static func mappings(_ profile: RAInputBindingProfile?, port: Int) -> Set<Mapping> {
        let entries = profile?.players.first { $0.port == port }?.entries ?? []
        return Set(entries.map { entry in
            let target = entry.target
            return Mapping(sourceKind: entry.source.sourceKind.rawValue, sourceCode: entry.source.sourceCode,
                           action: entry.actionId, kind: target.targetKind.rawValue,
                           codes: target.joypadCodes.map(\.intValue), turbo: target.turboEnabled,
                           systemAction: target.systemActionCode.rawValue)
        })
    }

    private func persistChanges(_ change: AnalyticsEvent.MappingChange?) {
        do {
            let saved = try bindings.savePlayer(manager.exportInputBindingProfileUseLock(true),
                                                  port: playerIndex, data: selectedLayout?.data)
            manager.acceptCurrentBindingsUseLock(true)
            if let change, Self.mappings(saved.previous, port: playerIndex) != Self.mappings(saved.selected, port: playerIndex) {
                AnalyticsService.shared.use(.controllerMapping, detail: .mapping(change), result: .completed)
            }
            updateResetButton()
            updateFastForwardMode()
        } catch {
            RetroGoLogger.game.error("Failed to save layout controller mapping: \(String(describing: error))")
            DispatchQueue.main.async { [weak self] in
                guard let self, self.viewIfLoaded?.window != nil,
                      self.navigationController?.visibleViewController === self else { return }
                self.showSelectedLayout()
                self.showSaveError()
            }
        }
    }

    private func showSaveError() {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        let alert = UIAlertController(title: Bundle.localizedString(forKey: "configpage_binding_save_failed"),
                                      message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "ok"), style: .default))
        present(alert, animated: true)
    }

    @objc private func resetBindings() {
        guard !isReadOnly else { return }
        Vibration.selection.vibrate()
        overlayView?.resetToDefault()
        updateResetButton()
    }

    private func updateResetButton() {
        resetBarButton?.isEnabled = !isReadOnly && manager.hasNonDefaultBindings(forPort: Int32(playerIndex), useLock: true)
    }
}

#if DEBUG
private extension GameControllerInputBindingConfigurator {
    @objc func debugCaptureBindingScreenshot() {
        Vibration.selection.vibrate()
        let captureFrame = debugVisibleBindingFrame(padding: 16)
        let templateId = layouts.templateId
        let layoutKind = selectedLayout == nil ? "default" : "custom"
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmmss"
        let stamp = formatter.string(from: Date())
        let name = "binding_\(templateId)_\(layoutKind)_\(stamp)"

        if let url = FeatureScreenshotCapture.shared.saveScreenshot(
            of: skView,
            frame: captureFrame,
            name: name,
            opaque: true
        ) {
            AppToastManager.shared.toast("Saved: \(url.lastPathComponent)", context: .ui, level: .success)
        } else {
            AppToastManager.shared.toast("Failed to capture binding screenshot", context: .ui, level: .error)
        }
    }

    func debugVisibleBindingFrame(padding: CGFloat = 16) -> CGRect {
        guard let scene = skView.scene else { return skView.bounds }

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
        guard !unionSceneRect.isNull else { return skView.bounds }

        let topLeft = skView.convert(CGPoint(x: unionSceneRect.minX, y: unionSceneRect.maxY), from: scene)
        let bottomRight = skView.convert(CGPoint(x: unionSceneRect.maxX, y: unionSceneRect.minY), from: scene)
        let viewRect = CGRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(bottomRight.x - topLeft.x),
            height: abs(bottomRight.y - topLeft.y)
        )
        let padded = viewRect.insetBy(dx: -padding, dy: -padding).intersection(skView.bounds)
        return padded.isNull || padded.isEmpty ? skView.bounds : padded
    }
}
#endif
