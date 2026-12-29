//
//  VersionHistoryOverview.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/29.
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

import ObjcHelper
import SwiftUI

struct VersionHistoryOverview: View {
    let document: VersionHistoryDocument
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize, !document.months.isEmpty {
                    HStack(spacing: 10) {
                        total.fixedSize()
                        Spacer(minLength: 0)
                        // Keep individual pixels legible as the archive grows.
                        VersionHistoryPixels(months: Array(document.months.suffix(12)))
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    total
                    if let start = document.months.first, let end = document.months.last {
                        Text(verbatim: "\(start.label) – \(end.label)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Text(Bundle.localizedString(forKey: "version_history_invitation"))
                .font(.subheadline)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            Button { AppStoreReview.open() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.pencil")
                    Text(Bundle.localizedString(forKey: "version_history_review"))
                        .underline()
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color(uiColor: .link))
                .frame(minHeight: 45)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Bundle.localizedString(forKey: "version_history_review"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var total: some View {
        let count = document.releases.count
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: String(count))
                    .font(.title.bold().monospacedDigit())
                    .layoutPriority(1)
                Text(Bundle.localizedString(forKey: count == 1 ? "version_history_release" : "version_history_releases"))
                    .font(.headline)
            }
            .accessibilityElement(children: .combine)
            if let first = document.releases.last, let latest = document.releases.first {
                HStack(spacing: 7) {
                    Text(verbatim: first.id)
                    if first.id != latest.id {
                        Image(systemName: "arrow.right").font(.caption.weight(.medium))
                        Text(verbatim: latest.id)
                    }
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private extension VersionHistoryDocument.Month {
    var label: String { String(format: "%04d.%02d", year, month) }
}

struct VersionHistoryPixels: View {
    let months: [VersionHistoryDocument.Month]
    var compact = false
    @ScaledMetric(relativeTo: .caption2) private var chartWidth: CGFloat = 136

    var body: some View {
        if compact {
            pixels
                .frame(width: CGFloat(months.count) * 6, height: 28)
                .accessibilityHidden(true)
        } else {
            labeledChart
        }
    }

    private var labeledChart: some View {
        VStack(spacing: 3) {
            pixels.frame(height: 50)
            HStack {
                if let first = months.first { Text(verbatim: first.label) }
                if months.count > 1, let last = months.last {
                    Spacer(minLength: 6)
                    Text(verbatim: last.label)
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: chartWidth)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: months.map { month in
            let key = month.count == 1 ? "version_history_release" : "version_history_releases"
            return "\(month.label), \(month.count) \(Bundle.localizedString(forKey: key))"
        }.joined(separator: ", ")))
    }

    private var pixels: some View {
        Canvas { context, size in
            let highest = months.map(\.count).max() ?? 0
            let column = size.width / CGFloat(max(months.count, 1))
            let row = min(compact ? 4 : 7, size.height / CGFloat(max(highest, 1)))
            let width = min(compact ? 4 : 10, column * 0.72)
            for (index, month) in months.enumerated() {
                let x = (CGFloat(index) + 0.5) * column
                if month.count == 0 {
                    let dot = CGRect(x: x - 1.5, y: size.height - 4, width: 3, height: 3)
                    context.fill(Path(ellipseIn: dot), with: .color(.secondary))
                }
                for pixel in 0..<month.count {
                    let y = size.height - CGFloat(pixel + 1) * row
                    let tile = CGRect(x: x - width / 2, y: y, width: width, height: row * 0.8)
                    let path = Path(roundedRect: tile, cornerRadius: compact ? 0.7 : 1.3)
                    let color = Color(uiColor: .mainColor).opacity(index == months.count - 1 ? 1 : 0.82)
                    context.fill(path, with: .color(color))
                }
            }
        }
    }
}
