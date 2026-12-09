//
//  CascadingConfigVisualView.swift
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

/// Neon 3-tier inheritance schematic illustrating Global -> Core -> Game cascading configuration.
/// Obeys `@Environment(\.featureVisualIsPlaying)` and `@Environment(\.featureLanguageKey)`.
struct CascadingConfigVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonLavender = Color(red: 0.60, green: 0.56, blue: 1.0)
    private let neonCyan = Color(red: 0.24, green: 0.82, blue: 0.98)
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

            ZStack {
                // Deep dark slate-sky backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.055, green: 0.095, blue: 0.175),
                        Color(red: 0.055, green: 0.075, blue: 0.145),
                        Color(red: 0.065, green: 0.115, blue: 0.165)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting with active winning tier
                RadialGradient(
                    colors: [activeTierColor.opacity(0.28), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.54
                )

                HStack(spacing: 14 * scale) {
                    // Left column: 3 cascading tiers (Global -> Core -> Game)
                    VStack(spacing: 4 * scale) {
                        CascadeTierRow(
                            icon: "globe",
                            title: isChinese ? "全局" : "Global",
                            value: "2×",
                            accent: neonLavender,
                            isWinner: activeStep == 0,
                            isOverridden: activeStep > 0,
                            scale: scale
                        )

                        Image(systemName: "arrow.down")
                            .font(.system(size: max(7, 8 * scale), weight: .bold))
                            .foregroundStyle(activeStep == 0 ? neonLavender.opacity(0.85) : Color.white.opacity(0.28))

                        CascadeTierRow(
                            icon: "cpu",
                            title: isChinese ? "核心" : "Core",
                            value: activeStep >= 1 ? "4×" : (isChinese ? "继承" : "Inherit"),
                            accent: neonCyan,
                            isWinner: activeStep == 1,
                            isOverridden: activeStep > 1,
                            isInherited: activeStep == 0,
                            scale: scale
                        )

                        Image(systemName: "arrow.down")
                            .font(.system(size: max(7, 8 * scale), weight: .bold))
                            .foregroundStyle(activeStep <= 1 ? activeTierColor.opacity(0.85) : Color.white.opacity(0.28))

                        CascadeTierRow(
                            icon: "gamecontroller.fill",
                            title: isChinese ? "单游戏" : "Game",
                            value: activeStep == 2 ? "3×" : (isChinese ? "继承" : "Inherit"),
                            accent: neonEmerald,
                            isWinner: activeStep == 2,
                            isOverridden: false,
                            isInherited: activeStep < 2,
                            scale: scale
                        )
                    }

                    // Center arrow pointing to resolved card
                    Image(systemName: "chevron.right")
                        .font(.system(size: max(10, 12 * scale), weight: .bold))
                        .foregroundStyle(activeTierColor)
                        .shadow(color: activeTierColor.opacity(0.9), radius: 6)

                    // Right card: Resolved final effective value
                    VStack(spacing: 6 * scale) {
                        Text(isChinese ? "最终生效" : "Resolved")
                            .font(.system(size: max(7.5, 8.5 * scale), weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.65))

                        Text(resolvedValue)
                            .font(.system(size: max(18, 24 * scale), weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .shadow(color: activeTierColor.opacity(0.85), radius: 8)

                        Text(resolvedSource)
                            .font(.system(size: max(7, 8 * scale), weight: .bold, design: .rounded))
                            .foregroundStyle(activeTierColor)
                            .padding(.horizontal, 7 * scale)
                            .padding(.vertical, 2.5 * scale)
                            .background(Capsule(style: .continuous).fill(activeTierColor.opacity(0.18)))
                            .overlay(Capsule(style: .continuous).stroke(activeTierColor.opacity(0.6), lineWidth: 0.8 * scale))
                            .lineLimit(1)
                    }
                    .frame(width: 90 * scale, height: 96 * scale)
                    .background(
                        RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                            .fill(Color(red: 0.08, green: 0.11, blue: 0.19).opacity(0.84))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                            .stroke(activeTierColor.opacity(0.88), lineWidth: 1.6 * scale)
                    )
                    .shadow(color: activeTierColor.opacity(0.40), radius: 10)
                }
                .position(x: cx, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.48, dampingFraction: 0.82), value: activeStep)
        }
        .featureStepTicker(interval: 1.6, stepCount: 3, activeStep: $activeStep)
    }

    private var activeTierColor: Color {
        switch activeStep {
        case 0: return neonLavender
        case 1: return neonCyan
        default: return neonEmerald
        }
    }

    private var resolvedValue: String {
        switch activeStep {
        case 0: return "2×"
        case 1: return "4×"
        default: return "3×"
        }
    }

    private var resolvedSource: String {
        switch activeStep {
        case 0: return isChinese ? "来自全局" : "Global"
        case 1: return isChinese ? "核心覆盖" : "Core"
        default: return isChinese ? "游戏覆盖" : "Game"
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.36, y: 0.28)
        case 1: return UnitPoint(x: 0.36, y: 0.50)
        default: return UnitPoint(x: 0.36, y: 0.72)
        }
    }
}

// MARK: - Subcomponents

private struct CascadeTierRow: View {
    let icon: String
    let title: String
    let value: String
    let accent: Color
    let isWinner: Bool
    let isOverridden: Bool
    var isInherited: Bool = false
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 6 * scale) {
            Image(systemName: icon)
                .font(.system(size: max(8, 9.5 * scale), weight: .semibold))
                .foregroundStyle(isWinner ? accent : .white.opacity(isOverridden ? 0.35 : 0.65))
                .frame(width: 13 * scale)

            Text(title)
                .font(.system(size: max(8.5, 9.5 * scale), weight: isWinner ? .bold : .medium, design: .rounded))
                .foregroundStyle(isWinner ? .white : .white.opacity(isOverridden ? 0.42 : 0.75))
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(value)
                .font(.system(size: max(7.5, 8.5 * scale), weight: .bold, design: .rounded))
                .foregroundStyle(
                    isWinner ? .white : (isInherited ? .white.opacity(0.42) : accent.opacity(0.55))
                )
                .padding(.horizontal, 6 * scale)
                .padding(.vertical, 2 * scale)
                .background(
                    Capsule(style: .continuous)
                        .fill(isWinner ? accent.opacity(0.35) : Color.white.opacity(0.06))
                )
        }
        .padding(.horizontal, 9 * scale)
        .padding(.vertical, 5.5 * scale)
        .frame(width: 126 * scale)
        .background(
            RoundedRectangle(cornerRadius: 9 * scale, style: .continuous)
                .fill(isWinner ? accent.opacity(0.18) : Color.white.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9 * scale, style: .continuous)
                .stroke(isWinner ? accent : Color.white.opacity(0.14), lineWidth: (isWinner ? 1.5 : 0.8) * scale)
        )
        .shadow(color: isWinner ? accent.opacity(0.65) : .clear, radius: 6)
        .scaleEffect(isWinner ? 1.04 : 1.0)
    }
}
