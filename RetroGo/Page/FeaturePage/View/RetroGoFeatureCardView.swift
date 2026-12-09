//
//  RetroGoFeatureCardView.swift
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

/// Horizontal showcase card displayed in the Features tab's top peek-carousel.
struct RetroGoFeatureCardView: View {
    static let visualHeight: CGFloat = 152
    static let cardHeight: CGFloat = 272

    let item: RetroGoFeatureItem
    let languageKey: String
    let playbackCoordinator: RetroGoFeaturePlaybackCoordinator

    var body: some View {
        let isPlaying = playbackCoordinator.activeFeatureID == item.id
        VStack(alignment: .leading, spacing: 0) {
            RetroGoFeatureVisualView(item: item, style: .card)
                .environment(\.featureVisualIsPlaying, isPlaying)
                .environment(\.featureLanguageKey, languageKey)
                .frame(height: Self.visualHeight)
                .clipped()

            VStack(alignment: .leading, spacing: 5) {
                if let eyebrow = item.localizedEyebrow {
                    Text(eyebrow)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(uiColor: item.accentColor))
                        .lineLimit(1)
                }

                Text(item.localizedTitle)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)

                Text(item.localizedSubtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
