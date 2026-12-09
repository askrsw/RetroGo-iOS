//
//  MultiDiscLibraryVisualView.swift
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

/// Neon schematic illustrating multi-file / multi-disc game aggregation into one clean Library entry.
/// Obeys `@Environment(\.featureVisualIsPlaying)` and `@Environment(\.featureLanguageKey)`.
struct MultiDiscLibraryVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonBlue = Color(red: 0.28, green: 0.62, blue: 1.0)
    private let neonCyan = Color(red: 0.30, green: 0.84, blue: 0.98)
    private let neonLavender = Color(red: 0.60, green: 0.56, blue: 1.0)

    private var isChinese: Bool {
        languageKey == "zh"
    }

    private let rawFiles = [
        ("Game.cue", true),
        ("Track 01.bin", false),
        ("Track 02.bin", false),
        ("Track 03.bin", false)
    ]

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.50

            ZStack {
                // Deep dark navy-blue backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.055, green: 0.095, blue: 0.185),
                        Color(red: 0.055, green: 0.075, blue: 0.145),
                        Color(red: 0.075, green: 0.070, blue: 0.175)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting from scattered files to clean unified card
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.28), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.52
                )

                // Left: Scattered cue/bin track files
                VStack(spacing: 5 * scale) {
                    ForEach(Array(rawFiles.enumerated()), id: \.offset) { idx, file in
                        let isDescriptor = file.1
                        let isBundling = activeStep >= 1
                        HStack(spacing: 5 * scale) {
                            Image(systemName: isDescriptor ? "doc.text.fill" : "waveform")
                                .font(.system(size: max(7, 8.5 * scale), weight: .semibold))
                                .foregroundStyle(isDescriptor ? neonCyan : .white.opacity(0.45))

                            Text(file.0)
                                .font(.system(size: max(7.5, 8.5 * scale), weight: isDescriptor ? .semibold : .regular, design: .monospaced))
                                .foregroundStyle(isDescriptor ? .white : .white.opacity(0.55))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8 * scale)
                        .padding(.vertical, 4 * scale)
                        .frame(width: 96 * scale, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                                .fill(isDescriptor && activeStep == 0 ? neonCyan.opacity(0.20) : Color.white.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                                .stroke(isDescriptor ? neonCyan.opacity(activeStep == 0 ? 0.9 : 0.45) : Color.white.opacity(0.14), lineWidth: 0.8 * scale)
                        )
                        .opacity(isBundling && !isDescriptor ? 0.45 : 1.0)
                        .offset(x: isBundling ? CGFloat(idx) * 2.5 * scale : 0)
                    }
                }
                .position(x: cx - 86 * scale, y: cy)

                // Center: Glowing merge chevrons
                HStack(spacing: 2 * scale) {
                    Image(systemName: "chevron.right")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: max(10, 12 * scale), weight: .bold))
                .foregroundStyle(activeStep == 1 ? neonCyan : Color.white.opacity(0.32))
                .shadow(color: activeStep == 1 ? neonCyan.opacity(0.95) : .clear, radius: 7)
                .scaleEffect(activeStep == 1 ? 1.18 : 1.0)
                .position(x: cx - 10 * scale, y: cy)

                // Right: Single clean aggregated Library entry
                VStack(spacing: 8 * scale) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [neonBlue.opacity(0.42), neonLavender.opacity(0.32)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                                    .stroke(activeStep == 2 ? neonCyan : neonBlue.opacity(0.65), lineWidth: (activeStep == 2 ? 1.6 : 1.0) * scale)
                            )
                            .frame(width: 44 * scale, height: 44 * scale)

                        Image(systemName: "opticaldisc.fill")
                            .font(.system(size: max(16, 22 * scale), weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .shadow(color: activeStep == 2 ? neonBlue.opacity(0.85) : .clear, radius: 10)

                    Text(isChinese ? "1 条整洁游戏" : "1 Clean Entry")
                        .font(.system(size: max(8.5, 9.8 * scale), weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text("CUE · M3U · GDI")
                        .font(.system(size: max(6.5, 7.2 * scale), weight: .semibold, design: .monospaced))
                        .foregroundStyle(neonCyan.opacity(0.9))
                        .padding(.horizontal, 6 * scale)
                        .padding(.vertical, 2 * scale)
                        .background(Capsule(style: .continuous).fill(neonCyan.opacity(0.14)))
                }
                .padding(10 * scale)
                .frame(width: 106 * scale, height: 108 * scale)
                .background(
                    RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                        .fill(Color(red: 0.08, green: 0.11, blue: 0.20).opacity(0.84))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                        .stroke(
                            activeStep == 2 ? neonCyan.opacity(0.92) : Color.white.opacity(0.18),
                            lineWidth: (activeStep == 2 ? 1.8 : 1.0) * scale
                        )
                )
                .shadow(color: activeStep == 2 ? neonBlue.opacity(0.45) : .clear, radius: 12)
                .scaleEffect(activeStep == 2 ? 1.05 : 1.0)
                .position(x: cx + 74 * scale, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.48, dampingFraction: 0.82), value: activeStep)
        }
        .featureStepTicker(interval: 1.6, stepCount: 3, activeStep: $activeStep)
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonLavender
        case 1: return neonCyan
        default: return neonBlue
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.24, y: 0.40)
        case 1: return UnitPoint(x: 0.48, y: 0.50)
        default: return UnitPoint(x: 0.74, y: 0.50)
        }
    }
}
