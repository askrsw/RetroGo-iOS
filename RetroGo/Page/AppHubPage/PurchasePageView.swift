//
//  PurchasePageView.swift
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

struct PurchasePageView: View {
    let state: PurchasePageState
    let action: (PurchasePageAction) -> Void
    @State private var page: Int
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    init(state: PurchasePageState, origin: AnalyticsEvent.Origin, action: @escaping (PurchasePageAction) -> Void) {
        self.state = state
        self.action = action
        _page = State(initialValue: PurchaseFeature.initialPage(for: origin))
    }

    private var background: Color {
        scheme == .dark ? Color(red: 0.035, green: 0.035, blue: 0.043) : Color(uiColor: .systemGroupedBackground)
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let split = size.width >= 620 && size.width > size.height && !typeSize.isAccessibilitySize
            let compact = size.height < (split ? 390 : 735)
            let width = min(split ? size.width / 2 : size.width, 560)
            Group {
                if split {
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView { hero(width: width, compact: compact) }
                        ScrollView { purchaseSection(compact: compact).padding(.top, 10) }
                    }
                    .frame(width: width * 2)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            hero(width: width, compact: compact)
                            purchaseSection(compact: compact)
                        }
                        .frame(width: width)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollIndicators(.hidden)
        }
        .background(background.ignoresSafeArea())
        .tint(Color(uiColor: .mainColor))
    }

    private func hero(width: CGFloat, compact: Bool) -> some View {
        PurchaseHeroView(state: state, width: width, compact: compact, background: background,
                         action: action, page: $page)
    }

    private func purchaseSection(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if let entitlement = state.entitlement {
                PurchaseStatusView(entitlement: entitlement, compact: compact)
            } else {
                PurchasePlansView(state: state, compact: compact, action: action)
            }
            legal
        }
        .padding(.horizontal, compact ? 16 : 20)
        .padding(.top, compact ? 3 : 10)
        .padding(.bottom, 8)
    }

    private var legal: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 19) { legalLinks }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 0) { legalLinks }
            }
            if state.entitlement == nil {
                Text(Bundle.localizedString(forKey: "iap_foottiptext"))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            link("iap_foottipcontact", .contact)
        }
        .multilineTextAlignment(.center)
        .font(.caption)
        .padding(.top, state.entitlement == nil ? 0 : 6)
    }

    @ViewBuilder
    private var legalLinks: some View {
        link("iap_privacypolicy", .privacy)
        link("iap_termsofuse", .terms)
        link("iap_foottipmanage", .manage)
    }

    private func link(_ key: String, _ target: PurchasePageAction) -> some View {
        Button { action(target) } label: {
            Text(Bundle.localizedString(forKey: key))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }
}

private struct PurchasePlansView: View {
    let state: PurchasePageState
    let compact: Bool
    let action: (PurchasePageAction) -> Void

    var body: some View {
        VStack(spacing: compact ? 7 : 9) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                    Spacer(minLength: 0)
                    subtitle
                }
                VStack(alignment: .leading, spacing: 4) { title; subtitle }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, compact ? 0 : 4)

            if let error = state.loadError {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(Bundle.localizedString(forKey: "iap_retry")) { action(.retry) }
                    .buttonStyle(.bordered)
            } else if state.plans.kinds.isEmpty {
                loading
            } else {
                ForEach(state.plans.kinds, id: \.self) { kind in
                    if let product = state.products[kind] {
                        Button { action(.select(kind)) } label: {
                            PurchasePlanRow(product: product,
                                            selected: state.plans.selectedKind == kind,
                                            compact: compact,
                                            saving: saving(for: product),
                                            countdown: kind == .proLifetimeWelcome ? state.countdown : nil)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(state.plans.selectedKind == kind ? .isSelected : [])
                        .disabled(state.flow.isLoading)
                    }
                }
                if let info = state.selectedInfo {
                    buyButton(info)
                        .padding(.top, compact ? 5 : 9)
                    Text(info.billingDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var title: some View {
        Text(Bundle.localizedString(forKey: "iap_chooseplan"))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private var subtitle: some View {
        Text(Bundle.localizedString(forKey: "iap_same_benefits"))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var loading: some View {
        VStack(spacing: 10) {
            ForEach(0..<3) { _ in
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.secondary.opacity(0.12))
                    .frame(height: compact ? 54 : 60)
                    .accessibilityHidden(true)
            }
            ProgressView(Bundle.localizedString(forKey: "iap_loading_products"))
                .font(.footnote)
                .padding(.vertical, 10)
        }
    }

    private func buyButton(_ product: AppStoreProductInfo) -> some View {
        Button { action(.buy(product.kind)) } label: {
            HStack {
                if state.flow.isPurchasing {
                    ProgressView().tint(.white)
                }
                Text(product.buttonTitle)
                    .font(.body.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: compact ? 48 : 52)
            .foregroundStyle(.white)
            .background(Color(red: 0.03, green: 0.455, blue: 0.925), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(state.flow.isLoading)
    }

    private func saving(for product: AppStoreProductInfo) -> String? {
        func percentOff(_ full: Decimal) -> Int? {
            guard full > product.price, full > 0 else { return nil }
            let percent = NSDecimalNumber(decimal: (full - product.price) / full * 100).doubleValue
            let rounded = Int(percent.rounded())
            return rounded > 0 ? rounded : nil
        }
        switch product.kind {
        case .proYearly:
            guard let monthly = state.products[.proMonthly],
                  let saving = percentOff(monthly.price * 12) else { return nil }
            return String(format: Bundle.localizedString(forKey: "iap_yearly_saving_format"), saving)
        case .proLifetimeWelcome:
            guard let full = state.products[.proLifetime],
                  let saving = percentOff(full.price) else { return nil }
            return String(format: Bundle.localizedString(forKey: "iap_welcome_offer_saving_format"),
                          full.displayPrice, saving)
        default: return nil
        }
    }
}

private struct PurchasePlanRow: View {
    let product: AppStoreProductInfo
    let selected: Bool
    let compact: Bool
    let saving: String?
    let countdown: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        HStack(spacing: compact ? 9 : 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .symbolRenderingMode(.palette)
                .foregroundStyle(selected ? Color.white : Color.secondary.opacity(0.72), Color.blue)
                .font(.system(size: 22, weight: .medium))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        name.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        price.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        name
                        price
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let countdown {
                    Label(String(format: Bundle.localizedString(forKey: "iap_welcome_offer_countdown_format"), countdown),
                          systemImage: "timer")
                        .labelStyle(.titleAndIcon)
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(scheme == .dark ? Color.orange : Color(red: 0.67, green: 0.29, blue: 0.01))
                }
            }
        }
        .padding(.horizontal, compact ? 12 : 15)
        .padding(.vertical, compact ? 7 : 9)
        .frame(maxWidth: .infinity, minHeight: compact ? 54 : 60)
        .background {
            shape.fill(selected ? Color.blue.opacity(0.14) : Color(uiColor: .secondarySystemGroupedBackground))
            shape.strokeBorder(selected ? Color(uiColor: .mainColor) : Color.primary.opacity(0.10),
                               lineWidth: selected ? 1.7 : 1)
        }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(product.planName).font(.callout.weight(.semibold))
            if let saving {
                Text(saving).font(.caption.weight(.medium)).foregroundStyle(Color(uiColor: .link))
            }
        }
    }

    private var price: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(product.displayPrice).font(.title3.bold()).monospacedDigit()
            Text(product.priceSuffix).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private extension AppStoreProductInfo {
    var planName: String {
        switch kind {
        case .proMonthly: Bundle.localizedString(forKey: "iap_monthly")
        case .proYearly: Bundle.localizedString(forKey: "iap_yearly")
        case .proLifetime, .proLifetimeWelcome: Bundle.localizedString(forKey: "iap_lifetime")
        }
    }

    var period: String {
        Bundle.localizedString(forKey: kind == .proMonthly ? "month" : "year")
    }

    var priceSuffix: String {
        kind.isLifetime ? Bundle.localizedString(forKey: "iap_lifetime_tip") : "/ \(period)"
    }

    var trial: String? {
        hasFreeTrial && isEligibleForIntroOffer ? freeTrialDisplayText : nil
    }

    var buttonTitle: String {
        if let trial { return Bundle.localizedString(forKey: "start") + " " + trial }
        if kind.isLifetime { return Bundle.localizedString(forKey: "iap_unlock_lifetime") + " · " + displayPrice }
        return Bundle.localizedString(forKey: "iap_subscribe_now") + " · \(displayPrice) \(priceSuffix)"
    }

    var billingDescription: String {
        if trial != nil {
            return String(format: Bundle.localizedString(forKey: "iap_trial_renewal_format"), displayPrice, period)
        }
        switch kind {
        case .proMonthly: return Bundle.localizedString(forKey: "iap_monthly_desc")
        case .proYearly: return Bundle.localizedString(forKey: "iap_yearly_desc")
        case .proLifetime: return Bundle.localizedString(forKey: "iap_lifetime_desc")
        case .proLifetimeWelcome: return Bundle.localizedString(forKey: "iap_welcome_offer_desc")
        }
    }
}

private struct PurchaseStatusView: View {
    let entitlement: AppStoreProEntitlementInfo
    let compact: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let trial = entitlement.isInFreeTrial
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let accent = Color(uiColor: .mainColor)
        VStack(spacing: compact ? 10 : 12) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [accent.opacity(scheme == .dark ? 0.30 : 0.18), accent.opacity(0.03)],
                            center: .center,
                            startRadius: 4,
                            endRadius: 30
                        )
                    )
                    .frame(width: 56, height: 56)
                Circle()
                    .strokeBorder(accent.opacity(scheme == .dark ? 0.45 : 0.25), lineWidth: 1)
                    .frame(width: 56, height: 56)
                Image(systemName: entitlement.isLifetime ? "crown.fill" : "checkmark.seal.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 0.48, green: 0.78, blue: 1.0), accent],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            .accessibilityHidden(true)

            VStack(spacing: 5) {
                Text(Bundle.localizedString(forKey: trial ? "iap_retrogo_pro_is_trial" : "iap_retrogo_pro_is_active"))
                    .font(.title3.bold())
                Text(Bundle.localizedString(forKey: trial ? "iap_retrogo_pro_trial_thanks" : "iap_retrogo_pro_purchase_thanks"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Text(detail)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary.opacity(0.86))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.06), in: Capsule())
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .padding(.vertical, compact ? 18 : 22)
        .frame(maxWidth: .infinity)
        .background {
            shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
            shape.fill(
                LinearGradient(
                    colors: [
                        accent.opacity(scheme == .dark ? 0.18 : 0.09),
                        Color.purple.opacity(scheme == .dark ? 0.08 : 0.03),
                        .clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            shape.strokeBorder(
                LinearGradient(
                    colors: [accent.opacity(scheme == .dark ? 0.62 : 0.42), Color.primary.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.2
            )
        }
    }

    private var detail: String {
        guard !entitlement.isLifetime, let date = entitlement.expirationDate else { return entitlement.displayName }
        let key = entitlement.isInFreeTrial ? "iap_retrogo_trial_ends_formatter" : "iap_retrogo_active_until_formatter"
        let locale = Locale(identifier: Bundle.currentLanguage())
        let formatted = date.formatted(.dateTime.year().month().day().locale(locale))
        return String(format: Bundle.localizedString(forKey: key), entitlement.displayName, formatted)
    }
}
