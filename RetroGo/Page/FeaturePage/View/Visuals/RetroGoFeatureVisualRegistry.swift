//
//  RetroGoFeatureVisualRegistry.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/4.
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

import SwiftUI
import UIKit
import Observation

enum RetroGoFeatureVisualStyle {
    case card
    case detail
}

/// Coordinates which feature card in a horizontal carousel is allowed to animate.
/// Only one focused visible card plays at a time; setting `activeFeatureID = nil` pauses all cards.
@Observable
final class RetroGoFeaturePlaybackCoordinator {
    var activeFeatureID: String?
}

private struct FeatureStepTickerModifier: ViewModifier {
    let interval: TimeInterval
    let stepCount: Int
    @Binding var activeStep: Int

    @Environment(\.featureVisualIsPlaying) private var isPlaying
    @State private var isVisible: Bool = false
    @State private var isAppActive: Bool = UIApplication.shared.applicationState != .background

    private var shouldTick: Bool {
        isPlaying && isVisible && isAppActive
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                isVisible = true
                isAppActive = UIApplication.shared.applicationState != .background
            }
            .onDisappear {
                isVisible = false
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                isAppActive = false
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                isAppActive = true
            }
            .task(id: shouldTick) {
                guard shouldTick, stepCount > 1, interval > 0 else { return }
                let delay = UInt64((interval * 1_000_000_000).rounded())
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: delay)
                    guard !Task.isCancelled else { break }
                    activeStep = (activeStep + 1) % stepCount
                }
            }
    }
}

extension View {
    /// Drives discrete step animations via a cancellable Swift concurrency task instead of an always-on Combine Timer.
    func featureStepTicker(interval: TimeInterval, stepCount: Int, activeStep: Binding<Int>) -> some View {
        modifier(FeatureStepTickerModifier(interval: interval, stepCount: stepCount, activeStep: activeStep))
    }
}

private struct FeatureVisualIsPlayingKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

private struct FeatureLanguageKey: EnvironmentKey {
    static let defaultValue: String = "en"
}

extension EnvironmentValues {
    /// Controls whether feature visual animations advance. Shared by all feature visuals.
    var featureVisualIsPlaying: Bool {
        get { self[FeatureVisualIsPlayingKey.self] }
        set { self[FeatureVisualIsPlayingKey.self] = newValue }
    }

    /// Current app language key (`"zh"` / `"en"`) so SwiftUI visuals re-render on in-app language switches.
    var featureLanguageKey: String {
        get { self[FeatureLanguageKey.self] }
        set { self[FeatureLanguageKey.self] = newValue }
    }
}

/// Maps each feature's JSON `visualKey` to its SwiftUI animated illustration.
struct RetroGoFeatureVisualView: View {
    let item: RetroGoFeatureItem
    let style: RetroGoFeatureVisualStyle

    var body: some View {
        switch item.visualKey {
        case "remote_library":
            RemoteLibraryVisualView(style: style)
        case "library_style":
            LibraryStyleVisualView(style: style)
        case "gamepad_remapping":
            GamepadRemappingVisualView(style: style)
        case "custom_overlay_layout":
            CustomOverlayLayoutVisualView(style: style)
        case "arcade_mahjong_layout":
            ArcadeMahjongVisualView(style: style)
        case "timed_macro":
            TimedMacroVisualView(style: style)
        case "cheat_templates":
            CheatTemplatesVisualView(style: style)
        case "mame_romset_manager":
            MameRomsetVisualView(style: style)
        case "retro_shaders":
            RetroShadersVisualView(style: style)
        case "multi_disc_library":
            MultiDiscLibraryVisualView(style: style)
        case "folder_tree_manager":
            FolderTreeManagerVisualView(style: style)
        case "custom_game_toolbar":
            CustomToolbarVisualView(style: style)
        case "lan_netplay":
            LanNetplayVisualView(style: style)
        case "turbo_latch":
            TurboLatchVisualView(style: style)
        case "core_options":
            CoreOptionsVisualView(style: style)
        case "cascading_config":
            CascadingConfigVisualView(style: style)
        default:
            RetroGoFeatureFallbackVisualView(item: item, style: style)
        }
    }
}

private struct RetroGoFeatureFallbackVisualView: View {
    let item: RetroGoFeatureItem
    let style: RetroGoFeatureVisualStyle

    var body: some View {
        let accent = Color(uiColor: item.accentColor)
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.08, blue: 0.14), accent.opacity(0.28)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: item.iconSymbol)
                .font(.system(size: style == .detail ? 56 : 42, weight: .semibold))
                .foregroundStyle(accent)
                .shadow(color: accent.opacity(0.6), radius: 14)
        }
    }
}
