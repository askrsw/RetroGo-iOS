//
//  LibraryStyleVisualView.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/15.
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

/// The same local collections shown in the guide. Never creates sample items or requests online covers.
struct LibraryStyleVisualView: View {
    let style: RetroGoFeatureVisualStyle

    @Environment(\.featureVisualIsPlaying) private var isPlaying
    @Environment(\.featureLanguageKey) private var languageKey
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var isOnScreen = true
    @State private var thumbnails: [String: UIImage] = [:]

    private struct Scene {
        let id: String
        let fallbackSymbol: String
        let columns: Int
        let aspectRatio: CGFloat
        let glow: Color
    }

    private static let scenes = [
        Scene(id: "collection", fallbackSymbol: "star.fill", columns: 3, aspectRatio: 1, glow: .blue),
        Scene(id: "adventure", fallbackSymbol: "cat.fill", columns: 2, aspectRatio: 1, glow: .purple),
        Scene(id: "sports", fallbackSymbol: "figure.soccer", columns: 2, aspectRatio: 4.0 / 3.0, glow: .teal)
    ]

    private func gameIDs(for scene: Scene) -> [String] {
        let section = SampleLibrary.shared.featuredSections.first { $0.id == scene.id }
        return Array((section?.games ?? []).prefix(scene.columns * scene.columns).map(\.id))
    }

    var body: some View {
        let scene = Self.scenes[step]
        let ids = gameIDs(for: scene)
        let title = SampleLibrary.shared.folderTitle(for: scene.id)?.localized(for: languageKey) ?? ""
        let symbol = SampleLibrary.shared.folderSymbolName(for: scene.id) ?? scene.fallbackSymbol
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 320, proxy.size.height / 160)
            ZStack {
                Color(red: 0.04, green: 0.07, blue: 0.14)
                RadialGradient(colors: [scene.glow.opacity(0.45), .clear],
                               center: UnitPoint(x: 0.24, y: 0.46), startRadius: 0, endRadius: 185 * scale)
                HStack(spacing: 30 * scale) {
                    VStack(spacing: 9 * scale) {
                        folder(symbol: symbol, ids: ids, scale: scale)
                        Text(title)
                            .font(.system(size: 12 * scale, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .foregroundStyle(.white)
                            .contentTransition(.opacity)
                    }
                    .frame(width: 110 * scale)
                    grid(columns: scene.columns, aspectRatio: scene.aspectRatio, ids: ids, scale: scale)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: step)
        }
        .task {
            // Preload small thumbnails for all three scenes concurrently so transitions never flash placeholders.
            let maxPixels = style == .card ? 192 : 320
            let orderedIDs = Self.scenes.flatMap { gameIDs(for: $0) }
            var seen = Set<String>()
            let pendingIDs = orderedIDs.filter { seen.insert($0).inserted && thumbnails[$0] == nil }
            guard !pendingIDs.isEmpty else { return }
            await withTaskGroup(of: (String, UIImage?).self) { group in
                for id in pendingIDs {
                    group.addTask {
                        let image = await SampleLibrary.shared.featuredImage(id, maxPixelSize: maxPixels)
                        return (id, image)
                    }
                }
                for await (id, image) in group {
                    guard !Task.isCancelled else { return }
                    if let image { thumbnails[id] = image }
                }
            }
        }
        .featureStepTicker(interval: 3.5, stepCount: Self.scenes.count, activeStep: $step)
        .environment(\.featureVisualIsPlaying, isPlaying && !reduceMotion && isOnScreen)
        .onGeometryChange(for: Bool.self) { proxy in
            // The detail scroll view keeps its header mounted even when reading the last steps.
            proxy.frame(in: .global).maxY > 0
        } action: { visible in
            isOnScreen = visible
        }
        .accessibilityHidden(true)
    }

    private func folder(symbol: String, ids: [String], scale: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Image(systemName: "folder.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.blue)
                .frame(width: 110 * scale)

            // A short fan of covers peeks out from the folder's front flap.
            ForEach([0, 2, 1], id: \.self) { index in
                let side = CGFloat(index - 1)
                let id = ids.indices.contains(index) ? ids[index] : ""
                cover(id: id, width: 55 * scale, height: 55 * scale)
                    .id(id)
                    .rotationEffect(.degrees(Double(side) * 16))
                    .offset(x: side * 25 * scale, y: (-47 + abs(side) * 8) * scale)
                    .transition(.offset(y: 20 * scale).combined(with: .opacity))
            }
            RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.32, green: 0.75, blue: 1), .blue],
                                     startPoint: .top, endPoint: .bottom))
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 27 * scale, weight: .semibold))
                        .foregroundStyle(Color(red: 0.03, green: 0.11, blue: 0.25))
                        .contentTransition(.symbolEffect(.replace))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
                        .stroke(.white.opacity(0.34), lineWidth: 0.8)
                }
                .frame(width: 110 * scale, height: 60 * scale)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 4)
        }
        .frame(width: 110 * scale, height: 105 * scale, alignment: .bottom)
    }

    private func grid(columns: Int, aspectRatio: CGFloat, ids: [String], scale: CGFloat) -> some View {
        let gap = 5 * scale
        let containerSize = 130 * scale
        let itemWidth = (containerSize + gap) / CGFloat(columns) - gap
        let itemHeight = itemWidth / aspectRatio
        let totalHeight = CGFloat(columns) * itemHeight + CGFloat(columns - 1) * gap
        let topInset = (containerSize - totalHeight) / 2
        return ZStack(alignment: .topLeading) {
            ForEach(0..<(columns * columns), id: \.self) { index in
                let id = ids.indices.contains(index) ? ids[index] : ""
                let image = thumbnails[id]
                cover(id: id, width: itemWidth, height: itemHeight)
                    .id(id)
                    .transition(.opacity.combined(with: .scale(scale: 0.84)))
                    .offset(x: CGFloat(index % columns) * (itemWidth + gap),
                            y: topInset + CGFloat(index / columns) * (itemHeight + gap))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.32).delay(0.045 * Double(index)),
                               value: image == nil ? "" : id)
            }
        }
        .frame(width: containerSize, height: containerSize, alignment: .topLeading)
    }

    private func cover(id: String, width: CGFloat, height: CGFloat) -> some View {
        let corner = min(width, height) * 0.14
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return ZStack {
            shape.fill(Color.white.opacity(0.12))
            if let image = thumbnails[id] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            } else {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: min(width, height) * 0.38))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay(shape.stroke(.white.opacity(0.3), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
    }
}
