//
//  GamepadRemappingVisualView.swift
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
import ObjcHelper

/// Neon wireframe schematic illustrating physical gamepad button remapping.
/// Respects `@Environment(\.featureVisualIsPlaying)` for unified play/pause control.
struct GamepadRemappingVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonLavender = Color(red: 0.60, green: 0.56, blue: 1.0)
    private let neonCyan = Color(red: 0.42, green: 0.84, blue: 1.0)
    private let neonRose = Color(red: 0.96, green: 0.54, blue: 0.72)

    private var isChinese: Bool {
        languageKey == "zh"
    }

    private var turboLabel: String {
        isChinese ? "连发" : "Turbo"
    }

    private var fastLabel: String {
        isChinese ? "快进" : "Fast"
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.53

            ZStack {
                // Deep atmospheric slate-blue backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.095, green: 0.160, blue: 0.235),
                        Color(red: 0.065, green: 0.095, blue: 0.165),
                        Color(red: 0.050, green: 0.065, blue: 0.125)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Soft radial neon bloom behind the wireframe controller
                RadialGradient(
                    colors: [
                        activeAccent.opacity(0.24),
                        neonLavender.opacity(0.10),
                        .clear
                    ],
                    center: glowPoint,
                    startRadius: 10,
                    endRadius: max(w, h) * 0.55
                )

                // Radiating straight leader lines
                WireframeLeaderLines(
                    center: CGPoint(x: cx, y: cy),
                    scale: scale,
                    activeStep: activeStep,
                    lavender: neonLavender,
                    cyan: neonCyan,
                    rose: neonRose
                )

                // Glowing wireframe gamepad silhouette
                NeonWireframeGamepad(
                    center: CGPoint(x: cx, y: cy),
                    scale: scale,
                    activeStep: activeStep,
                    lavender: neonLavender,
                    cyan: neonCyan,
                    rose: neonRose
                )

                // Radiating frosted-glass circular callout nodes
                // Top-left: L1 -> Turbo / 连发 (Step 1)
                GlassCalloutNode(
                    text: activeStep == 1 ? turboLabel : "L1",
                    accent: neonCyan,
                    isActive: activeStep == 1,
                    scale: scale
                )
                .position(x: cx - 72 * scale, y: cy - 58 * scale)

                // Left-upper: X
                GlassCalloutNode(
                    text: "X",
                    accent: neonLavender,
                    isActive: false,
                    scale: scale
                )
                .position(x: cx - 108 * scale, y: cy - 16 * scale)

                // Left-lower: Y
                GlassCalloutNode(
                    text: "Y",
                    accent: neonLavender,
                    isActive: false,
                    scale: scale
                )
                .position(x: cx - 102 * scale, y: cy + 28 * scale)

                // Top-right: R1 -> Fast / 快进 (Step 2)
                GlassCalloutNode(
                    text: activeStep == 2 ? fastLabel : "R1",
                    accent: neonRose,
                    isActive: activeStep == 2,
                    scale: scale
                )
                .position(x: cx + 72 * scale, y: cy - 58 * scale)

                // Right-mid: B <-> A swap (Step 0)
                GlassCalloutNode(
                    text: activeStep == 0 ? "A" : "B",
                    accent: neonLavender,
                    isActive: activeStep == 0,
                    scale: scale
                )
                .position(x: cx + 108 * scale, y: cy - 12 * scale)

                // Bottom-right: A <-> B swap (Step 0)
                GlassCalloutNode(
                    text: activeStep == 0 ? "B" : "A",
                    accent: neonLavender,
                    isActive: activeStep == 0,
                    scale: scale
                )
                .position(x: cx + 82 * scale, y: cy + 44 * scale)
            }
            .clipped()
            .animation(.easeInOut(duration: 0.45), value: activeStep)
        }
        .featureStepTicker(interval: 1.8, stepCount: 3, activeStep: $activeStep)
    }

    private var activeAccent: Color {
        switch activeStep {
        case 1: return neonCyan
        case 2: return neonRose
        default: return neonLavender
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 1: return UnitPoint(x: 0.30, y: 0.25)
        case 2: return UnitPoint(x: 0.70, y: 0.25)
        default: return UnitPoint(x: 0.68, y: 0.58)
        }
    }
}

// MARK: - Wireframe Subcomponents

private struct WireframeLeaderLines: View {
    let center: CGPoint
    let scale: CGFloat
    let activeStep: Int
    let lavender: Color
    let cyan: Color
    let rose: Color

    var body: some View {
        ZStack {
            // Top-left (L1 bumper -> node)
            line(
                from: CGPoint(x: center.x - 46 * scale, y: center.y - 34 * scale),
                to: CGPoint(x: center.x - 62 * scale, y: center.y - 48 * scale),
                color: cyan,
                active: activeStep == 1
            )
            // Left-upper (body -> X node)
            line(
                from: CGPoint(x: center.x - 68 * scale, y: center.y - 16 * scale),
                to: CGPoint(x: center.x - 90 * scale, y: center.y - 16 * scale),
                color: lavender,
                active: false
            )
            // Left-lower (grip -> Y node)
            line(
                from: CGPoint(x: center.x - 66 * scale, y: center.y + 24 * scale),
                to: CGPoint(x: center.x - 84 * scale, y: center.y + 28 * scale),
                color: lavender,
                active: false
            )
            // Top-right (R1 bumper -> node)
            line(
                from: CGPoint(x: center.x + 46 * scale, y: center.y - 34 * scale),
                to: CGPoint(x: center.x + 62 * scale, y: center.y - 48 * scale),
                color: rose,
                active: activeStep == 2
            )
            // Right-mid (body -> B/A node)
            line(
                from: CGPoint(x: center.x + 68 * scale, y: center.y - 12 * scale),
                to: CGPoint(x: center.x + 90 * scale, y: center.y - 12 * scale),
                color: lavender,
                active: activeStep == 0
            )
            // Bottom-right (grip -> A/B node)
            line(
                from: CGPoint(x: center.x + 62 * scale, y: center.y + 28 * scale),
                to: CGPoint(x: center.x + 74 * scale, y: center.y + 34 * scale),
                color: lavender,
                active: activeStep == 0
            )
        }
    }

    private func line(from: CGPoint, to: CGPoint, color: Color, active: Bool) -> some View {
        Path { p in
            p.move(to: from)
            p.addLine(to: to)
        }
        .stroke(
            active ? color : Color.white.opacity(0.28),
            style: StrokeStyle(lineWidth: (active ? 1.6 : 0.9) * scale, lineCap: .round)
        )
        .shadow(color: active ? color.opacity(0.9) : .clear, radius: 5)
    }
}

private struct NeonWireframeGamepad: View {
    let center: CGPoint
    let scale: CGFloat
    let activeStep: Int
    let lavender: Color
    let cyan: Color
    let rose: Color

    var body: some View {
        ZStack {
            // Left shoulder wireframe bumper
            RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
                .stroke(activeStep == 1 ? cyan : lavender.opacity(0.75), lineWidth: (activeStep == 1 ? 2.0 : 1.3) * scale)
                .frame(width: 28 * scale, height: 7 * scale)
                .shadow(color: (activeStep == 1 ? cyan : lavender).opacity(0.85), radius: activeStep == 1 ? 8 : 4)
                .position(x: center.x - 42 * scale, y: center.y - 34 * scale)

            // Right shoulder wireframe bumper
            RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
                .stroke(activeStep == 2 ? rose : lavender.opacity(0.75), lineWidth: (activeStep == 2 ? 2.0 : 1.3) * scale)
                .frame(width: 28 * scale, height: 7 * scale)
                .shadow(color: (activeStep == 2 ? rose : lavender).opacity(0.85), radius: activeStep == 2 ? 8 : 4)
                .position(x: center.x + 42 * scale, y: center.y - 34 * scale)

            // Outer soft neon bloom of controller outline
            WireframeControllerShape()
                .stroke(lavender.opacity(0.45), lineWidth: 5.0 * scale)
                .blur(radius: 4.5 * scale)
                .frame(width: 146 * scale, height: 84 * scale)
                .position(x: center.x, y: center.y + 4 * scale)

            // Translucent dark interior + crisp neon rim
            WireframeControllerShape()
                .fill(Color(red: 0.08, green: 0.11, blue: 0.20).opacity(0.55))
                .overlay(
                    WireframeControllerShape()
                        .stroke(
                            LinearGradient(
                                colors: [Color(red: 0.68, green: 0.66, blue: 1.0), lavender.opacity(0.72)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.7 * scale
                        )
                )
                .frame(width: 146 * scale, height: 84 * scale)
                .shadow(color: lavender.opacity(0.7), radius: 7)
                .position(x: center.x, y: center.y + 4 * scale)

            // Left wireframe D-Pad
            WireframeDPadShape()
                .stroke(lavender.opacity(0.82), lineWidth: 1.3 * scale)
                .frame(width: 24 * scale, height: 24 * scale)
                .shadow(color: lavender.opacity(0.6), radius: 4)
                .position(x: center.x - 42 * scale, y: center.y - 6 * scale)

            // Left & right analog wireframe rings
            Circle()
                .stroke(lavender.opacity(0.68), lineWidth: 1.2 * scale)
                .frame(width: 18 * scale, height: 18 * scale)
                .position(x: center.x - 20 * scale, y: center.y + 12 * scale)

            Circle()
                .stroke(lavender.opacity(0.68), lineWidth: 1.2 * scale)
                .frame(width: 18 * scale, height: 18 * scale)
                .position(x: center.x + 20 * scale, y: center.y + 12 * scale)

            // Right ABXY wireframe cluster
            let cluster = CGPoint(x: center.x + 42 * scale, y: center.y - 6 * scale)
            let d = 11 * scale
            wireframeButton(at: CGPoint(x: cluster.x, y: cluster.y - d), active: false, color: lavender)
            wireframeButton(at: CGPoint(x: cluster.x - d, y: cluster.y), active: false, color: lavender)
            wireframeButton(at: CGPoint(x: cluster.x + d, y: cluster.y), active: activeStep == 0, color: lavender)
            wireframeButton(at: CGPoint(x: cluster.x, y: cluster.y + d), active: activeStep == 0, color: lavender)
        }
    }

    private func wireframeButton(at point: CGPoint, active: Bool, color: Color) -> some View {
        Circle()
            .fill(active ? color.opacity(0.42) : .clear)
            .overlay(
                Circle()
                    .stroke(active ? .white : color.opacity(0.80), lineWidth: (active ? 1.6 : 1.1) * scale)
            )
            .frame(width: (active ? 10.5 : 8.8) * scale, height: (active ? 10.5 : 8.8) * scale)
            .shadow(color: active ? color : color.opacity(0.5), radius: active ? 7 : 3)
            .position(point)
    }
}

private struct GlassCalloutNode: View {
    let text: String
    let accent: Color
    let isActive: Bool
    let scale: CGFloat

    var body: some View {
        let diameter = (isActive ? 36.0 : 32.0) * scale
        ZStack {
            Circle()
                .fill(isActive ? accent.opacity(0.24) : Color.white.opacity(0.08))
            Circle()
                .stroke(
                    isActive ? accent : Color.white.opacity(0.36),
                    lineWidth: (isActive ? 1.5 : 1.0) * scale
                )
            Text(text)
                .font(.system(size: max(8, (text.count > 2 ? 9.2 : 11.5) * scale), weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 3 * scale)
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: isActive ? accent.opacity(0.75) : .clear, radius: 9)
        .scaleEffect(isActive ? 1.06 : 1.0)
    }
}

private struct WireframeControllerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.28, y: h * 0.08))
        p.addLine(to: CGPoint(x: w * 0.72, y: h * 0.08))
        p.addCurve(
            to: CGPoint(x: w * 0.96, y: h * 0.56),
            control1: CGPoint(x: w * 0.88, y: h * 0.08),
            control2: CGPoint(x: w * 0.95, y: h * 0.28)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.83, y: h * 0.96),
            control1: CGPoint(x: w * 0.98, y: h * 0.82),
            control2: CGPoint(x: w * 0.92, y: h * 0.97)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.64, y: h * 0.72),
            control1: CGPoint(x: w * 0.74, y: h * 0.95),
            control2: CGPoint(x: w * 0.70, y: h * 0.74)
        )
        p.addLine(to: CGPoint(x: w * 0.36, y: h * 0.72))
        p.addCurve(
            to: CGPoint(x: w * 0.17, y: h * 0.96),
            control1: CGPoint(x: w * 0.30, y: h * 0.74),
            control2: CGPoint(x: w * 0.26, y: h * 0.95)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.04, y: h * 0.56),
            control1: CGPoint(x: w * 0.08, y: h * 0.97),
            control2: CGPoint(x: w * 0.02, y: h * 0.82)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.28, y: h * 0.08),
            control1: CGPoint(x: w * 0.05, y: h * 0.28),
            control2: CGPoint(x: w * 0.12, y: h * 0.08)
        )
        p.closeSubpath()
        return p
    }
}

private struct WireframeDPadShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let arm = w * 0.34
        let a = (w - arm) * 0.5
        let b = a + arm
        var p = Path()
        p.move(to: CGPoint(x: a, y: 0))
        p.addLine(to: CGPoint(x: b, y: 0))
        p.addLine(to: CGPoint(x: b, y: a))
        p.addLine(to: CGPoint(x: w, y: a))
        p.addLine(to: CGPoint(x: w, y: b))
        p.addLine(to: CGPoint(x: b, y: b))
        p.addLine(to: CGPoint(x: b, y: h))
        p.addLine(to: CGPoint(x: a, y: h))
        p.addLine(to: CGPoint(x: a, y: b))
        p.addLine(to: CGPoint(x: 0, y: b))
        p.addLine(to: CGPoint(x: 0, y: a))
        p.addLine(to: CGPoint(x: a, y: a))
        p.closeSubpath()
        return p
    }
}
