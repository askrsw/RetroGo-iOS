//
//  GameConfigSession.swift
//  RetroGo
//
//  Created by haharsw on 2026/4/17.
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

import SQLite
import RACoordinator
import os

enum GameConfigScope: String {
    case global, core, game
}

/// Turbo auto-fire speed presets. The stored value is the `rawValue` (stable —
/// never renumber), not the underlying frames. `period`/`duty` are in emulator
/// frames: a cycle lasts `period` frames with `duty` of them held down, so the
/// fire rate is `frameRate / period` and is intentionally frame-relative (stable
/// across NTSC/PAL). One preset drives BOTH the on-screen overlay X/Y turbo and
/// the physical-controller X/Y turbo. `duty ≈ period/2` (≈50%); occupancy barely
/// affects feel, so it is not exposed separately. Tune the numbers freely.
enum TurboSpeed: Int, CaseIterable {
    case verySlow = 0
    case slow     = 1
    case medium   = 2   // default — matches the historical 4/2 value
    case fast     = 3
    case veryFast = 4

    static let `default`: TurboSpeed = .medium

    var period: Int {
        switch self {
        case .verySlow: return 12
        case .slow:     return 8
        case .medium:   return 4
        case .fast:     return 3
        case .veryFast: return 2
        }
    }

    var duty: Int {
        switch self {
        case .verySlow: return 6
        case .slow:     return 4
        case .medium:   return 2
        case .fast:     return 1
        case .veryFast: return 1
        }
    }
}

/// A controller type a player can pick for a core's ports, from "port_devices"
/// in the extra core info. RetroArch picks the core's device whose description
/// contains `name`; an empty name is the standard RetroPad.
struct GamePortDevice: Equatable {
    let name: String
    /// Has sticks the core reads, so the on-screen stick sends analog values.
    let analog: Bool
    let isDefault: Bool
}

extension EmuCoreInfoItem {
    var gamePortDevices: [GamePortDevice] {
        (portDevices ?? []).compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            return GamePortDevice(name: name,
                                  analog: (item["analog"] as? Bool) ?? false,
                                  isDefault: (item["default"] as? Bool) ?? false)
        }
    }

    var defaultPortDevice: GamePortDevice? {
        let devices = gamePortDevices
        return devices.first(where: \.isDefault) ?? devices.first
    }
}

final class GameConfigSession {
    let scope: GameConfigScope
    let core: EmuCoreInfoItem?
    let game: RetroRomFileItem?
    private(set) var config: RAConfig!
    var onConfigurableValueChanged: (() -> Void)?

    init(scope: GameConfigScope, core: EmuCoreInfoItem?, game: RetroRomFileItem?) {
        self.scope  = scope
        self.core   = core
        self.game   = game
        self.config = getConfig()
    }

    func reloadConfig() {
        config = getConfig()
    }

    func configRetroArch() {
        refreshInputBindingProfile()
        // Re-read persisted options for every launch, never a stale UI snapshot.
        config.coreOptionsCoreId = nil
        config.coreOptions = nil
        if let core, GameCoreOptionCatalog.resourceURL(coreId: core.coreId) != nil {
            config.coreOptionsCoreId = core.coreId
            config.coreOptions = [:]
            do {
                let options = try makeCoreOptionSession()
                config.coreOptions = Dictionary(uniqueKeysWithValues: options.catalog.groups.flatMap(\.options).map {
                    ($0.key, options.value(for: $0))
                })
            } catch {
                // A corrupt or unreadable preference falls back to the actual
                // core defaults, not old .opt files or a previous game's values.
                RetroGoLogger.coreOption.error("Failed to resolve launch options for \(core.coreId, privacy: .public): \(String(describing: error))")
            }
            // MAME's own cheat engine loads <cheatpath>/<set>.xml; it only runs with this on.
            // Hidden from the option page: RetroGo owns cheats (see MameCheatLibrary).
            if core.coreId == MameImportScreener.mameCoreId {
                config.coreOptions?["mame_cheats_enable"] = "enabled"
            }
        } else if let core {
            // No bundled catalog yet: still launch from the core's own defaults,
            // so values RetroArch flushed to .opt files on earlier runs never apply.
            config.coreOptionsCoreId = core.coreId
            config.coreOptions = [:]
        }
        config.keepOtherAudioPlaying = getKeepOtherAudioPlaying()
        config.gameAudioVolume = getGameAudioVolume()
        RetroArchX.shared().config(config)
        RetroArchX.shared().setPhoneRumbleEnabled(getGameRumbleEnabled())

        RAInputActionManager.shared().fastForwardMultiplierProvider = { [weak self] in
            guard let self = self else { return 2.0 }
            let multiplier = AppStoreProFeatureGate.effectiveFastForwardMultiplierForRuntime(getFastForwardMultiplier())
            if multiplier > 1 {
                DispatchQueue.main.async { AnalyticsService.shared.mark(\.used_fast_forward) }
            }
            return multiplier
        }

        applyTurboSpeedToEngine()
    }

    /// Pushes the resolved turbo speed to the engine-side (physical-controller)
    /// turbo ticker. The overlay's single-button and combo turbo is driven separately by the
    /// overlay scene. Both read the same `TurboSpeed` preset.
    func applyTurboSpeedToEngine() {
        let speed = getOverlayTurboSpeed()
        let manager = RAInputActionManager.shared()
        manager.turboPeriodFrames = UInt(speed.period)
        manager.turboDutyFrames = UInt(speed.duty)
    }

    func makeConfigData() -> [(section: GameConfigSection, entries: [GameConfigEntry])] {
        var array: [(section: GameConfigSection, entries: [GameConfigEntry])] = []

        let titleEntries = makeTitleConfigEntries()
        if let core, scope == .game, GameCoreOptionCatalog.resourceURL(coreId: core.coreId) != nil {
            titleEntries.last?.opensCoreOptions = true
        }
        if titleEntries.count > 0 {
            array.append((section: .title, entries: titleEntries))
        }

        let discEntries = makeDiscConfigEntries()
        if discEntries.count > 0 {
            array.append((section: .disc, entries: discEntries))
        }

        let restartRequiredEntries = makeRestartRequiredConfigEntries()
        if restartRequiredEntries.count > 0 {
            array.append((section: .restartRequired, entries: restartRequiredEntries))
        }

        array.append((section: .video, entries: makeVideoConfigEntries()))
        array.append((section: .audio, entries: makeAudioConfigEntries()))

        let overlayEntries = makeOverlayConfigEntries()
        if overlayEntries.count > 0 {
            array.append((section: .overlay, entries: overlayEntries))
        }

        let controllerEntries = makeControllerConfigEntries()
        if controllerEntries.count > 0 {
            array.append((section: .controller, entries: controllerEntries))
        }

        return array
    }
}

extension GameConfigSession {
    func getLogicThreadEnabled() -> Bool {
        config.logicThread
    }

    @discardableResult
    func setLogicThreadEnabled(value: Bool) -> Bool {
        let changed = getLogicThreadEnabled() != value
        config.logicThread = value
        return setOptionalValue(column: Self.threadEnabled, value: value, change: changed ? .runtimeEngine : nil)
    }

    /// Speeds offered by the settings page and the fast-forward button's long-press bubble.
    static let fastForwardMultiplierOptions: [Double] = [2, 3, 4, 6]

    func getFastForwardMultiplier() -> Double {
        config.fastForwardMultiplier
    }

    @discardableResult
    func setFastForwardMultiplier(value: Double) -> Bool {
        let changed = getFastForwardMultiplier() != value
        config.fastForwardMultiplier = value
        return setOptionalValue(column: Self.fastForwardMultiplier, value: value, change: changed ? .fastForwardConfig : nil)
    }

    func getVideoDriver() -> String {
        config.videoDriver
    }

    @discardableResult
    func setVideoDriver(value: String) -> Bool {
        let changed = getVideoDriver() != value
        config.videoDriver = value
        return setOptionalValue(column: Self.videoDriver, value: value, change: changed ? .runtimeEngine : nil)
    }

    func getStretchVideoToFill() -> Bool {
        resolvedValue(column: Self.stretchVideoToFill) ?? true
    }

    @discardableResult
    func setStretchVideoToFill(_ enabled: Bool) -> Bool {
        let changed = getStretchVideoToFill() != enabled
        guard setOptionalValue(column: Self.stretchVideoToFill, value: enabled,
                               change: changed ? .stretchVideoToFill : nil) else { return false }
        NotificationCenter.default.post(name: .stretchVideoToFillChanged, object: nil)
        return true
    }

    func getAudioDriver() -> String {
        config.audioDriver
    }

    func getKeepOtherAudioPlaying() -> Bool {
        resolvedValue(column: Self.keepOtherAudioPlaying) ?? true
    }

    @discardableResult
    func setKeepOtherAudioPlaying(_ enabled: Bool) -> Bool {
        setOptionalValue(column: Self.keepOtherAudioPlaying, value: enabled)
    }

    static let maximumGameAudioVolume = 200

    func getGameAudioVolume() -> Int {
        min(Self.maximumGameAudioVolume, max(0, resolvedValue(column: Self.gameAudioVolume) ?? 100))
    }

    @discardableResult
    func setGameAudioVolume(_ volume: Int) -> Bool {
        let clampedVolume = min(Self.maximumGameAudioVolume, max(0, volume))
        guard setOptionalValue(column: Self.gameAudioVolume, value: clampedVolume) else { return false }
        NotificationCenter.default.post(name: .gameAudioVolumeChanged, object: nil)
        return true
    }

    @discardableResult
    func setAudioDriver(value: String) -> Bool {
        config.audioDriver = value
        return setOptionalValue(column: Self.audioDriver, value: value)
    }

    /// Whether a new game session restores cheats that were enabled last time.
    /// Resolved across Global → Core → Game; defaults to enabled.
    func getAutoEnableCheats() -> Bool {
        resolvedValue(column: Self.autoEnableCheats) ?? true
    }

    @discardableResult
    func setAutoEnableCheats(value: Bool) -> Bool {
        setOptionalValue(column: Self.autoEnableCheats, value: value)
    }

    func getMuteOnFastForward() -> Bool {
        config.muteOnFastForward
    }

    @discardableResult
    func setMuteOnFastForward(value: Bool) -> Bool {
        let changed = getMuteOnFastForward() != value
        config.muteOnFastForward = value
        return setOptionalValue(column: Self.muteOnFastForward, value: value, change: changed ? .fastForwardConfig : nil)
    }

    func getOverlayTouchPlayer() -> Int {
        Int(config.overlayTouchPlayer)
    }

    @discardableResult
    func setOverlayTouchPlayer(value: Int) -> Bool {
        config.overlayTouchPlayer = Int32(value)
        return setOptionalValue(column: Self.overlayTouchPlayer, value: value)
    }

    /// Whether overlay X/Y allow the 0.15s "tap to latch" turbo shortcut. When
    /// off, X/Y are pure hold-to-burst. Persisted per cascade scope; defaults off.
    func getOverlayTurboTapLatch() -> Bool {
        config.overlayTurboTapLatch
    }

    @discardableResult
    func setOverlayTurboTapLatch(value: Bool) -> Bool {
        let changed = getOverlayTurboTapLatch() != value
        config.overlayTurboTapLatch = value
        let ok = setOptionalValue(column: Self.overlayTurboTapLatch, value: value, change: changed ? .turboTapLatch : nil)
        if ok {
            NotificationCenter.default.post(name: .overlayTurboTapLatchChanged, object: nil)
        }
        return ok
    }

    /// Resolved turbo speed preset (drives both overlay and physical-controller
    /// X/Y turbo). Falls back to the default tier for unknown stored values.
    func getOverlayTurboSpeed() -> TurboSpeed {
        TurboSpeed(rawValue: Int(config.overlayTurboSpeedTier)) ?? .default
    }

    @discardableResult
    func setOverlayTurboSpeed(_ speed: TurboSpeed) -> Bool {
        let changed = getOverlayTurboSpeed() != speed
        config.overlayTurboSpeedTier = Int32(speed.rawValue)
        let ok = setOptionalValue(column: Self.overlayTurboSpeed, value: speed.rawValue, change: changed ? .turboSpeed : nil)
        if ok {
            // Apply live to the engine ticker, then let the overlay rebuild its own
            // turbo timing via the notification.
            applyTurboSpeedToEngine()
            NotificationCenter.default.post(name: .overlayTurboSpeedChanged, object: nil)
        }
        return ok
    }

    /// Resolved haptic level of the on-screen controls (game over core over
    /// global). Read from SQLite each time, so a change at any scope shows up in
    /// the running game; it is not part of `RAConfig`.
    func getOverlayHapticLevel() -> GameHapticLevel {
        resolvedValue(column: Self.overlayHapticLevel).flatMap(GameHapticLevel.init(rawValue:)) ?? .default
    }

    @discardableResult
    func setOverlayHapticLevel(_ level: GameHapticLevel) -> Bool {
        let changed = getOverlayHapticLevel() != level
        let ok = setOptionalValue(column: Self.overlayHapticLevel, value: level.rawValue, change: changed ? .overlayHaptic : nil)
        if ok {
            NotificationCenter.default.post(name: .overlayHapticLevelChanged, object: nil)
        }
        return ok
    }

    /// Whether the phone rumbles when the game asks for it, for the player on the
    /// on-screen controls; resolved like `getOverlayHapticLevel()`. On by default.
    func getGameRumbleEnabled() -> Bool {
        resolvedValue(column: Self.gameRumbleEnabled) ?? true
    }

    @discardableResult
    func setGameRumbleEnabled(_ enabled: Bool) -> Bool {
        let ok = setOptionalValue(column: Self.gameRumbleEnabled, value: enabled)
        if ok {
            NotificationCenter.default.post(name: .gameRumbleEnabledChanged, object: nil)
        }
        return ok
    }

    /// The controller type every port of this core gets; nil when the core has no choice.
    /// Resolved like the other RAConfig values; an unknown stored name falls back to the default.
    func getPortDevice() -> GamePortDevice? {
        guard let core else { return nil }
        let devices = core.gamePortDevices
        return devices.first(where: { $0.name == config.portDevice }) ?? core.defaultPortDevice
    }

    /// Applies from the next launch: the core reads its port types while the game loads.
    @discardableResult
    func setPortDevice(_ device: GamePortDevice) -> Bool {
        config.portDevice = device.name
        return setOptionalValue(column: Self.portDevice, value: device.name)
    }

    func refreshInputBindingProfile(apply: Bool = false) {
        config.inputBindingProfile = resolvedInputBindingProfile()
        if apply {
            RAInputActionManager.shared().apply(config.inputBindingProfile, coreCapabilities: config.coreCaps, useLock: true)
        }
    }

    private var inputBindingChoiceStore: GamePlayerInputBindingSelectionStore? {
        guard let core else { return nil }
        return .init(templateId: GamePageOverlayConfig.resolvedOverlayName(core.overlayName), idiom: .current)
    }

    func inputBindingLayoutId(for port: Int) throws -> String? {
        let scopes = makeConfigScopeKeyPairs().reversed().filter { $0.scope != GameConfigScope.global.rawValue }
        return try inputBindingChoiceStore?.layoutId(port: port, scopes: Array(scopes))
    }

    func chooseInputBindingLayout(_ id: String?, for port: Int) throws {
        guard let key = resolveKey(), let store = inputBindingChoiceStore else { throw CocoaError(.coderInvalidValue) }
        try store.choose(layoutId: id, port: port, scope: scope.rawValue, key: key)
    }

    private func resolvedInputBindingProfile() -> RAInputBindingProfile? {
        guard let core else { return nil }
        let layouts = GameOverlayLayoutSession(core: core, game: game)
        do {
            var result: RAInputBindingProfile?
            for port in 0..<4 {
                let id = try inputBindingLayoutId(for: port)
                let layout = id.flatMap { layouts.layout(id: $0) }
                let profile = try GameLayoutInputBindingStore(templateId: layouts.templateId, idiom: layouts.idiom, layoutId: layout?.id)
                    .runtimeProfile(data: layout?.data)
                result = GameLayoutInputBindingStore.replacingPlayer(in: result, with: profile, port: port)
            }
            return result
        } catch {
            RetroGoLogger.game.error("Failed to load layout controller mapping: \(String(describing: error))")
            return nil
        }
    }
}

// MARK: - In-game toolbar layout (global scope only)

/// On-disk shape of the in-game toolbar layout — a single JSON blob so future toolbar
/// settings need no extra columns or migrations. Arrays hold `GameToolbarAction`
/// raw values.
private struct ToolbarLayout: Codable {
    // `pinned`/`overflow` are nil until the user actually reorders the menu in
    // the editor. nil means "never reordered" → the default rule (declaration
    // order) applies, so newly added actions land by declaration order. Once
    // set, the stored order wins and `reconcile`/priority governs new actions.
    // Toggling `hidden`/`lockLandscape` alone must NOT populate these.
    var pinned: [String]?
    var overflow: [String]?
    // Optional so blobs written before each field existed still decode (a
    // missing key reads as nil → treated as false). New toolbar settings should
    // follow the same pattern instead of adding columns/migrations.
    var hidden: Bool?
}

extension GameConfigSession {
    /// The in-game top toolbar layout is a single global preference — there is no
    /// per-core or per-game variant — persisted in the `global` scope row of
    /// `romconfig` as one JSON blob (`toolbar_layout`). (The cascade machinery still
    /// allows adding per-scope overrides later without a migration.) This is App
    /// UI chrome, not engine config, so it is read/written directly and
    /// intentionally never enters `RAConfig`.
    ///
    /// Reads the toolbar action split plus whether the user has reordered the menu.
    /// - Not reordered (`isCustomized == false`): the default split (declaration
    ///   order). New actions appear by declaration order; callers may apply
    ///   default-only layout rules (e.g. the iPad `setting` anchor).
    /// - Reordered (`isCustomized == true`): the stored order reconciled against
    ///   the current action set (`GameToolbarAction.reconcile` → priority governs
    ///   where new actions land). Default rules no longer apply.
    static func globalToolbarActions() -> (pinned: [GameToolbarAction], overflow: [GameToolbarAction], isCustomized: Bool) {
        guard
            let layout = readToolbarLayout(),
            let storedPinned = layout.pinned,
            let storedOverflow = layout.overflow
        else {
            let split = GameToolbarAction.defaultSplit()
            return (split.pinned, split.overflow, false)
        }
        let pinned = storedPinned.compactMap(GameToolbarAction.init(rawValue:))
        let overflow = storedOverflow.compactMap(GameToolbarAction.init(rawValue:))
        let split = GameToolbarAction.reconcile(pinned: pinned, overflow: overflow)
        return (split.pinned, split.overflow, true)
    }

    /// Whether the in-game top bar is collapsed to just the close + more
    /// buttons. Persisted globally; defaults to shown.
    static var globalToolbarHidden: Bool {
        readToolbarLayout()?.hidden ?? false
    }

    /// Persists the pinned set (capped at `GameToolbarAction.maxPinned`; any excess
    /// is pushed to the front of the overflow) and the ordered overflow,
    /// preserving the other flags, then posts `.gameToolbarLayoutChanged`.
    @discardableResult
    static func setGlobalToolbar(pinned: [GameToolbarAction], overflow: [GameToolbarAction]) -> Bool {
        // pinned + overflow must be a duplicate-free partition of the action set.
        // A duplicate means a caller bug (e.g. a broken drag handler); trap it in
        // DEBUG rather than letting `reconcile` silently drop it on the next read.
        let combined = pinned + overflow
        assert(Set(combined).count == combined.count,
               "setGlobalToolbar: pinned/overflow contain a duplicate action — caller bug")

        let cappedPinned = Array(pinned.prefix(GameToolbarAction.maxPinned))
        let fullOverflow = Array(pinned.dropFirst(GameToolbarAction.maxPinned)) + overflow
        let ok = mutateToolbarLayout {
            $0.pinned = cappedPinned.map(\.rawValue)
            $0.overflow = fullOverflow.map(\.rawValue)
        }
        if ok {
            NotificationCenter.default.post(name: .gameToolbarLayoutChanged, object: nil)
        }
        return ok
    }

    /// Clears the stored menu order (back to nil), so the layout reverts to the
    /// default rule (declaration order). Preserves hidden/lockLandscape. Posts
    /// `.gameToolbarLayoutChanged` so the live toolbar rebuilds.
    @discardableResult
    static func resetGlobalToolbarOrder() -> Bool {
        let ok = mutateToolbarLayout {
            $0.pinned = nil
            $0.overflow = nil
        }
        if ok {
            NotificationCenter.default.post(name: .gameToolbarLayoutChanged, object: nil)
        }
        return ok
    }

    /// Persists the hidden flag, preserving everything else. Does not post
    /// `.gameToolbarLayoutChanged` — the toolbar toggles this itself and animates the
    /// transition in place.
    @discardableResult
    static func setGlobalToolbarHidden(_ hidden: Bool) -> Bool {
        mutateToolbarLayout { $0.hidden = hidden }
    }

    /// Read-modify-write of the global toolbar layout blob: starts from the stored
    /// blob (or the default split when nothing is customized), applies `mutate`,
    /// and writes it back. Keeps every setter from having to re-specify all the
    /// other fields.
    @discardableResult
    private static func mutateToolbarLayout(_ mutate: (inout ToolbarLayout) -> Void) -> Bool {
        var layout = readToolbarLayout() ?? defaultToolbarLayout()
        mutate(&layout)
        return writeToolbarLayout(layout)
    }

    /// A blank layout for first-time mutation of a non-order setting: pinned /
    /// overflow stay nil so toggling hidden/lock alone never counts as a menu
    /// reorder (which would otherwise flip `isCustomized` and change how future
    /// actions are placed).
    private static func defaultToolbarLayout() -> ToolbarLayout {
        ToolbarLayout(pinned: nil, overflow: nil, hidden: false)
    }

    // The global toolbar row is read/written directly rather than through a
    // `GameConfigSession(scope:.global)` instance — constructing one runs the
    // full `getConfig()` cascade (several plucks to build an `RAConfig`), which
    // is pure waste when we only touch one column on every toolbar interaction.
    private static var globalToolbarQuery: SQLite.Table {
        romConfigTable.filter(configScope == GameConfigScope.global.rawValue && key == "global")
    }

    private static func readToolbarLayout() -> ToolbarLayout? {
        do {
            guard
                let row = try RetroRomPersistence.sqlite.pluck(globalToolbarQuery),
                let data = row[toolbarLayout]
            else { return nil }
            return try? JSONDecoder().decode(ToolbarLayout.self, from: data)
        } catch {
            return nil
        }
    }

    @discardableResult
    private static func writeToolbarLayout(_ layout: ToolbarLayout) -> Bool {
        guard let data = try? JSONEncoder().encode(layout) else { return false }
        let db = RetroRomPersistence.sqlite
        do {
            if try db.pluck(globalToolbarQuery) != nil {
                try db.run(globalToolbarQuery.update(updateAt <- Date(), toolbarLayout <- data))
            } else {
                try db.run(romConfigTable.insert(
                    key <- "global",
                    configScope <- GameConfigScope.global.rawValue,
                    updateAt <- Date(),
                    toolbarLayout <- data
                ))
            }
            return true
        } catch {
            return false
        }
    }
}

private extension GameConfigSession {
    func getConfig() -> RAConfig {
        let pairs = makeConfigScopeKeyPairs()
        var cfg   = makeDefaultConfig()

        do {
            let db = RetroRomPersistence.sqlite
            for pair in pairs {
                let alice = Self.romConfigTable.filter(Self.configScope == pair.scope && Self.key == pair.key)
                if let row = try db.pluck(alice) {
                    apply(row: row, to: &cfg)
                }
            }
        } catch {
        #if DEBUG
            fatalError(error.localizedDescription)
        #else
            return cfg
        #endif
        }

        if let core {
            if core.supportsLogicThread == false {
                cfg.logicThread = false
            }
            // Unset, or a name this core does not list, means the core's default
            // (an empty name is the standard RetroPad, not "unset").
            let devices = core.gamePortDevices
            if !devices.contains(where: { $0.name == cfg.portDevice }) {
                cfg.portDevice = core.defaultPortDevice?.name
            }
            if core.isHWRender {
                cfg.videoDriver = RetroArchX.shared().defaultVideoDriver()
            }
        }

        cfg.inputBindingProfile = resolvedInputBindingProfile()
        return cfg
    }

    func makeConfigScopeKeyPairs() -> [(scope: String, key: String)] {
        var pairs: [(scope: String, key: String)] = [
            (scope: GameConfigScope.global.rawValue, key: "global"),
        ]
        if let core = core {
            pairs.append((scope: GameConfigScope.core.rawValue, key: core.coreId))
        }
        if let game = game {
            pairs.append((scope: GameConfigScope.game.rawValue, key: game.key))
        }
        return pairs
    }

    func makeDefaultConfig() -> RAConfig {
        let cfg = RAConfig()

        cfg.logicThread = core?.supportsLogicThread ?? false
        cfg.videoDriver = RetroArchX.shared().defaultVideoDriver()
        cfg.audioDriver = RetroArchX.shared().defaultAudioDriver()

        cfg.fastForwardMultiplier = 2.0
        cfg.muteOnFastForward     = false
        cfg.overlayTouchPlayer    = 0
        cfg.overlayTurboTapLatch  = false
        cfg.overlayTurboSpeedTier = Int32(TurboSpeed.default.rawValue)

        if let core {
            let coreCap = RAInputCoreCapabilities()
            coreCap.supportsAnalog = core.supportsAnalog
            coreCap.allowsDefaultTurboXYHijack = core.allowsDefaultTurboXYHijack
            cfg.coreCaps = coreCap
        }
        return cfg
    }

    func apply(row: Row, to config: inout RAConfig) {
        if let v = row[Self.threadEnabled] {
            config.logicThread = v
        }
        if let v = row[Self.fastForwardMultiplier] {
            config.fastForwardMultiplier = v
        }
        if let v = row[Self.videoDriver] {
            config.videoDriver = v
        }
        if let v = row[Self.audioDriver] {
            config.audioDriver = v
        }
        if let v = row[Self.muteOnFastForward] {
            config.muteOnFastForward = v
        }
        if let v = row[Self.overlayTouchPlayer] {
            config.overlayTouchPlayer = Int32(v)
        }
        if let v = row[Self.overlayTurboTapLatch] {
            config.overlayTurboTapLatch = v
        }
        if let v = row[Self.overlayTurboSpeed] {
            config.overlayTurboSpeedTier = Int32(v)
        }
        if let v = row[Self.portDevice] {
            config.portDevice = v
        }
    }
}

private extension GameConfigSession {
    func resolveKey() -> String? {
        switch scope {
        case .global: return "global"
        case .core: return core?.coreId
        case .game: return game?.key
        }
    }

    func query(scope: GameConfigScope, key: String) -> SQLite.Table {
        Self.romConfigTable.filter(Self.configScope == scope.rawValue && Self.key == key)
    }

    /// The value of a column after the global, core and game rows, for settings kept out of `RAConfig`.
    func resolvedValue<T: Value>(column: SQLite.Expression<T?>) -> T? {
        var value: T?
        do {
            let db = RetroRomPersistence.sqlite
            for pair in makeConfigScopeKeyPairs() {
                let alice = Self.romConfigTable.filter(Self.configScope == pair.scope && Self.key == pair.key)
                if let v = try db.pluck(alice.select(column))?[column] {
                    value = v
                }
            }
        } catch {
            RetroGoLogger.game.error("Failed to read config value: \(error.localizedDescription, privacy: .public)")
        }
        return value
    }

    func getOptionalValue<T: Value>(column: SQLite.Expression<T?>) -> T? {
        guard let key = resolveKey() else {
            return nil
        }

        let db = RetroRomPersistence.sqlite
        let alice = query(scope: scope, key: key)
        do {
            return try db.pluck(alice)?[column]
        } catch {
        #if DEBUG
            fatalError(error.localizedDescription)
        #else
            return nil
        #endif
        }
    }

    private func recordSettingChange(_ change: AnalyticsEvent.ConfigChange) {
        DispatchQueue.main.async {
            AnalyticsService.shared.use(.gameConfigEdit, detail: .setting(change), result: .completed)
        }
    }

    @discardableResult
    func setOptionalValue<T: Value>(column: SQLite.Expression<T?>, value: T?,
                                    change: AnalyticsEvent.ConfigChange? = nil) -> Bool {
        guard let key = resolveKey() else {
            return false
        }

        let db = RetroRomPersistence.sqlite
        let alice = query(scope: scope, key: key)
        do {
            if try db.pluck(alice) != nil {
                let sql = alice.update(
                    Self.updateAt <- Date(),
                    column <- value
                )
                try db.run(sql)
            } else {
                let sql = Self.romConfigTable.insert(
                    Self.key <- key,
                    Self.configScope <- scope.rawValue,
                    Self.updateAt <- Date(),
                    column <- value
                )
                try db.run(sql)
            }
            if let change { recordSettingChange(change) }
            onConfigurableValueChanged?()
            return true
        } catch {
        #if DEBUG
            fatalError(error.localizedDescription)
        #else
            return false
        #endif
        }
    }
}

extension GameConfigSession {
    /// Returns true if this scope's row has at least one setting managed by
    /// `GameConfigViewController` explicitly stored (excluding `toolbar_layout`
    /// and `core_options`, which have their own management and reset UIs).
    func hasOwnConfigurableOverrides() -> Bool {
        guard let key = resolveKey() else { return false }
        let db = RetroRomPersistence.sqlite
        do {
            guard let row = try db.pluck(query(scope: scope, key: key)) else { return false }
            let hasCommonOverride =
                row[Self.fastForwardMultiplier] != nil ||
                row[Self.stretchVideoToFill] != nil ||
                row[Self.videoDriver] != nil ||
                row[Self.audioDriver] != nil ||
                row[Self.muteOnFastForward] != nil ||
                row[Self.overlayTouchPlayer] != nil ||
                row[Self.overlayTurboTapLatch] != nil ||
                row[Self.overlayTurboSpeed] != nil ||
                row[Self.autoEnableCheats] != nil ||
                row[Self.overlayHapticLevel] != nil ||
                row[Self.gameRumbleEnabled] != nil ||
                row[Self.keepOtherAudioPlaying] != nil ||
                row[Self.gameAudioVolume] != nil ||
                row[GameShaderStore.column] != nil
            if hasCommonOverride { return true }
            if scope != .global {
                return row[Self.threadEnabled] != nil || row[Self.portDevice] != nil
            }
            return false
        } catch {
            RetroGoLogger.game.error("Failed to check config overrides for \(self.scope.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Clears only the columns managed by `GameConfigViewController` for this scope,
    /// preserving `toolbar_layout` and `core_options`. Deletes the row if nothing remains.
    @discardableResult
    func resetOwnConfigurableValues() -> Bool {
        guard let key = resolveKey() else { return false }
        let db = RetroRomPersistence.sqlite
        let target = query(scope: scope, key: key)
        // A reset can remove overrides without changing the resolved values.
        let latch = getOverlayTurboTapLatch()
        let speed = getOverlayTurboSpeed()
        let stretch = getStretchVideoToFill()
        let fast = (getFastForwardMultiplier(), getMuteOnFastForward())
        let engine = (getVideoDriver(), getLogicThreadEnabled())
        let haptic = getOverlayHapticLevel()
        do {
            try db.transaction {
                guard let row = try db.pluck(target) else { return }
                let keepToolbar = row[Self.toolbarLayout] != nil
                let keepCoreOptions = row[Self.coreOptions] != nil
                if !keepToolbar && !keepCoreOptions {
                    try db.run(target.delete())
                } else {
                    var setters: [SQLite.Setter] = [
                        Self.updateAt <- Date(),
                        Self.fastForwardMultiplier <- nil,
                        Self.stretchVideoToFill <- nil,
                        Self.videoDriver <- nil,
                        Self.audioDriver <- nil,
                        Self.muteOnFastForward <- nil,
                        Self.overlayTouchPlayer <- nil,
                        Self.overlayTurboTapLatch <- nil,
                        Self.overlayTurboSpeed <- nil,
                        Self.autoEnableCheats <- nil,
                        Self.overlayHapticLevel <- nil,
                        Self.gameRumbleEnabled <- nil,
                        Self.keepOtherAudioPlaying <- nil,
                        Self.gameAudioVolume <- nil,
                        GameShaderStore.column <- nil,
                    ]
                    if scope != .global {
                        setters.append(Self.threadEnabled <- nil)
                        setters.append(Self.portDevice <- nil)
                    }
                    try db.run(target.update(setters))
                }
            }
            reloadConfig()
            if latch != getOverlayTurboTapLatch() { recordSettingChange(.turboTapLatch) }
            if speed != getOverlayTurboSpeed() { recordSettingChange(.turboSpeed) }
            if stretch != getStretchVideoToFill() { recordSettingChange(.stretchVideoToFill) }
            if fast != (getFastForwardMultiplier(), getMuteOnFastForward()) { recordSettingChange(.fastForwardConfig) }
            if engine != (getVideoDriver(), getLogicThreadEnabled()) { recordSettingChange(.runtimeEngine) }
            if haptic != getOverlayHapticLevel() { recordSettingChange(.overlayHaptic) }
            onConfigurableValueChanged?()
            return true
        } catch {
            RetroGoLogger.game.error("Failed to reset config for \(self.scope.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

extension GameConfigSession {
    func makeCoreOptionSession() throws -> GameCoreOptionSession {
        guard let core, scope != .global, let scopeKey = resolveKey() else {
            throw GameCoreOptionCatalog.CatalogError.invalidCatalog
        }
        let catalog = try GameCoreOptionCatalog.load(coreId: core.coreId)
        let db = RetroRomPersistence.sqlite
        let currentQuery = query(scope: scope, key: scopeKey)
        let current = try GameCoreOptionOverrides.decode(db.pluck(currentQuery)?[Self.coreOptions])
        var inherited: [String: String] = [:]
        if scope == .game {
            let coreRow = try db.pluck(query(scope: .core, key: core.coreId))
            inherited = try GameCoreOptionOverrides.decode(coreRow?[Self.coreOptions]).cores[core.coreId] ?? [:]
        }
        let session = GameCoreOptionSession(catalog: catalog, overrides: current.cores[core.coreId] ?? [:], inherited: inherited) { [self] values in
            // Read-modify-write inside one transaction preserves other cores and columns.
            try db.transaction {
                let row = try db.pluck(currentQuery)
                var stored = try GameCoreOptionOverrides.decode(row?[Self.coreOptions])
                stored.cores[core.coreId] = values.isEmpty ? nil : values
                let data: Data? = stored.cores.isEmpty ? nil : try JSONEncoder().encode(stored)
                if row != nil {
                    try db.run(currentQuery.update(Self.coreOptions <- data, Self.updateAt <- Date()))
                } else if data != nil {
                    try db.run(Self.romConfigTable.insert(Self.key <- scopeKey, Self.configScope <- scope.rawValue, Self.updateAt <- Date(), Self.coreOptions <- data))
                }
            }
        }
        // Only the running game's own session resolves to what the core is using;
        // editing core scope while a game has its own overrides must not leak in.
        let ra = RetroArchX.shared()
        if GamePageViewController.instance?.configSession === self, !ra.dummyCoreRunning,
           ra.currentCoreItem?.coreId == core.coreId {
            session.liveApply = { key, value in
                RetroArchX.shared().updateRunningCoreOption(value, forKey: key)
            }
        }
        return session
    }

    // v3
    static let key              = RetroRomPersistence.key
    static let updateAt         = RetroRomPersistence.updateAt
    static let configScope      = SQLite.Expression<String>("scope")
    static let threadEnabled    = SQLite.Expression<Bool?>("thread_enabled")
    static let fastForwardMultiplier = SQLite.Expression<Double?>("fast_forward_multiplier")
    static let stretchVideoToFill = SQLite.Expression<Bool?>("stretch_video_to_fill")

    // v4
    static let videoDriver         = SQLite.Expression<String?>("video_driver")
    static let audioDriver         = SQLite.Expression<String?>("audio_driver")
    static let muteOnFastForward   = SQLite.Expression<Bool?>("mute_on_fastforward")
    static let overlayTouchPlayer  = SQLite.Expression<Int?>("overlay_touch_player")

    // v5
    static let toolbarLayout = SQLite.Expression<Data?>("toolbar_layout")
    static let overlayTurboTapLatch = SQLite.Expression<Bool?>("overlay_turbo_tap_latch")
    static let overlayTurboSpeed = SQLite.Expression<Int?>("overlay_turbo_speed")

    // v6
    static let autoEnableCheats = SQLite.Expression<Bool?>("auto_enable_cheats")

    // v7
    static let coreOptions = SQLite.Expression<Data?>("core_options")

    // v9
    static let overlayHapticLevel = SQLite.Expression<Int?>("overlay_haptic_level")
    static let gameRumbleEnabled = SQLite.Expression<Bool?>("game_rumble_enabled")
    static let portDevice = SQLite.Expression<String?>("port_device")

    // v11
    static let keepOtherAudioPlaying = SQLite.Expression<Bool?>("keep_other_audio_playing")
    static let gameAudioVolume = SQLite.Expression<Int?>("game_audio_volume")

    /*
     * key, configScope, updateAt
     * v3: threadEnabled, fastForwardMultiplier
     * v4: videoDriver, audioDriver, muteOnFastForward,
     *     overlayTouchPlayer (input_binding_profile retired in v10)
     * v5: toolbarLayout, overlayTurboTapLatch, overlayTurboSpeed
     * v6: autoEnableCheats
     * v7: coreOptions
     * v9: overlayHapticLevel, gameRumbleEnabled, portDevice
     * v10: per-player mapping choices in input_binding_layout_choice (separate table)
     * v11: shader_config stores one optional Shader selection and its parameters per scope (RetroRomPersistence+v11).
     *      stretch_video_to_fill allows live stretching when the orientations match.
     *      keepOtherAudioPlaying and gameAudioVolume control mixing and core output gain.
     */
    static let romConfigTable   = SQLite.Table("romconfig")

    static func deleteGameConfig(_ key: String) throws {
        let db = RetroRomPersistence.sqlite
        let alice = Self.romConfigTable.filter(Self.key == key && Self.configScope == "game")
        try db.run(alice.delete())
    }
}
