//
//  VersionHistoryTimeline.swift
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
import Observation
import SwiftUI

@MainActor @Observable
final class VersionHistoryState {
    var showsIndex = false
    var expanded: Set<String> = []
    var previewsLatest = true
}

struct VersionHistoryTimeline: View {
    let document: VersionHistoryDocument
    let languageKey: String
    @Bindable var state: VersionHistoryState
    let onFeature: (RetroGoFeatureItem) -> Void

    private let features = RetroGoFeatureCatalog.loadAll()
    @State private var pendingJump: String?
    @State private var visibleID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    VersionHistoryOverview(document: document)
                        .padding(.bottom, 10)
                        .id("overview")
                    ForEach(document.releases) { release in
                        let latest = release.id == document.releases.first?.id
                        VersionHistoryCard(
                            release: release,
                            latest: latest,
                            last: release.id == document.releases.last?.id,
                            expanded: state.expanded.contains(release.id),
                            preview: latest && state.previewsLatest && release.items.count > 1,
                            feature: features.first { $0.id == release.featureID },
                            onFeature: onFeature
                        ) { fromBottom in
                            Vibration.selection.vibrate()
                            if latest { state.previewsLatest = true }
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                if state.expanded.contains(release.id) {
                                    state.expanded.remove(release.id)
                                } else {
                                    state.expanded.insert(release.id)
                                }
                                if fromBottom { proxy.scrollTo(release.id, anchor: .top) }
                            }
                        }
                        .id(release.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 24)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition(id: $visibleID, anchor: .top)
            .sheet(isPresented: $state.showsIndex, onDismiss: {
                // Expand first so the scroll target has its final height when the sheet closes.
                if let pendingJump {
                    proxy.scrollTo(pendingJump, anchor: .top)
                    self.pendingJump = nil
                }
            }) {
                VersionHistoryIndexView(releases: document.releases, languageKey: languageKey) { id in
                    state.expanded.insert(id)
                    pendingJump = id
                } onExpandAll: { expand in
                    pendingJump = visibleID
                    state.previewsLatest = false
                    state.expanded = expand ? Set(document.releases.map(\.id)) : []
                }
            }
        }
        .environment(\.locale, Locale(identifier: languageKey == "zh" ? "zh_Hans_CN" : "en_US"))
        .environment(\.calendar, Calendar(identifier: .gregorian))
        .buttonStyle(.plain)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }
}

private struct VersionHistoryCard: View {
    let release: VersionHistoryDocument.Release
    let latest: Bool
    let last: Bool
    let expanded: Bool
    let preview: Bool
    let feature: RetroGoFeatureItem?
    let onFeature: (RetroGoFeatureItem) -> Void
    let toggle: (_ fromBottom: Bool) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var badgeHeight: CGFloat = 29
    private var full: Bool { expanded || singleShortItem }
    private var singleShortItem: Bool {
        release.items.count == 1 && (release.items.first?.text.count ?? 0) < 95
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if singleShortItem {
                metadata.padding(.vertical, 14)
            } else {
                Button { toggle(false) } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        metadata
                        if !full {
                            if preview { highlights } else { summary }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .accessibilityHint(Bundle.localizedString(forKey: full ? "version_history_collapse" : "version_history_expand"))
            }
            if full, let replacement = release.supersededBy {
                Text(String(format: Bundle.localizedString(forKey: "version_history_superseded"), replacement))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 12)
            }
            if full { notes }
            if let feature, preview || full { guide(feature) }
        }
        .padding(.horizontal, 15)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        .padding(.leading, 21)
        .padding(.top, 12)
        .overlay(alignment: .topLeading) { rail }
    }

    private var rail: some View {
        let center = 12 + 14 + badgeHeight / 2
        return VStack(spacing: 0) {
            Rectangle().fill(Color(uiColor: .separator))
                .frame(width: 1, height: center)
                .opacity(latest ? 0 : 1)
            if !last {
                Rectangle().fill(Color(uiColor: .separator)).frame(width: 1)
            }
        }
        .frame(width: 12)
        .overlay(alignment: .top) {
            Circle()
                .fill(latest ? Color(uiColor: .mainColor) : Color(uiColor: last ? .systemGroupedBackground : .systemGray))
                .frame(width: latest ? 10 : 8, height: latest ? 10 : 8)
                .overlay {
                    if last { Circle().stroke(Color(uiColor: .systemGray), lineWidth: 1.5) }
                }
                .padding(4)
                .background {
                    if latest { Circle().fill(Color(uiColor: .mainColor).opacity(0.2)) }
                }
                .background(Color(uiColor: .systemGroupedBackground), in: Circle())
                .offset(y: center - (latest ? 9 : 8))
        }
        .accessibilityHidden(true)
    }

    private var metadata: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    badge.fixedSize()
                    Spacer(minLength: 0)
                    date.fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    badge
                    date
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !singleShortItem && (full || !preview) {
                Image(systemName: full ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var badge: some View {
        HStack(spacing: 8) {
            Text(verbatim: release.id)
                .font(.callout.weight(.semibold).monospacedDigit())
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(minHeight: badgeHeight)
                .foregroundStyle(latest ? Color(uiColor: .link) : .primary)
                .background(latest ? Color(uiColor: .mainColor).opacity(0.16) : Color(uiColor: .tertiarySystemFill),
                            in: Capsule())
            if latest {
                let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
                Text(Bundle.localizedString(forKey: installed == release.id ? "version_history_current" : "version_history_latest"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color(uiColor: .link))
            }
        }
    }

    private var date: some View {
        Group {
            if let date = release.date {
                Text(date, format: .dateTime.year().month(.abbreviated).day())
            } else {
                Text(verbatim: release.dateText)
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(release.items.prefix(3).indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("•").foregroundStyle(.secondary)
                    Text(verbatim: release.items[index].summary)
                        .font(.callout.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 5) {
                Text(String(format: Bundle.localizedString(forKey: "version_history_read_all"), release.items.count))
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color(uiColor: .link))
            .padding(.top, 4)
        }
    }

    private var summary: some View {
        let count = release.items.count
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                 : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            Text(verbatim: release.summary)
                .font(.subheadline.weight(.medium))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(String(format: Bundle.localizedString(forKey: count == 1 ? "version_history_change" : "version_history_changes"), count))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(release.items.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(verbatim: release.numbered ? "\(index + 1)." : "•")
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(release.items[index].attributedText)
                        .font(.callout)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .padding(.bottom, 14)
            }
            if !singleShortItem {
                Button { toggle(true) } label: {
                    HStack(spacing: 5) {
                        Text(Bundle.localizedString(forKey: "version_history_collapse"))
                        Image(systemName: "chevron.up").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color(uiColor: .link))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private func guide(_ feature: RetroGoFeatureItem) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                                 : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: 0) {
            Divider()
            Button { onFeature(feature) } label: {
                HStack(spacing: 8) {
                    Image(uiImage: IconRender.shared.settingsIcon(symbol: feature.iconSymbol, background: feature.accentColor,
                                                                 size: CGSize(width: 23, height: 23)))
                        .accessibilityHidden(true)
                    layout {
                        Text(feature.localizedShortTitle)
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Bundle.localizedString(forKey: "version_history_guide"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
        }
    }
}

private extension VersionHistoryDocument.Item {
    var attributedText: AttributedString {
        var result = AttributedString()
        for run in runs {
            var span = AttributedString(run.text)
            if run.bold { span.inlinePresentationIntent = .stronglyEmphasized }
            result += span
        }
        return result
    }
}
