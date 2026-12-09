//
//  CheatTemplatesVisualView.swift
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

/// Neon schematic illustrating CRC32 auto-matched cheat templates with animated toggles.
/// Obeys `@Environment(\.featureVisualIsPlaying)` and `@Environment(\.featureLanguageKey)`.
struct CheatTemplatesVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonAmber = Color(red: 0.98, green: 0.68, blue: 0.22)
    private let neonEmerald = Color(red: 0.26, green: 0.85, blue: 0.58)
    private let neonLavender = Color(red: 0.60, green: 0.56, blue: 1.0)

    private var isChinese: Bool {
        languageKey == "zh"
    }

    private var rows: [(title: String, color: Color)] {
        if isChinese {
            return [
                ("无限生命", neonAmber),
                ("体力不减", neonEmerald),
                ("解锁全部关卡", neonLavender)
            ]
        } else {
            return [
                ("Infinite Lives", neonAmber),
                ("Infinite Health", neonEmerald),
                ("Unlock All Stages", neonLavender)
            ]
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.50

            ZStack {
                // Deep dark indigo-amber backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.085, green: 0.080, blue: 0.165),
                        Color(red: 0.065, green: 0.075, blue: 0.145),
                        Color(red: 0.115, green: 0.085, blue: 0.135)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting with active toggle
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.26), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.55
                )

                VStack(spacing: 8 * scale) {
                    // Top ROM CRC32 auto-match bar
                    HStack(spacing: 6 * scale) {
                        Image(systemName: "star.circle.fill")
                            .font(.system(size: max(10, 12 * scale), weight: .semibold))
                            .foregroundStyle(neonAmber)

                        Text("CRC32 · A84F·C219")
                            .font(.system(size: max(8, 9 * scale), weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.80))

                        Spacer(minLength: 4)

                        HStack(spacing: 3 * scale) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: max(8, 9.5 * scale), weight: .bold))
                            Text(isChinese ? "已匹配" : "Matched")
                                .font(.system(size: max(7.5, 8.5 * scale), weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(neonEmerald)
                        .padding(.horizontal, 7 * scale)
                        .padding(.vertical, 2.5 * scale)
                        .background(Capsule(style: .continuous).fill(neonEmerald.opacity(activeStep == 0 ? 0.26 : 0.14)))
                        .overlay(Capsule(style: .continuous).stroke(neonEmerald.opacity(activeStep == 0 ? 0.9 : 0.4), lineWidth: 0.9 * scale))
                        .shadow(color: activeStep == 0 ? neonEmerald.opacity(0.7) : .clear, radius: 6)
                    }
                    .padding(.horizontal, 12 * scale)
                    .padding(.vertical, 6 * scale)
                    .background(RoundedRectangle(cornerRadius: 10 * scale, style: .continuous).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 10 * scale, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.8 * scale))

                    // Cheat toggle rows card
                    VStack(spacing: 6 * scale) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                            let isOn = activeStep >= (idx + 1)
                            let isJustToggled = activeStep == (idx + 1)
                            CheatToggleRowView(
                                title: row.title,
                                color: row.color,
                                isOn: isOn,
                                isHighlighted: isJustToggled,
                                scale: scale
                            )
                        }
                    }
                    .padding(8 * scale)
                    .background(RoundedRectangle(cornerRadius: 12 * scale, style: .continuous).fill(Color(red: 0.08, green: 0.10, blue: 0.18).opacity(0.75)))
                    .overlay(RoundedRectangle(cornerRadius: 12 * scale, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.9 * scale))
                }
                .frame(width: 244 * scale)
                .position(x: cx, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.42, dampingFraction: 0.82), value: activeStep)
        }
        .featureStepTicker(interval: 1.5, stepCount: 4, activeStep: $activeStep)
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonEmerald
        case 1: return neonAmber
        case 2: return neonEmerald
        default: return neonLavender
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.72, y: 0.22)
        case 1: return UnitPoint(x: 0.72, y: 0.44)
        case 2: return UnitPoint(x: 0.72, y: 0.62)
        default: return UnitPoint(x: 0.72, y: 0.78)
        }
    }
}

// MARK: - Subcomponents

private struct CheatToggleRowView: View {
    let title: String
    let color: Color
    let isOn: Bool
    let isHighlighted: Bool
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 8 * scale) {
            Circle()
                .fill(isOn ? color : Color.white.opacity(0.20))
                .frame(width: 6 * scale, height: 6 * scale)
                .shadow(color: isOn ? color.opacity(0.9) : .clear, radius: 4)

            Text(title)
                .font(.system(size: max(9, 10.5 * scale), weight: isOn ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isOn ? .white : .white.opacity(0.65))
                .lineLimit(1)

            Spacer(minLength: 4)

            // Stylized neon toggle pill
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? color.opacity(0.85) : Color.white.opacity(0.14))
                    .frame(width: 28 * scale, height: 15 * scale)
                    .shadow(color: isHighlighted ? color.opacity(0.85) : .clear, radius: 6)

                Circle()
                    .fill(.white)
                    .frame(width: 11.5 * scale, height: 11.5 * scale)
                    .padding(1.8 * scale)
            }
        }
        .padding(.horizontal, 8 * scale)
        .padding(.vertical, 5 * scale)
        .background(
            RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                .fill(isHighlighted ? color.opacity(0.16) : Color.white.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                .stroke(isHighlighted ? color.opacity(0.65) : .clear, lineWidth: 0.9 * scale)
        )
    }
}
