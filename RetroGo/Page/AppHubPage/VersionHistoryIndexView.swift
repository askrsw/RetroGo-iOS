//
//  VersionHistoryIndexView.swift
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

import SwiftUI
import ObjcHelper

struct VersionHistoryIndexView: View {
    let releases: [VersionHistoryDocument.Release]
    let languageKey: String
    let onSelect: (String) -> Void
    let onExpandAll: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @ScaledMetric(relativeTo: .subheadline) private var monthWidth: CGFloat = 47
    @ScaledMetric(relativeTo: .subheadline) private var versionWidth: CGFloat = 65

    private struct Month: Identifiable {
        let id: DateComponents
        let heading: String?
        let label: String?
        let releases: [VersionHistoryDocument.Release]
    }

    private var months: [Month] {
        let calendar = Calendar(identifier: .gregorian)
        let locale = Locale(identifier: languageKey == "zh" ? "zh_Hans_CN" : "en_US")
        let style = Date.FormatStyle(locale: locale, calendar: calendar)
        let grouped = Dictionary(grouping: releases) { release in
            release.date.map { calendar.dateComponents([.year, .month], from: $0) } ?? DateComponents()
        }
        let keys = grouped.keys.sorted {
            ($0.year ?? 0, $0.month ?? 0) > ($1.year ?? 0, $1.month ?? 0)
        }
        var previousYear: Int?
        return keys.map { key in
            let rows = grouped[key] ?? []
            guard let date = rows.first?.date else {
                return Month(id: key, heading: Bundle.localizedString(forKey: "version_history_undated"),
                             label: nil, releases: rows)
            }
            let heading = previousYear == key.year ? nil : style.year().format(date)
            previousYear = key.year
            return Month(id: key, heading: heading, label: style.month(.abbreviated).format(date), releases: rows)
        }
    }

    var body: some View {
        let scrollingActions = typeSize.isAccessibilitySize || verticalSize == .compact
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(months) { month in
                        if let heading = month.heading {
                            Text(heading)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.top, 6)
                        } else {
                            Divider()
                        }
                        monthRow(month)
                    }
                }
                .padding(.horizontal, 19)
                .padding(.bottom, 10)
                if scrollingActions { actions }
            }
            if !scrollingActions { actions }
        }
        .buttonStyle(.plain)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .presentationDragIndicator(.hidden)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.86), .large])
    }

    private var header: some View {
        Text(Bundle.localizedString(forKey: "version_history_jump_title"))
            .font(.headline)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 50)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(alignment: .trailing) {
                Button { finish() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                }
                .accessibilityLabel(Bundle.localizedString(forKey: "version_history_close"))
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
    }

    private func monthRow(_ month: Month) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout {
            if let label = month.label {
                Text(label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: stacked ? nil : monthWidth, alignment: .leading)
                    .frame(minHeight: stacked ? nil : 44)
                    .accessibilityAddTraits(.isHeader)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: versionWidth), spacing: 6)], spacing: 6) {
                ForEach(month.releases, id: \.id) { release in
                    versionButton(release)
                }
            }
        }
    }

    private func versionButton(_ release: VersionHistoryDocument.Release) -> some View {
        let latest = release.id == releases.first?.id
        let label = [release.id, release.summary].joined(separator: ", ")
        return Button {
            finish { onSelect(release.id) }
        } label: {
            Text(verbatim: release.id)
                .font(.subheadline.weight(latest ? .bold : .medium).monospacedDigit())
                .foregroundStyle(latest ? Color(uiColor: .link) : .primary)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(latest ? Color(uiColor: .mainColor).opacity(0.14) : Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .accessibilityLabel(Text(verbatim: label))
    }

    private var actions: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10))
                                                 : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            expansionButton(false)
            expansionButton(true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func expansionButton(_ expand: Bool) -> some View {
        Button {
            finish { onExpandAll(expand) }
        } label: {
            Text(Bundle.localizedString(forKey: expand ? "version_history_expand_all" : "version_history_collapse_all"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color(uiColor: .link))
                .multilineTextAlignment(.center)
                .padding(8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
        }
    }

    private func finish(_ action: () -> Void = {}) {
        Vibration.selection.vibrate()
        action()
        dismiss()
    }
}
