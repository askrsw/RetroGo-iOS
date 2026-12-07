//
//  FolderTreeManagerVisualView.swift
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

/// Neon outline-tree schematic illustrating RetroGo's nested folder system, Tree view, and per-folder default core.
/// Obeys `@Environment(\.featureVisualIsPlaying)` and `@Environment(\.featureLanguageKey)`.
struct FolderTreeManagerVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonIndigo = Color(red: 0.44, green: 0.46, blue: 1.0)
    private let neonCyan = Color(red: 0.30, green: 0.84, blue: 0.98)
    private let neonAmber = Color(red: 0.98, green: 0.68, blue: 0.24)
    private let neonEmerald = Color(red: 0.26, green: 0.85, blue: 0.58)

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

            let handheldOpen = activeStep >= 1
            let gbaOpen = activeStep >= 2

            ZStack {
                // Deep dark indigo-slate backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.060, green: 0.075, blue: 0.165),
                        Color(red: 0.055, green: 0.070, blue: 0.135),
                        Color(red: 0.085, green: 0.065, blue: 0.175)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting with active tree node
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.26), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.55
                )

                // Mini Files-style browser window
                VStack(spacing: 0) {
                    // Mini toolbar: Library title + Tree/Icon/List view switcher
                    HStack(spacing: 6 * scale) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: max(8, 9.5 * scale), weight: .semibold))
                            .foregroundStyle(neonIndigo)
                        Text(isChinese ? "游戏库" : "Library")
                            .font(.system(size: max(8.5, 9.5 * scale), weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.90))

                        Spacer()

                        HStack(spacing: 4 * scale) {
                            modePill("list.bullet.indent", active: true, color: neonCyan, scale: scale)
                            modePill("square.grid.2x2", active: false, color: neonIndigo, scale: scale)
                            modePill("list.bullet", active: false, color: neonIndigo, scale: scale)
                        }
                    }
                    .padding(.horizontal, 10 * scale)
                    .padding(.vertical, 6 * scale)
                    .background(Color.white.opacity(0.05))

                    Divider().overlay(Color.white.opacity(0.10))

                    // Outline tree rows
                    VStack(alignment: .leading, spacing: 4 * scale) {
                        // Root 1: Arcade (collapsed)
                        TreeFolderRow(
                            title: isChinese ? "街机合集" : "Arcade",
                            badge: "MAME",
                            badgeColor: neonAmber,
                            depth: 0,
                            isExpanded: false,
                            isHighlighted: activeStep == 0,
                            accent: neonAmber,
                            scale: scale
                        )

                        // Root 2: Handheld (expands in Step 1+)
                        TreeFolderRow(
                            title: isChinese ? "掌机" : "Handheld",
                            badge: nil,
                            badgeColor: neonIndigo,
                            depth: 0,
                            isExpanded: handheldOpen,
                            isHighlighted: activeStep == 1,
                            accent: neonIndigo,
                            scale: scale
                        )

                        if handheldOpen {
                            // Level 1: GBA subfolder (expands in Step 2+ and shows folder-level core badge)
                            TreeFolderRow(
                                title: "GBA",
                                badge: "mGBA",
                                badgeColor: neonCyan,
                                depth: 1,
                                isExpanded: gbaOpen,
                                isHighlighted: activeStep == 2 || activeStep == 3,
                                accent: neonCyan,
                                scale: scale
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))

                            if gbaOpen {
                                TreeFileRow(
                                    title: "Pixel_Quest.gba",
                                    accent: neonEmerald,
                                    isHighlighted: activeStep == 3,
                                    scale: scale
                                )
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            } else {
                                TreeFolderRow(
                                    title: "NDS",
                                    badge: "melonDS",
                                    badgeColor: neonIndigo,
                                    depth: 1,
                                    isExpanded: false,
                                    isHighlighted: false,
                                    accent: neonIndigo,
                                    scale: scale
                                )
                                .transition(.opacity)
                            }
                        } else {
                            // Root 3: Console (visible when Handheld is collapsed)
                            TreeFolderRow(
                                title: isChinese ? "家用主机" : "Consoles",
                                badge: nil,
                                badgeColor: neonEmerald,
                                depth: 0,
                                isExpanded: false,
                                isHighlighted: false,
                                accent: neonEmerald,
                                scale: scale
                            )
                            .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 9 * scale)
                    .padding(.vertical, 7 * scale)

                    Spacer(minLength: 0)
                }
                .frame(width: 248 * scale, height: 128 * scale)
                .background(
                    RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                        .fill(Color(red: 0.08, green: 0.10, blue: 0.19).opacity(0.84))
                )
                .clipShape(RoundedRectangle(cornerRadius: 14 * scale, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [activeGlowColor.opacity(0.75), Color.white.opacity(0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.3 * scale
                        )
                )
                .shadow(color: activeGlowColor.opacity(0.32), radius: 10)
                .position(x: cx, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.45, dampingFraction: 0.84), value: activeStep)
        }
        .featureStepTicker(interval: 1.5, stepCount: 4, activeStep: $activeStep)
    }

    private func modePill(_ symbol: String, active: Bool, color: Color, scale: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: max(7, 8 * scale), weight: .semibold))
            .foregroundStyle(active ? color : .white.opacity(0.40))
            .frame(width: 18 * scale, height: 14 * scale)
            .background(
                RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
                    .fill(active ? color.opacity(0.22) : Color.clear)
            )
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonAmber
        case 1: return neonIndigo
        case 2: return neonCyan
        default: return neonEmerald
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.40, y: 0.36)
        case 1: return UnitPoint(x: 0.42, y: 0.52)
        case 2: return UnitPoint(x: 0.62, y: 0.64)
        default: return UnitPoint(x: 0.56, y: 0.74)
        }
    }
}

// MARK: - Subcomponents

private struct TreeFolderRow: View {
    let title: String
    let badge: String?
    let badgeColor: Color
    let depth: Int
    let isExpanded: Bool
    let isHighlighted: Bool
    let accent: Color
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 5 * scale) {
            if depth > 0 {
                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 1 * scale, height: 14 * scale)
                    .padding(.leading, CGFloat(depth) * 10 * scale)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: max(6.5, 7.5 * scale), weight: .bold))
                .foregroundStyle(isExpanded ? accent : .white.opacity(0.45))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 10 * scale)

            Image(systemName: isExpanded ? "folder.fill" : "folder")
                .font(.system(size: max(8.5, 10 * scale), weight: .semibold))
                .foregroundStyle(accent)

            Text(title)
                .font(.system(size: max(8.5, 9.8 * scale), weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(isHighlighted ? 1.0 : 0.85))
                .lineLimit(1)

            Spacer(minLength: 4)

            if let badge {
                Text(badge)
                    .font(.system(size: max(6.5, 7.5 * scale), weight: .bold, design: .rounded))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 6 * scale)
                    .padding(.vertical, 2 * scale)
                    .background(Capsule(style: .continuous).fill(badgeColor.opacity(isHighlighted ? 0.26 : 0.14)))
                    .overlay(Capsule(style: .continuous).stroke(badgeColor.opacity(isHighlighted ? 0.9 : 0.35), lineWidth: 0.8 * scale))
            }
        }
        .padding(.horizontal, 6 * scale)
        .padding(.vertical, 3.5 * scale)
        .background(
            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                .fill(isHighlighted ? accent.opacity(0.16) : Color.clear)
        )
    }
}

private struct TreeFileRow: View {
    let title: String
    let accent: Color
    let isHighlighted: Bool
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 5 * scale) {
            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 1 * scale, height: 14 * scale)
                .padding(.leading, 22 * scale)

            Image(systemName: "gamecontroller.fill")
                .font(.system(size: max(7.5, 8.8 * scale), weight: .semibold))
                .foregroundStyle(accent)

            Text(title)
                .font(.system(size: max(8, 9 * scale), weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(isHighlighted ? 0.98 : 0.78))
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6 * scale)
        .padding(.vertical, 3 * scale)
        .background(
            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                .fill(isHighlighted ? accent.opacity(0.14) : Color.clear)
        )
    }
}
