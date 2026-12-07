//
//  MameRomsetVisualView.swift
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

/// Neon dependency-flow schematic illustrating MAME ROM auto-assembly (Game + Parent + BIOS -> Ready).
/// Obeys `@Environment(\.featureVisualIsPlaying)` and `@Environment(\.featureLanguageKey)`.
struct MameRomsetVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonLavender = Color(red: 0.60, green: 0.56, blue: 1.0)
    private let neonCyan = Color(red: 0.30, green: 0.84, blue: 0.98)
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

            let leftX = cx - 84 * scale
            let rightX = cx + 76 * scale
            let rowOffsets: [CGFloat] = [-38 * scale, 0, 38 * scale]

            ZStack {
                // Deep dark slate-emerald backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.055, green: 0.110, blue: 0.145),
                        Color(red: 0.055, green: 0.080, blue: 0.140),
                        Color(red: 0.055, green: 0.125, blue: 0.115)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting as dependencies converge
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.28), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.52
                )

                // Curved converging dependency connectors
                MameFlowConnectors(
                    leftX: leftX + 46 * scale,
                    rightX: rightX - 44 * scale,
                    centerY: cy,
                    rowOffsets: rowOffsets,
                    activeStep: activeStep,
                    lavender: neonLavender,
                    cyan: neonCyan,
                    amber: neonAmber,
                    emerald: neonEmerald,
                    scale: scale
                )

                // Left column: 3 archive nodes (Game / Parent / BIOS)
                MameArchivePill(
                    icon: "archivebox.fill",
                    title: isChinese ? "游戏本体" : "Game.zip",
                    accent: neonLavender,
                    isActive: activeStep >= 0,
                    isHighlighted: activeStep == 0,
                    scale: scale
                )
                .position(x: leftX, y: cy + rowOffsets[0])

                MameArchivePill(
                    icon: "doc.zipper",
                    title: isChinese ? "父游戏包" : "Parent.zip",
                    accent: neonCyan,
                    isActive: activeStep >= 1,
                    isHighlighted: activeStep == 1,
                    scale: scale
                )
                .position(x: leftX, y: cy + rowOffsets[1])

                MameArchivePill(
                    icon: "cpu",
                    title: "BIOS.zip",
                    accent: neonAmber,
                    isActive: activeStep >= 2,
                    isHighlighted: activeStep == 2,
                    scale: scale
                )
                .position(x: leftX, y: cy + rowOffsets[2])

                // Right side: Target assembled launch card
                MameTargetStatusCard(
                    isReady: activeStep == 3,
                    isChecking: activeStep == 1 || activeStep == 2,
                    isChinese: isChinese,
                    emerald: neonEmerald,
                    amber: neonAmber,
                    cyan: neonCyan,
                    scale: scale
                )
                .position(x: rightX, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.48, dampingFraction: 0.82), value: activeStep)
        }
        .featureStepTicker(interval: 1.5, stepCount: 4, activeStep: $activeStep)
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonLavender
        case 1: return neonCyan
        case 2: return neonAmber
        default: return neonEmerald
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.25, y: 0.28)
        case 1: return UnitPoint(x: 0.35, y: 0.50)
        case 2: return UnitPoint(x: 0.35, y: 0.72)
        default: return UnitPoint(x: 0.74, y: 0.50)
        }
    }
}

// MARK: - Subcomponents

private struct MameFlowConnectors: View {
    let leftX: CGFloat
    let rightX: CGFloat
    let centerY: CGFloat
    let rowOffsets: [CGFloat]
    let activeStep: Int
    let lavender: Color
    let cyan: Color
    let amber: Color
    let emerald: Color
    let scale: CGFloat

    var body: some View {
        ZStack {
            curve(from: CGPoint(x: leftX, y: centerY + rowOffsets[0]),
                  to: CGPoint(x: rightX, y: centerY - 8 * scale),
                  color: activeStep == 3 ? emerald : lavender,
                  active: activeStep >= 0)

            curve(from: CGPoint(x: leftX, y: centerY + rowOffsets[1]),
                  to: CGPoint(x: rightX, y: centerY),
                  color: activeStep == 3 ? emerald : cyan,
                  active: activeStep >= 1)

            curve(from: CGPoint(x: leftX, y: centerY + rowOffsets[2]),
                  to: CGPoint(x: rightX, y: centerY + 8 * scale),
                  color: activeStep == 3 ? emerald : amber,
                  active: activeStep >= 2)
        }
    }

    private func curve(from: CGPoint, to: CGPoint, color: Color, active: Bool) -> some View {
        let midX = (from.x + to.x) * 0.5
        return Path { p in
            p.move(to: from)
            p.addCurve(
                to: to,
                control1: CGPoint(x: midX, y: from.y),
                control2: CGPoint(x: midX, y: to.y)
            )
        }
        .stroke(
            active ? color : Color.white.opacity(0.18),
            style: StrokeStyle(
                lineWidth: (active ? 1.8 : 1.0) * scale,
                lineCap: .round,
                dash: active ? [] : [3.5 * scale, 3.5 * scale]
            )
        )
        .shadow(color: active ? color.opacity(0.85) : .clear, radius: 5)
    }
}

private struct MameArchivePill: View {
    let icon: String
    let title: String
    let accent: Color
    let isActive: Bool
    let isHighlighted: Bool
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 6 * scale) {
            Image(systemName: icon)
                .font(.system(size: max(8.5, 10 * scale), weight: .semibold))
                .foregroundStyle(isActive ? accent : .white.opacity(0.45))

            Text(title)
                .font(.system(size: max(8, 9.5 * scale), weight: .semibold, design: .rounded))
                .foregroundStyle(isActive ? .white : .white.opacity(0.55))
                .lineLimit(1)
        }
        .padding(.horizontal, 10 * scale)
        .padding(.vertical, 6.5 * scale)
        .frame(width: 94 * scale, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9 * scale, style: .continuous)
                .fill(isHighlighted ? accent.opacity(0.24) : Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9 * scale, style: .continuous)
                .stroke(isActive ? accent.opacity(isHighlighted ? 1.0 : 0.65) : Color.white.opacity(0.18), lineWidth: (isHighlighted ? 1.5 : 1.0) * scale)
        )
        .shadow(color: isHighlighted ? accent.opacity(0.75) : .clear, radius: 7)
        .scaleEffect(isHighlighted ? 1.05 : 1.0)
    }
}

private struct MameTargetStatusCard: View {
    let isReady: Bool
    let isChecking: Bool
    let isChinese: Bool
    let emerald: Color
    let amber: Color
    let cyan: Color
    let scale: CGFloat

    private var accent: Color {
        if isReady { return emerald }
        if isChecking { return cyan }
        return amber
    }

    private var iconName: String {
        if isReady { return "checkmark.seal.fill" }
        if isChecking { return "arrow.triangle.2.circlepath" }
        return "exclamationmark.triangle.fill"
    }

    private var label: String {
        if isReady { return isChinese ? "已整合就绪" : "Ready" }
        if isChecking { return isChinese ? "自动关联…" : "Linking…" }
        return isChinese ? "缺少依赖" : "Missing"
    }

    var body: some View {
        VStack(spacing: 7 * scale) {
            ZStack {
                Circle()
                    .fill(accent.opacity(isReady ? 0.30 : 0.16))
                    .frame(width: 38 * scale, height: 38 * scale)
                Image(systemName: iconName)
                    .font(.system(size: max(14, 18 * scale), weight: .bold))
                    .foregroundStyle(isReady ? emerald : accent)
            }
            .shadow(color: accent.opacity(isReady ? 0.9 : 0.5), radius: isReady ? 10 : 5)

            Text(label)
                .font(.system(size: max(8.5, 10 * scale), weight: .bold, design: .rounded))
                .foregroundStyle(isReady ? .white : accent)
                .lineLimit(1)
        }
        .frame(width: 88 * scale, height: 84 * scale)
        .background(
            RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                .fill(Color(red: 0.08, green: 0.11, blue: 0.18).opacity(0.82))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                .stroke(accent.opacity(isReady ? 0.95 : 0.50), lineWidth: (isReady ? 1.8 : 1.1) * scale)
        )
        .shadow(color: isReady ? emerald.opacity(0.45) : .clear, radius: 12)
        .scaleEffect(isReady ? 1.05 : 1.0)
    }
}
