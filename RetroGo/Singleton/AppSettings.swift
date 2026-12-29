//
//  AppSettings.swift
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

import Defaults
import Foundation

final class AppSettings {
    static let shared = AppSettings()
    private init() {
        self.systemHomePage        = Defaults[.systemHomePage] ?? false
        self.languageFollowSystem  = Defaults[.languageFollowSystem] ?? true
        self.autoSaveLoadState     = Defaults[.autoSaveLoadState] ?? true
        self.isUIFeedbackEnabled   = Defaults[.isUIFeedbackEnabled] ?? true
        self.hasShownWelcome       = Defaults[.hasShownWelcome] ?? false
    }

    var systemHomePage: Bool {
        didSet {
            Defaults[.systemHomePage] = systemHomePage
        }
    }

    var languageFollowSystem: Bool {
        didSet {
            Defaults[.languageFollowSystem] = languageFollowSystem
        }
    }

    var autoSaveLoadState: Bool {
        didSet {
            Defaults[.autoSaveLoadState] = autoSaveLoadState
        }
    }

    var isUIFeedbackEnabled: Bool {
        didSet {
            Defaults[.isUIFeedbackEnabled] = isUIFeedbackEnabled
        }
    }

    /// Set to true once the first-launch welcome sheet has been seen.
    /// Persisted so the sheet only shows once per install.
    var hasShownWelcome: Bool {
        didSet {
            Defaults[.hasShownWelcome] = hasShownWelcome
        }
    }

    func checkAndMarkRatingRequest() -> Bool {
        #if targetEnvironment(simulator)
        // Simulator builds are for development only; the review prompt would just get in the way.
        return false
        #else
        let now = Date()
        if let lastRateTime = Defaults[.lastRateTime] {
            if now.timeIntervalSince(lastRateTime) < 3600 * 24 {
                return false
            }
        }
        Defaults[.lastRateTime] = now
        return true
        #endif
    }
}

// MARK: - Remote Library

extension AppSettings {
    var smbServerData: Data? {
        get { Defaults[.smbServers] }
        set { Defaults[.smbServers] = newValue }
    }

    var smbShortcutData: Data? {
        get { Defaults[.smbShortcuts] }
        set { Defaults[.smbShortcuts] = newValue }
    }

    var smbHomeLayout: Int? {
        get { Defaults[.smbHomeLayout] }
        set { Defaults[.smbHomeLayout] = newValue }
    }

    var smbHomeCollapsedSections: Set<String> {
        get { Set(Defaults[.smbHomeCollapsedSections]) }
        set { Defaults[.smbHomeCollapsedSections] = Array(newValue) }
    }

    var remoteLayout: Int? {
        get { Defaults[.remoteLayout] }
        set { Defaults[.remoteLayout] = newValue }
    }

    var remoteSort: String? {
        get { Defaults[.remoteSort] }
        set { Defaults[.remoteSort] = newValue }
    }

    var remoteDescending: Bool {
        get { Defaults[.remoteDescending] }
        set { Defaults[.remoteDescending] = newValue }
    }

    var remoteShowHidden: Bool {
        get { Defaults[.remoteShowHidden] }
        set { Defaults[.remoteShowHidden] = newValue }
    }

    var remoteSupportedOnly: Bool {
        get { Defaults[.remoteSupportedOnly] }
        set { Defaults[.remoteSupportedOnly] = newValue }
    }

    var remoteCacheByteLimit: Int64 {
        get { max(0, Defaults[.remoteCacheByteLimit] ?? AppConfig.shared.remoteCacheDefaultByteLimit) }
        set { Defaults[.remoteCacheByteLimit] = max(0, newValue) }
    }
}
