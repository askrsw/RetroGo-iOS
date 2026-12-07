//
//  TimedMacroVisualView.swift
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

/// Neon animated schematic illustrating frame-accurate Timed Macro playback:
/// Step 0: MACRO button pressed -> Step 1: ↓ (0f) -> Step 2: ↘ (3f) -> Step 3: → (6f) -> Step 4: + A (9f).
struct TimedMacroVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @State private var activeStep: Int = 0


    private let neonPurple = Color(red: 0.56, green: 0.42, blue: 1.0)
    private let neonCyan = Color(red: 0.30, green: 0.84, blue: 0.98)
    private let neonCoral = Color(red: 0.98, green: 0.44, blue: 0.60)

    private struct SequenceNode {
        let symbol: String
        let frameLabel: String
        let isAction: Bool
    }

    private let sequence: [SequenceNode] = [
        SequenceNode(symbol: "arrow.down", frameLabel: "0f", isAction: false),
        SequenceNode(symbol: "arrow.down.right", frameLabel: "3f", isAction: false),
        SequenceNode(symbol: "arrow.right", frameLabel: "6f", isAction: false),
        SequenceNode(symbol: "A", frameLabel: "9f", isAction: true)
    ]

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.50

            ZStack {
                // Deep dark violet-navy backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.065, green: 0.060, blue: 0.145),
                        Color(red: 0.095, green: 0.075, blue: 0.195),
                        Color(red: 0.055, green: 0.065, blue: 0.125)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting from MACRO trigger across sequence to +A burst
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.30), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.52
                )

                // Top-half: Glowing command sequence bar (↓ -> ↘ -> → -> +A)
                HStack(spacing: 10 * scale) {
                    ForEach(Array(sequence.enumerated()), id: \.offset) { idx, node in
                        let stepIndex = idx + 1
                        let isLit = activeStep == stepIndex
                        let isPassed = activeStep > stepIndex

                        MacroSequenceBadge(
                            symbol: node.symbol,
                            frameLabel: node.frameLabel,
                            isAction: node.isAction,
                            isLit: isLit,
                            isPassed: isPassed,
                            accent: node.isAction ? neonCoral : neonCyan,
                            scale: scale
                        )

                        if idx < sequence.count - 1 {
                            Image(systemName: idx == sequence.count - 2 ? "plus" : "chevron.right")
                                .font(.system(size: max(7, 9 * scale), weight: .bold))
                                .foregroundStyle(
                                    activeStep > stepIndex
                                        ? neonCyan.opacity(0.9)
                                        : Color.white.opacity(0.25)
                                )
                                .offset(y: -7 * scale)
                        }
                    }
                }
                .padding(.horizontal, 16 * scale)
                .padding(.vertical, 10 * scale)
                .background(
                    RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14 * scale, style: .continuous)
                        .stroke(
                            activeStep == 4 ? neonCoral.opacity(0.65) : neonPurple.opacity(0.35),
                            lineWidth: 1.1 * scale
                        )
                )
                .position(x: cx, y: cy - 34 * scale)

                // Bottom-left: Mini wireframe D-pad echoing ↓ / ↘ / →
                MacroDPadIndicator(
                    activeStep: activeStep,
                    accent: neonCyan,
                    idleColor: neonPurple,
                    scale: scale
                )
                .position(x: cx - 94 * scale, y: cy + 34 * scale)

                // Bottom-center: Glowing MACRO trigger button with shockwave ring
                ZStack {
                    // Expanding shockwave ring on Step 0
                    Circle()
                        .stroke(neonPurple.opacity(activeStep == 0 ? 0.65 : 0.0), lineWidth: 1.8 * scale)
                        .frame(
                            width: (activeStep == 0 ? 70 : 48) * scale,
                            height: (activeStep == 0 ? 70 : 48) * scale
                        )

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    neonPurple.opacity(activeStep == 0 ? 0.55 : 0.24),
                                    neonPurple.opacity(0.10)
                                ],
                                center: .center,
                                startRadius: 2,
                                endRadius: 26 * scale
                            )
                        )
                        .overlay(
                            Circle()
                                .stroke(
                                    activeStep == 0 ? Color.white : neonPurple.opacity(0.85),
                                    lineWidth: (activeStep == 0 ? 2.0 : 1.4) * scale
                                )
                        )
                        .frame(width: 50 * scale, height: 50 * scale)
                        .shadow(color: neonPurple.opacity(activeStep == 0 ? 0.95 : 0.45), radius: activeStep == 0 ? 12 : 6)

                    VStack(spacing: 1 * scale) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: max(8, 10 * scale), weight: .bold))
                            .foregroundStyle(.white)
                        Text("MACRO")
                            .font(.system(size: max(6.5, 7.5 * scale), weight: .heavy, design: .rounded))
                            .foregroundStyle(.white.opacity(0.95))
                    }
                }
                .scaleEffect(activeStep == 0 ? 1.08 : 1.0)
                .position(x: cx, y: cy + 34 * scale)

                // Bottom-right: Action button cluster (A bursts on Step 4)
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.06))
                        .overlay(Circle().stroke(neonPurple.opacity(0.35), lineWidth: 1.0 * scale))
                        .frame(width: 24 * scale, height: 24 * scale)
                        .overlay(
                            Text("B")
                                .font(.system(size: max(7, 9 * scale), weight: .bold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.5))
                        )
                        .offset(x: 16 * scale, y: -8 * scale)

                    ZStack {
                        Circle()
                            .fill(activeStep == 4 ? neonCoral.opacity(0.45) : Color.white.opacity(0.08))
                        Circle()
                            .stroke(activeStep == 4 ? neonCoral : neonPurple.opacity(0.55), lineWidth: (activeStep == 4 ? 2.0 : 1.2) * scale)
                        Text("A")
                            .font(.system(size: max(8.5, 11 * scale), weight: .bold, design: .rounded))
                            .foregroundStyle(activeStep == 4 ? .white : .white.opacity(0.82))
                    }
                    .frame(width: 30 * scale, height: 30 * scale)
                    .shadow(color: activeStep == 4 ? neonCoral.opacity(0.95) : .clear, radius: 10)
                    .scaleEffect(activeStep == 4 ? 1.15 : 1.0)
                    .offset(x: -10 * scale, y: 6 * scale)
                }
                .position(x: cx + 92 * scale, y: cy + 34 * scale)
            }
            .clipped()
            .animation(.easeInOut(duration: 0.28), value: activeStep)
        }
        .featureStepTicker(interval: 0.85, stepCount: 5, activeStep: $activeStep)
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonPurple
        case 4: return neonCoral
        default: return neonCyan
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.50, y: 0.72)
        case 1: return UnitPoint(x: 0.28, y: 0.32)
        case 2: return UnitPoint(x: 0.44, y: 0.32)
        case 3: return UnitPoint(x: 0.60, y: 0.32)
        default: return UnitPoint(x: 0.78, y: 0.52)
        }
    }
}

// MARK: - Subcomponents

private struct MacroSequenceBadge: View {
    let symbol: String
    let frameLabel: String
    let isAction: Bool
    let isLit: Bool
    let isPassed: Bool
    let accent: Color
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 4 * scale) {
            ZStack {
                RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                    .fill(isLit ? accent.opacity(0.35) : (isPassed ? accent.opacity(0.14) : Color.white.opacity(0.06)))
                RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                    .stroke(
                        isLit ? accent : (isPassed ? accent.opacity(0.55) : Color.white.opacity(0.20)),
                        lineWidth: (isLit ? 1.8 : 1.0) * scale
                    )
                if isAction {
                    Text(symbol)
                        .font(.system(size: max(9, 12 * scale), weight: .heavy, design: .rounded))
                        .foregroundStyle(isLit ? .white : (isPassed ? accent : .white.opacity(0.75)))
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: max(9, 11.5 * scale), weight: .bold))
                        .foregroundStyle(isLit ? .white : (isPassed ? accent : .white.opacity(0.75)))
                }
            }
            .frame(width: 28 * scale, height: 28 * scale)
            .shadow(color: isLit ? accent.opacity(0.9) : .clear, radius: 7)
            .scaleEffect(isLit ? 1.12 : 1.0)

            Text(frameLabel)
                .font(.system(size: max(6.5, 7.5 * scale), weight: .semibold, design: .monospaced))
                .foregroundStyle(isLit ? accent : Color.white.opacity(0.40))
        }
    }
}

private struct MacroDPadIndicator: View {
    let activeStep: Int
    let accent: Color
    let idleColor: Color
    let scale: CGFloat

    var body: some View {
        let d = 13 * scale
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.04))
                .overlay(Circle().stroke(idleColor.opacity(0.32), lineWidth: 1.0 * scale))
                .frame(width: 44 * scale, height: 44 * scale)

            // Up & Left (idle)
            directionDot(at: CGSize(width: 0, height: -d), active: false)
            directionDot(at: CGSize(width: -d, height: 0), active: false)
            // Down (Step 1 or 2)
            directionDot(at: CGSize(width: 0, height: d), active: activeStep == 1 || activeStep == 2)
            // Right (Step 2 or 3)
            directionDot(at: CGSize(width: d, height: 0), active: activeStep == 2 || activeStep == 3)
        }
    }

    private func directionDot(at offset: CGSize, active: Bool) -> some View {
        Circle()
            .fill(active ? accent : Color.white.opacity(0.20))
            .frame(width: (active ? 9 : 6.5) * scale, height: (active ? 9 : 6.5) * scale)
            .shadow(color: active ? accent.opacity(0.95) : .clear, radius: 6)
            .offset(offset)
    }
}
