//
//  AnalyticsService.swift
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

import UIKit
import StoreKit
import RACoordinator
import GameController
import SQLite
import ObjcHelper
import os

private struct AnalyticsConfiguration: Sendable {
    let baseURL: URL
    let apiKey: String

    #if DEBUG
    /// Debug only: pass `-AnalyticsEnv prod` (or `-AnalyticsEnv dev`, default `dev`) in
    /// Xcode Run Arguments to choose the analytics backend. Release builds always use prod.
    private static var debugUsesProdBackend: Bool {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-AnalyticsEnv"), idx + 1 < args.count {
            let value = args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if value == "prod" { return true }
            if value == "dev" { return false }
        }
        return args.contains("-AnalyticsUseProd")
    }
    #endif

    init?(info: [String: Any]) {
        func value(_ key: String) -> String {
            let raw = (info[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.hasPrefix("$") ? "" : raw
        }
        let urlKey: String
        let apiKeyName: String
        #if DEBUG
        if Self.debugUsesProdBackend {
            urlKey = "AnalyticsProdBaseURL"
            apiKeyName = "AnalyticsProdAPIKey"
            RetroGoLogger.general.info("Analytics backend override active: prod")
        } else {
            urlKey = "AnalyticsBaseURL"
            apiKeyName = "AnalyticsAPIKey"
        }
        #else
        urlKey = "AnalyticsBaseURL"
        apiKeyName = "AnalyticsAPIKey"
        #endif

        let raw = value(urlKey)
        guard !raw.isEmpty, !raw.contains("$("),
              let url = URL(string: raw, encodingInvalidCharacters: false),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, !host.contains("$"),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              (1...65535).contains(url.port ?? 443) else { return nil }
        baseURL = url
        apiKey = value(apiKeyName)
    }
}

@MainActor
final class AnalyticsService: NSObject {
    static let shared = AnalyticsService()
    private static let configuration = AnalyticsConfiguration(info: Bundle.main.infoDictionary ?? [:])
    private static var hadPriorInstall: Bool?
    private var queue: AnalyticsQueue?
    private var sessionID = UUID()
    private var seenFeatures = Set<String>()
    private var seenSampleFolders = Set<String>()
    private var seenRemoteHome = false
    private var seenRemoteShortcutOpen = false
    private var backgroundAt: Date?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var inActiveGame = false

    var isConfigured: Bool { Self.configuration != nil }

    // The lazy romDatabasePath accessor creates its directory. Probe both
    // locations without creating anything or touching the keychain.
    static func captureInstallHistoryBeforeMigration() {
        guard configuration != nil, hadPriorInstall == nil,
              UserDefaults.standard.string(forKey: "analytics.installSource") == nil else { return }
        let markers = ["has_shown_welcome", "version_new_content_viewed", "system_home_page",
                       "language_follow_system", "auto_save_load_state", "is_ui_feedback_enabled"]
        hadPriorInstall = markers.contains { UserDefaults.standard.object(forKey: $0) != nil }
            || FileManager.default.fileExists(atPath: AppConfig.shared.romDatabaseProbePath)
            || FileManager.default.fileExists(atPath: AppConfig.shared.legacyRomDatabasePath)
    }

    func start() {
        guard AppPrivacyConsent.isGranted, let configuration = Self.configuration, queue == nil else { return }
        let device: String
        switch UIDevice.current.userInterfaceIdiom {
        case .phone: device = "iphone"
        case .pad: device = "ipad"
        case .mac: device = "mac"
        default: device = "unknown"
        }
        let queue = AnalyticsQueue(configuration: configuration, priorInstall: Self.hadPriorInstall,
                                   device: device, osVersion: UIDevice.current.systemVersion)
        self.queue = queue
        Self.covers.enable()
        queue.setInActiveGame(inActiveGame)
        newSession()
        Task {
            guard let transaction = try? await AppTransaction.shared else { return }
            switch transaction.unsafePayloadValue.environment {
            case .production: queue.setEnvironment("Production")
            case .sandbox: queue.setEnvironment("Sandbox")
            case .xcode: queue.setEnvironment("Xcode")
            default: break
            }
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(controllerDisconnected(_:)), name: .GCControllerDidDisconnect, object: nil)
        center.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(foreground), name: UIApplication.willEnterForegroundNotification, object: nil)
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in queue.flush() }
    }

    private var currentIsPro: Bool {
        AppStorePurchaseManager.shared.isProPurchased
            || AppStorePurchaseManager.hasLocallyValidCachedProEntitlement
    }

    private func newSession() {
        settleCovers()
        sessionID = UUID()
        seenFeatures.removeAll()
        seenSampleFolders.removeAll()
        seenRemoteHome = false
        seenRemoteShortcutOpen = false
        stats.newSession()
        let state = RetroRomFolderPageState.shared
        let group: AnalyticsEvent.LibraryGroup
        switch state.organizeMode {
        case .byCore: group = .core
        case .byTag: group = .tag
        case .byFolder, .tree: group = .folder
        }
        let view: AnalyticsEvent.LibraryView
        if AppSettings.shared.systemHomePage {
            view = .systemFiles
        } else if state.organizeMode == .tree {
            view = .tree
        } else {
            view = state.viewLayout == .icon ? .icon : .list
        }
        queue?.startSession(sessionID, date: Date(), view: view, group: group,
                            language: Bundle.currentLanguage(),
                            isPro: currentIsPro,
                            remoteServerCount: AppSettings.shared.networkServers.count)
    }

    func setInActiveGame(_ active: Bool) {
        guard inActiveGame != active else { return }
        inActiveGame = active
        queue?.setInActiveGame(active)
    }

    private var stats = AnalyticsSession()
    private var controllerTimes: [ObjectIdentifier: TimeInterval] = [:]
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func beginGame(core: EmuCoreInfoItem, entry: AnalyticsEvent.Entry, cover: Bool,
                   source: AnalyticsEvent.GameSource = .local,
                   failure: AnalyticsEvent.Failure? = nil) {
        guard queue != nil, stats.game == nil, failure != nil || backgroundAt == nil else { return }
        let game = AnalyticsEvent.Game(core: core, entry: entry, cover: cover,
                                       pro: currentIsPro, source: source, failure: failure)
        stats.begin(game, at: now)
        if failure != nil {
            finishGame()
        } else {
            for pad in GCController.controllers() {
                controllerTimes[ObjectIdentifier(pad)] = pad.physicalInputProfile.lastEventTimestamp
            }
        }
    }

    @objc private func controllerDisconnected(_ note: Notification) {
        guard stats.game != nil, let pad = note.object as? GCController else { return }
        checkController(pad)
    }

    private func checkController(_ pad: GCController) {
        let last = controllerTimes.removeValue(forKey: ObjectIdentifier(pad)) ?? 0
        if pad.physicalInputProfile.lastEventTimestamp > last { mark(\.used_gamepad) }
    }

    func mark(_ flag: WritableKeyPath<AnalyticsEvent.Game, Bool>) {
        stats.mark(flag)
    }

    func pauseGame(_ paused: Bool) {
        guard stats.game != nil else { return }
        stats.pause(paused, at: now)
    }

    func finishGame() {
        guard let current = stats.game else { return }
        if !current.load_failed { GCController.controllers().forEach(checkController) }
        controllerTimes.removeAll()
        if let result = stats.finish(at: now, pro: currentIsPro) {
            record(.game(result))
        }
    }

    func imported(_ source: AnalyticsEvent.Source, count: Int, matched: Int, failed: Int) {
        guard count > 0 || failed > 0 else { return }
        record(.imported(.init(source: source, imported: count, matched: matched, failed: failed)))
    }

    func gate(_ feature: AnalyticsEvent.Feature, presentation: AnalyticsEvent.Presentation,
              core: EmuCoreInfoItem? = nil) {
        record(.gate(.init(feature: feature, core: core, presentation: presentation, count: stats.sessionGameCount)))
    }

    func paywall(_ action: AnalyticsEvent.Action, origin: AnalyticsEvent.Origin,
                 kind: AppStoreProductKind? = nil, trial: Bool = false, error: AnalyticsEvent.ErrorCode? = nil) {
        guard queue != nil else { return }
        if action == .bannerShown, !stats.showBanner() { return }
        let product: AnalyticsEvent.Product
        switch kind {
        case .proMonthly: product = .monthly
        case .proYearly: product = .yearly
        case .proLifetime: product = .lifetime
        case .proLifetimeWelcome: product = .welcome
        case nil: product = .none
        }
        record(.paywall(.init(action, origin: origin, product: product, trial: trial, error: error)))
    }

    nonisolated static let covers = AnalyticsCoverAccumulator()

    private func settleCovers() {
        if let summary = Self.covers.drain() { record(.coverSummary(summary)) }
    }

    func coverEdit(_ action: AnalyticsEvent.CoverAction, results: Int? = nil, platform: RAPlatformItem? = nil) {
        guard queue != nil else { return }
        let platformID = platform.flatMap { PlatformDefaultCorePreferences.platformId(forRdbName: $0.rdbName) }
        record(.coverEdit(.init(action: action, result_bucket: results.map(AnalyticsEvent.searchResultBucket) ?? "",
                                platform: platformID)))
    }

    func appearance(_ scope: AnalyticsEvent.AppearanceScope, _ setting: AnalyticsEvent.Setting,
                    _ value: AnalyticsEvent.AppearanceValue) {
        record(.appearance(.init(scope: scope, setting: setting, value: value)))
    }

    func coreChanged(_ scope: AnalyticsEvent.CoreScope, core: EmuCoreInfoItem, group: PlatformCoreGroup? = nil) {
        record(.coreChange(.init(scope: scope, platform: group?.platformId ?? core.systemID ?? core.coreId,
                                 core_id: core.coreId)))
    }

    enum Detail {
        case resource(ODRResource)
        case config(GameConfigScope)
        case setting(AnalyticsEvent.ConfigChange)
        case layout(AnalyticsEvent.LayoutChange)
        case mapping(AnalyticsEvent.MappingChange)
        case feature(RetroGoFeatureItem)
        case core(EmuCoreInfoItem)

        var key: String {
            switch self {
            case .resource(let resource): resource.id
            case .config(let scope): scope.rawValue
            case .setting(let change): change.rawValue
            case .layout(let change): change.rawValue
            case .mapping(let change): change.rawValue
            case .feature(let item): item.id
            case .core(let core): core.coreId
            }
        }
    }

    func use(_ feature: AnalyticsEvent.FeatureUse, detail: Detail? = nil,
             result: AnalyticsEvent.FeatureResult = .opened) {
        guard queue != nil else { return }
        let usage = AnalyticsEvent.Usage(feature: feature, result: result, detail: detail?.key)
        if usage.shouldRecord(in: &seenFeatures) { record(.usage(usage)) }
    }

    enum SampleTarget {
        case folder(String)
        case cover(AnalyticsEvent.SampleCoverTarget)
        case folderEdit(AnalyticsEvent.SampleFolderTarget)

        var key: String {
            switch self {
            case .folder(let id): id
            case .cover(let target): target.rawValue
            case .folderEdit(let target): target.rawValue
            }
        }
    }

    func sampleLibrary(_ action: AnalyticsEvent.SampleAction,
                       entry: AnalyticsEvent.SampleEntry? = nil,
                       target: SampleTarget? = nil) {
        guard queue != nil else { return }
        let targetKey = target?.key
        let probe = AnalyticsEvent.Sample(action: action, entry: entry, target: targetKey, library_size_bucket: nil)
        guard probe.shouldRecord(in: &seenSampleFolders) else { return }
        queue?.enqueueSample(sessionID, date: Date(), action: action, entry: entry,
                             target: targetKey, includeLibrarySize: action.includesLibrarySize)
    }

    func remoteOpenHome(entry: AnalyticsEvent.RemoteHomeEntry, savedServers: Int, shortcuts: Int) {
        guard queue != nil, !seenRemoteHome else { return }
        seenRemoteHome = true
        queue?.enqueueRemoteOpenHome(sessionID, date: Date(), entry: entry,
                                     savedServers: savedServers, shortcuts: shortcuts)
    }

    func remoteConnectResult(_ result: AnalyticsEvent.RemoteConnectResult,
                             deviceType: AnalyticsEvent.RemoteDeviceType,
                             authMode: AnalyticsEvent.RemoteAuthMode,
                             encrypted: Bool,
                             usedBonjour: Bool,
                             errorKind: AnalyticsEvent.RemoteErrorKind? = nil) {
        guard queue != nil else { return }
        record(.remoteLibrary(.connectResult(result, deviceType: deviceType, authMode: authMode,
                                             encrypted: encrypted, usedBonjour: usedBonjour,
                                             errorKind: errorKind)))
    }

    func remoteDownloadResult(trigger: AnalyticsEvent.RemoteDownloadTrigger,
                              result: AnalyticsEvent.RemoteDownloadResult,
                              bytes: Int64,
                              durationMs: Int,
                              errorKind: AnalyticsEvent.RemoteErrorKind? = nil) {
        guard queue != nil else { return }
        record(.remoteLibrary(.downloadResult(trigger: trigger, result: result, bytes: bytes,
                                              durationMs: durationMs, errorKind: errorKind)))
    }

    func remoteCopyToLibrary(source: AnalyticsEvent.RemoteCopySource,
                             copied: Int,
                             skipped: Int,
                             failed: Int,
                             usedCopyAnyway: Bool) {
        guard queue != nil, copied > 0 || skipped > 0 || failed > 0 else { return }
        record(.remoteLibrary(.copyToLibrary(source: source, copied: copied, skipped: skipped,
                                             failed: failed, usedCopyAnyway: usedCopyAnyway)))
    }

    func remoteShortcut(_ op: AnalyticsEvent.RemoteShortcutOp) {
        guard queue != nil else { return }
        if op == .open {
            guard !seenRemoteShortcutOpen else { return }
            seenRemoteShortcutOpen = true
        }
        record(.remoteLibrary(.shortcut(op)))
    }

    func remoteHelp(_ op: AnalyticsEvent.RemoteHelpOp, fromError: Bool) {
        guard queue != nil else { return }
        record(.remoteLibrary(.help(op, fromError: fromError)))
    }

    func remoteStorage(_ op: AnalyticsEvent.RemoteStorageOp, value: String) {
        guard queue != nil else { return }
        record(.remoteLibrary(.storage(op, value: value)))
    }

    private func record(_ props: EventPayload) {
        queue?.enqueue(QueuedEvent(session: sessionID, date: Date(), props: props))
    }

    @objc private func foreground() {
        queue?.enterForeground()
        if let backgroundAt, Date().timeIntervalSince(backgroundAt) > 1800 {
            newSession()
        }
        backgroundAt = nil
    }

    @objc private func background() {
        backgroundAt = Date()
        finishGame()
        settleCovers()
        guard let queue, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "analytics") { [weak self] in
            queue.expireBackgroundFlush()
            self?.endBackgroundTask()
        }
        // Allow other lifecycle observers to enqueue their final events first.
        DispatchQueue.main.async {
            queue.flushForBackground {
                DispatchQueue.main.async { self.endBackgroundTask() }
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

private enum InstallSource: String, Codable {
    case new, upgrade, unknown

    static func resolve(priorInstall: Bool?) -> Self {
        let defaults = UserDefaults.standard
        let key = "analytics.installSource"
        if let saved = defaults.string(forKey: key), let source = Self(rawValue: saved) {
            return source
        }
        let source: Self
        if priorInstall == true {
            source = .upgrade
        } else if let stored = try? AnalyticsKeychain.hasStoredInstallID() {
            source = stored ? .upgrade : (priorInstall == false ? .new : .unknown)
        } else {
            source = .unknown
        }
        defaults.set(source.rawValue, forKey: key)
        return source
    }
}

// Keep the wire schema closed. No free-form property dictionaries or file objects.
private struct SessionProperties: Codable {
    let install_source: InstallSource
    let device_class: String
    let os_version: String
    let is_pro: Bool
    let library_size_bucket: String
    let library_view_mode: AnalyticsEvent.LibraryView
    let library_group_mode: AnalyticsEvent.LibraryGroup
    let app_language: String
    let remote_server_count_bucket: String?
    let remote_cached_bucket: String?

    init(install_source: InstallSource, device_class: String, os_version: String, is_pro: Bool,
         library_size_bucket: String, library_view_mode: AnalyticsEvent.LibraryView,
         library_group_mode: AnalyticsEvent.LibraryGroup, app_language: String,
         remote_server_count_bucket: String? = nil, remote_cached_bucket: String? = nil) {
        self.install_source = install_source
        self.device_class = device_class
        self.os_version = os_version
        self.is_pro = is_pro
        self.library_size_bucket = library_size_bucket
        self.library_view_mode = library_view_mode
        self.library_group_mode = library_group_mode
        self.app_language = app_language
        self.remote_server_count_bucket = remote_server_count_bucket
        self.remote_cached_bucket = remote_cached_bucket
    }
}

private enum EventPayload: Encodable {
    case session(SessionProperties)
    case game(AnalyticsEvent.Game)
    case imported(AnalyticsEvent.Import)
    case gate(AnalyticsEvent.Gate)
    case paywall(AnalyticsEvent.Paywall)
    case coverSummary(AnalyticsEvent.CoverSummary)
    case coverEdit(AnalyticsEvent.CoverEdit)
    case appearance(AnalyticsEvent.Appearance)
    case coreChange(AnalyticsEvent.CoreChange)
    case usage(AnalyticsEvent.Usage)
    case sample(AnalyticsEvent.Sample)
    case remoteLibrary(AnalyticsEvent.RemoteLibrary)

    var name: AnalyticsEvent {
        switch self {
        case .session: .sessionStart
        case .game: .gameSession
        case .imported: .romImport
        case .gate: .proGate
        case .paywall: .paywallAction
        case .coverSummary: .coverResolveSummary
        case .coverEdit: .coverEditAction
        case .appearance: .libraryAppearanceChange
        case .coreChange: .defaultCoreChange
        case .usage: .featureUse
        case .sample: .sampleLibraryAction
        case .remoteLibrary: .remoteLibraryAction
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .session(let value): try value.encode(to: encoder)
        case .game(let value): try value.encode(to: encoder)
        case .imported(let value): try value.encode(to: encoder)
        case .gate(let value): try value.encode(to: encoder)
        case .paywall(let value): try value.encode(to: encoder)
        case .coverSummary(let value): try value.encode(to: encoder)
        case .coverEdit(let value): try value.encode(to: encoder)
        case .appearance(let value): try value.encode(to: encoder)
        case .coreChange(let value): try value.encode(to: encoder)
        case .usage(let value): try value.encode(to: encoder)
        case .sample(let value): try value.encode(to: encoder)
        case .remoteLibrary(let value): try value.encode(to: encoder)
        }
    }
}

private struct QueuedEvent: Codable {
    let event_id: UUID
    let session_id: UUID
    let event_name: AnalyticsEvent
    let occurred_at: Date
    let props: EventPayload

    init(session: UUID, date: Date, props: EventPayload) {
        event_id = UUID()
        session_id = session
        event_name = props.name
        occurred_at = date
        self.props = props
    }

    // event_name is also the discriminator for the original flat v1 cache.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        event_id = try c.decode(UUID.self, forKey: .event_id)
        session_id = try c.decode(UUID.self, forKey: .session_id)
        occurred_at = try c.decode(Date.self, forKey: .occurred_at)
        event_name = try c.decode(AnalyticsEvent.self, forKey: .event_name)
        switch event_name {
        case .sessionStart: props = .session(try c.decode(SessionProperties.self, forKey: .props))
        case .gameSession: props = .game(try c.decode(AnalyticsEvent.Game.self, forKey: .props))
        case .romImport: props = .imported(try c.decode(AnalyticsEvent.Import.self, forKey: .props))
        case .proGate: props = .gate(try c.decode(AnalyticsEvent.Gate.self, forKey: .props))
        case .paywallAction: props = .paywall(try c.decode(AnalyticsEvent.Paywall.self, forKey: .props))
        case .coverResolveSummary: props = .coverSummary(try c.decode(AnalyticsEvent.CoverSummary.self, forKey: .props))
        case .coverEditAction: props = .coverEdit(try c.decode(AnalyticsEvent.CoverEdit.self, forKey: .props))
        case .libraryAppearanceChange: props = .appearance(try c.decode(AnalyticsEvent.Appearance.self, forKey: .props))
        case .defaultCoreChange: props = .coreChange(try c.decode(AnalyticsEvent.CoreChange.self, forKey: .props))
        case .featureUse: props = .usage(try c.decode(AnalyticsEvent.Usage.self, forKey: .props))
        case .sampleLibraryAction: props = .sample(try c.decode(AnalyticsEvent.Sample.self, forKey: .props))
        case .remoteLibraryAction: props = .remoteLibrary(try c.decode(AnalyticsEvent.RemoteLibrary.self, forKey: .props))
        }
    }
}

private struct Batch: Encodable {
    let install_id: UUID
    let app_version: String
    let platform = "ios"
    let device_class: String
    let os_version: String
    let install_source: InstallSource
    let store_environment: String
    let is_pro: Bool
    let events: [QueuedEvent]
}

// Never forward the key or payload to a redirect target.
private final class AnalyticsRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// All mutable state, keychain access, JSON and disk I/O are confined to worker.
private final class AnalyticsQueue: @unchecked Sendable {
    private let worker = DispatchQueue(label: "com.haharsw.pudge.analytics", qos: .utility)
    private let configuration: AnalyticsConfiguration
    private let device: String
    private let osVersion: String
    private var source = InstallSource.unknown
    #if DEBUG
    private var environment = "Xcode"
    #else
    private var environment = "Production"
    #endif
    private var inActiveGame = false
    private var backgroundCompletion: (@Sendable () -> Void)?
    private var requestTask: URLSessionDataTask?
    private var requestGeneration = 0
    private var retryAfter = Date.distantPast
    private let delays: [TimeInterval] = [60, 120, 300, 600]
    private var retryIndex = 0
    private lazy var file = URL.cachesDirectory.appending(path: "analytics_queue.json")
    private var otherQueues: [String: [QueuedEvent]] = [:]
    private var events: [QueuedEvent] = []
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: AnalyticsRedirectPolicy(), delegateQueue: nil)
    }()

    init(configuration: AnalyticsConfiguration, priorInstall: Bool?, device: String, osVersion: String) {
        self.configuration = configuration
        self.device = device
        self.osVersion = osVersion
        worker.async { [self] in
            source = InstallSource.resolve(priorInstall: priorInstall)
            _ = AnalyticsKeychain.installID
            guard let data = try? Data(contentsOf: file) else { return }
            do {
                otherQueues = try JSONDecoder().decode([String: [QueuedEvent]].self, from: data)
                events = otherQueues.removeValue(forKey: configuration.baseURL.absoluteString) ?? []
            } catch {
                RetroGoLogger.analytics.error("Could not decode cached analytics events")
            }
        }
    }

    func setEnvironment(_ value: String) {
        worker.async { self.environment = value }
    }

    // The system document browser may never open the library. Do not initiate
    // database creation or migrations just to get a count.
    private func libraryCounts() -> (local: Int, remoteCached: Int) {
        let path = AppConfig.shared.romDatabaseProbePath
        guard let db = try? Connection(path, readonly: true) else { return (0, 0) }
        let version = (try? db.scalar("PRAGMA user_version") as? Int64) ?? 0
        let count = version >= 14 ? RetroRomPersistence.localGameView.count : RetroRomPersistence.romGameTable.count
        let local = (try? db.scalar(count)) ?? 0
        let cached: Int
        if version >= 14 {
            cached = (try? db.scalar("SELECT COUNT(*) FROM remote_cache") as? Int64).map(Int.init) ?? 0
        } else {
            cached = 0
        }
        return (local, cached)
    }

    func startSession(_ id: UUID, date: Date, view: AnalyticsEvent.LibraryView,
                      group: AnalyticsEvent.LibraryGroup, language: String, isPro: Bool,
                      remoteServerCount: Int) {
        worker.async { [self] in
            let counts = libraryCounts()
            let props = SessionProperties(install_source: source, device_class: device, os_version: osVersion,
                                          is_pro: isPro, library_size_bucket: AnalyticsEvent.librarySizeBucket(counts.local),
                                          library_view_mode: view, library_group_mode: group, app_language: language,
                                          remote_server_count_bucket: AnalyticsEvent.remoteServerCountBucket(remoteServerCount),
                                          remote_cached_bucket: AnalyticsEvent.remoteCachedBucket(counts.remoteCached))
            append(QueuedEvent(session: id, date: date, props: .session(props)))
        }
    }

    func enqueue(_ event: QueuedEvent) {
        worker.async { self.append(event) }
    }

    func enqueueSample(_ id: UUID, date: Date, action: AnalyticsEvent.SampleAction,
                       entry: AnalyticsEvent.SampleEntry?, target: String?, includeLibrarySize: Bool) {
        worker.async { [self] in
            let bucket = includeLibrarySize ? AnalyticsEvent.librarySizeBucket(libraryCounts().local) : nil
            let props = AnalyticsEvent.Sample(action: action, entry: entry, target: target, library_size_bucket: bucket)
            append(QueuedEvent(session: id, date: date, props: .sample(props)))
        }
    }

    func enqueueRemoteOpenHome(_ id: UUID, date: Date, entry: AnalyticsEvent.RemoteHomeEntry,
                               savedServers: Int, shortcuts: Int) {
        worker.async { [self] in
            let cached = libraryCounts().remoteCached
            let props = AnalyticsEvent.RemoteLibrary.openHome(entry: entry, savedServers: savedServers,
                                                              shortcuts: shortcuts, cached: cached)
            append(QueuedEvent(session: id, date: date, props: .remoteLibrary(props)))
        }
    }

    private func append(_ event: QueuedEvent) {
        events.append(event)
        if events.count > 1000 { events.removeFirst(events.count - 1000) }
        persist()
        if events.count >= 20 { sendNext() }
    }

    private func persist() {
        var queues = otherQueues
        queues[configuration.baseURL.absoluteString] = events
        do {
            try JSONEncoder().encode(queues).write(to: file, options: .atomic)
        } catch {
            RetroGoLogger.analytics.error("Could not persist analytics queue")
        }
    }

    func setInActiveGame(_ active: Bool) {
        worker.async { [self] in
            let wasPlaying = inActiveGame
            inActiveGame = active
            if active && backgroundCompletion == nil {
                cancelRequest()
            } else if wasPlaying && !active {
                sendNext()
            }
        }
    }

    func flush() {
        worker.async { self.sendNext() }
    }

    func flushForBackground(_ completion: @escaping @Sendable () -> Void) {
        worker.async { [self] in
            backgroundCompletion = completion
            sendNext()
        }
    }

    func expireBackgroundFlush() {
        worker.async { [self] in
            backgroundCompletion = nil
            cancelRequest()
        }
    }

    func enterForeground() {
        worker.async { [self] in
            finishBackgroundFlush()
            if inActiveGame { cancelRequest() }
        }
    }

    private func finishBackgroundFlush() {
        backgroundCompletion?()
        backgroundCompletion = nil
    }

    private func cancelRequest() {
        // Ignore a late completion after expiry or a game transition. In
        // particular, expiry must never trigger an immediate retry.
        requestGeneration += 1
        requestTask?.cancel()
        requestTask = nil
    }

    private func sendNext() {
        guard requestTask == nil else { return }
        guard !inActiveGame || backgroundCompletion != nil,
              !events.isEmpty, Date() >= retryAfter else {
            finishBackgroundFlush()
            return
        }
        let batch = Batch(install_id: AnalyticsKeychain.installID,
                          app_version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                          device_class: device, os_version: osVersion, install_source: source,
                          store_environment: environment,
                          is_pro: AppStorePurchaseManager.hasLocallyValidCachedProEntitlement,
                          events: Array(events.prefix(100)))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var request = URLRequest(url: configuration.baseURL.appending(path: "v1/analytics/events"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !configuration.apiKey.isEmpty {
            request.setValue(configuration.apiKey, forHTTPHeaderField: "X-App-Key")
        }
        do {
            request.httpBody = try encoder.encode(batch)
        } catch {
            RetroGoLogger.analytics.error("Could not encode analytics batch")
            finishBackgroundFlush()
            return
        }
        let ids = Set(batch.events.map(\.event_id))
        let generation = requestGeneration
        let task = session.dataTask(with: request) { [self] _, response, error in
            let status = error == nil ? (response as? HTTPURLResponse)?.statusCode : nil
            worker.async { [self] in
                guard generation == requestGeneration else { return }
                requestTask = nil
                handleResponse(status, sent: ids)
            }
        }
        requestTask = task
        task.resume()
    }

    private func handleResponse(_ status: Int?, sent: Set<UUID>) {
        if let status, (200...299).contains(status) || status == 400 {
            if status == 400 {
                RetroGoLogger.analytics.error("Discarding invalid analytics batch after HTTP 400")
            }
            events.removeAll { sent.contains($0.event_id) }
            persist()
            retryIndex = 0
            retryAfter = .distantPast
            sendNext()
        } else {
            retryAfter = Date().addingTimeInterval(delays[retryIndex])
            retryIndex = min(retryIndex + 1, delays.count - 1)
            finishBackgroundFlush()
        }
    }
}
