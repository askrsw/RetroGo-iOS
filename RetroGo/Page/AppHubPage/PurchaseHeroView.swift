//
//  PurchaseHeroView.swift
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
import ObjcHelper

enum PurchaseFeature: Int, CaseIterable, Identifiable {
    case fastForward, cheats, saves, cores, gamepad, layouts

    var id: Int { rawValue }
    var page: Int { rawValue + 1 }

    static func initialPage(for origin: AnalyticsEvent.Origin) -> Int {
        guard case .gate(let feature) = origin else { return 0 }
        switch feature {
        case .fastForward: return fastForward.page
        case .cheats: return cheats.page
        case .manualSaveSlot, .saveStateOverwrite: return saves.page
        case .paidCore: return cores.page
        case .controllerMapping: return gamepad.page
        case .overlayLayout, .overlayLayoutEditing, .overlayLayoutSelection: return layouts.page
        }
    }

    private var key: String {
        switch self {
        case .fastForward: "speed"
        case .cheats: "cheats"
        case .saves: "saves"
        case .cores: "cores"
        case .gamepad: "gamepad"
        case .layouts: "layouts"
        }
    }

    fileprivate func text(_ part: String) -> String {
        let value = Bundle.localizedString(forKey: "iap_\(key)_\(part)")
        switch (self, part) {
        case (.saves, "free"): return String(format: value, AppStoreProFeaturePolicy.freeManualSavesPerGame)
        case (.layouts, "free"): return String(format: value, AppStoreProFeaturePolicy.freeOverlayLayoutsPerPlatform)
        default: return value
        }
    }

    fileprivate var icon: (name: String, tint: Color) {
        switch self {
        case .fastForward: ("forward.fill", .blue)
        case .cheats: ("wand.and.stars", .orange)
        case .saves: (GameToolbarAction.saveState.systemImageName, Color(red: 0.04, green: 0.70, blue: 0.55))
        case .cores: ("cpu", .indigo)
        case .gamepad: ("gamecontroller.fill", .pink)
        case .layouts: ("rectangle.3.group", Color(red: 0.04, green: 0.67, blue: 0.78))
        }
    }
}

struct PurchaseHeroView: View {
    let state: PurchasePageState
    let width: CGFloat
    let compact: Bool
    let background: Color
    let action: (PurchasePageAction) -> Void
    @Binding var page: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    private static let comparePage = PurchaseFeature.allCases.count + 1
    private var isComparing: Bool { page == Self.comparePage }
    private var overviewVisible: Bool { page == 0 }
    private var inset: CGFloat { width < 360 ? 12 : 20 }
    private var mastHeight: CGFloat { compact ? 84 : 99 }
    private var chipHeight: CGFloat { (compact ? 44 : 48) * max(1, scale) }
    private var pageHeight: CGFloat {
        let normal = mastHeight + 3 * chipHeight + 16
        return normal + max(0, scale - 1) * 110
    }

    var body: some View {
        VStack(spacing: 0) {
            navigation
            // Accessibility sizes need natural height and can scroll with the plans.
            if typeSize.isAccessibilitySize {
                if isComparing {
                    PurchaseComparison(width: width, scrollable: false)
                        .padding(.horizontal, inset)
                        .padding(.top, 4)
                } else if let feature = PurchaseFeature(rawValue: page - 1) {
                    detail(feature)
                } else {
                    overview
                }
            } else {
                TabView(selection: $page) {
                    overview.tag(0)
                    ForEach(PurchaseFeature.allCases) { feature in
                        detail(feature).tag(feature.page)
                    }
                    PurchaseComparison(width: width, scrollable: true)
                        .padding(.horizontal, inset)
                        .padding(.top, 2)
                        .tag(Self.comparePage)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: pageHeight)
            }
            pageControl
        }
        .frame(width: width)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                Color(red: 0.043, green: 0.055, blue: 0.114)
                if overviewVisible {
                    PurchasePixelSky()
                        .frame(height: compact ? 208 : 246)
                }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, background], startPoint: .top, endPoint: .bottom)
                    .frame(height: isComparing ? 20 : 42)
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            Button { action(.close) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .background(glass)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Bundle.localizedString(forKey: "iap_close"))
            if !overviewVisible {
                Button { show(0) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.caption.bold())
                        Text(Bundle.localizedString(forKey: "iap_overview"))
                    }
                    .foregroundStyle(Color(red: 0.55, green: 0.81, blue: 1))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            Spacer(minLength: 0)
            if !overviewVisible && width >= 370 && scale <= 1.1 {
                Text(Bundle.localizedString(forKey: isComparing ? "iap_compare_title" : "iap_main_title"))
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 0)
            }
            Button { action(.restore) } label: {
                Group {
                    if state.flow.isRestoring {
                        ProgressView().tint(.white)
                    } else {
                        Text(Bundle.localizedString(forKey: "iap_restore"))
                    }
                }
                .padding(.horizontal, 15)
                .frame(minHeight: 38)
                .background(glass)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(state.flow.isLoading)
        }
        .font(.subheadline.weight(.medium))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, inset - 3)
        .padding(.top, compact ? 2 : 8)
        .frame(minHeight: compact ? 52 : 64)
    }

    private var glass: some View {
        Capsule()
            .fill(.white.opacity(0.11))
            .overlay { Capsule().strokeBorder(.white.opacity(0.21)) }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Text(verbatim: "RetroGo")
                    Text(verbatim: "Pro")
                        .foregroundStyle(Color(red: 0.47, green: 0.81, blue: 1))
                }
                .font(.system(size: min(width * 0.091, 37), weight: .bold))
                .tracking(-1.25)
                .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Button { show(Self.comparePage) } label: {
                    HStack(spacing: 5) {
                        Text(Bundle.localizedString(forKey: "iap_compare"))
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color(red: 0.55, green: 0.81, blue: 1))
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            .frame(minHeight: mastHeight, alignment: .center)

            let columns = typeSize.isAccessibilitySize ? 1 : 2
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(PurchaseFeature.allCases) { feature in
                    chip(feature)
                }
            }
        }
        .padding(.horizontal, inset)
    }

    private func chip(_ feature: PurchaseFeature) -> some View {
        let narrow = width < 360
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return Button { show(feature.page) } label: {
            HStack(spacing: narrow ? 6 : 9) {
                Image(systemName: feature.icon.name)
                    .font(.system(size: narrow ? 15 : 17, weight: .semibold))
                    .frame(width: narrow ? 25 : 29, height: narrow ? 25 : 29)
                    .background(feature.icon.tint.gradient, in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
                Text(feature.text("label"))
                    .font(.system(size: (narrow ? 13 : 15) * scale, weight: .medium))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .minimumScaleFactor(0.82)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.66))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, narrow ? 7 : 10)
            .frame(minHeight: chipHeight)
            .background {
                shape.fill(Color(red: 0.07, green: 0.095, blue: 0.18).opacity(0.81))
                shape.fill(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.023)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.strokeBorder(.white.opacity(0.13))
            }
            .contentShape(shape)
        }
    }

    private func detail(_ feature: PurchaseFeature) -> some View {
        VStack(spacing: 0) {
            PurchaseFeatureArtwork(feature: feature)
                .environment(\.featureVisualIsPlaying, page == feature.page && state.isVisible)
                .environment(\.featureLanguageKey, Bundle.currentSimpleLanguageKey())
                .frame(height: compact ? 134 : 154)
                .clipped()
            VStack(spacing: 7) {
                Text(feature.text("title"))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(feature.text("body"))
                    .font(.subheadline)
                    .foregroundStyle(Color(red: 0.77, green: 0.79, blue: 0.85))
                    .lineSpacing(2)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, inset)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func show(_ target: Int) {
        Vibration.selection.vibrate()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { page = target }
    }

    private var pageControl: some View {
        HStack(spacing: 0) {
            ForEach(0...Self.comparePage, id: \.self) { index in
                let active = page == index
                Button { show(index) } label: {
                    Capsule()
                        .fill(active ? Color(red: 0.39, green: 0.74, blue: 1) : .gray.opacity(0.55))
                        .frame(width: active ? 16 : 6, height: 6)
                        .frame(width: 20, height: 42)
                        .contentShape(Rectangle())
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Bundle.localizedString(forKey: "iap_probenefits"))
        .accessibilityValue(pageAccessibilityValue)
        .accessibilityAdjustableAction { direction in
            let target = page + (direction == .increment ? 1 : -1)
            if (0...Self.comparePage).contains(target) { show(target) }
        }
    }

    private var pageAccessibilityValue: String {
        if isComparing { return Bundle.localizedString(forKey: "iap_compare_title") }
        return PurchaseFeature(rawValue: page - 1)?.text("label") ?? Bundle.localizedString(forKey: "iap_overview")
    }
}

private struct PurchaseComparison: View {
    let width: CGFloat
    let scrollable: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize {
                    row(Bundle.localizedString(forKey: "iap_compare_feature"),
                        Bundle.localizedString(forKey: "iap_compare_free"), "Pro")
                        .fontWeight(.semibold)
                }
                if scrollable {
                    ScrollView(.vertical) {
                        rows
                    }
                    .scrollIndicators(.visible)
                } else {
                    rows
                }
            }
            .font(width < 360 ? .caption : .footnote)
            .background(Color(red: 0.094, green: 0.118, blue: 0.188))
            .clipShape(.rect(cornerRadius: 17))
            Text(Bundle.localizedString(forKey: "iap_compare_note"))
                .font(.caption2)
                .foregroundStyle(Color(red: 0.77, green: 0.80, blue: 0.89))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(PurchaseFeature.allCases) { feature in
                Divider().overlay(.white.opacity(0.09))
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(feature.text("name")).bold()
                        Text(Bundle.localizedString(forKey: "iap_compare_free") + " · " + feature.text("free"))
                        Text("Pro · " + feature.text("pro")).foregroundStyle(.cyan)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                } else {
                    row(feature.text("name"), feature.text("free"), feature.text("pro"))
                }
            }
        }
    }

    private func row(_ name: String, _ free: String, _ pro: String) -> some View {
        HStack(spacing: 0) {
            Text(name)
                .padding(.leading, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(free)
                .foregroundStyle(Color(red: 0.73, green: 0.76, blue: 0.84))
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity)
            Text(pro)
                .fontWeight(.semibold)
                .foregroundStyle(Color(red: 0.66, green: 0.86, blue: 1))
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.blue.opacity(0.22))
        }
        .multilineTextAlignment(.center)
        .frame(minHeight: 34)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
