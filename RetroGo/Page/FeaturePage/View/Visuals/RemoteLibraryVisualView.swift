//
//  RemoteLibraryVisualView.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/26.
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

/// The illustration reads only bundled artwork, never a user's server or library.
struct RemoteLibraryVisualView: View {
    let style: RetroGoFeatureVisualStyle
    @Environment(\.featureVisualIsPlaying) private var playing
    @Environment(\.featureLanguageKey) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = 0
    @State private var covers = [Int: UIImage]()
    private let mint = Color(red: 0.28, green: 0.97, blue: 0.80)

    private var caption: String {
        let labels = language == "zh" ? ["连接服务器", "轻点游戏", "离线继续"] :
            ["Connect", "Tap to play", "Play offline"]
        return labels[phase]
    }

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 320, geo.size.height / 160)
            ZStack {
                LinearGradient(colors: [Color(red: 0.03, green: 0.06, blue: 0.16),
                                        Color(red: 0.03, green: 0.17, blue: 0.24)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                RadialGradient(colors: [.cyan.opacity(0.33), .clear],
                               center: UnitPoint(x: 0.24, y: 0.26), startRadius: 0, endRadius: 160 * scale)
                RadialGradient(colors: [mint.opacity(0.25), .clear],
                               center: UnitPoint(x: 0.8, y: 0.58), startRadius: 0, endRadius: 105 * scale)
                VStack(spacing: 7) {
                    HStack(spacing: 0) {
                        desktop.opacity(phase == 2 ? 0.48 : 1)
                        connection
                        phone
                    }
                    .frame(height: 112)
                    HStack(spacing: 7) {
                        ForEach(0..<3) { index in
                            Capsule().fill(index == phase ? mint : Color.white.opacity(0.3))
                                .frame(width: index == phase ? 16 : 5, height: 5)
                        }
                        Text(caption).font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 320, height: 160)
                .scaleEffect(scale)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: phase)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .featureStepTicker(interval: 2.8, stepCount: 3, activeStep: $phase)
        .environment(\.featureVisualIsPlaying, playing && !reduceMotion)
        .task {
            let games = SampleLibrary.shared.featuredSections.flatMap(\.games)
            for (i, game) in games.prefix(6).enumerated() {
                guard !Task.isCancelled else { return }
                covers[i] = await SampleLibrary.shared.featuredImage(game.id, maxPixelSize: style == .card ? 144 : 256)
            }
        }
        .accessibilityHidden(true)
    }

    private func cover(_ i: Int, size: CGFloat) -> some View {
        ZStack {
            if let image = covers[i] {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.indigo
                Image(systemName: "gamecontroller.fill")
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.14))
    }

    private var desktop: some View {
        VStack(spacing: 0) {
            VStack(spacing: 5) {
                HStack(spacing: 3) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { color in
                        Circle().fill(color).frame(width: 4, height: 4)
                    }
                    Spacer()
                    Image(systemName: "folder.fill").foregroundStyle(.cyan)
                    Text("ROMs").font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 8)).frame(width: 105)
                ForEach(0..<2) { row in
                    HStack(spacing: 5) {
                        ForEach(0..<3) { column in
                            let i = row * 3 + column
                            cover(i, size: 32)
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(mint, lineWidth: i == 1 && phase == 1 ? 2 : 0))
                                .scaleEffect(i == 1 && phase == 1 ? 1.09 : 1)
                        }
                    }
                }
            }
            .padding(7)
            .background(.black.opacity(0.73), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.5), lineWidth: 1.4))
            Rectangle().fill(.white.opacity(0.4)).frame(width: 16, height: 9)
            Capsule().fill(.white.opacity(0.75)).frame(width: 44, height: 3)
        }
        .shadow(color: .black.opacity(0.24), radius: 7, y: 5)
    }

    private var connection: some View {
        ZStack {
            HStack(spacing: 5) {
                ForEach(0..<9) { _ in Circle().fill(mint.opacity(phase == 2 ? 0.15 : 0.8)).frame(width: 3, height: 3) }
            }
            Image(systemName: ["wifi", "arrow.right", "checkmark"][phase])
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.black.opacity(0.8))
                .frame(width: 29, height: 29)
                .background(mint, in: Circle())
                .shadow(color: mint.opacity(0.6), radius: 9)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 82)
    }

    private var phone: some View {
        VStack(spacing: 8) {
            Capsule().fill(.white.opacity(0.25)).frame(width: 18, height: 4)
            cover(1, size: 48)
                .overlay {
                    if phase == 1 {
                        Image(systemName: "play.fill").font(.system(size: 13))
                            .frame(width: 26, height: 26).background(.black.opacity(0.65), in: Circle())
                    }
                }
            Image(systemName: ["network", "arrow.down.circle.fill", "pin.fill"][phase])
                .font(.system(size: 15, weight: .bold)).foregroundStyle(mint)
                .contentTransition(.symbolEffect(.replace))
            Capsule().fill(.white.opacity(0.6)).frame(width: 21, height: 2)
        }
        .frame(width: 60, height: 111)
        .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.75), lineWidth: 1.6))
        .shadow(color: mint.opacity(0.25), radius: 10)
    }
}

struct RemoteLibraryGuide: View {
    let item: RetroGoFeatureItem
    let examples: [RetroGoFeatureGuideImage]
    let width: CGFloat
    let showTapHint: Bool
    let openNetwork: () -> Void
    let openHelp: () -> Void
    let onPreview: (Int) -> Void

    private let headingKeys = ["guideConnect", "guideBrowse", "guidePlay", "guideOffline", "guideManage"]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            Button {
                Vibration.selection.vibrate()
                openNetwork()
            } label: {
                Label(smbText("title"), systemImage: "network")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.white)
                    .background(LinearGradient(colors: [.blue, Color(red: 0, green: 0.46, blue: 0.55)],
                                               startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(.plain)
            FeatureGuideSteps(item: item, headings: headingKeys.map(smbText), examples: examples,
                              width: width, tapHintStep: showTapHint ? 3 : nil, onPreview: onPreview)

            VStack(alignment: .leading, spacing: 14) {
                Text(smbText("guideSafety")).font(.headline).accessibilityAddTraits(.isHeader)
                safetyRow("pin.fill", "guidePinned")
                safetyRow("externaldrive.fill", "guideSaves")
                safetyRow("lock.fill", "guideReadOnly")
                Divider()
                Button {
                    Vibration.selection.vibrate()
                    openHelp()
                } label: {
                    HStack {
                        Label(smbText("help"), systemImage: "questionmark.circle")
                        Spacer()
                        Image(systemName: "chevron.forward").font(.footnote.bold())
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.blue)
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private func safetyRow(_ symbol: String, _ key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.teal).frame(width: 20).accessibilityHidden(true)
            Text(smbText(key)).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
    }
}
