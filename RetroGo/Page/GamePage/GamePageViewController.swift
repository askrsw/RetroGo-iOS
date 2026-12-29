//
//  GamePageViewController.swift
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
import SnapKit
import StoreKit
import ObjcHelper
import RACoordinator
import os

final class GamePageViewController: RAGameViewController {
    static private(set) weak var instance: GamePageViewController?

    let inGameInfoView = GamePageInGameInfoView(frame: .zero)
    private(set) lazy var myToolbarView = GamePageToolbarView(holder: self)
    private(set) lazy var myOverlayView = GamePageOverlayView(coreInfoItem: core, game: romItem)
    private(set) lazy var overlayLayoutEditController = GameOverlayLayoutEditController(gamePage: self, overlayView: myOverlayView)

    /// Runtime-only landscape lock — intentionally NOT persisted. Entering a
    /// game should match the device's current orientation (no jarring auto-
    /// rotate with no user action); the user taps once to lock landscape.
    /// Resets to free rotation every game session.
    private(set) var isLandscapeLocked = false
    /// The orientation the control layout editor shows; overrides the landscape lock while it runs.
    private(set) var layoutEditingOrientation: UIInterfaceOrientationMask?
    private var layoutEditingReturnOrientation: UIInterfaceOrientation?
    private var layoutEditingRestoration: (mask: UIInterfaceOrientationMask, completion: () -> Void)?
    private var shaderPresentationActive = false
    private var shaderReturnOrientation: UIInterfaceOrientation?
    private var shaderPresentationCompletion: ((Error?) -> Void)?

    let romItem: RetroRomFileItem?
    let romUrl: URL?
    fileprivate var previewBatch: RomTransferBatch?
    fileprivate var previewFinished: (() -> Void)?
    var isTemporaryPreview: Bool { previewBatch != nil }
    let initialState: RetroRomGameStateItem?
    let startTime: Date
    let configSession: GameConfigSession
    /// The single cheat session for this game run (parallels `configSession`).
    /// nil when launched without a `RetroRomFileItem` (the document-browser path),
    /// since cheats are keyed by the rom item — cheats are unavailable then.
    let cheatSession: GameCheatSession?
    /// MAME runs its own cheat engine instead of RetroArch's; nil for other cores and
    /// launches without a rom item.
    let mameCheatSession: MameCheatSession?

    private(set) var startDate: Date?

    private var myLoadingView: GamePageLoadingView?
    fileprivate var analyticsEntry: AnalyticsEvent.Entry = .other
    fileprivate var missingBIOS = false
    private var loaded = false
    private var closeRequested = false
    private var closeFinished = false
    private var hasLeftPresentation = false
    private var pauseSessionID: UUID?

    var isGameReady: Bool { loaded && !closeRequested }

    init(romUrl: URL?, core: EmuCoreInfoItem) {
        self.romItem   = nil
        self.romUrl    = romUrl
        self.initialState = nil
        self.startTime = Date()
        self.configSession = GameConfigSession(scope: .core, core: core, game: nil)
        self.cheatSession = nil
        self.mameCheatSession = nil
        super.init(core: core)
        Self.instance = self

        _ = self.romUrl?.startAccessingSecurityScopedResource()

        UIDevice.current.beginGeneratingDeviceOrientationNotifications()

        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(showInGameMessageNotification(_:)), name: .showInGameMessage, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(overlayHapticLevelChanged), name: .overlayHapticLevelChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(gameRumbleEnabledChanged), name: .gameRumbleEnabledChanged, object: nil)
    }

    init(romItem: RetroRomFileItem, core: EmuCoreInfoItem, initialState: RetroRomGameStateItem? = nil) {
        let configSession = GameConfigSession(scope: .game, core: core, game: romItem)
        self.romItem   = romItem
        self.initialState = initialState
        let entryPath = romItem.entryPath!
        if RetroRomMdsCueSheet.isNeeded(entryPath: entryPath, core: core),
           let cuePath = RetroRomMdsCueSheet.make(mdsPath: entryPath, key: romItem.key) {
            self.romUrl = URL(fileURLWithPath: cuePath)
        } else {
            self.romUrl = URL(fileURLWithPath: entryPath)
        }
        self.startTime = Date()
        self.configSession = configSession
        if core.coreId == MameImportScreener.mameCoreId {
            self.cheatSession = nil
            self.mameCheatSession = MameCheatSession(game: romItem, core: core)
        } else {
            self.cheatSession = GameCheatSession(
                game: romItem,
                core: core,
                autoEnableCheatsOnLaunch: configSession.getAutoEnableCheats()
            )
            self.mameCheatSession = nil
        }
        super.init(core: core)
        Self.instance = self

        _ = self.romUrl?.startAccessingSecurityScopedResource()

        UIDevice.current.beginGeneratingDeviceOrientationNotifications()

        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(showInGameMessageNotification(_:)), name: .showInGameMessage, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(overlayHapticLevelChanged), name: .overlayHapticLevelChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(gameRumbleEnabledChanged), name: .gameRumbleEnabledChanged, object: nil)

        romItem.updateLastPlayAt()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        self.romUrl?.stopAccessingSecurityScopedResource()

        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        if Self.instance == self {
            Self.instance = nil
        }

        if let start = startDate {
            let diff = Date().timeIntervalSince(start)
            let seconds = Int(diff.rounded(.toNearestOrAwayFromZero))
            romItem?.updatePlayTime(seconds: seconds)
        }

        let startTime = self.startTime
        DispatchQueue.main.async {
            let now = Date()
            let dd = startTime.distance(to: now)
            if dd > 60 * 2 {
                if AppSettings.shared.checkAndMarkRatingRequest() {
                    if let scene = UIWindow.currentKey()?.windowScene {
                        SKStoreReviewController.requestReview(in: scene)
                    }
                }
            }
        }
    }

    override var toolbarView: UIView {
        myToolbarView
    }

    override var overlayView: UIView {
        myOverlayView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(updateVideoStretch), name: .stretchVideoToFillChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateGameAudioVolume), name: .gameAudioVolumeChanged, object: nil)

        AnalyticsService.shared.setInActiveGame(true)
        myOverlayView.isUserInteractionEnabled = false
        AppStoreProFeatureGate.resetFastForwardNotice()
        configSession.configRetroArch()
        updateOverlayControllerMode(forTouchPlayer: configSession.getOverlayTouchPlayer())
        GameHapticEngine.shared.start(level: configSession.getOverlayHapticLevel())

        // Keep the render owner alive until loading (and any cancelled-load
        // teardown) completes. A dismissed page must never leave an orphan core.
        let saveDirectory: URL?
        if let romItem, romItem.remoteOrigin {
            do {
                saveDirectory = try RemoteGameCache.saveDirectory(romItem.key)
            } catch {
                RetroGoLogger.game.error("Unable to prepare game save directory: \(String(describing: error))")
                finishClosing()
                return
            }
        } else {
            saveDirectory = previewBatch?.saves
        }
        RetroArchX.shared().start(romUrl?.path(percentEncoded: false), core: core, temporarySaveDirectory: saveDirectory?.path) { [self] success in
            guard success, !closeRequested else {
                if !closeRequested {
                    MainActor.assumeIsolated {
                        let reason: AnalyticsEvent.Failure = missingBIOS ? .missingBIOS :
                            (romUrl == nil ? .coreLoad : .romLoad)
                        AnalyticsService.shared.beginGame(core: core, entry: analyticsEntry,
                                                          cover: hasAnalyticsCover,
                                                          source: analyticsGameSource,
                                                          failure: reason)
                    }
                }
                finishClosing()
                return
            }
            loaded = true
            // RetroArchX delivers completion on the main thread, but its ObjC
            // block type does not express MainActor isolation to Swift.
            pauseSessionID = MainActor.assumeIsolated {
                GamePauseCoordinator.shared.beginSession(
                    applicationIsActive: UIApplication.shared.applicationState == .active
                )
            }
            myOverlayView.isUserInteractionEnabled = true
            MainActor.assumeIsolated {
                beginAnalyticsSegment()
                updateVideoStretch()
                if let id = pauseSessionID {
                    GameShaderRuntime.shared.begin(settings: configSession, id: id)
                }
            }
            myLoadingView?.uninstall()
            myLoadingView = nil

            myToolbarView.refreshActionAvailability()

            startDate = Date()

            if let initialState = self.initialState {
                let loaded = RetroArchX.shared().loadState(from: initialState.statePath)
                if loaded { MainActor.assumeIsolated { AnalyticsService.shared.mark(\.used_save_state) } }
                let key = loaded ? "gamestate_state_loaded" : "gamestate_state_load_failed"
                let str = String(format: Bundle.localizedString(forKey: key), initialState.itemName)
                let msg = EmuInGameMessage(message: str, title: nil, type: loaded ? .info : .error, duration: 3.5, priority: 0)
                self.inGameInfoView.showMessage(msg)
            } else if !isTemporaryPreview, AppSettings.shared.autoSaveLoadState, let coreId = RetroArchX.shared().currentCoreItem?.coreId {
                let name = RetroRomGameStateItem.getAutoSaveStateName(romItem: romItem)
                let stateFolder = AppConfig.shared.statesFolder + coreId
                let autoPath = "\(stateFolder)/\(name).state"
                if RetroArchX.shared().loadState(from: autoPath) {
                    MainActor.assumeIsolated { AnalyticsService.shared.mark(\.used_save_state) }
                }
            }

            // Rebuild the engine cheat snapshot after the core starts. This must
            // load system-template states too; otherwise the toolbar badge and
            // enabled template cheats only become correct after opening the cheat page.
            // A Pro that expired or was refunded keeps only the free number of
            // cheats; someone who never had Pro keeps every cheat switched on before.
            // This completion runs on the main thread, like the UI work above.
            let proLapsed = MainActor.assumeIsolated { AppStorePurchaseManager.shared.isProLapsed }
            cheatSession?.reloadTemplateItems { [weak self] in
                guard proLapsed else { return }
                self?.cheatSession?.limitEnabledCheatsToFreeNumber()
            }
            if proLapsed {
                mameCheatSession?.limitRestorableToFreeNumber()
            }
            mameCheatSession?.gameDidStart()

            if core.coreId == "dosbox-pure" {
                self.useRetroArchOverlay = true
                self.useSpriteKitOverlay = false
            } else {
                let useRetroArchOverlay = self.useRetroArchOverlay
                let useSpriteKitOverlay = self.useSpriteKitOverlay
                self.useRetroArchOverlay = useRetroArchOverlay
                self.useSpriteKitOverlay = useSpriteKitOverlay
            }
        }

        view.addSubview(inGameInfoView)
        inGameInfoView.snp.makeConstraints { make in
            make.leading.equalTo(view.safeAreaLayoutGuide.snp.leading).offset(20)
            make.trailing.equalTo(view.safeAreaLayoutGuide.snp.trailing).offset(-20)
            make.bottom.equalTo(view.safeAreaLayoutGuide.snp.bottom).offset(-10)
            make.height.greaterThanOrEqualTo(25)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        if !loaded {
            if myLoadingView == nil, !closeFinished {
                myLoadingView = GamePageLoadingView(frame: .zero)
                if closeRequested {
                    myLoadingView?.messageLabel.text = Bundle.localizedString(forKey: "gamepage_game_closing")
                }
                myLoadingView?.install()
            }
        }

        // Apply persisted orientation lock on entry.
        applyOrientationLock()
    }


    /// Whether this core has on-screen controls whose layout can be edited.
    var canEditOverlayLayout: Bool {
        myOverlayView.overlayScene != nil
    }

    /// Shows this platform's control layouts; editing one returns to the list when done.
    func showOverlayLayoutList() {
        guard isGameReady, presentedViewController == nil,
              !RANetplayCoordinator.shared.isNetplayEnabled, !overlayLayoutEditController.isEditing else { return }
        let list = GameOverlayLayoutListViewController(session: myOverlayView.layoutSession)
        let card = GameOverlayLayoutListCardController(listController: list)
        #if DEBUG
        if AppConfig.isDebugToolsEnabled {
            card.debugCaptureOverlayHandler = { [weak self] in
                self?.captureOverlayLayoutScreenshotForFeatureGuide()
            }
        }
        #endif
        list.editHandler = { [weak self, weak card] request in
            guard let card else { return }
            // Keeps the game paused from the list closing until the editor takes over.
            let bridge = GamePauseCoordinator.shared.acquire(reason: "overlay-layout-list-to-edit")
            let closing = card.close { [weak self] in
                self?.editOverlayLayout(request)
                bridge?.release()
            }
            if !closing { bridge?.release() }
        }
        present(card, animated: true)
    }

    private func editOverlayLayout(_ request: GameOverlayLayoutListViewController.EditRequest) {
        let target: GameOverlayLayoutEditController.Target
        switch request {
        case .create:
            target = .create
        case .edit(let item):
            target = .edit(item)
        }
        overlayLayoutEditController.begin(target) { [weak self] _ in
            self?.showOverlayLayoutList()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        overlayLayoutEditController.viewDidLayout()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self else { return }
            // Commit the base controller's final video constraints before running frames.
            view.layoutIfNeeded()
            updateVideoStretch()
            if shaderPresentationCompletion != nil {
                DispatchQueue.main.async { [weak self] in self?.completeShaderPresentationRotation() }
            }
            if layoutEditingRestoration != nil {
                // Let UIKit finish its rotation transaction before presenting another card.
                DispatchQueue.main.async { [weak self] in self?.completeLayoutEditingRestoration() }
            } else if isGameReady, overlayLayoutEditController.isEditing {
                GamePauseCoordinator.shared.runFramesWhilePaused(keepMuted: myToolbarView.isGameMuted)
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        if isBeingDismissed || isMovingFromParent {
            closeGame()
        }

        // Restore free rotation for all other pages.
        AppDelegate.setOrientationLock(.allButUpsideDown)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        // The game is over once the page is gone, however it was closed.
        if isBeingDismissed || isMovingFromParent {
            hasLeftPresentation = true
            if Self.instance === self { GameHapticEngine.shared.stop() }
            releaseLaunchReservationIfClosed()
        }
    }

    /// Applies the current (runtime) landscape-lock state to the app-wide mask
    /// and this VC's `supportedInterfaceOrientations`.
    func applyOrientationLock(requestedOrientation: UIInterfaceOrientationMask? = nil,
                              onGeometryError: (@MainActor (Error) -> Void)? = nil) {
        setNeedsUpdateOfSupportedInterfaceOrientations()
        AppDelegate.setOrientationLock(supportedInterfaceOrientations,
                                       requestedOrientation: requestedOrientation, onGeometryError: onGeometryError)
    }

    /// Turns the screen for the control layout editor (portrait or landscape); nil gives
    /// rotation back to the device and the landscape lock.
    func setLayoutEditingOrientation(_ mask: UIInterfaceOrientationMask?) {
        guard layoutEditingOrientation != mask else { return }
        if layoutEditingOrientation == nil, mask != nil {
            layoutEditingReturnOrientation = view.window?.windowScene?.interfaceOrientation
        }
        layoutEditingOrientation = mask
        applyOrientationLock()
    }

    /// Finish rotation before presenting the layout list, keeping the editor's pause
    /// owner alive through the handoff. A geometry request itself is asynchronous.
    func restoreLayoutEditingOrientation(completion: @escaping () -> Void) {
        guard let scene = view.window?.windowScene, layoutEditingOrientation != nil else {
            setLayoutEditingOrientation(nil)
            completion()
            return
        }
        let target: UIInterfaceOrientationMask
        if isLandscapeLocked {
            target = .landscape
        } else {
            switch UIDevice.current.orientation {
            case .portrait: target = .portrait
            case .landscapeLeft, .landscapeRight: target = .landscape
            default:
                switch layoutEditingReturnOrientation ?? scene.interfaceOrientation {
                case .landscapeLeft, .landscapeRight: target = .landscape
                default: target = .portrait
                }
            }
        }
        layoutEditingOrientation = nil
        layoutEditingReturnOrientation = nil
        layoutEditingRestoration = (target, completion)
        applyOrientationLock(requestedOrientation: target) { [weak self] error in
            RetroGoLogger.game.error("Failed to restore layout editing orientation: \(error)")
            self?.completeLayoutEditingRestoration(force: true)
        }
        // No transition callback is sent if the requested orientation already matches.
        if target.contains(UIInterfaceOrientationMask(rawValue: 1 << scene.interfaceOrientation.rawValue)),
           transitionCoordinator == nil {
            completeLayoutEditingRestoration()
        }
    }

    private func completeLayoutEditingRestoration(force: Bool = false) {
        guard let restoration = layoutEditingRestoration else { return }
        if !force, let orientation = view.window?.windowScene?.interfaceOrientation {
            let current = UIInterfaceOrientationMask(rawValue: 1 << orientation.rawValue)
            guard restoration.mask.contains(current),
                  (view.bounds.width < view.bounds.height) == orientation.isPortrait else { return }
        }
        layoutEditingRestoration = nil
        view.layoutIfNeeded()
        if isGameReady {
            GamePauseCoordinator.shared.runFramesWhilePaused(keepMuted: myToolbarView.isGameMuted)
        }
        restoration.completion()
    }

    /// Toggles the runtime landscape lock (called by the toolbar button).
    func toggleLandscapeLock() {
        isLandscapeLocked.toggle()
        applyOrientationLock()
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if shaderPresentationActive { return .portrait }
        return layoutEditingOrientation ?? (isLandscapeLocked ? .landscape : .allButUpsideDown)
    }

    /// Keep the portrait override alive for the whole Shader navigation stack.
    func beginShaderPresentation(completion: @escaping (Error?) -> Void) {
        shaderReturnOrientation = view.window?.windowScene?.interfaceOrientation
        shaderPresentationActive = true
        shaderPresentationCompletion = completion
        applyOrientationLock(requestedOrientation: .portrait) { [weak self] error in
            guard let self, let completion = shaderPresentationCompletion else { return }
            shaderPresentationCompletion = nil
            RetroGoLogger.game.error("Failed to enter Shader portrait presentation: \(error)")
            endShaderPresentation()
            completion(error)
        }
        completeShaderPresentationRotation()
    }

    private func completeShaderPresentationRotation() {
        guard shaderPresentationActive, transitionCoordinator == nil,
              view.window?.windowScene?.interfaceOrientation == .portrait,
              view.bounds.width < view.bounds.height,
              let completion = shaderPresentationCompletion else { return }
        shaderPresentationCompletion = nil
        view.layoutIfNeeded()
        if isGameReady {
            GamePauseCoordinator.shared.runFramesWhilePaused(keepMuted: myToolbarView.isGameMuted)
        }
        completion(nil)
    }

    func endShaderPresentation() {
        guard shaderPresentationActive else { return }
        let target: UIInterfaceOrientationMask
        if isLandscapeLocked {
            target = .landscape
        } else {
            switch UIDevice.current.orientation {
            case .portrait: target = .portrait
            case .landscapeLeft, .landscapeRight: target = .landscape
            default:
                target = shaderReturnOrientation?.isLandscape == true ? .landscape : .portrait
            }
        }
        shaderPresentationActive = false
        shaderReturnOrientation = nil
        shaderPresentationCompletion = nil
        applyOrientationLock(requestedOrientation: target) { error in
            RetroGoLogger.game.error("Failed to restore Shader presentation orientation: \(error)")
        }
    }

    override func showInGameMessage(_ message: EmuInGameMessage) {
        if Thread.isMainThread {
            inGameInfoView.showMessage(message)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.inGameInfoView.showMessage(message)
            }
        }
    }

    /// A core cannot abort arbitrary ROM loading safely. Keep the page/render
    /// owner until the cancelled load has returned and RetroArch has unloaded it.
    func closeGame() {
        guard !closeRequested else { return }
        let wasReady = loaded
        if wasReady { AnalyticsService.shared.finishGame() }
        closeRequested = true
        endPauseSession()
        myToolbarView.closeButton.isEnabled = false
        myToolbarView.isUserInteractionEnabled = false
        myOverlayView.isUserInteractionEnabled = false
        NotificationCenter.default.post(name: .overlayMacroCancel, object: nil)

        if RetroArchX.shared().gameTransitionInProgress {
            myLoadingView?.messageLabel.text = Bundle.localizedString(forKey: "gamepage_game_closing")
            RetroArchX.shared().stop()
            return
        }

        if wasReady {
            // Do not touch cheats or save states during a background core load.
            RetroArchX.shared().clearCheats()
            mameCheatSession?.endSession()
            if !isTemporaryPreview && AppSettings.shared.autoSaveLoadState {
                let name = RetroRomGameStateItem.getAutoSaveStateName(romItem: romItem)
                _ = RetroRomFileManager.shared.saveState(rawName: name, showName: nil, sha256: romItem?.sha256, romKey: romItem?.key, autoSave: true)
                romItem?.pulseImage = !(romItem?.pulseImage ?? false)
            }
            RetroArchX.shared().stop()
        }
        finishClosing()
    }

    private func finishClosing() {
        guard !closeFinished else { return }
        closeRequested = true
        closeFinished = true
        AnalyticsService.shared.setInActiveGame(false)
        endPauseSession()
        myLoadingView?.uninstall()
        myLoadingView = nil
        GameHapticEngine.shared.stop()
        myOverlayView.endGame()
        releasePlatformOwnership()
        NotificationCenter.default.removeObserver(self)
        if isBeingPresented, let transitionCoordinator {
            transitionCoordinator.animate(alongsideTransition: nil) { [weak self] _ in
                self?.dismissClosedPage()
            }
            return
        }
        dismissClosedPage()
    }

    private func dismissClosedPage() {
        if hasLeftPresentation {
            releaseLaunchReservationIfClosed()
        } else if presentingViewController != nil, !isBeingDismissed {
            dismiss(animated: true) { [weak self] in self?.releaseLaunchReservationIfClosed() }
        } else if !isBeingDismissed {
            releaseLaunchReservationIfClosed()
        }
    }

    /// Rejected UIKit presentations never reach the normal disappearance path.
    fileprivate func verifyPresentationWasAccepted() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !closeRequested, presentingViewController == nil, !isBeingPresented else { return }
            RetroGoLogger.game.notice("Closing unpresented game page for core \(self.core.coreId, privacy: .public)")
            closeGame()
        }
    }

    /// A finished session must not reserve launch until ARC releases its page.
    private func releaseLaunchReservationIfClosed() {
        guard closeFinished, Self.instance === self else { return }
        Self.instance = nil
        if loaded { previewFinished?() }
        previewFinished = nil
        RetroGoLogger.game.debug("Released closed game page launch reservation for core \(self.core.coreId, privacy: .public)")
    }

    private func endPauseSession() {
        guard let id = pauseSessionID else { return }
        pauseSessionID = nil
        GameShaderRuntime.shared.end(id: id)
        GamePauseCoordinator.shared.endSession(id)
    }
}

extension GamePageViewController {
    @objc
    private func appWillResignActive() {
        if Self.instance == self, isGameReady {
            NotificationCenter.default.post(name: .overlayMacroCancel, object: nil)
            if let startDate = startDate {
                let diff = Date().timeIntervalSince(startDate)
                let seconds = Int(diff.rounded(.toNearestOrAwayFromZero))
                romItem?.updatePlayTime(seconds: seconds)
                self.startDate = nil
            }

            if !isTemporaryPreview && AppSettings.shared.autoSaveLoadState {
                let name = RetroRomGameStateItem.getAutoSaveStateName(romItem: romItem)
                _ = RetroRomFileManager.shared.saveState(rawName: name, showName: nil, sha256: romItem?.sha256, romKey: romItem?.key, autoSave: true)
                romItem?.pulseImage = !(romItem?.pulseImage ?? false)
            }

            if let id = pauseSessionID {
                GamePauseCoordinator.shared.setApplicationActive(false, for: id)
            }
        }
    }

    private var hasAnalyticsCover: Bool {
        guard let info = romItem?.coverInfo, !info.preferSnapshotOnly else { return false }
        return info.customFileName?.isEmpty == false || info.hasMatch
    }

    private var analyticsGameSource: AnalyticsEvent.GameSource {
        guard let romItem else { return .local }
        if romItem.remoteOnly { return .remoteCached }
        if romItem.remoteCopy != nil { return .remoteCopied }
        return .local
    }

    private func beginAnalyticsSegment() {
        let analytics = AnalyticsService.shared
        guard analytics.isConfigured else { return }
        analytics.beginGame(core: core, entry: analyticsEntry, cover: hasAnalyticsCover, source: analyticsGameSource)
        if GamePauseCoordinator.shared.isHoldingPause { analytics.pauseGame(true) }
        if cheatSession?.hasActiveCheat == true || mameCheatSession?.hasActiveCheat == true {
            analytics.mark(\.used_cheats)
        }
        if RANetplayCoordinator.shared.isNetplayEnabled { analytics.mark(\.used_netplay) }
        if GameShaderRuntime.shared.applied.preset != nil { analytics.mark(\.used_shader) }
        if myOverlayView.usesCustomLayout { analytics.mark(\.used_custom_overlay) }
    }

    @objc
    private func appWillBecomeActive() {
        if Self.instance == self, isGameReady {
            beginAnalyticsSegment()
            if self.startDate == nil {
                startDate = Date()
            }

            if let id = pauseSessionID {
                GamePauseCoordinator.shared.setApplicationActive(true, for: id)
            }
        }
    }

    @objc
    private func gameRumbleEnabledChanged() {
        guard Self.instance == self else { return }
        RetroArchX.shared().setPhoneRumbleEnabled(configSession.getGameRumbleEnabled())
    }

    func updateOverlayControllerMode(forTouchPlayer player: Int) {
        myOverlayView.overlayScene?.hidesPCEExtraButtons = GamePageOverlayConfig.usesTwoButtonPCEController(
            coreId: core.coreId, launchOptions: configSession.config.coreOptions ?? [:], touchPlayer: player
        )
    }

    @objc
    private func updateGameAudioVolume() {
        guard Self.instance === self, isGameReady else { return }
        RetroArchX.shared().updateGameAudioVolume(configSession.getGameAudioVolume())
    }

    @objc
    private func updateVideoStretch() {
        guard Self.instance === self, isGameReady else { return }
        let orientation = view.window?.windowScene?.interfaceOrientation
        let landscape: Bool
        if let orientation, orientation.isLandscape || orientation.isPortrait {
            landscape = orientation.isLandscape
        } else {
            let size = view.bounds.size
            guard size.width != size.height else { return }
            landscape = size.width > size.height
        }
        RetroArchX.shared().updateVideoStretch(configSession.getStretchVideoToFill(), landscape: landscape)
    }

    @objc
    private func overlayHapticLevelChanged() {
        guard Self.instance == self else { return }
        let engine = GameHapticEngine.shared
        engine.setLevel(configSession.getOverlayHapticLevel())
        // Lets the player feel the new level from the settings sheet.
        engine.impact()
    }

    @objc
    private func showInGameMessageNotification(_ notif: NSNotification) {
        guard let message = notif.object as? EmuInGameMessage else {
            return
        }
        showInGameMessage(message)
    }
}

/// Serial queue for CRC32 + cheat-template binding work, shared by game launch
/// and the cheat page so two bindings for one game never run at once.
enum GameLaunchBackgroundPreparation {
    static let queue = DispatchQueue(label: "com.retrogo.game-launch.preparation", qos: .utility)
}

extension RetroArchX {
    static func playGame(romUrl: URL?, core: EmuCoreInfoItem, preview: RomTransferBatch? = nil,
                         finished: (() -> Void)? = nil) {
        guard !shared().gameTransitionInProgress, GamePageViewController.instance == nil else { return }
        guard MainActor.assumeIsolated({ GameFreePlayQuota.allowLaunch(core: core) }) else { return }
        CoreBiosLaunchCheck.run(core: core) { missingBIOS in
            MameLaunchCheck.run(preview: preview == nil ? nil : romUrl, core: core) { missingMameBIOS in
                guard !shared().gameTransitionInProgress, GamePageViewController.instance == nil,
                      let presenter = UIViewController.currentActive() else { return }
                var entry = romUrl
                if let preview, let path = romUrl?.path, RetroRomMdsCueSheet.isNeeded(entryPath: path, core: core),
                   let cue = RetroRomMdsCueSheet.make(mdsPath: path, key: preview.root.lastPathComponent, temporaryFolder: preview.saves) {
                    entry = URL(fileURLWithPath: cue)
                }
                let controller = GamePageViewController(romUrl: entry, core: core)
                controller.previewBatch = preview
                controller.previewFinished = finished
                controller.analyticsEntry = preview != nil || romUrl == nil ? .other : .library
                controller.missingBIOS = missingBIOS || missingMameBIOS
                controller.modalPresentationStyle = .fullScreen
                presenter.present(controller, animated: true)
                controller.verifyPresentationWasAccepted()
            }
        }
    }

    static func playGame(romItem: RetroRomFileItem, core: EmuCoreInfoItem, initialState: RetroRomGameStateItem? = nil,
                         entry: AnalyticsEvent.Entry = .library) {
        if romItem.remoteOnly && romItem.remoteLease == nil {
            MainActor.assumeIsolated {
                guard let presenter = UIViewController.currentActive() else { return }
                playRemoteGame(key: romItem.key, from: presenter, entry: entry, core: core, initialState: initialState)
            }
            return
        }
        guard romItem.entryPath != nil else { return }
        guard !shared().gameTransitionInProgress, GamePageViewController.instance == nil else { return }
        guard MainActor.assumeIsolated({ GameFreePlayQuota.allowLaunch(core: core) }) else { return }
        // Cores that need a BIOS are checked for it, MAME sets for missing files.
        CoreBiosLaunchCheck.run(core: core) { missingBIOS in
            MameLaunchCheck.run(game: romItem, core: core) { missingMameBIOS in
                presentGame(romItem: romItem, core: core, initialState: initialState,
                            entry: initialState == nil ? entry : .saveState, missingBIOS: missingBIOS || missingMameBIOS)
            }
        }
    }

    private static func presentGame(romItem: RetroRomFileItem, core: EmuCoreInfoItem, initialState: RetroRomGameStateItem?,
                                    entry: AnalyticsEvent.Entry, missingBIOS: Bool) {
        guard !shared().gameTransitionInProgress, GamePageViewController.instance == nil else { return }
        guard let currentViewController = UIViewController.currentActive() else {
            return
        }

        let controller = GamePageViewController(romItem: romItem, core: core, initialState: initialState)
        controller.analyticsEntry = entry
        controller.missingBIOS = missingBIOS
        controller.modalPresentationStyle = .fullScreen
        currentViewController.present(controller, animated: true)
        controller.verifyPresentationWasAccepted()

        // CRC32 + cheat-template binding are launch-adjacent conveniences, not
        // launch requirements. Keep them on a serial utility queue so playing a
        // game stays instant even for large legacy ROMs.
        GameLaunchBackgroundPreparation.queue.async {
            do {
                try romItem.ensureCRC32()
                try GameCheatTemplateAutoBinder.shared.prepareBindingIfNeeded(game: romItem, core: core)
            } catch {
                RetroGoLogger.game.error("Failed to prepare launch metadata for \(romItem.itemName): \(String(describing: error))")
            }
        }
    }
}

#if DEBUG
extension GamePageViewController {
    func captureOverlayLayoutScreenshotForFeatureGuide() {
        let captureFrame = myOverlayView.debugControlsCaptureFrame(padding: 16)
        let session = myOverlayView.layoutSession
        let templateId = session.templateId
        let layoutKind = session.resolvedLayout().item == nil ? "default" : "custom"
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmmss"
        let stamp = formatter.string(from: Date())
        let name = "overlay_\(templateId)_\(layoutKind)_\(stamp)"

        if let url = FeatureScreenshotCapture.shared.saveScreenshot(
            of: myOverlayView,
            frame: captureFrame,
            name: name,
            opaque: true
        ) {
            AppToastManager.shared.toast("Saved: \(url.lastPathComponent)", context: .ui, level: .success)
        } else {
            AppToastManager.shared.toast("Failed to capture overlay screenshot", context: .ui, level: .error)
        }
    }
}
#endif
