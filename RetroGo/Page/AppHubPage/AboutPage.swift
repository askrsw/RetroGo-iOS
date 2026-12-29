//
//  AboutPage.swift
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

struct AboutPage: View {
    enum Website: String {
        case privacy = "https://matrix4x4.com/retrogo/policy"
        case terms = "https://matrix4x4.com/retrogo/eula"
        case repository = "https://github.com/askrsw/RetroGo-iOS"
        case registration = "https://beian.miit.gov.cn"
    }

    enum Destination {
        case history, license, acknowledgments
        case website(Website)
    }

    let language: String
    let version: String
    let months: [VersionHistoryDocument.Month]
    let open: (Destination) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    private let paper = Color(uiColor: .secondarySystemGroupedBackground)
    private let link = Color(uiColor: .link)
    private let cardShape = RoundedRectangle(cornerRadius: 19, style: .continuous)

    var body: some View {
        GeometryReader { geometry in
            // Use the available column, including iPad Split View and resizable windows.
            let width = geometry.size.width
            let wide = width > 555
            let inset: CGFloat = wide ? 28 : (width < 370 ? 11 : 16)
            let column = max(0, min(width, 634) - 2 * inset)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    letter(width: column, wide: wide)
                    privacy
                    community
                    legal
                }
                .frame(width: column)
                .frame(maxWidth: .infinity)
                .padding(.top, wide ? 24 : 14)
                .padding(.bottom, 32)
            }
        }
        .buttonStyle(.plain)
        .environment(\.locale, Locale(identifier: language == "zh" ? "zh_Hans_CN" : "en_US"))
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private func letter(width: CGFloat, wide: Bool) -> some View {
        let height = width * (wide ? 81 : 94) / 232
        return VStack(spacing: 0) {
            // Keep the original pixel grid. On wide screens crop mostly sky, not the desk.
            Image(.aboutWindow)
                .resizable()
                .interpolation(.none)
                .frame(width: width, height: width * 94 / 232)
                .offset(y: wide ? height * 0.03 : 0)
                .frame(height: height, alignment: .bottom)
                .clipped()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 7) {
                Text(Bundle.localizedString(forKey: "about_greeting"))
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(Bundle.localizedString(forKey: "about_letter"))
                    .font(.callout)
                    .lineSpacing(4)
                HStack(spacing: 7) {
                    Image(.aboutPixelHeart)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 17, height: 14)
                        .accessibilityHidden(true)
                    Text(Bundle.localizedString(forKey: "about_signature"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
                .padding(.top, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, wide ? 24 : 18)
            .padding(.vertical, wide ? 20 : 16)

            Divider().padding(.horizontal, 16)
            row(.history, symbol: "clock.fill", color: .systemIndigo) {
                rowTitle(Bundle.localizedString(forKey: "appsetting_version_history"), value: version, showHistory: true)
            }
        }
        .background(paper)
        .clipShape(cardShape)
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle("about_privacy_heading")
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 11) {
                        icon("checkmark.shield", color: .systemMint)
                        Text(Bundle.localizedString(forKey: "about_no_ads"))
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(Bundle.localizedString(forKey: "about_local_data"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, typeSize.isAccessibilitySize ? 0 : 40)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .accessibilityElement(children: .combine)
                Divider().padding(.horizontal, 16)
                ViewThatFits(in: .horizontal) {
                    if !typeSize.isAccessibilitySize {
                        HStack(spacing: 0) {
                            policyButton(.privacy).fixedSize().frame(maxWidth: .infinity)
                            Divider().frame(height: 18)
                            policyButton(.terms).fixedSize().frame(maxWidth: .infinity)
                        }
                    }
                    VStack(spacing: 0) {
                        policyButton(.privacy)
                        policyButton(.terms)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
            }
            .background(paper, in: cardShape)
        }
    }

    private func policyButton(_ site: Website) -> some View {
        Button { open(.website(site)) } label: {
            HStack(spacing: 5) {
                Text(Bundle.localizedString(forKey: site == .privacy ? "iap_privacypolicy" : "about_terms"))
                    .fixedSize(horizontal: false, vertical: true)
                externalArrow
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(link)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(.isLink)
    }

    private var community: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle("about_community_heading")
            VStack(spacing: 0) {
                row(.website(.repository), symbol: "chevron.left.forwardslash.chevron.right",
                    color: colorScheme == .dark ? .darkGray : .label) {
                    rowDescription(title: "about_repository", subtitle: "askrsw/RetroGo-iOS")
                }
                Divider().padding(.leading, 56)
                row(.license, symbol: "doc.text", color: .systemGray) {
                    rowTitle(Bundle.localizedString(forKey: "about_license"), value: "GPLv3")
                }
                Divider().padding(.leading, 56)
                row(.acknowledgments, symbol: "heart.fill", color: .systemPink) {
                    rowDescription(title: "appsetting_acknowledgments", subtitle: Bundle.localizedString(forKey: "about_contributors"))
                }
            }
            .background(paper, in: cardShape)
            footnote("about_open_source")
        }
    }

    private var legal: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle("about_legal_heading")
            footnote("about_disclaimer")
            footnote("about_affiliation")
            VStack(spacing: 0) {
                Button { open(.website(.registration)) } label: {
                    HStack(spacing: 4) {
                        Text(verbatim: "鲁ICP备2023034487号-9A").underline()
                        externalArrow
                    }
                    .foregroundStyle(link)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(.isLink)
                Text(verbatim: "Copyright © 2026 haharsw. All Rights Reserved.")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 13)
            .frame(maxWidth: .infinity)
        }
    }

    private func sectionTitle(_ key: String) -> some View {
        Text(Bundle.localizedString(forKey: key))
            .font(.headline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func footnote(_ key: String) -> some View {
        Text(Bundle.localizedString(forKey: key))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    private var externalArrow: some View {
        Image(systemName: "arrow.up.right")
            .font(.caption.weight(.semibold))
            .accessibilityHidden(true)
    }

    private func icon(_ symbol: String, color: UIColor) -> some View {
        Image(uiImage: IconRender.shared.settingsIcon(symbol: symbol, background: color,
                                                     size: CGSize(width: 29, height: 29)))
            .accessibilityHidden(true)
    }

    private func row<Label: View>(_ destination: Destination, symbol: String, color: UIColor,
                                  @ViewBuilder label: () -> Label) -> some View {
        Button { open(destination) } label: {
            HStack(spacing: 12) {
                icon(symbol, color: color)
                label().frame(maxWidth: .infinity, alignment: .leading)
                if case .website = destination {
                    externalArrow.foregroundStyle(.secondary)
                } else {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.bold())
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 15)
            .frame(minHeight: 53)
            .contentShape(Rectangle())
        }
    }

    private func rowDescription(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Bundle.localizedString(forKey: title)).font(.body)
            Text(verbatim: subtitle).font(.footnote).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func rowTitle(_ title: String, value: String, showHistory: Bool = false) -> some View {
        let detail = Text(verbatim: value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        return ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                if showHistory, !months.isEmpty {
                    HStack(spacing: 12) {
                        Text(verbatim: title).fixedSize()
                        Spacer(minLength: 0)
                        VersionHistoryPixels(months: months, compact: true)
                        detail.fixedSize()
                    }
                }
                HStack(spacing: 8) {
                    Text(verbatim: title).fixedSize()
                    Spacer(minLength: 0)
                    detail.fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                detail
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
