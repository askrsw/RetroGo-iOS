//
//  PurchaseFeatureArtwork.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/28.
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
import UIKit
import ObjcHelper

/// Illustrations only. The surrounding page supplies the accessible title and description.
struct PurchaseFeatureArtwork: View {
    let feature: PurchaseFeature

    @Environment(\.featureVisualIsPlaying) private var isPlaying
    @Environment(\.featureLanguageKey) private var languageKey
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0

    var body: some View {
        illustration
            .environment(\.featureVisualIsPlaying, isPlaying && !reduceMotion)
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .white, location: 0.09),
                    .init(color: .white, location: 0.91),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .background(ink(0x0B0E1D))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var illustration: some View {
        switch feature {
        case .fastForward:
            scene(tint: ink(0x0984FA)) { speed }
                .featureStepTicker(interval: 0.25, stepCount: 16, activeStep: $step)
        case .cheats:
            scene(tint: ink(0xED8B0C)) { cheats }
                .featureStepTicker(interval: 1.1, stepCount: 4, activeStep: $step)
        case .saves:
            scene(tint: ink(0x0BB48B)) { saves }
                .featureStepTicker(interval: 1.4, stepCount: 3, activeStep: $step)
        case .cores:
            scene(tint: ink(0x7463EE)) { cores }
                .featureStepTicker(interval: 1.8, stepCount: 2, activeStep: $step)
        case .gamepad:
            GamepadRemappingVisualView(style: .card)
        case .layouts:
            scene(tint: ink(0x0AACC8)) { layouts }
        }
    }

    private func ink(_ hex: UInt32) -> Color {
        Color(uiColor: UIColor(hex: hex, alpha: 1))
    }

    /// Keep the symbols and labels at the same relative scale on compact screens.
    private func scene<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        let artwork = content()
        return GeometryReader { proxy in
            let size = proxy.size
            let scale = min(size.width / 320, size.height / 154)
            artwork
                .frame(width: 320, height: 154)
                .foregroundStyle(.white)
                .scaleEffect(scale)
                .position(x: size.width / 2, y: size.height / 2)
                .background(RadialGradient(colors: [tint.opacity(0.32), .clear],
                                           center: .center, startRadius: 0, endRadius: 185 * scale))
        }
    }

    private var speed: some View {
        let rates = [2, 3, 4, 6]
        // Each rate runs for one second. Travel is proportional to the selected rate.
        let tick = reduceMotion ? 15 : step % 16
        let selection = tick / 4
        let distance = rates.prefix(selection).reduce(0, +) * 4 + rates[selection] * (tick % 4 + 1)
        let progress = CGFloat(distance) / CGFloat(rates.reduce(0, +) * 4)
        return VStack(spacing: 22) {
            HStack(spacing: 8) {
                ForEach(rates.indices, id: \.self) { index in
                    let active = index == selection
                    Text(verbatim: "\(rates[index])×")
                        .font(.system(size: 23, weight: .bold, design: .rounded))
                        .foregroundStyle(active ? .white : ink(0x82D6FF))
                        .frame(maxWidth: .infinity, minHeight: 47)
                        .background(active ? ink(0x0874EC) : ink(0x0A1832), in: .rect(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).stroke(ink(0x359BFD).opacity(0.4)) }
                        .offset(y: active ? -4 : 0)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: selection)
            Capsule()
                .fill(ink(0x5DA3FF).opacity(0.2))
                .frame(height: 6)
                .overlay {
                    LinearGradient(colors: [ink(0x0889ED), ink(0x60E5FF)], startPoint: .leading, endPoint: .trailing)
                        .scaleEffect(x: progress, anchor: .leading)
                        .animation(tick == 0 ? nil : .linear(duration: 0.25), value: tick)
                }
                .clipShape(Capsule())
        }
        .frame(width: 296)
    }

    // Matching templates is free. Show only the switches that upgrading enables.
    private var cheats: some View {
        let labels = languageKey == "zh"
            ? ["无限生命", "体力不减", "解锁全部关卡"]
            : ["Infinite Lives", "Infinite Health", "Unlock All Stages"]
        let enabled = reduceMotion ? 3 : (step + 1) % 4
        return VStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { index in
                let isOn = index < enabled
                HStack {
                    Text(verbatim: labels[index]).font(.system(size: 14, weight: .medium))
                    Spacer()
                    Capsule()
                        .fill(isOn ? ink(0x36CD76) : ink(0x4E5264))
                        .frame(width: 35, height: 21)
                        .overlay {
                            Circle().fill(.white).frame(width: 16, height: 16).offset(x: isOn ? 7 : -7)
                        }
                }
                .frame(height: 40)
                if index < labels.count - 1 { Color.white.opacity(0.12).frame(height: 0.5) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(width: 250)
        .background(ink(0x111628).opacity(0.85), in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(ink(0xE6CBFF).opacity(0.23)) }
        .animation(.easeInOut(duration: 0.24), value: enabled)
    }

    private var saves: some View {
        let labels = languageKey == "zh"
            ? ["序章", "城门前", "最终战", "存档 04"]
            : ["Prologue", "City Gate", "Final Boss", "Save 04"]
        let phase = reduceMotion ? 0 : step % 3
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<2) { row in
                GridRow {
                    ForEach(0..<2) { column in
                        let index = row * 2 + column
                        saveSlot(labels[index], index: index, phase: phase)
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.32), value: phase)
    }

    private func saveSlot(_ title: String, index: Int, phase: Int) -> some View {
        let active = index == (phase == 2 ? 2 : 3)
        let symbol = switch (index, phase) {
        case (3, 0): "plus"
        case (2, 2): "arrow.triangle.2.circlepath"
        default: GameToolbarAction.saveState.systemImageName
        }
        return HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
            Text(verbatim: title).font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(active ? ink(0x7CFFEE) : ink(0xE8EBFF))
        .frame(width: 128, height: 51)
        .background(active ? ink(0x233F4D) : ink(0x1C2444), in: .rect(cornerRadius: 13))
        .overlay {
            RoundedRectangle(cornerRadius: 13)
                .stroke(active ? ink(0x66FFD4) : ink(0xA3AFF9).opacity(0.36))
        }
        .scaleEffect(active ? 1.03 : 1)
    }

    private var cores: some View {
        let selectMGBA = reduceMotion || step == 0
        return HStack(spacing: 42) {
            core("VBA-M", key: .vbaM, selected: !selectMGBA)
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 24, weight: .semibold))
                .offset(y: -12)
            core("mGBA", key: .gba, selected: selectMGBA)
        }
        .animation(.easeInOut(duration: 0.4), value: selectMGBA)
    }

    private func core(_ name: String, key: IconRender.PlatformIconKey, selected: Bool) -> some View {
        let size = CGSize(width: 66, height: 66)
        return VStack(spacing: 8) {
            Image(uiImage: IconRender.shared.platformIcon(key: key, size: size))
                .overlay(alignment: .bottomTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 21, weight: .bold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, ink(0x0874EC))
                            .offset(x: 5, y: 4)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            Text(verbatim: name).font(.system(size: 15, weight: .semibold))
        }
        .opacity(selected ? 1 : 0.75)
        .scaleEffect(selected ? 1.06 : 0.94)
    }

    // Stack the editor's phone over a second layout. Its 248 × 122 outline
    // is centered at 52% of the original 320 × 166 feature illustration.
    private var layouts: some View {
        let phone = RoundedRectangle(cornerRadius: 25, style: .continuous)
        return CustomOverlayLayoutVisualView(style: .card)
            .frame(width: 320, height: 166)
            .offset(y: -166 * 0.02)
            .frame(width: 252, height: 126)
            .clipShape(phone)
            .background {
                phone.fill(ink(0x19213E))
                    .overlay { phone.stroke(ink(0x938DF2).opacity(0.65), lineWidth: 1.5) }
                    .offset(x: -8, y: -8)
            }
            .offset(x: 4, y: 4)
    }
}
