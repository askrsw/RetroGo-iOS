//
//  CustomToolbarVisualView.swift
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

/// Neon schematic illustrating in-game top toolbar customization (pinning & reordering quick actions).
/// Obeys `@Environment(\.featureVisualIsPlaying)` and `@Environment(\.featureLanguageKey)`.
struct CustomToolbarVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonCyan = Color(red: 0.24, green: 0.82, blue: 0.96)
    private let neonLavender = Color(red: 0.60, green: 0.56, blue: 1.0)
    private let neonAmber = Color(red: 0.98, green: 0.68, blue: 0.24)
    private let neonEmerald = Color(red: 0.22, green: 0.86, blue: 0.54)

    private var isChinese: Bool {
        languageKey == "zh"
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.50

            let netplayPinned = activeStep >= 1
            let reordered = activeStep == 2

            ZStack {
                // Deep dark teal-indigo backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.050, green: 0.115, blue: 0.175),
                        Color(red: 0.055, green: 0.080, blue: 0.145),
                        Color(red: 0.085, green: 0.065, blue: 0.165)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting between pinned toolbar and action dock
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.28), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.52
                )

                VStack(spacing: 16 * scale) {
                    // Top: In-game floating toolbar preview
                    VStack(spacing: 5 * scale) {
                        Text(isChinese ? "顶部工具栏" : "Top Toolbar")
                            .font(.system(size: max(7, 8 * scale), weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))

                        HStack(spacing: 10 * scale) {
                            if reordered {
                                ToolbarIconChip(symbol: "forward.fill", color: neonCyan, highlighted: true, scale: scale)
                                ToolbarIconChip(symbol: "bookmark.fill", color: neonLavender, highlighted: false, scale: scale)
                            } else {
                                ToolbarIconChip(symbol: "bookmark.fill", color: neonLavender, highlighted: activeStep == 0, scale: scale)
                                ToolbarIconChip(symbol: "forward.fill", color: neonCyan, highlighted: false, scale: scale)
                            }

                            ToolbarIconChip(symbol: "star.circle.fill", color: neonAmber, highlighted: false, scale: scale)

                            if netplayPinned {
                                ToolbarIconChip(symbol: "network", color: neonEmerald, highlighted: activeStep == 1, scale: scale)
                                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                            }

                            ToolbarIconChip(symbol: "ellipsis", color: Color.white.opacity(0.65), highlighted: false, scale: scale)
                        }
                        .padding(.horizontal, 14 * scale)
                        .padding(.vertical, 8 * scale)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(red: 0.09, green: 0.12, blue: 0.22).opacity(0.88))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(
                                    LinearGradient(
                                        colors: [activeGlowColor.opacity(0.85), Color.white.opacity(0.20)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ),
                                    lineWidth: 1.4 * scale
                                )
                        )
                        .shadow(color: activeGlowColor.opacity(0.35), radius: 10)
                    }

                    // Upward pin / reorder indicator arrow
                    Image(systemName: activeStep == 2 ? "arrow.left.arrow.right" : "arrow.up")
                        .font(.system(size: max(9, 11 * scale), weight: .bold))
                        .foregroundStyle(activeGlowColor)
                        .shadow(color: activeGlowColor.opacity(0.9), radius: 6)

                    // Bottom: Available action pool (More menu items)
                    HStack(spacing: 8 * scale) {
                        if !netplayPinned {
                            ActionPoolChip(
                                symbol: "network",
                                label: isChinese ? "联机" : "Netplay",
                                color: neonEmerald,
                                highlighted: activeStep == 0,
                                scale: scale
                            )
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }

                        ActionPoolChip(
                            symbol: "speaker.slash.fill",
                            label: isChinese ? "静音" : "Mute",
                            color: neonCyan,
                            highlighted: false,
                            scale: scale
                        )

                        ActionPoolChip(
                            symbol: "camera.fill",
                            label: isChinese ? "截屏" : "Shot",
                            color: neonLavender,
                            highlighted: false,
                            scale: scale
                        )
                    }
                }
                .position(x: cx, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.48, dampingFraction: 0.80), value: activeStep)
        }
        .featureStepTicker(interval: 1.6, stepCount: 3, activeStep: $activeStep)
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonLavender
        case 1: return neonEmerald
        default: return neonCyan
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.35, y: 0.72)
        case 1: return UnitPoint(x: 0.64, y: 0.34)
        default: return UnitPoint(x: 0.42, y: 0.34)
        }
    }
}

// MARK: - Subcomponents

private struct ToolbarIconChip: View {
    let symbol: String
    let color: Color
    let highlighted: Bool
    let scale: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(highlighted ? color.opacity(0.32) : Color.white.opacity(0.08))
            Circle()
                .stroke(highlighted ? color : Color.white.opacity(0.20), lineWidth: (highlighted ? 1.5 : 0.8) * scale)
            Image(systemName: symbol)
                .font(.system(size: max(9, 11 * scale), weight: .semibold))
                .foregroundStyle(highlighted ? .white : color)
        }
        .frame(width: 28 * scale, height: 28 * scale)
        .shadow(color: highlighted ? color.opacity(0.9) : .clear, radius: 7)
        .scaleEffect(highlighted ? 1.12 : 1.0)
    }
}

private struct ActionPoolChip: View {
    let symbol: String
    let label: String
    let color: Color
    let highlighted: Bool
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 4 * scale) {
            Image(systemName: symbol)
                .font(.system(size: max(8, 9.5 * scale), weight: .semibold))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: max(8, 9 * scale), weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.horizontal, 9 * scale)
        .padding(.vertical, 5 * scale)
        .background(
            Capsule(style: .continuous)
                .fill(highlighted ? color.opacity(0.22) : Color.white.opacity(0.06))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(highlighted ? color : Color.white.opacity(0.18), lineWidth: (highlighted ? 1.3 : 0.8) * scale)
        )
        .shadow(color: highlighted ? color.opacity(0.7) : .clear, radius: 6)
    }
}
