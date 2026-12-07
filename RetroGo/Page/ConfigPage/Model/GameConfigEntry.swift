//
//  GameConfigEntry.swift
//  RetroGo
//
//  Created by haharsw on 2026/4/24.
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
import ObjcHelper
import RACoordinator

enum GameConfigEntryType {
    case bool, string, int, double
}

enum GameConfigEntryUIType {
    case label, `switch`, segmentcontrol, list, controller, percentageSlider
}

typealias GameConfigGetStringValue = () -> String

typealias GameConfigGetBoolValue = () -> Bool
typealias GameConfigSetBoolValue = (Bool) -> Void

enum GameConfigSegmentItem {
    case text(String)
    case image(UIImage)
}
typealias GameConfigGetSegmentArray = () -> [GameConfigSegmentItem]
typealias GameConfigGetSegmentSelectedIndex = () -> Int
typealias GameConfigSetSegmentSelectedIndex = (Int) -> Void

typealias GameConfigGetListArray = () -> (list: [(title: String, value: AnyHashable)], selected: Int?)
typealias GameConfigGetListSelectedTitle = () -> String?
typealias GameConfigSetListSelectedValue = (AnyHashable) -> Void

typealias GameConfigDetailButtonTapHander = () -> Void

typealias GameConfigRequiredProFeatureForSegmentIndex = (Int) -> AppStoreProFeature?

final class GameConfigEntry: NSObject {
    let type: GameConfigEntryType
    let ui: GameConfigEntryUIType
    let title: String
    var titleKey: String?
    var currentTitle: String {
        if let titleKey {
            return Bundle.localizedString(forKey: titleKey)
        }
        return title
    }

    init(type: GameConfigEntryType, ui: GameConfigEntryUIType, title: String) {
        self.type  = type
        self.ui    = ui
        self.title = title
    }

    var requiredProFeatureForSegmentIndex: GameConfigRequiredProFeatureForSegmentIndex?

    var enabled: Bool = true
    var opensCoreOptions = false
    var opensShaders = false
    /// Opens the control layout list (in game) or the layout manager (from the settings pages).
    var opensOverlayLayouts = false
    var desc: String?
    weak var session: GameConfigSession?
    @objc dynamic var refresh: Bool = false

    var detailButtonTapHandler: GameConfigDetailButtonTapHander?

    var getStringValue: GameConfigGetStringValue?

    var getBoolValue: GameConfigGetBoolValue?
    var setBoolValue: GameConfigSetBoolValue?

    var getPercentage: (() -> Int)?
    var setPercentage: ((Int) -> Bool)?
    var maximumPercentage = 100

    var getSegmentArray: GameConfigGetSegmentArray?
    var getSegmentSelectedIndex: GameConfigGetSegmentSelectedIndex?
    var setSegmentSelectedIndex: GameConfigSetSegmentSelectedIndex?

    var getListArray: GameConfigGetListArray?
    var getListSelectedTitle: GameConfigGetListSelectedTitle?
    var setListSelectedValue: GameConfigSetListSelectedValue?
}

extension GameConfigSession {
    func makeControllerConfigEntries() -> [GameConfigEntry] {
        guard core != nil else { return [] }
        var entries: [GameConfigEntry] = []
        let refreshEntries = NSHashTable<GameConfigEntry>.weakObjects()
        let formatter = Bundle.localizedString(forKey: "configpage_player")
        for i in 0 ..< 4 {
            let title = String(format: formatter, i + 1)
            let entry = GameConfigEntry(type: .string, ui: .controller, title: title)
            entry.getListArray = {
                let devices = RetroArchX.shared().availableInputDevices()
                let selected = devices.firstIndex(where: { $0.port == i })
                let list = devices.map({ ($0.name, $0) })
                return (list, selected)
            }
            entry.getListSelectedTitle = {
                let devices = RetroArchX.shared().availableInputDevices()
                if let name = devices.first(where: { $0.port == i })?.name {
                    return name
                } else {
                    return Bundle.localizedString(forKey: "configpage_no_controller_connected")
                }
            }
            entry.setListSelectedValue = { v in
                guard let device = v as? RAInputDevice else {
                    return
                }
                RetroArchX.shared().setPhysicalDeviceSlot(Int32(device.slot), toPort: Int32(i))
                refreshEntries.allObjects.forEach({ $0.refresh.toggle() })
            }
            entry.session = self
            refreshEntries.add(entry)
            entries.append(entry)
        }
        return entries
    }

    fileprivate static func turboSpeedTitle(_ speed: TurboSpeed) -> String {
        let key: String
        switch speed {
        case .verySlow: key = "configpage_turbo_speed_very_slow"
        case .slow:     key = "configpage_turbo_speed_slow"
        case .medium:   key = "configpage_turbo_speed_medium"
        case .fast:     key = "configpage_turbo_speed_fast"
        case .veryFast: key = "configpage_turbo_speed_very_fast"
        }
        return Bundle.localizedString(forKey: key)
    }

    fileprivate static func portDeviceTitle(_ device: GamePortDevice) -> String {
        let key = "configpage_port_device_" + (device.name.isEmpty ? "standard" : device.name)
        let title = Bundle.localizedString(forKey: key)
        return title == key ? device.name : title
    }

    fileprivate static func hapticLevelTitle(_ level: GameHapticLevel) -> String {
        let key: String
        switch level {
        case .off:    key = "configpage_overlay_haptic_off"
        case .soft:   key = "configpage_overlay_haptic_soft"
        case .light:  key = "configpage_overlay_haptic_light"
        case .medium: key = "configpage_overlay_haptic_medium"
        case .heavy:  key = "configpage_overlay_haptic_heavy"
        case .rigid:  key = "configpage_overlay_haptic_rigid"
        }
        return Bundle.localizedString(forKey: key)
    }

    func makeOverlayConfigEntries() -> [GameConfigEntry] {
        var entries: [GameConfigEntry] = []
        // Layouts belong to a platform, so there is no global layout setting.
        if scope != .global, let core, core.coreId != "dosbox-pure" {
            let title = Bundle.localizedString(forKey: "overlay_layout_list_title")
            let entry = GameConfigEntry(type: .string, ui: .list, title: title)
            entry.opensOverlayLayouts = true
            entry.getListSelectedTitle = { [weak self] in
                guard let self else { return nil }
                let session = GameOverlayLayoutSession(core: core, game: scope == .game ? game : nil)
                return session.resolvedLayout().item?.name ?? Bundle.localizedString(forKey: "overlay_layout_builtin")
            }
            entries.append(entry)
        }
        do {
            let title = Bundle.localizedString(forKey: "configpage_game_fast_multiplier")
            let array: [(GameConfigSegmentItem, Double)] = Self.fastForwardMultiplierOptions.map { (.text(" \(Int($0))x "), $0) }
            let entry = GameConfigEntry(type: .double, ui: .segmentcontrol, title: title)
            entry.getSegmentArray = {
                array.map({ $0.0 })
            }
            entry.getSegmentSelectedIndex = { [weak self] in
                guard let self = self else { return 0 }
                let value = getFastForwardMultiplier()
                return array.firstIndex(where: { abs($0.1 - value) < 0.001 }) ?? 0
            }
            entry.setSegmentSelectedIndex = { [weak self] index in
                guard let self = self else { return }
                let v = array[index].1
                RetroArchX.shared().setFastForwardMultiplier(AppStoreProFeatureGate.effectiveFastForwardMultiplierForRuntime(v, shouldNotify: false))
                setFastForwardMultiplier(value: v)
            }
            entry.requiredProFeatureForSegmentIndex = { _ in .fastForward }
            entries.append(entry)
        }

        do {
            let title = Bundle.localizedString(forKey: "configpage_game_mute_when_fast")
            let entry = GameConfigEntry(type: .bool, ui: .switch, title: title)
            entry.getBoolValue = { [weak self] in
                self?.getMuteOnFastForward() ?? false
            }
            entry.setBoolValue = { [weak self] value in
                RetroArchX.shared().setMuteOnFastForward(value)
                self?.setMuteOnFastForward(value: value)
            }
            entry.desc = Bundle.localizedString(forKey: "configpage_game_mute_when_fast_desc")
            entries.append(entry)
        }

        do {
            let title = Bundle.localizedString(forKey: "configpage_overlay_turbo_tap_latch")
            let entry = GameConfigEntry(type: .bool, ui: .switch, title: title)
            entry.getBoolValue = { [weak self] in
                self?.getOverlayTurboTapLatch() ?? false
            }
            entry.setBoolValue = { [weak self] value in
                // The setter persists and posts `.overlayTurboTapLatchChanged`, which
                // the live overlay scene observes to re-apply latch behavior in place.
                self?.setOverlayTurboTapLatch(value: value)
            }
            entry.desc = Bundle.localizedString(forKey: "configpage_overlay_turbo_tap_latch_desc")
            entries.append(entry)
        }

        do {
            let title = Bundle.localizedString(forKey: "configpage_turbo_speed")
            let entry = GameConfigEntry(type: .int, ui: .list, title: title)
            entry.titleKey = "configpage_turbo_speed"
            entry.getListArray = { [weak self] in
                guard let self = self else { return ([], nil) }
                let list: [(title: String, value: AnyHashable)] = TurboSpeed.allCases.map {
                    (Self.turboSpeedTitle($0), $0.rawValue)
                }
                let selected = TurboSpeed.allCases.firstIndex(of: getOverlayTurboSpeed())
                return (list, selected)
            }
            entry.getListSelectedTitle = { [weak self] in
                guard let self = self else { return nil }
                return Self.turboSpeedTitle(getOverlayTurboSpeed())
            }
            entry.setListSelectedValue = { [weak self] v in
                guard let self = self, let raw = v as? Int, let speed = TurboSpeed(rawValue: raw) else { return }
                // Setter persists, pushes period/duty to the engine ticker, and posts
                // `.overlayTurboSpeedChanged` so the live overlay re-applies its timing.
                setOverlayTurboSpeed(speed)
            }
            entry.desc = Bundle.localizedString(forKey: "configpage_turbo_speed_desc")
            entries.append(entry)
        }

        do {
            let title = Bundle.localizedString(forKey: "configpage_overlay_haptic")
            let entry = GameConfigEntry(type: .int, ui: .list, title: title)
            entry.titleKey = "configpage_overlay_haptic"
            entry.getListArray = { [weak self] in
                guard let self = self else { return ([], nil) }
                let list: [(title: String, value: AnyHashable)] = GameHapticLevel.allCases.map {
                    (Self.hapticLevelTitle($0), $0.rawValue)
                }
                let selected = GameHapticLevel.allCases.firstIndex(of: getOverlayHapticLevel())
                return (list, selected)
            }
            entry.getListSelectedTitle = { [weak self] in
                guard let self = self else { return nil }
                return Self.hapticLevelTitle(getOverlayHapticLevel())
            }
            entry.setListSelectedValue = { [weak self] v in
                guard let self = self, let raw = v as? Int, let level = GameHapticLevel(rawValue: raw) else { return }
                // Setter persists and posts `.overlayHapticLevelChanged`; a running game applies it at once.
                setOverlayHapticLevel(level)
            }
            entry.desc = Bundle.localizedString(forKey: "configpage_overlay_haptic_desc")
            entries.append(entry)
        }

        do {
            let title = Bundle.localizedString(forKey: "configpage_game_rumble")
            let entry = GameConfigEntry(type: .bool, ui: .switch, title: title)
            entry.getBoolValue = { [weak self] in
                self?.getGameRumbleEnabled() ?? true
            }
            entry.setBoolValue = { [weak self] value in
                // Setter persists and posts `.gameRumbleEnabledChanged`; a running game applies it at once.
                self?.setGameRumbleEnabled(value)
            }
            entry.desc = Bundle.localizedString(forKey: "configpage_game_rumble_desc")
            entries.append(entry)
        }

        do {
            let title = Bundle.localizedString(forKey: "configpage_overlay_touch_player")
            let entry = GameConfigEntry(type: .int, ui: .list, title: title)
            entry.titleKey = "configpage_overlay_touch_player"
            entry.getListArray = { [weak self] in
                guard let self = self else { return ([], nil) }
                var list: [(String, Int)] = []
                let formatter = Bundle.localizedString(forKey: "configpage_player")
                for i in 0 ..< 4 {
                    list.append((String(format: formatter, i + 1), i))
                }
                return (list, getOverlayTouchPlayer())
            }
            entry.getListSelectedTitle = { [weak self] in
                guard let self = self else { return nil }
                let formatter = Bundle.localizedString(forKey: "configpage_player")
                return String(format: formatter, getOverlayTouchPlayer() + 1)
            }
            entry.setListSelectedValue = { [weak self] v in
                guard let self = self, let index = v as? Int else { return }
                setOverlayTouchPlayer(value: index)
                if RetroArchX.shared().setVirtualDevicePort(Int32(index)) {
                    GamePageViewController.instance?.updateOverlayControllerMode(forTouchPlayer: index)
                }
            }
            entries.append(entry)
        }

        return entries
    }

    func makeVideoConfigEntries() -> [GameConfigEntry] {
        var entries: [GameConfigEntry] = []
        do {
            let title = Bundle.localizedString(forKey: "configpage_video_driver")
            let entry = GameConfigEntry(type: .string, ui: .list, title: title)
            entry.titleKey = "configpage_video_driver"
            entry.getListArray = { [weak self] in
                guard let self = self else { return (list: [], selected: nil) }
                return getAvailableVideoDrivers()
            }
            entry.getListSelectedTitle = { [weak self] in
                return self?.getVideoDriverTitle()
            }
            entry.setListSelectedValue = { [weak self] value in
                guard let self = self, let driver = value as? String else { return }
                setVideoDriver(value: driver)
            }
            if let core {
                if core.isHWRender {
                    let formatter = Bundle.localizedString(forKey: "configpage_video_driver_forbiden_desc")
                    entry.desc = String(format: formatter, core.coreName)
                    entry.enabled = false
                } else {
                    entry.desc = Bundle.localizedString(forKey: "configpage_video_driver_desc")
                }
            } else {
                entry.desc = Bundle.localizedString(forKey: "configpage_video_driver_desc")
            }
            entries.append(entry)
        }


        let stretch = GameConfigEntry(type: .bool, ui: .switch, title: Bundle.localizedString(forKey: "configpage_stretch_video_to_fill"))
        stretch.getBoolValue = { [weak self] in self?.getStretchVideoToFill() ?? true }
        stretch.setBoolValue = { [weak self] enabled in self?.setStretchVideoToFill(enabled) }
        stretch.desc = Bundle.localizedString(forKey: "configpage_stretch_video_to_fill_desc")
        entries.append(stretch)

        let shader = GameConfigEntry(type: .string, ui: .list, title: shaderText("title"))
        shader.opensShaders = true
        shader.getListSelectedTitle = { [weak self] in
            guard let self else { return nil }
            do {
                let own = try GameShaderStore.own(self)
                let resolved = try GameShaderStore.resolved(self)
                let title = resolved.preset?.title ?? shaderText("off")
                return own == nil && scope != .global ? String(format: shaderText("inherited_title"), title) : title
            } catch { return shaderText("unavailable") }
        }
        shader.session = self
        entries.append(shader)
        return entries
    }

    func makeRestartRequiredConfigEntries() -> [GameConfigEntry] {
        var entries: [GameConfigEntry] = []
        if scope != .global {
            let title = Bundle.localizedString(forKey: "configpage_game_thread")
            let entry = GameConfigEntry(type: .bool, ui: .switch, title: title)
            entry.getBoolValue = { [weak self] in
                guard let self = self else { return false }
                return self.getLogicThreadEnabled()
            }
            entry.setBoolValue = { [weak self] v in
                guard let self = self else { return }
                setLogicThreadEnabled(value: v)
            }
            if let core {
                if core.supportsLogicThread {
                    entry.desc = Bundle.localizedString(forKey: "configpage_game_thread_desc")
                } else {
                    let formatter = Bundle.localizedString(forKey: "configpage_game_thread_forbiden_desc")
                    let string = String(format: formatter, core.coreName)
                    entry.desc = string
                    entry.enabled = false
                }
            } else {
                entry.desc = Bundle.localizedString(forKey: "configpage_game_thread_desc")
            }
            entries.append(entry)
        }

        if let core, !core.gamePortDevices.isEmpty {
            let devices = core.gamePortDevices
            let title = Bundle.localizedString(forKey: "configpage_port_device")
            let entry = GameConfigEntry(type: .string, ui: .list, title: title)
            entry.titleKey = "configpage_port_device"
            entry.getListArray = { [weak self] in
                guard let self else { return ([], nil) }
                let list: [(title: String, value: AnyHashable)] = devices.map { (Self.portDeviceTitle($0), $0.name) }
                let selected = devices.firstIndex(where: { $0 == self.getPortDevice() })
                return (list, selected)
            }
            entry.getListSelectedTitle = { [weak self] in
                guard let self, let device = getPortDevice() else { return nil }
                return Self.portDeviceTitle(device)
            }
            entry.setListSelectedValue = { [weak self] v in
                guard let self, let name = v as? String, let device = devices.first(where: { $0.name == name }) else { return }
                setPortDevice(device)
            }
            entry.desc = Bundle.localizedString(forKey: "configpage_port_device_desc")
            entries.append(entry)
        }

        do {
            let title = Bundle.localizedString(forKey: "configpage_auto_enable_cheats")
            let entry = GameConfigEntry(type: .bool, ui: .switch, title: title)
            entry.getBoolValue = { [weak self] in
                self?.getAutoEnableCheats() ?? true
            }
            entry.setBoolValue = { [weak self] value in
                self?.setAutoEnableCheats(value: value)
            }
            entry.desc = Bundle.localizedString(forKey: "configpage_auto_enable_cheats_desc")
            entries.append(entry)
        }

        return entries
    }

    func makeAudioConfigEntries() -> [GameConfigEntry] {
        let driver = GameConfigEntry(type: .string, ui: .list, title: Bundle.localizedString(forKey: "configpage_audio_driver"))
        driver.titleKey = "configpage_audio_driver"
        driver.getListArray = { [weak self] in self?.getAvailableAudioDrivers() ?? (list: [], selected: nil) }
        driver.getListSelectedTitle = { [weak self] in self?.getAudioDriverTitle() }
        driver.setListSelectedValue = { [weak self] value in
            guard let self, let value = value as? String else { return }
            setAudioDriver(value: value)
        }
        driver.desc = Bundle.localizedString(forKey: "configpage_audio_driver_desc")

        let keepOtherAudio = GameConfigEntry(type: .bool, ui: .switch, title: Bundle.localizedString(forKey: "configpage_keep_other_audio_playing"))
        keepOtherAudio.getBoolValue = { [weak self] in self?.getKeepOtherAudioPlaying() ?? true }
        keepOtherAudio.setBoolValue = { [weak self] enabled in
            Vibration.selection.vibrate()
            self?.setKeepOtherAudioPlaying(enabled)
        }
        keepOtherAudio.desc = Bundle.localizedString(forKey: "configpage_keep_other_audio_playing_desc")

        let volume = GameConfigEntry(type: .int, ui: .percentageSlider, title: Bundle.localizedString(forKey: "configpage_game_audio_volume"))
        volume.maximumPercentage = Self.maximumGameAudioVolume
        volume.getPercentage = { [weak self] in self?.getGameAudioVolume() ?? 100 }
        volume.setPercentage = { [weak self] in self?.setGameAudioVolume($0) ?? false }

        return [driver, keepOtherAudio, volume]
    }

    func makeDiscConfigEntries() -> [GameConfigEntry] {
        guard scope == .game else { return [] }

        let x = RetroArchX.shared()
        guard x.diskControlAvailable, x.diskImageCount > 1 else { return [] }

        let title = Bundle.localizedString(forKey: "configpage_disc_current")
        let entry = GameConfigEntry(type: .int, ui: .list, title: title)
        entry.titleKey = "configpage_disc_current"

        entry.getListArray = {
            let x = RetroArchX.shared()
            let count = x.diskImageCount
            guard count > 0 else { return (list: [], selected: nil) }
            let itemFormat = Bundle.localizedString(forKey: "configpage_disc_item_format")
            let labelFormat = Bundle.localizedString(forKey: "configpage_disc_item_label_format")
            var list: [(title: String, value: AnyHashable)] = []
            list.reserveCapacity(Int(count))
            for i in 0 ..< count {
                let label = x.labelForDiskImage(at: i)
                let display: String
                if let label, !label.isEmpty {
                    display = String(format: labelFormat, i + 1, label)
                } else {
                    display = String(format: itemFormat, i + 1)
                }
                list.append((title: display, value: i))
            }
            return (list: list, selected: Int(x.currentDiskImageIndex))
        }

        entry.getListSelectedTitle = {
            let x = RetroArchX.shared()
            let current = x.currentDiskImageIndex
            let itemFormat = Bundle.localizedString(forKey: "configpage_disc_item_format")
            let labelFormat = Bundle.localizedString(forKey: "configpage_disc_item_label_format")
            let label = x.labelForDiskImage(at: current)
            if let label, !label.isEmpty {
                return String(format: labelFormat, current + 1, label)
            } else {
                return String(format: itemFormat, current + 1)
            }
        }

        entry.setListSelectedValue = { value in
            guard let index = value as? Int else { return }
            _ = RetroArchX.shared().switchToDiskImage(at: UInt(index))
        }

        return [entry]
    }

    func makeTitleConfigEntries() -> [GameConfigEntry] {
        var entries: [GameConfigEntry] = []

        lazy var showCoreDetail = { [weak self] in
            guard let core = self?.core, let currentActive = UIViewController.currentActive() else { return }
            let controller = RetroRomCoreInfoViewController(coreInfoItem: core, showCloseButton: true, interactive: false)
            let naviController = UINavigationController(rootViewController: controller)
            currentActive.present(naviController, animated: true)
        }

        if scope == .game {
            let gameTitle = Bundle.localizedString(forKey: "configpage_rom")
            let gameEntry = GameConfigEntry(type: .string, ui: .label, title: gameTitle)
            gameEntry.getStringValue = { [weak self] in
                guard let game = self?.game else { return "" }
                return game.itemName
            }
            entries.append(gameEntry)

            if core != nil {
                let coreTitle = Bundle.localizedString(forKey: "configpage_core")
                let coreEntry = GameConfigEntry(type: .string, ui: .label, title: coreTitle)
                coreEntry.getStringValue = { [weak self] in
                    guard let core = self?.core else { return "" }
                    return core.coreName
                }
                coreEntry.detailButtonTapHandler = showCoreDetail
                entries.append(coreEntry)
            }
        } else if scope == .core {
            let coreTitle = Bundle.localizedString(forKey: "configpage_core")
            let coreEntry = GameConfigEntry(type: .string, ui: .label, title: coreTitle)
            coreEntry.getStringValue = { [weak self] in
                guard let core = self?.core else { return "" }
                return core.coreName
            }
            entries.append(coreEntry)
        }
        return entries
    }
}

extension GameConfigSession {
    private func getAvailableVideoDrivers() -> (list: [(title: String, value: AnyHashable)], selected: Int?) {
        let drivers = RetroArchX.shared().availableVideoDrivers()
        var list: [(title: String, value: String)] = []
        for driver in drivers {
            switch driver {
            case "vulkan": list.append((title: "Vulkan", value: driver))
            case "gl": list.append((title: "GL", value: driver))
            case "metal": list.append((title: "Metal", value: driver))
            default: break
            }
        }
        let selected = drivers.firstIndex(of: getVideoDriver())
        return (list, selected)
    }

    private func getVideoDriverTitle() -> String? {
        switch getVideoDriver() {
        case "vulkan": return "Vulkan"
        case "gl": return "GL"
        case "metal": return "Metal"
        default: return nil
        }
    }

    private func getAvailableAudioDrivers() -> (list: [(title: String, value: AnyHashable)], selected: Int?) {
        let drivers = RetroArchX.shared().availableAudioDrivers()
        var list: [(title: String, value: String)] = []
        for driver in drivers {
            switch driver {
            case "coreaudio": list.append((title: "Core Audio", value: driver))
            case "openal": list.append((title: "OpenAL", value: driver))
            case "null": list.append((title: "Null", value: driver))
            default: break
            }
        }
        let selected = drivers.firstIndex(of: getAudioDriver())
        return (list, selected)
    }

    private func getAudioDriverTitle() -> String? {
        switch getAudioDriver() {
        case "coreaudio": return "Core Audio"
        case "openal": return "OpenAL"
        case "null": return "Null"
        default: return nil
        }
    }
}
