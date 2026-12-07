//
//  ArcadeMahjongVisualView.swift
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

/// Neon arcade mahjong panel schematic inspired by RetroGo's dedicated MAME mahjong overlay.
/// Cycles through Chi/Pon/Ron highlights and animated tile selection, obeying unified play/pause and language.
struct ArcadeMahjongVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonBlue = Color(red: 0.34, green: 0.68, blue: 1.0)
    private let neonEmerald = Color(red: 0.25, green: 0.85, blue: 0.62)
    private let neonAmber = Color(red: 1.0, green: 0.72, blue: 0.28)
    private let neonCrimson = Color(red: 0.98, green: 0.36, blue: 0.48)

    private var isChinese: Bool {
        languageKey == "zh"
    }

    private let tiles: [(symbol: String, sub: String, isRed: Bool, isGreen: Bool)] = [
        ("一", "萬", true, false),
        ("二", "萬", true, false),
        ("三", "萬", true, false),
        ("五", "筒", false, false),
        ("六", "筒", false, false),
        ("發", "", false, true),
        ("中", "", true, false)
    ]

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.50

            ZStack {
                // Deep dark arcade backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.055, green: 0.070, blue: 0.125),
                        Color(red: 0.045, green: 0.055, blue: 0.100),
                        Color(red: 0.075, green: 0.055, blue: 0.115)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Subtle perspective neon floor grid
                PerspectiveGridCanvas()
                    .opacity(0.32)

                // Ambient glow behind active right-side button
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.28), .clear],
                    center: UnitPoint(x: 0.78, y: 0.42),
                    startRadius: 8,
                    endRadius: max(w, h) * 0.52
                )

                // Top-center subtle Coin / Bet buttons
                HStack(spacing: 14 * scale) {
                    MahjongAuxButton(label: "COIN", scale: scale)
                    MahjongAuxButton(label: "BET", scale: scale)
                }
                .position(x: cx - 18 * scale, y: cy - 52 * scale)

                // Left side: D-pad ring + glowing START button
                Circle()
                    .fill(Color.white.opacity(0.05))
                    .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1.1 * scale))
                    .frame(width: 34 * scale, height: 34 * scale)
                    .position(x: cx - 114 * scale, y: cy - 34 * scale)

                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.30), lineWidth: 1.2 * scale)
                        )
                    Text("START")
                        .font(.system(size: max(7, 8.2 * scale), weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .frame(width: 44 * scale, height: 44 * scale)
                .position(x: cx - 112 * scale, y: cy + 16 * scale)

                // Right side: Iconic glowing Mahjong action cluster (Chi / Pon / Kan / Ron)
                let clusterCenter = CGPoint(x: cx + 98 * scale, y: cy - 16 * scale)
                let dx = 22 * scale
                let dy = 20 * scale

                MahjongActionRing(
                    label: isChinese ? "吃" : "CHI",
                    color: neonBlue,
                    isActive: activeStep == 0,
                    scale: scale
                )
                .position(x: clusterCenter.x - dx, y: clusterCenter.y - dy)

                MahjongActionRing(
                    label: isChinese ? "碰" : "PON",
                    color: neonEmerald,
                    isActive: activeStep == 1,
                    scale: scale
                )
                .position(x: clusterCenter.x + dx, y: clusterCenter.y - dy)

                MahjongActionRing(
                    label: isChinese ? "杠" : "KAN",
                    color: neonAmber,
                    isActive: activeStep == 1,
                    scale: scale
                )
                .position(x: clusterCenter.x - dx, y: clusterCenter.y + dy)

                MahjongActionRing(
                    label: isChinese ? "胡" : "RON",
                    color: neonCrimson,
                    isActive: activeStep == 2,
                    scale: scale,
                    prominent: true
                )
                .position(x: clusterCenter.x + dx, y: clusterCenter.y + dy)

                // Bottom-center row of stylized Mahjong tiles
                HStack(spacing: 5 * scale) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { index, tile in
                        let isHighlighted = highlightedTileIndices.contains(index)
                        MahjongTileView(
                            symbol: tile.symbol,
                            sub: tile.sub,
                            isRed: tile.isRed,
                            isGreen: tile.isGreen,
                            accent: activeGlowColor,
                            isHighlighted: isHighlighted,
                            scale: scale
                        )
                        .offset(y: isHighlighted ? -8 * scale : 0)
                    }
                }
                .position(x: cx + 8 * scale, y: cy + 50 * scale)
            }
            .clipped()
            .animation(.spring(response: 0.48, dampingFraction: 0.80), value: activeStep)
        }
        .featureStepTicker(interval: 1.8, stepCount: 3, activeStep: $activeStep)
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonBlue
        case 1: return neonEmerald
        default: return neonCrimson
        }
    }

    private var highlightedTileIndices: Set<Int> {
        switch activeStep {
        case 0: return [0, 1, 2] // 一萬 二萬 三萬 (Chi sequence)
        case 1: return [5]       // 發 (Pon / Kan)
        default: return [6]      // 中 (Ron winning tile)
        }
    }
}

// MARK: - Subcomponents

private struct PerspectiveGridCanvas: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            var path = Path()

            // Horizontal receding lines
            let rows = 6
            for i in 1...rows {
                let t = CGFloat(i) / CGFloat(rows)
                let y = h * (0.20 + 0.80 * t * t)
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: w, y: y))
            }

            // Radiating vertical lines from horizon center
            let cols = 10
            let vanish = CGPoint(x: w * 0.5, y: h * 0.08)
            for i in -cols...cols {
                let bottomX = w * 0.5 + CGFloat(i) * (w * 0.14)
                path.move(to: vanish)
                path.addLine(to: CGPoint(x: bottomX, y: h))
            }

            context.stroke(path, with: .color(.white.opacity(0.14)), lineWidth: 0.6)
        }
    }
}

private struct MahjongAuxButton: View {
    let label: String
    let scale: CGFloat

    var body: some View {
        Text(label)
            .font(.system(size: max(6, 6.8 * scale), weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(0.55))
            .padding(.horizontal, 8 * scale)
            .padding(.vertical, 3.5 * scale)
            .background(Capsule(style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 0.8 * scale))
    }
}

private struct MahjongActionRing: View {
    let label: String
    let color: Color
    let isActive: Bool
    let scale: CGFloat
    var prominent: Bool = false

    var body: some View {
        let size = (prominent ? 36.0 : 33.0) * scale
        ZStack {
            Circle()
                .fill(color.opacity(isActive ? 0.34 : 0.10))
            Circle()
                .stroke(color.opacity(isActive ? 1.0 : 0.55), lineWidth: (isActive ? 2.0 : 1.2) * scale)
            Text(label)
                .font(.system(size: max(8.5, (label.count > 1 ? 9.5 : 13.5) * scale), weight: .bold, design: .rounded))
                .foregroundStyle(isActive ? .white : color.opacity(0.92))
        }
        .frame(width: size, height: size)
        .shadow(color: color.opacity(isActive ? 0.92 : 0.30), radius: isActive ? 10 : 4)
        .scaleEffect(isActive ? 1.12 : 1.0)
    }
}

private struct MahjongTileView: View {
    let symbol: String
    let sub: String
    let isRed: Bool
    let isGreen: Bool
    let accent: Color
    let isHighlighted: Bool
    let scale: CGFloat

    private var glyphColor: Color {
        if isRed { return Color(red: 0.86, green: 0.16, blue: 0.24) }
        if isGreen { return Color(red: 0.10, green: 0.58, blue: 0.32) }
        return Color(red: 0.15, green: 0.25, blue: 0.52)
    }

    var body: some View {
        let tileW = 24 * scale
        let tileH = 33 * scale
        VStack(spacing: 0) {
            Text(symbol)
                .font(.system(size: max(9, (sub.isEmpty ? 13 : 10.5) * scale), weight: .bold))
                .foregroundStyle(glyphColor)
            if !sub.isEmpty {
                Text(sub)
                    .font(.system(size: max(7, 8.2 * scale), weight: .bold))
                    .foregroundStyle(glyphColor.opacity(0.9))
            }
        }
        .frame(width: tileW, height: tileH)
        .background(
            RoundedRectangle(cornerRadius: 4.5 * scale, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.97, green: 0.96, blue: 0.92), Color(red: 0.88, green: 0.86, blue: 0.80)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4.5 * scale, style: .continuous)
                .stroke(isHighlighted ? accent : Color.black.opacity(0.18), lineWidth: (isHighlighted ? 1.6 : 0.8) * scale)
        )
        .shadow(color: isHighlighted ? accent.opacity(0.85) : Color.black.opacity(0.45), radius: isHighlighted ? 7 : 3, y: 2)
    }
}
