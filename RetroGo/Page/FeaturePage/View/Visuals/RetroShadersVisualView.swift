//
//  RetroShadersVisualView.swift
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

/// Split-screen shader preview comparing raw pixels against CRT scanlines, handheld LCD grid, and smooth glow.
/// Uses original geometric pixel art with zero copyrighted assets.
struct RetroShadersVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonPink = Color(red: 0.96, green: 0.36, blue: 0.64)
    private let neonCyan = Color(red: 0.30, green: 0.84, blue: 0.98)
    private let neonLime = Color(red: 0.45, green: 0.88, blue: 0.48)

    private var isChinese: Bool {
        languageKey == "zh"
    }

    private var splitRatio: CGFloat {
        switch activeStep {
        case 0: return 0.36
        case 1: return 0.62
        default: return 0.46
        }
    }

    private var shaderTag: String {
        switch activeStep {
        case 0: return "CRT"
        case 1: return isChinese ? "LCD 点阵" : "LCD Grid"
        default: return isChinese ? "像素平滑" : "Smooth"
        }
    }

    private var activeAccent: Color {
        switch activeStep {
        case 0: return neonPink
        case 1: return neonLime
        default: return neonCyan
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.50

            let screenW = 248 * scale
            let screenH = 124 * scale
            let corner = 16 * scale

            ZStack {
                // Deep dark backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.085, green: 0.055, blue: 0.145),
                        Color(red: 0.055, green: 0.070, blue: 0.135),
                        Color(red: 0.115, green: 0.055, blue: 0.125)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow behind monitor
                RadialGradient(
                    colors: [activeAccent.opacity(0.28), .clear],
                    center: UnitPoint(x: 0.62, y: 0.50),
                    startRadius: 10,
                    endRadius: max(w, h) * 0.55
                )

                // Outer monitor bloom
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(activeAccent.opacity(0.38), lineWidth: 5 * scale)
                    .blur(radius: 5 * scale)
                    .frame(width: screenW, height: screenH)
                    .position(x: cx, y: cy)

                // Retro monitor screen with animated split wipe
                ZStack {
                    // Base raw pixel artwork
                    OriginalPixelLandscape()

                    // Right-side shader overlay masked from splitRatio...1.0
                    ShaderOverlayLayer(mode: activeStep, scale: scale)
                        .mask(
                            GeometryReader { inner in
                                let cutX = inner.size.width * splitRatio
                                Rectangle()
                                    .frame(width: max(0, inner.size.width - cutX))
                                    .offset(x: cutX)
                            }
                        )

                    // Vertical glowing split divider
                    GeometryReader { inner in
                        let cutX = inner.size.width * splitRatio
                        ZStack {
                            Rectangle()
                                .fill(Color.white.opacity(0.92))
                                .frame(width: 1.5 * scale)
                                .shadow(color: activeAccent.opacity(0.95), radius: 6)

                            Circle()
                                .fill(Color(red: 0.10, green: 0.12, blue: 0.20))
                                .overlay(Circle().stroke(activeAccent, lineWidth: 1.4 * scale))
                                .overlay(
                                    Image(systemName: "arrow.left.and.right")
                                        .font(.system(size: max(6.5, 7.5 * scale), weight: .bold))
                                        .foregroundStyle(.white)
                                )
                                .frame(width: 18 * scale, height: 18 * scale)
                                .shadow(color: activeAccent.opacity(0.85), radius: 6)
                        }
                        .position(x: cutX, y: inner.size.height * 0.5)
                    }

                    // Top-left Raw badge & Top-right active Shader badge
                    VStack {
                        HStack {
                            ShaderCornerBadge(
                                text: isChinese ? "原始" : "Raw",
                                accent: Color.white.opacity(0.75),
                                highlighted: false,
                                scale: scale
                            )
                            Spacer()
                            ShaderCornerBadge(
                                text: shaderTag,
                                accent: activeAccent,
                                highlighted: true,
                                scale: scale
                            )
                        }
                        .padding(8 * scale)
                        Spacer()
                    }
                }
                .frame(width: screenW, height: screenH)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [activeAccent.opacity(0.85), Color.white.opacity(0.25)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.6 * scale
                        )
                )
                .position(x: cx, y: cy)
            }
            .clipped()
            .animation(.easeInOut(duration: 0.65), value: activeStep)
        }
        .featureStepTicker(interval: 2.0, stepCount: 3, activeStep: $activeStep)
    }
}

// MARK: - Subcomponents

private struct OriginalPixelLandscape: View {
    var body: some View {
        Canvas { context, size in
            let cols = 32
            let rows = 16
            let cw = size.width / CGFloat(cols)
            let ch = size.height / CGFloat(rows)

            for r in 0..<rows {
                let skyT = Double(r) / Double(rows)
                let rowColor = Color(
                    red: 0.08 + 0.22 * skyT,
                    green: 0.06 + 0.08 * (1 - skyT),
                    blue: 0.24 + 0.14 * skyT
                )
                context.fill(
                    Path(CGRect(x: 0, y: CGFloat(r) * ch, width: size.width, height: ch + 0.5)),
                    with: .color(rowColor)
                )
            }

            // Pixel sunset sun (center-upper)
            let sunCX = 16.0
            let sunCY = 6.5
            let sunR = 4.2
            for r in 2...11 {
                for c in 11...21 {
                    let dx = Double(c) + 0.5 - sunCX
                    let dy = Double(r) + 0.5 - sunCY
                    if dx * dx + dy * dy <= sunR * sunR {
                        let t = max(0, min(1, (Double(r) - 2.0) / 8.0))
                        let sunColor = Color(red: 1.0, green: 0.82 - 0.52 * t, blue: 0.28 + 0.34 * t)
                        let rect = CGRect(x: CGFloat(c) * cw, y: CGFloat(r) * ch, width: cw + 0.4, height: ch + 0.4)
                        context.fill(Path(rect), with: .color(sunColor))
                    }
                }
            }

            // Stepped pixel mountain silhouette
            let heights = [12, 11, 10, 9, 8, 9, 10, 11, 12, 11, 10, 11, 12, 13, 13, 13, 13, 12, 11, 10, 9, 8, 7, 8, 9, 10, 11, 10, 9, 10, 11, 12]
            for c in 0..<cols {
                let topRow = heights[c]
                for r in topRow..<rows {
                    let isRidge = (r == topRow)
                    let mColor = isRidge
                        ? Color(red: 0.34, green: 0.82, blue: 0.98)
                        : Color(red: 0.12, green: 0.14, blue: 0.30)
                    let rect = CGRect(x: CGFloat(c) * cw, y: CGFloat(r) * ch, width: cw + 0.4, height: ch + 0.4)
                    context.fill(Path(rect), with: .color(mColor))
                }
            }

            // Pixel stars
            let stars = [(4, 3), (8, 5), (25, 3), (28, 6), (22, 4)]
            for (sc, sr) in stars {
                let rect = CGRect(x: CGFloat(sc) * cw, y: CGFloat(sr) * ch, width: cw * 0.75, height: ch * 0.75)
                context.fill(Path(rect), with: .color(.white.opacity(0.85)))
            }
        }
    }
}

private struct ShaderOverlayLayer: View {
    let mode: Int
    let scale: CGFloat

    var body: some View {
        ZStack {
            if mode == 0 {
                // CRT scanlines + warm phosphor bloom + subtle vignette
                Canvas { context, size in
                    let step = max(2.5, 3.2 * scale)
                    var y: CGFloat = 0
                    while y < size.height {
                        let line = CGRect(x: 0, y: y, width: size.width, height: step * 0.45)
                        context.fill(Path(line), with: .color(.black.opacity(0.42)))
                        y += step
                    }
                }
                RadialGradient(
                    colors: [.clear, Color.black.opacity(0.45)],
                    center: .center,
                    startRadius: 20,
                    endRadius: 150 * scale
                )
            } else if mode == 1 {
                // Handheld LCD matrix grid + subtle retro green tint
                Color(red: 0.38, green: 0.72, blue: 0.40).opacity(0.18)
                Canvas { context, size in
                    let step = max(3.0, 4.2 * scale)
                    var path = Path()
                    var x: CGFloat = 0
                    while x <= size.width {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                        x += step
                    }
                    var y: CGFloat = 0
                    while y <= size.height {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                        y += step
                    }
                    context.stroke(path, with: .color(.black.opacity(0.36)), lineWidth: 0.8)
                }
            } else {
                // Smooth / glow filter feel
                OriginalPixelLandscape()
                    .blur(radius: 1.6 * scale)
                    .opacity(0.65)
                LinearGradient(
                    colors: [Color(red: 0.30, green: 0.84, blue: 0.98).opacity(0.16), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }
}

private struct ShaderCornerBadge: View {
    let text: String
    let accent: Color
    let highlighted: Bool
    let scale: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: max(7.5, 8.5 * scale), weight: .bold, design: .rounded))
            .foregroundStyle(highlighted ? .white : .white.opacity(0.82))
            .padding(.horizontal, 7 * scale)
            .padding(.vertical, 3 * scale)
            .background(
                Capsule(style: .continuous)
                    .fill(highlighted ? accent.opacity(0.36) : Color.black.opacity(0.48))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(highlighted ? accent : Color.white.opacity(0.25), lineWidth: 0.9 * scale)
            )
    }
}
