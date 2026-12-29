//
//  NotificationNames.swift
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

import Foundation

extension NSNotification.Name {
    static let deleteGameState     = NSNotification.Name(rawValue: "notif_deleteGameState")
    static let showInGameMessage   = NSNotification.Name(rawValue: "notif_showInGameMessage")
    static let netplayStateChanged = NSNotification.Name(rawValue: "notif_netplayStateChanged")
    static let languageChanged     = NSNotification.Name(rawValue: "notif_languageChanged")
    static let retroFolderImported = NSNotification.Name(rawValue: "notif_retroFolderImported")
    static let retroFileImported   = NSNotification.Name(rawValue: "notif_retroFileImported")
    static let romCountChanged     = NSNotification.Name(rawValue: "notif_romCountChanged")
    static let fileTagColorChanged = NSNotification.Name(rawValue: "notif_fileTagColorChanged")
    static let fileTagTitleChanged = NSNotification.Name(rawValue: "notif_fileTagTitleChanged")
    static let fileTagFileChanged  = NSNotification.Name(rawValue: "notif_fileTagFileChanged")
    static let fileTagDeleted      = NSNotification.Name(rawValue: "notif_fileTagDeleted")
    static let fileTagAdded        = NSNotification.Name(rawValue: "notif_fileTagAdded")
    static let fileCoreAssigned    = NSNotification.Name(rawValue: "notif_fileCoreAssigned")
    static let gameToolbarLayoutChanged = NSNotification.Name(rawValue: "notif_gameToolbarLayoutChanged")
    static let overlayTurboTapLatchChanged = NSNotification.Name(rawValue: "notif_overlayTurboTapLatchChanged")
    static let overlayTurboSpeedChanged = NSNotification.Name(rawValue: "notif_overlayTurboSpeedChanged")
    static let overlayHapticLevelChanged = NSNotification.Name(rawValue: "notif_overlayHapticLevelChanged")
    static let gameRumbleEnabledChanged = NSNotification.Name(rawValue: "notif_gameRumbleEnabledChanged")
    static let stretchVideoToFillChanged = NSNotification.Name(rawValue: "notif_stretchVideoToFillChanged")
    static let gameAudioVolumeChanged = NSNotification.Name(rawValue: "notif_gameAudioVolumeChanged")
    /// Posted with the overlay name (`object`) when a custom layout or a layout choice of that platform changes.
    static let overlayLayoutChanged = NSNotification.Name(rawValue: "notif_overlayLayoutChanged")
    /// Posted whenever the current game's cheat list changes (toggle/add/edit/
    /// delete/reorder/apply), so the toolbar can refresh its "cheat active" badge.
    static let gameCheatStateChanged = NSNotification.Name(rawValue: "notif_gameCheatStateChanged")
    /// Posted with the `RetroRomFileItem` (`object`) whenever a game's `lastPlayAt`
    /// is updated or cleared, so the Recents tab stays in sync.
    static let fileLastPlayAtChanged = NSNotification.Name(rawValue: "notif_fileLastPlayAtChanged")
    /// Posted with the game key (`String`, `object`) whenever a game's cover artwork
    /// or cover preference changes, so views holding separate model instances refresh immediately.
    static let gameCoverDidChange = NSNotification.Name(rawValue: "notif_gameCoverDidChange")
}
