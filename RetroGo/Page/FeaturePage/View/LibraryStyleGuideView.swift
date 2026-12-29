//
//  LibraryStyleGuideView.swift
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
import ObjcHelper

/// Each page of the guide pairs the actual control with its result. Screenshot order and
/// section membership come from the catalog rather than localized asset names.
struct LibraryStyleGuideView: View {
    let item: RetroGoFeatureItem
    let languageKey: String
    let examples: [RetroGoFeatureGuideImage]
    let width: CGFloat
    let onOpenSample: () -> Void
    let onPreview: (Int) -> Void

    private static let headingKeys = [
        "library_cover_first", "library_cover_edit_title", "library_set_folder_icon",
        "library_folder_appearance", "library_recents_appearance"
    ]
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            sampleAction
            FeatureGuideSteps(item: item, headings: Self.headingKeys.map { Bundle.localizedString(forKey: $0) },
                              examples: examples, width: width, onPreview: onPreview)
        }
    }

    private var sampleAction: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Vibration.selection.vibrate()
                onOpenSample()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                    Text(Bundle.localizedString(forKey: SampleLibrary.shared.enabled ? "sample_open" : "sample_create"))
                        .font(.headline)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.bold())
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 14))

            if let note = item.localizedNote(for: languageKey) {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct FeatureGuideSteps: View {
    let item: RetroGoFeatureItem
    let headings: [String]
    let examples: [RetroGoFeatureGuideImage]
    let width: CGFloat
    var tapHintStep: Int? = nil
    let onPreview: (Int) -> Void

    private let spacing: CGFloat = 12
    private var accent: Color { Color(uiColor: item.accentColor) }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(Array(item.localizedSteps.enumerated()), id: \.offset) { offset, text in
                let number = offset + 1
                let shots = examples.filter { $0.guideStep == number }
                VStack(alignment: .leading, spacing: 14) {
                    Divider()
                    HStack(spacing: 10) {
                        Text("\(number)")
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(accent)
                            .padding(7)
                            .frame(minWidth: 28, minHeight: 28)
                            .background(accent.opacity(0.14), in: Circle())

                        if headings.indices.contains(offset) {
                            Text(headings[offset])
                                .font(.headline)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    Text(text)
                        .font(.subheadline)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)

                    if !shots.isEmpty {
                        screenshots(shots)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func screenshots(_ shots: [RetroGoFeatureGuideImage]) -> some View {
        if shots.count == 1, let shot = shots.first {
            screenshot(shot, width: min(width, 218))
                .frame(maxWidth: .infinity)
        } else if shots.count > 2 && width < 510 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(shots) { shot in
                        screenshot(shot, width: min(210, width * 0.55))
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        } else {
            let count = CGFloat(shots.count)
            let columnWidth = min(214, (width + spacing) / count - spacing)
            HStack(alignment: .top, spacing: spacing) {
                ForEach(shots) { shot in
                    screenshot(shot, width: columnWidth)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func screenshot(_ shot: RetroGoFeatureGuideImage, width: CGFloat) -> some View {
        Button {
            guard let index = examples.firstIndex(where: { $0.id == shot.id }) else { return }
            Vibration.selection.vibrate()
            onPreview(index)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                Image(uiImage: shot.image)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if let tapHintStep, shot.guideStep == tapHintStep {
                            GeometryReader { proxy in
                                Image(systemName: "hand.tap.fill")
                                    .font(.system(size: 19, weight: .medium))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(.black.opacity(0.72), in: Circle())
                                    .symbolEffect(.pulse, options: .repeating)
                                    .position(x: proxy.size.width * 0.22, y: proxy.size.height * 0.26)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                    }
                    .accessibilityHidden(true)
                if let caption = shot.caption {
                    Text(caption)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: width)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
