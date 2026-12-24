//
//  AnalyticsEvent.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/13.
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

import Foundation
import RACoordinator

enum AnalyticsEvent: String, Codable, CaseIterable, Sendable {
    case sessionStart = "session_start"
    case gameSession = "game_session"
    case romImport = "rom_import"
    case proGate = "pro_gate"
    case paywallAction = "paywall_action"
    case coverResolveSummary = "cover_resolve_summary"
    case coverEditAction = "cover_edit_action"
    case libraryAppearanceChange = "library_appearance_change"
    case defaultCoreChange = "default_core_change"
    case featureUse = "feature_use"
    case sampleLibraryAction = "sample_library_action"

    enum LibraryView: String, Codable, Sendable {
        case icon, list, tree
        case systemFiles = "system_files"
    }

    enum LibraryGroup: String, Codable, Sendable {
        case folder, core, tag
    }

    enum FeatureUse: String, Codable, CaseIterable, Sendable {
        case discoverTab = "discover_tab"
        case odrDownload = "odr_download"
        case mameRomsetManager = "mame_romset_manager"
        case cheatBrowse = "cheat_browse"
        case overlayEditor = "overlay_editor"
        case controllerMapping = "controller_mapping"
        case toolbarCustomize = "toolbar_customize"
        case gameConfigEdit = "game_config_edit"
        case coreOptions = "core_options"
        case shaderPicker = "shader_picker"
        case featureDetail = "feature_detail"
        case coreDetail = "core_detail"
        case defaultCoresPage = "default_cores_page"
        case globalGameSettings = "global_game_settings"
        case globalLibraryAppearance = "global_library_appearance"
        case versionHistory = "version_history"
        case about
        case rateApp = "rate_app"
    }

    static func librarySizeBucket(_ count: Int) -> String {
        switch count {
        case ...0: "0"
        case 1...10: "1-10"
        case 11...50: "11-50"
        case 51...200: "51-200"
        default: "200+"
        }
    }

    static func importCountBucket(_ count: Int) -> String {
        switch count {
        case ...0: "0"
        case 1: "1"
        case 2...5: "2-5"
        case 6...20: "6-20"
        case 21...100: "21-100"
        default: "100+"
        }
    }

    static func searchResultBucket(_ count: Int) -> String {
        switch count {
        case ...0: "0"
        case 1...5: "1-5"
        case 6...20: "6-20"
        default: "20+"
        }
    }
}

extension AnalyticsEvent {
    enum Entry: String, Codable { case recents, library, other, saveState = "save_state" }
    enum Failure: String, Codable {
        case missingBIOS = "missing_bios"
        case coreLoad = "core_load_failed"
        case romLoad = "rom_load_failed"
        case other
    }
    enum Source: String, Codable { case file, folder, inbox }
    enum Feature: String, Codable {
        case paidCore = "paid_core"
        case cheats
        case fastForward = "fast_forward"
        case manualSaveSlot = "manual_save_slot"
        case saveStateOverwrite = "save_state_overwrite"
        case controllerMapping = "controller_mapping"
        case overlayLayout = "overlay_layout"
        case overlayLayoutEditing = "overlay_layout_editing"
        case overlayLayoutSelection = "overlay_layout_selection"
    }
    enum Presentation: String, Codable { case silent, toast, alert, purchasePage = "purchase_page" }
    enum Action: String, Codable, CaseIterable {
        case bannerShown = "welcome_banner_shown"
        case bannerTap = "welcome_banner_tap"
        case view, dismiss
        case selectPlan = "select_plan"
        case startPurchase = "start_purchase"
        case purchaseSuccess = "purchase_success"
        case purchaseCancelled = "purchase_cancelled"
        case purchaseFailed = "purchase_failed"
        case restoreSuccess = "restore_success"
        case restoreEmpty = "restore_empty"
        case restoreFailed = "restore_failed"
    }
    enum Product: String, Codable {
        case none = ""
        case monthly = "pro_monthly"
        case yearly = "pro_yearly"
        case lifetime = "pro_lifetime"
        case welcome = "pro_lifetime_welcome"
    }
    enum PaywallEntry: String, Codable {
        case settings, other, gate = "pro_gate", banner = "welcome_banner"
    }
    enum Origin {
        case settings, other, gate(Feature), banner
    }
    enum ErrorCode: String, Codable {
        case unavailable, verification, inactive, busy, network, store, unknown
    }

    struct Game: Codable {
        let core_id: String
        let platform: String
        let entry: Entry
        var play_ms = 0
        let load_failed: Bool
        let fail_reason: Failure?
        var used_gamepad = false
        var used_fast_forward = false
        var used_cheats = false
        var used_save_state = false
        var used_netplay = false
        var used_shader = false
        var used_custom_overlay = false
        let has_cover: Bool
        var is_pro: Bool

        init(core: EmuCoreInfoItem, entry: Entry, cover: Bool, pro: Bool, failure: Failure? = nil) {
            core_id = core.coreId
            platform = core.systemID ?? core.coreId
            self.entry = entry
            has_cover = cover
            is_pro = pro
            fail_reason = failure
            load_failed = failure != nil
        }
    }

    struct Import: Codable {
        let source: Source
        let count_bucket: String
        let imported_count: Int
        let auto_core_matched_count: Int
        let failed_count: Int

        init(source: Source, imported: Int, matched: Int, failed: Int) {
            self.source = source
            imported_count = max(0, imported)
            failed_count = max(0, failed)
            auto_core_matched_count = min(imported_count, max(0, matched))
            count_bucket = AnalyticsEvent.importCountBucket(imported_count + failed_count)
        }
    }

    struct Gate: Codable {
        let feature: Feature
        let core_id: String?
        let platform: String?
        let presentation: Presentation
        let paywall_shown: Bool
        let session_game_count: Int

        init(feature: Feature, core: EmuCoreInfoItem?, presentation: Presentation, count: Int) {
            self.feature = feature
            core_id = core?.coreId
            platform = core?.systemID ?? core?.coreId
            self.presentation = presentation
            paywall_shown = presentation == .purchasePage
            session_game_count = count
        }
    }

    struct Paywall: Codable {
        let action: Action
        let product_kind: Product
        let is_welcome_offer: Bool
        let has_free_trial: Bool
        let entry: PaywallEntry
        let trigger_feature: Feature?
        let error_code: ErrorCode?

        init(_ action: Action, origin: Origin, product: Product, trial: Bool, error: ErrorCode? = nil) {
            self.action = action
            product_kind = product
            is_welcome_offer = product == .welcome
            has_free_trial = trial
            error_code = error
            switch origin {
            case .gate(let feature):
                entry = .gate
                trigger_feature = feature
            case .settings:
                entry = .settings
                trigger_feature = nil
            case .banner:
                entry = .banner
                trigger_feature = nil
            case .other:
                entry = .other
                trigger_feature = nil
            }
        }
    }
}

extension AnalyticsEvent {
    struct CoverSummary: Codable, Sendable {
        var total_requests = 0
        var hit_crc32 = 0
        var hit_mame = 0
        var hit_localized = 0
        var miss_count = 0
        var github_ok = 0
        var jsdelivr_ok = 0
        var circuit_tripped = false
        var avg_load_ms = 0
    }

    enum CoverAction: String, Codable {
        case onlineSearch = "online_search", onlineSelect = "online_select"
        case customPhoto = "custom_photo", clearCover = "clear_cover"
        case featuredCover = "featured_cover"
    }

    struct CoverEdit: Codable {
        let action: CoverAction
        let result_bucket: String
        let platform: String?
    }

    enum AppearanceScope: String, Codable { case global, folder, recents }
    enum Setting: String, Codable {
        case displayMode = "display_mode", groupMode = "group_mode"
        case coverPriority = "cover_priority", aspectRatio = "aspect_ratio"
        case gridDensity = "grid_density", dualSections = "dual_sections"
        case largeCards = "large_cards", folderIcon = "folder_icon", reset
    }
    enum AppearanceValue: String, Codable {
        case icon, list, tree, folder, core, tag, square, portrait, landscape
        case large, medium, compact, on, off, `default`
        case coverFirst = "cover_first", snapshotFirst = "snapshot_first"
        case symbol = "sf_symbol", customImage = "custom_image"
    }
    struct Appearance: Codable {
        let scope: AppearanceScope
        let setting: Setting
        let value: AppearanceValue
    }

    enum CoreScope: String, Codable { case platformDefault = "platform_default", folder, game }
    struct CoreChange: Codable {
        let scope: CoreScope
        let platform: String
        let core_id: String
    }

    enum ConfigChange: String, CaseIterable, Sendable {
        case turboTapLatch = "turbo_tap_latch"
        case turboSpeed = "turbo_speed"
        case stretchVideoToFill = "stretch_video_to_fill"
        case fastForwardConfig = "fast_forward_config"
        case runtimeEngine = "runtime_engine"
        case overlayHaptic = "overlay_haptic"
    }

    enum LayoutChange: String, CaseIterable, Sendable {
        case positionLayout = "position_layout"
        case comboButton = "combo_button"
        case turboButton = "turbo_button"
        case hideButton = "hide_button"
    }

    enum MappingChange: String, CaseIterable, Sendable {
        case buttonRemap = "button_remap"
        case comboBinding = "combo_binding"
        case turboBinding = "turbo_binding"
        case reset
    }

    enum FeatureResult: String, Codable { case opened, completed, failed }
    struct Usage: Codable {
        let feature: FeatureUse
        let result: FeatureResult
        let detail: String?

        func shouldRecord(in seen: inout Set<String>) -> Bool {
            if feature == .odrDownload && result != .opened { return true }
            return seen.insert(feature.rawValue + ":" + result.rawValue + ":" + (detail ?? "")).inserted
        }
    }

    enum SampleAction: String, Codable, CaseIterable, Sendable {
        case guideTap = "guide_tap"
        case create
        case open
        case openFolder = "open_folder"
        case tapGame = "tap_game"
        case alertEditCover = "alert_edit_cover"
        case alertImportRom = "alert_import_rom"
        case editCover = "edit_cover"
        case editFolder = "edit_folder"
        case reset
        case remove

        var includesLibrarySize: Bool {
            switch self {
            case .guideTap, .create, .open, .remove: true
            case .openFolder, .tapGame, .alertEditCover, .alertImportRom, .editCover, .editFolder, .reset: false
            }
        }
    }

    enum SampleEntry: String, Codable, CaseIterable, Sendable {
        case homeGuide = "home_guide"
        case featureGuide = "feature_guide"
        case blankMenu = "blank_menu"
        case homeFolder = "home_folder"
    }

    enum SampleCoverTarget: String, Codable, CaseIterable, Sendable {
        case featured
        case photo
        case onlineSearch = "online_search"
        case onlineSelect = "online_select"
        case restore
    }

    enum SampleFolderTarget: String, Codable, CaseIterable, Sendable {
        case folderIcon = "folder_icon"
        case aspectRatio = "aspect_ratio"
        case gridDensity = "grid_density"
        case layout
        case sort
        case resetFolder = "reset_folder"
    }

    struct Sample: Codable, Sendable {
        let action: SampleAction
        let entry: SampleEntry?
        let target: String?
        let library_size_bucket: String?

        func shouldRecord(in seenFolders: inout Set<String>) -> Bool {
            guard action == .openFolder else { return true }
            guard let target, !target.isEmpty else { return false }
            return seenFolders.insert(target).inserted
        }
    }
}

// Producers run on multiple image queues. The lock only protects counters and
// the snapshot swap. Encoding, persistence and networking happen after unlock.
final class AnalyticsCoverAccumulator: @unchecked Sendable {
    enum Match { case crc32, mame, localized, direct, miss }

    private let lock = NSLock()
    private var enabled = false
    private var summary = AnalyticsEvent.CoverSummary()
    private var loadCount = 0
    private var loadMilliseconds = 0

    func enable() {
        lock.withLock { enabled = true }
    }

    func resolved(_ match: Match) {
        lock.withLock {
            guard enabled else { return }
            summary.total_requests += 1
            switch match {
            case .crc32: summary.hit_crc32 += 1
            case .mame: summary.hit_mame += 1
            case .localized: summary.hit_localized += 1
            case .direct: break // Plain title matches have no separate wire field.
            case .miss: summary.miss_count += 1
            }
        }
    }

    func loaded(host: String?, milliseconds: Int) {
        lock.withLock {
            guard enabled else { return }
            if host == "raw.githubusercontent.com" { summary.github_ok += 1 }
            if host == "cdn.jsdelivr.net" { summary.jsdelivr_ok += 1 }
            loadMilliseconds += max(0, milliseconds)
            loadCount += 1
        }
    }

    func circuitTripped() {
        lock.withLock {
            if enabled { summary.circuit_tripped = true }
        }
    }

    func drain() -> AnalyticsEvent.CoverSummary? {
        lock.withLock {
            var snapshot = summary
            snapshot.avg_load_ms = loadCount == 0 ? 0 : loadMilliseconds / loadCount
            summary = .init()
            loadCount = 0
            loadMilliseconds = 0
            return snapshot.total_requests > 0 ? snapshot : nil
        }
    }
}

// A segment is consumed exactly once. A foreground resume starts a new one
// even when the app-level session has not expired.
struct AnalyticsSession {
    private(set) var sessionGameCount = 0
    private(set) var bannerShown = false
    private(set) var game: AnalyticsEvent.Game?
    private var runningSince: TimeInterval?
    private var elapsed: TimeInterval = 0

    mutating func newSession() {
        sessionGameCount = 0
        bannerShown = false
    }

    mutating func showBanner() -> Bool {
        guard !bannerShown else { return false }
        bannerShown = true
        return true
    }

    mutating func begin(_ value: AnalyticsEvent.Game, at now: TimeInterval) {
        guard game == nil else { return }
        game = value
        elapsed = 0
        runningSince = value.load_failed ? nil : now
    }

    mutating func pause(_ paused: Bool, at now: TimeInterval) {
        guard game != nil else { return }
        if paused, let start = runningSince {
            elapsed += max(0, now - start)
            runningSince = nil
        } else if !paused, runningSince == nil {
            runningSince = now
        }
    }

    mutating func mark(_ flag: WritableKeyPath<AnalyticsEvent.Game, Bool>) {
        game?[keyPath: flag] = true
    }

    mutating func finish(at now: TimeInterval, pro: Bool) -> AnalyticsEvent.Game? {
        guard var result = game else { return nil }
        pause(true, at: now)
        result.play_ms = Int(elapsed * 1000)
        result.is_pro = pro
        game = nil
        sessionGameCount += 1
        return result
    }
}
