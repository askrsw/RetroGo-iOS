//
//  LanNetplayVisualView.swift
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

/// Neon schematic illustrating LAN Netplay room hosting, automatic local discovery, and 2P connection.
/// Obeys `@Environment(\.featureVisualIsPlaying)` and `@Environment(\.featureLanguageKey)`.
struct LanNetplayVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureLanguageKey) private var languageKey
    @State private var activeStep: Int = 0


    private let neonEmerald = Color(red: 0.20, green: 0.86, blue: 0.56)
    private let neonCyan = Color(red: 0.28, green: 0.82, blue: 0.98)
    private let neonLavender = Color(red: 0.60, green: 0.56, blue: 1.0)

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

            let leftX = cx - 86 * scale
            let rightX = cx + 86 * scale
            let isConnected = activeStep == 2

            ZStack {
                // Deep dark teal-emerald backdrop
                LinearGradient(
                    colors: [
                        Color(red: 0.045, green: 0.115, blue: 0.135),
                        Color(red: 0.055, green: 0.080, blue: 0.145),
                        Color(red: 0.055, green: 0.130, blue: 0.110)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Ambient glow shifting from Host -> Discovery -> Connected Link
                RadialGradient(
                    colors: [activeGlowColor.opacity(0.28), .clear],
                    center: glowPoint,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.52
                )

                // Center: LAN signal link / radar waves
                ZStack {
                    // Dashed / glowing sync beam between devices
                    Path { p in
                        p.move(to: CGPoint(x: leftX + 42 * scale, y: cy))
                        p.addLine(to: CGPoint(x: rightX - 42 * scale, y: cy))
                    }
                    .stroke(
                        isConnected ? neonEmerald : (activeStep == 1 ? neonCyan.opacity(0.75) : Color.white.opacity(0.18)),
                        style: StrokeStyle(
                            lineWidth: (isConnected ? 2.2 : 1.2) * scale,
                            lineCap: .round,
                            dash: isConnected ? [] : [4 * scale, 4 * scale]
                        )
                    )
                    .shadow(color: isConnected ? neonEmerald.opacity(0.95) : .clear, radius: 7)

                    // Center network badge + radar ring
                    ZStack {
                        Circle()
                            .stroke(
                                activeGlowColor.opacity(activeStep == 0 || activeStep == 1 ? 0.55 : 0.0),
                                lineWidth: 1.4 * scale
                            )
                            .frame(
                                width: (activeStep == 1 ? 54 : 36) * scale,
                                height: (activeStep == 1 ? 54 : 36) * scale
                            )

                        Circle()
                            .fill(Color(red: 0.08, green: 0.12, blue: 0.20))
                            .overlay(
                                Circle()
                                    .stroke(activeGlowColor, lineWidth: 1.4 * scale)
                            )
                            .frame(width: 32 * scale, height: 32 * scale)
                            .shadow(color: activeGlowColor.opacity(0.8), radius: 8)

                        Image(systemName: isConnected ? "checkmark" : "network")
                            .font(.system(size: max(10, 13 * scale), weight: .bold))
                            .foregroundStyle(isConnected ? neonEmerald : .white)
                    }
                    .position(x: cx, y: cy)

                    // Status pill below center node
                    Text(centerStatusText)
                        .font(.system(size: max(7.5, 8.5 * scale), weight: .bold, design: .rounded))
                        .foregroundStyle(activeGlowColor)
                        .padding(.horizontal, 8 * scale)
                        .padding(.vertical, 3 * scale)
                        .background(Capsule(style: .continuous).fill(activeGlowColor.opacity(0.16)))
                        .overlay(Capsule(style: .continuous).stroke(activeGlowColor.opacity(0.55), lineWidth: 0.8 * scale))
                        .position(x: cx, y: cy + 38 * scale)
                }

                // Left device: Host (P1)
                NetplayDeviceNode(
                    playerTag: "P1",
                    roleLabel: isChinese ? "房主" : "Host",
                    accent: isConnected ? neonEmerald : neonCyan,
                    isActive: activeStep == 0 || isConnected,
                    showRoomBadge: true,
                    roomText: "LAN",
                    scale: scale
                )
                .position(x: leftX, y: cy)

                // Right device: Guest (P2)
                NetplayDeviceNode(
                    playerTag: "P2",
                    roleLabel: isChinese ? "加入" : "Guest",
                    accent: isConnected ? neonEmerald : (activeStep == 1 ? neonLavender : Color.white.opacity(0.55)),
                    isActive: activeStep >= 1,
                    showRoomBadge: activeStep >= 1,
                    roomText: isConnected ? "2P" : (isChinese ? "发现" : "Found"),
                    scale: scale
                )
                .position(x: rightX, y: cy)
            }
            .clipped()
            .animation(.spring(response: 0.48, dampingFraction: 0.82), value: activeStep)
        }
        .featureStepTicker(interval: 1.6, stepCount: 3, activeStep: $activeStep)
    }

    private var centerStatusText: String {
        switch activeStep {
        case 0: return isChinese ? "广播房间…" : "Hosting…"
        case 1: return isChinese ? "自动发现" : "Discovered"
        default: return isChinese ? "局域网已联机" : "Connected"
        }
    }

    private var activeGlowColor: Color {
        switch activeStep {
        case 0: return neonCyan
        case 1: return neonLavender
        default: return neonEmerald
        }
    }

    private var glowPoint: UnitPoint {
        switch activeStep {
        case 0: return UnitPoint(x: 0.28, y: 0.50)
        case 1: return UnitPoint(x: 0.68, y: 0.50)
        default: return UnitPoint(x: 0.50, y: 0.50)
        }
    }
}

// MARK: - Subcomponents

private struct NetplayDeviceNode: View {
    let playerTag: String
    let roleLabel: String
    let accent: Color
    let isActive: Bool
    let showRoomBadge: Bool
    let roomText: String
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 6 * scale) {
            // Wireframe phone silhouette
            ZStack {
                RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.11, blue: 0.19).opacity(0.84))
                RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                    .stroke(
                        isActive ? accent : Color.white.opacity(0.24),
                        lineWidth: (isActive ? 1.6 : 1.0) * scale
                    )

                VStack(spacing: 5 * scale) {
                    Text(playerTag)
                        .font(.system(size: max(10, 12.5 * scale), weight: .heavy, design: .rounded))
                        .foregroundStyle(isActive ? .white : .white.opacity(0.60))

                    if showRoomBadge {
                        Text(roomText)
                            .font(.system(size: max(6.5, 7.5 * scale), weight: .bold, design: .rounded))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6 * scale)
                            .padding(.vertical, 2 * scale)
                            .background(Capsule(style: .continuous).fill(accent.opacity(0.20)))
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else {
                        Circle()
                            .fill(Color.white.opacity(0.16))
                            .frame(width: 6 * scale, height: 6 * scale)
                    }
                }
            }
            .frame(width: 58 * scale, height: 84 * scale)
            .shadow(color: isActive ? accent.opacity(0.45) : .clear, radius: 10)

            Text(roleLabel)
                .font(.system(size: max(8, 9 * scale), weight: .semibold, design: .rounded))
                .foregroundStyle(isActive ? .white : .white.opacity(0.55))
        }
        .scaleEffect(isActive ? 1.04 : 0.98)
    }
}
