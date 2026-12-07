//
//  CustomOverlayLayoutVisualView.swift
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

/// Neon wireframe schematic illustrating RetroGo's custom touch overlay layout editor.
/// 4-step cycle: (0) drag + snap guides, (1) resize D-Pad to 120%, (2) hide shoulder / add custom button, (3) settled preview.
struct CustomOverlayLayoutVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @State private var activeStep: Int = 0


    private let neonLavender = Color(red: 0.60, green: 0.56, blue: 1.0)
    private let neonCyan = Color(red: 0.34, green: 0.84, blue: 0.98)
    private let neonRose = Color(red: 0.96, green: 0.50, blue: 0.70)

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let scale = min(w / 320.0, h / 166.0)
            let cx = w * 0.50
            let cy = h * 0.52

            let phoneW = 248 * scale
            let phoneH = 122 * scale
            let phoneCorner = 24 * scale

            // Animated layout coordinates relative to phone center
            // Step 0: default layout -> Step 1: drag + snap -> Step 2: resize 120% -> Step 3: hide R + add custom key
            let actionOffset = activeStep >= 1
                ? CGSize(width: 64 * scale, height: 6 * scale)
                : CGSize(width: 78 * scale, height: 20 * scale)
            let dpadScale: CGFloat = (activeStep >= 2) ? 1.20 : 1.0
            let showCustomButton = (activeStep == 3)
            let hideRightShoulder = (activeStep == 3)

            ZStack {
                // Deep atmospheric slate-blue backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.085, green: 0.155, blue: 0.225),
                        Color(red: 0.060, green: 0.095, blue: 0.165),
                        Color(red: 0.048, green: 0.065, blue: 0.125)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Soft radial bloom shifting with active edit step
                RadialGradient(
                    colors: [activeAccent.opacity(0.24), neonLavender.opacity(0.08), .clear],
                    center: glowPoint,
                    startRadius: 10,
                    endRadius: max(w, h) * 0.55
                )

                // Subtle editor alignment dot matrix inside canvas
                EditorDotGrid()
                    .frame(width: phoneW - 18 * scale, height: phoneH - 18 * scale)
                    .position(x: cx, y: cy)
                    .opacity(activeStep == 0 ? 0.16 : 0.34)

                // Outer neon bloom of phone frame
                RoundedRectangle(cornerRadius: phoneCorner, style: .continuous)
                    .stroke(neonLavender.opacity(0.42), lineWidth: 5 * scale)
                    .blur(radius: 4.5 * scale)
                    .frame(width: phoneW, height: phoneH)
                    .position(x: cx, y: cy)

                // Landscape phone wireframe frame
                RoundedRectangle(cornerRadius: phoneCorner, style: .continuous)
                    .fill(Color(red: 0.07, green: 0.10, blue: 0.18).opacity(0.62))
                    .overlay(
                        RoundedRectangle(cornerRadius: phoneCorner, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        activeStep == 0 ? Color(red: 0.68, green: 0.66, blue: 1.0) : activeAccent.opacity(0.85),
                                        neonLavender.opacity(0.65)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.7 * scale
                            )
                    )
                    .frame(width: phoneW, height: phoneH)
                    .shadow(color: activeAccent.opacity(0.45), radius: 8)
                    .position(x: cx, y: cy)

                // Dynamic Island pill on left bezel
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 5 * scale, height: 28 * scale)
                    .position(x: cx - phoneW * 0.5 + 11 * scale, y: cy)

                // Step 1: Snap alignment guides intersecting the dragged action cluster
                if activeStep == 1 {
                    // Horizontal guide
                    Path { p in
                        let y = cy + actionOffset.height
                        p.move(to: CGPoint(x: cx - phoneW * 0.5 + 16 * scale, y: y))
                        p.addLine(to: CGPoint(x: cx + phoneW * 0.5 - 12 * scale, y: y))
                    }
                    .stroke(neonCyan.opacity(0.85), style: StrokeStyle(lineWidth: 1.0 * scale, dash: [4 * scale, 3 * scale]))
                    .shadow(color: neonCyan.opacity(0.9), radius: 4)

                    // Vertical guide
                    Path { p in
                        let x = cx + actionOffset.width
                        p.move(to: CGPoint(x: x, y: cy - phoneH * 0.5 + 10 * scale))
                        p.addLine(to: CGPoint(x: x, y: cy + phoneH * 0.5 - 10 * scale))
                    }
                    .stroke(neonCyan.opacity(0.85), style: StrokeStyle(lineWidth: 1.0 * scale, dash: [4 * scale, 3 * scale]))
                    .shadow(color: neonCyan.opacity(0.9), radius: 4)
                }

                // Left shoulder button (L)
                ShoulderKeyView(
                    label: "L",
                    color: neonLavender,
                    isHiddenState: false,
                    scale: scale
                )
                .position(x: cx - 72 * scale, y: cy - 38 * scale)

                // Right shoulder button (R) — fades to dashed hidden outline in step 3
                ShoulderKeyView(
                    label: "R",
                    color: neonLavender,
                    isHiddenState: hideRightShoulder,
                    scale: scale
                )
                .position(x: cx + 72 * scale, y: cy - 38 * scale)

                // Left D-Pad with Step 2 resize bounding box
                ZStack {
                    OverlayDPadShape()
                        .fill(Color.white.opacity(activeStep == 2 ? 0.14 : 0.08))
                        .overlay(
                            OverlayDPadShape()
                                .stroke(activeStep == 2 ? neonCyan : neonLavender.opacity(0.85), lineWidth: 1.4 * scale)
                        )
                        .frame(width: 34 * scale, height: 34 * scale)
                        .scaleEffect(dpadScale)
                        .shadow(color: (activeStep == 2 ? neonCyan : neonLavender).opacity(0.75), radius: activeStep == 2 ? 8 : 4)

                    if activeStep == 2 {
                        SelectionHandlesBox(color: neonCyan, scale: scale)
                            .frame(width: 50 * scale, height: 50 * scale)
                    }
                }
                .position(x: cx - 68 * scale, y: cy + 16 * scale)

                // Step 2: Floating "120%" scale indicator pill
                if activeStep == 2 {
                    Text("120%")
                        .font(.system(size: max(8.5, 9.5 * scale), weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7 * scale)
                        .padding(.vertical, 3 * scale)
                        .background(Capsule(style: .continuous).fill(neonCyan.opacity(0.26)))
                        .overlay(Capsule(style: .continuous).stroke(neonCyan, lineWidth: 1.0 * scale))
                        .shadow(color: neonCyan.opacity(0.7), radius: 6)
                        .position(x: cx - 22 * scale, y: cy - 14 * scale)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                // Right ABXY action cluster with Step 1 drag selection box
                ZStack {
                    ActionClusterView(
                        accent: activeStep == 1 ? neonCyan : neonLavender,
                        isSelected: activeStep == 1,
                        scale: scale
                    )
                    if activeStep == 1 {
                        SelectionHandlesBox(color: neonCyan, scale: scale)
                            .frame(width: 54 * scale, height: 54 * scale)
                    }
                }
                .position(x: cx + actionOffset.width, y: cy + actionOffset.height)

                // Step 3: Newly added custom action button (Turbo / Macro bolt icon)
                if showCustomButton {
                    ZStack {
                        Circle()
                            .fill(neonRose.opacity(0.30))
                            .overlay(
                                Circle()
                                    .stroke(neonRose, lineWidth: 1.8 * scale)
                            )
                        Image(systemName: "bolt.fill")
                            .font(.system(size: max(8, 10 * scale), weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 24 * scale, height: 24 * scale)
                    .shadow(color: neonRose.opacity(0.9), radius: 9)
                    .scaleEffect(1.08)
                    .position(x: cx + 22 * scale, y: cy + 28 * scale)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .clipped()
            .animation(.spring(response: 0.55, dampingFraction: 0.82), value: activeStep)
        }
        .featureStepTicker(interval: 1.8, stepCount: 4, activeStep: $activeStep)
    }

    private var activeAccent: Color {
        switch activeStep {
        case 1, 2: return neonCyan
        case 3: return neonRose
        default: return neonLavender
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 1: return UnitPoint(x: 0.72, y: 0.54)
        case 2: return UnitPoint(x: 0.28, y: 0.58)
        case 3: return UnitPoint(x: 0.58, y: 0.64)
        default: return UnitPoint(x: 0.50, y: 0.50)
        }
    }
}

// MARK: - Subcomponents

private struct EditorDotGrid: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 14
            var y: CGFloat = step * 0.5
            while y < size.height {
                var x: CGFloat = step * 0.5
                while x < size.width {
                    let dot = CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)
                    context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.35)))
                    x += step
                }
                y += step
            }
        }
    }
}

private struct SelectionHandlesBox: View {
    let color: Color
    let scale: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8 * scale, style: .continuous)
                .stroke(color, style: StrokeStyle(lineWidth: 1.2 * scale, dash: [4 * scale, 3 * scale]))

            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height
                let handle = 5 * scale
                ForEach(0..<4, id: \.self) { idx in
                    let x: CGFloat = (idx == 0 || idx == 2) ? 0 : w
                    let y: CGFloat = (idx < 2) ? 0 : h
                    Circle()
                        .fill(.white)
                        .overlay(Circle().stroke(color, lineWidth: 1.0 * scale))
                        .frame(width: handle, height: handle)
                        .position(x: x, y: y)
                }
            }
        }
    }
}

private struct ShoulderKeyView: View {
    let label: String
    let color: Color
    let isHiddenState: Bool
    let scale: CGFloat

    var body: some View {
        ZStack {
            Capsule(style: .continuous)
                .fill(isHiddenState ? Color.clear : Color.white.opacity(0.08))
            Capsule(style: .continuous)
                .stroke(
                    isHiddenState ? Color.white.opacity(0.24) : color.opacity(0.75),
                    style: StrokeStyle(
                        lineWidth: 1.1 * scale,
                        dash: isHiddenState ? [3 * scale, 3 * scale] : []
                    )
                )
            Text(label)
                .font(.system(size: max(7, 8 * scale), weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(isHiddenState ? 0.25 : 0.85))
        }
        .frame(width: 34 * scale, height: 14 * scale)
    }
}

private struct ActionClusterView: View {
    let accent: Color
    let isSelected: Bool
    let scale: CGFloat

    var body: some View {
        let d = 14 * scale
        ZStack {
            key("Y", offset: CGSize(width: 0, height: -d))
            key("X", offset: CGSize(width: -d, height: 0))
            key("B", offset: CGSize(width: d, height: 0))
            key("A", offset: CGSize(width: 0, height: d))
        }
    }

    private func key(_ title: String, offset: CGSize) -> some View {
        ZStack {
            Circle()
                .fill(isSelected ? accent.opacity(0.22) : Color.white.opacity(0.08))
            Circle()
                .stroke(isSelected ? accent : accent.opacity(0.78), lineWidth: 1.2 * scale)
            Text(title)
                .font(.system(size: max(6.5, 7.5 * scale), weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.85))
        }
        .frame(width: 14 * scale, height: 14 * scale)
        .shadow(color: accent.opacity(isSelected ? 0.8 : 0.4), radius: isSelected ? 6 : 3)
        .offset(offset)
    }
}

private struct OverlayDPadShape: Shape {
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
