//
//  CoreOptionsVisualView.swift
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

/// Neon schematic illustrating localized Core Options with Core vs. Game two-level override scope.
/// Obeys `@Environment(\.featureVisualIsPlaying)` and `@Environment(\.featureLanguageKey)`.
struct CoreOptionsVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonLavender = Color(red: 0.56, green: 0.42, blue: 1.0)
    private let neonCyan = Color(red: 0.28, green: 0.84, blue: 0.98)
    private let neonEmerald = Color(red: 0.24, green: 0.85, blue: 0.56)

    private var isChinese: Bool {
        languageKey == "zh"
    }

    private var isGameScope: Bool {
        activeStep >= 2
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.50

            ZStack {
                // Deep dark violet-indigo backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.075, green: 0.065, blue: 0.165),
                        Color(red: 0.055, green: 0.075, blue: 0.145),
                        Color(red: 0.095, green: 0.065, blue: 0.185)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting with active option row
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.26), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.54
                )

                VStack(spacing: 8 * scale) {
                    // Top bar: Core / Game scope switcher + localized badge
                    HStack(spacing: 6 * scale) {
                        HStack(spacing: 2 * scale) {
                            scopeSegment(
                                title: isChinese ? "核心" : "Core",
                                active: !isGameScope,
                                accent: neonCyan,
                                scale: scale
                            )
                            scopeSegment(
                                title: isChinese ? "单游戏" : "Game",
                                active: isGameScope,
                                accent: neonLavender,
                                scale: scale
                            )
                        }
                        .padding(2.5 * scale)
                        .background(Capsule(style: .continuous).fill(Color.white.opacity(0.08)))

                        Spacer(minLength: 4)

                        HStack(spacing: 3 * scale) {
                            Image(systemName: "globe")
                                .font(.system(size: max(7.5, 8.5 * scale), weight: .semibold))
                            Text(isChinese ? "中文说明" : "Localized")
                                .font(.system(size: max(7, 8 * scale), weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 7 * scale)
                        .padding(.vertical, 3 * scale)
                        .background(Capsule(style: .continuous).fill(Color.white.opacity(0.07)))
                    }

                    // Core Option rows card
                    VStack(spacing: 6 * scale) {
                        CoreOptionRowView(
                            title: isChinese ? "内部分辨率" : "Internal Resolution",
                            value: activeStep >= 0 ? "4×" : "2×",
                            accent: neonCyan,
                            isHighlighted: activeStep == 0,
                            scale: scale
                        )

                        CoreOptionRowView(
                            title: isChinese ? "色彩校正" : "Color Correction",
                            value: activeStep >= 1 ? (isChinese ? "开启" : "ON") : (isChinese ? "关闭" : "OFF"),
                            accent: neonEmerald,
                            isHighlighted: activeStep == 1,
                            scale: scale
                        )

                        CoreOptionRowView(
                            title: isChinese ? "画面比例" : "Aspect Ratio",
                            value: activeStep == 3 ? "16:9" : "4:3",
                            accent: neonLavender,
                            isHighlighted: activeStep == 2 || activeStep == 3,
                            scale: scale
                        )
                    }
                    .padding(8 * scale)
                    .background(
                        RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                            .fill(Color(red: 0.08, green: 0.10, blue: 0.19).opacity(0.80))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                            .stroke(
                                (isGameScope ? neonLavender : neonCyan).opacity(0.38),
                                lineWidth: 1.0 * scale
                            )
                    )
                }
                .frame(width: 248 * scale)
                .position(x: cx, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.45, dampingFraction: 0.82), value: activeStep)
        }
        .featureStepTicker(interval: 1.5, stepCount: 4, activeStep: $activeStep)
    }

    private func scopeSegment(title: String, active: Bool, accent: Color, scale: CGFloat) -> some View {
        Text(title)
            .font(.system(size: max(7.5, 8.8 * scale), weight: .bold, design: .rounded))
            .foregroundStyle(active ? .white : .white.opacity(0.50))
            .padding(.horizontal, 10 * scale)
            .padding(.vertical, 3.5 * scale)
            .background(
                Capsule(style: .continuous)
                    .fill(active ? accent.opacity(0.42) : Color.clear)
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(active ? accent : Color.clear, lineWidth: 0.9 * scale)
            )
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonCyan
        case 1: return neonEmerald
        default: return neonLavender
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.72, y: 0.42)
        case 1: return UnitPoint(x: 0.72, y: 0.60)
        case 2: return UnitPoint(x: 0.34, y: 0.24)
        default: return UnitPoint(x: 0.72, y: 0.76)
        }
    }
}

// MARK: - Subcomponents

private struct CoreOptionRowView: View {
    let title: String
    let value: String
    let accent: Color
    let isHighlighted: Bool
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 8 * scale) {
            RoundedRectangle(cornerRadius: 2 * scale, style: .continuous)
                .fill(isHighlighted ? accent : Color.white.opacity(0.22))
                .frame(width: 3 * scale, height: 14 * scale)
                .shadow(color: isHighlighted ? accent.opacity(0.9) : .clear, radius: 4)

            Text(title)
                .font(.system(size: max(8.5, 10 * scale), weight: isHighlighted ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isHighlighted ? .white : .white.opacity(0.75))
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(value)
                .font(.system(size: max(8, 9.2 * scale), weight: .bold, design: .rounded))
                .foregroundStyle(isHighlighted ? .white : accent.opacity(0.9))
                .padding(.horizontal, 8 * scale)
                .padding(.vertical, 2.5 * scale)
                .background(
                    Capsule(style: .continuous)
                        .fill(isHighlighted ? accent.opacity(0.35) : accent.opacity(0.14))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(isHighlighted ? accent : accent.opacity(0.40), lineWidth: 0.9 * scale)
                )
                .shadow(color: isHighlighted ? accent.opacity(0.75) : .clear, radius: 5)
        }
        .padding(.horizontal, 8 * scale)
        .padding(.vertical, 5 * scale)
        .background(
            RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                .fill(isHighlighted ? accent.opacity(0.14) : Color.white.opacity(0.03))
        )
    }
}
