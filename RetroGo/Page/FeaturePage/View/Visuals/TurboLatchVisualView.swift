//
//  TurboLatchVisualView.swift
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

/// Neon schematic illustrating Tap-to-Latch Turbo on SpriteKit touch controls:
/// Step 0: Tap to lock -> Step 1 & 2: Hands-free continuous rapid pulses -> Step 3: Tap again to unlock & stop.
struct TurboLatchVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonOrange = Color(red: 0.98, green: 0.52, blue: 0.18)
    private let neonAmber = Color(red: 1.0, green: 0.74, blue: 0.24)
    private let neonCyan = Color(red: 0.28, green: 0.84, blue: 0.98)

    private var isChinese: Bool {
        languageKey == "zh"
    }

    private var isLatched: Bool {
        activeStep == 0 || activeStep == 1 || activeStep == 2
    }

    private var isFiring: Bool {
        activeStep == 1 || activeStep == 2
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.54

            let buttonX = cx - 72 * scale

            ZStack {
                // Deep dark warm-indigo backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.115, green: 0.075, blue: 0.135),
                        Color(red: 0.065, green: 0.070, blue: 0.145),
                        Color(red: 0.135, green: 0.075, blue: 0.095)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow behind TURBO button & pulse beam
                RadialGradient(
                    colors: [activeGlowColor.opacity(isLatched ? 0.30 : 0.14), .clear],
                    center: isFiring ? UnitPoint(x: 0.55, y: 0.54) : UnitPoint(x: 0.28, y: 0.54),
                    startRadius: 8,
                    endRadius: max(w, h) * 0.55
                )

                // Top status pill
                HStack(spacing: 5 * scale) {
                    Image(systemName: isLatched ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: max(8, 9 * scale), weight: .bold))
                    Text(statusText)
                        .font(.system(size: max(8, 9 * scale), weight: .bold, design: .rounded))
                }
                .foregroundStyle(isLatched ? neonAmber : .white.opacity(0.65))
                .padding(.horizontal, 10 * scale)
                .padding(.vertical, 4 * scale)
                .background(
                    Capsule(style: .continuous)
                        .fill(isLatched ? neonOrange.opacity(0.20) : Color.white.opacity(0.07))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(isLatched ? neonAmber.opacity(0.75) : Color.white.opacity(0.20), lineWidth: 0.9 * scale)
                )
                .position(x: cx, y: cy - 52 * scale)

                // Right side: Rapid-fire pulse emitter track
                HStack(spacing: 12 * scale) {
                    ForEach(0..<5, id: \.self) { idx in
                        let lit = isFiring && ((activeStep == 1 && idx % 2 == 0) || (activeStep == 2 && idx % 2 == 1) || (activeStep == 2 && idx < 4))
                        let baseVisible = isFiring
                        Capsule(style: .continuous)
                            .fill(
                                lit
                                    ? LinearGradient(colors: [neonAmber, neonOrange], startPoint: .leading, endPoint: .trailing)
                                    : LinearGradient(colors: [Color.white.opacity(baseVisible ? 0.28 : 0.10), Color.white.opacity(baseVisible ? 0.16 : 0.06)], startPoint: .leading, endPoint: .trailing)
                            )
                            .frame(width: (lit ? 18 : 11) * scale, height: (lit ? 7 : 5) * scale)
                            .shadow(color: lit ? neonOrange.opacity(0.95) : .clear, radius: 7)
                    }
                }
                .padding(.horizontal, 14 * scale)
                .padding(.vertical, 10 * scale)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(isFiring ? neonOrange.opacity(0.45) : Color.white.opacity(0.12), lineWidth: 1.0 * scale)
                )
                .position(x: cx + 52 * scale, y: cy)

                // Left-center: Glowing TURBO touch button with tap ripple + lock badge
                ZStack {
                    // Tap ripple ring on Step 0 (lock) and Step 3 (unlock)
                    Circle()
                        .stroke(
                            (activeStep == 0 ? neonAmber : neonCyan).opacity(activeStep == 0 || activeStep == 3 ? 0.65 : 0.0),
                            lineWidth: 1.8 * scale
                        )
                        .frame(
                            width: (activeStep == 0 || activeStep == 3 ? 82 : 58) * scale,
                            height: (activeStep == 0 || activeStep == 3 ? 82 : 58) * scale
                        )

                    // Outer steady latch ring when active
                    Circle()
                        .stroke(
                            neonOrange.opacity(isLatched ? 0.55 : 0.0),
                            style: StrokeStyle(lineWidth: 1.5 * scale, dash: [4 * scale, 4 * scale])
                        )
                        .frame(width: 68 * scale, height: 68 * scale)

                    // Main TURBO button
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    (isLatched ? neonOrange : Color.white).opacity(isLatched ? 0.45 : 0.10),
                                    (isLatched ? neonOrange : Color.white).opacity(0.06)
                                ],
                                center: .center,
                                startRadius: 2,
                                endRadius: 30 * scale
                            )
                        )
                        .overlay(
                            Circle()
                                .stroke(isLatched ? neonAmber : Color.white.opacity(0.32), lineWidth: (isLatched ? 2.0 : 1.2) * scale)
                        )
                        .frame(width: 56 * scale, height: 56 * scale)
                        .shadow(color: isLatched ? neonOrange.opacity(0.85) : .clear, radius: 12)

                    VStack(spacing: 1.5 * scale) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: max(11, 14 * scale), weight: .bold))
                            .foregroundStyle(isLatched ? .white : .white.opacity(0.75))
                        Text("TURBO")
                            .font(.system(size: max(6.5, 7.5 * scale), weight: .heavy, design: .rounded))
                            .foregroundStyle(isLatched ? .white : .white.opacity(0.65))
                    }

                    // Lock badge at top-right edge of button
                    ZStack {
                        Circle()
                            .fill(isLatched ? neonAmber : Color(red: 0.14, green: 0.16, blue: 0.24))
                        Circle()
                            .stroke(Color.black.opacity(0.35), lineWidth: 1.0 * scale)
                        Image(systemName: isLatched ? "lock.fill" : "lock.open.fill")
                            .font(.system(size: max(7, 8.5 * scale), weight: .bold))
                            .foregroundStyle(isLatched ? Color(red: 0.12, green: 0.08, blue: 0.02) : .white.opacity(0.65))
                    }
                    .frame(width: 20 * scale, height: 20 * scale)
                    .shadow(color: isLatched ? neonAmber.opacity(0.85) : .clear, radius: 5)
                    .offset(x: 20 * scale, y: -20 * scale)
                }
                .scaleEffect(activeStep == 0 ? 1.06 : 1.0)
                .position(x: buttonX, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.45, dampingFraction: 0.80), value: activeStep)
        }
        .featureStepTicker(interval: 1.4, stepCount: 4, activeStep: $activeStep)
    }

    private var statusText: String {
        switch activeStep {
        case 0: return isChinese ? "轻点一次 · 锁定" : "Tap Once · Locked"
        case 1, 2: return isChinese ? "松手持续连发" : "Hands-Free Auto-Fire"
        default: return isChinese ? "再点一次 · 停止" : "Tap Again · Stop"
        }
    }

    private var activeGlowColor: Color {
        isLatched ? neonOrange : neonCyan
    }
}
