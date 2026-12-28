//
//  RetroGoFeatureDetailViewController.swift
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

import UIKit
import SwiftUI
import ObjcHelper

/// Detail guide page for a single RetroGo feature card.
final class RetroGoFeatureDetailViewController: UIViewController {
    private let feature: RetroGoFeatureItem
    private var hostingController: UIHostingController<RetroGoFeatureDetailBodyView>?

    init(feature: RetroGoFeatureItem) {
        self.feature = feature
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        AnalyticsService.shared.use(.featureDetail, detail: .feature(feature))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        applyNavigationTitle()

        let host = UIHostingController(rootView: makeBody())
        host.view.backgroundColor = .systemBackground
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        hostingController = host

        NotificationCenter.default.addObserver(self, selector: #selector(languageDidChange), name: .languageChanged, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        languageDidChange()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func applyNavigationTitle() {
        let title = feature.localizedShortTitle
        navigationItem.title = title
        let titleIcon = IconRender.shared.settingsIcon(
            symbol: feature.iconSymbol,
            background: feature.accentColor,
            size: CGSize(width: 22, height: 22)
        )
        navigationItem.titleView = Self.makeIconTitleView(title, icon: titleIcon)
    }

    @objc private func languageDidChange() {
        applyNavigationTitle()
        hostingController?.rootView = makeBody()
    }

    private func makeBody() -> RetroGoFeatureDetailBodyView {
        RetroGoFeatureDetailBodyView(item: feature, languageKey: Bundle.currentSimpleLanguageKey(),
            openSampleLibrary: { [weak self] in
                (self?.tabBarController as? RetroGoTabBarController)?.openSampleLibrary()
            }, openNetwork: { [weak self] in
                (self?.tabBarController as? RetroGoTabBarController)?.openNetworkLibrary()
            }, openHelp: { [weak self] in self?.openSMBHelp() })
    }
}

struct RetroGoFeatureGuideImage: Identifiable {
    let id: Int
    let image: UIImage
    let caption: String?
    let guideStep: Int?
}

private struct RetroGoFeatureDetailBodyView: View {
    let item: RetroGoFeatureItem
    let languageKey: String
    let openSampleLibrary: () -> Void
    let openNetwork: () -> Void
    let openHelp: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPlaying: Bool = true
    @State private var previewingIndex: Int?

    private typealias ResolvedExample = RetroGoFeatureGuideImage

    private var resolvedExamples: [ResolvedExample] {
        item.resolvedExamples.enumerated().compactMap { index, example in
            guard let name = example.localizedImageName(for: languageKey),
                  let image = UIImage(named: name) else {
                return nil
            }
            return ResolvedExample(
                id: index,
                image: image,
                caption: example.localizedCaption(for: languageKey),
                guideStep: example.guideStep
            )
        }
    }

    var body: some View {
        let examples = resolvedExamples
        GeometryReader { proxy in
            let viewportWidth = proxy.size.width
            let maxContentWidth: CGFloat = 740
            let horizontalPadding: CGFloat = 20
            let columnWidth = min(viewportWidth, maxContentWidth)
            let innerWidth = max(240, columnWidth - horizontalPadding * 2)
            let isWideLayout = columnWidth >= 560
            let heroHeight = min(320, max(220, innerWidth * 0.44))

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Hero SwiftUI visual with global play/pause button at bottom-left
                    ZStack(alignment: .bottomLeading) {
                        RetroGoFeatureVisualView(item: item, style: .detail)
                            .environment(\.featureVisualIsPlaying, isPlaying && previewingIndex == nil)
                            .environment(\.featureLanguageKey, languageKey)

                        Button {
                            Vibration.selection.vibrate()
                            isPlaying.toggle()
                        } label: {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(
                                    Circle()
                                        .stroke(Color.white.opacity(0.25), lineWidth: 0.8)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Bundle.localizedString(forKey: isPlaying ? "gamepage_toolbar_pause" : "gamepage_toolbar_resume"))
                        .padding(12)
                        .opacity(["library_style", "remote_library"].contains(item.id) && reduceMotion ? 0 : 1)
                    }
                    .frame(height: heroHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .padding(.horizontal, horizontalPadding)

                    // Value proposition (flat layout)
                    VStack(alignment: .leading, spacing: 10) {
                        if let eyebrow = item.localizedEyebrow {
                            Text(eyebrow)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(uiColor: item.accentColor))
                        }

                        Text(item.localizedDetailHeadline)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.primary)

                        Text(item.localizedDetailSummary)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .lineSpacing(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, horizontalPadding)

                    if item.id == "remote_library" {
                        RemoteLibraryGuide(item: item, examples: examples, width: innerWidth,
                                           showTapHint: isPlaying && !reduceMotion && previewingIndex == nil,
                                           openNetwork: openNetwork, openHelp: openHelp,
                                           onPreview: { previewingIndex = $0 })
                            .padding(.horizontal, horizontalPadding)
                    } else if item.id == "library_style" {
                        LibraryStyleGuideView(
                            item: item,
                            languageKey: languageKey,
                            examples: examples,
                            width: innerWidth,
                            onOpenSample: openSampleLibrary,
                            onPreview: { previewingIndex = $0 }
                        )
                        .padding(.horizontal, horizontalPadding)
                    } else {
                        // Real-world screenshot examples gallery (optional)
                        if !examples.isEmpty {
                            Divider()
                                .padding(.horizontal, horizontalPadding)

                            RetroGoFeatureExamplesSection(
                                examples: examples,
                                customHeight: item.exampleHeight.map { CGFloat($0) },
                                innerWidth: innerWidth,
                                horizontalPadding: horizontalPadding,
                                isWideLayout: isWideLayout,
                                onSelect: { index in
                                    Vibration.selection.vibrate()
                                    previewingIndex = index
                                }
                            )
                        }

                        // How-to steps (flat layout)
                        let steps = item.localizedSteps
                        if !steps.isEmpty {
                            Divider()
                                .padding(.horizontal, horizontalPadding)

                            VStack(alignment: .leading, spacing: 16) {
                                Text(Bundle.localizedString(forKey: "features_detail_how_to_enable"))
                                    .font(.headline)
                                    .foregroundStyle(.primary)

                                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                                    HStack(alignment: .top, spacing: 12) {
                                        Text("\(index + 1)")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 24, height: 24)
                                            .background(Circle().fill(Color(uiColor: .mainColor)))

                                        Text(step)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                            .lineSpacing(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, horizontalPadding)
                        }
                    }

                    // Tips (optional, flat bullet list)
                    let tips = item.localizedTips(for: languageKey)
                    if !tips.isEmpty {
                        Divider()
                            .padding(.horizontal, horizontalPadding)

                        VStack(alignment: .leading, spacing: 14) {
                            Text(Bundle.localizedString(forKey: "features_detail_tips"))
                                .font(.headline)
                                .foregroundStyle(.primary)

                            ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                                HStack(alignment: .top, spacing: 10) {
                                    Circle()
                                        .fill(Color(uiColor: item.accentColor))
                                        .frame(width: 6, height: 6)
                                        .padding(.top, 7)

                                    Text(tip)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineSpacing(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, horizontalPadding)
                    }

                    // Note / entitlement callout (optional)
                    if item.id != "library_style", let note = item.localizedNote(for: languageKey) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "info.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Color(uiColor: item.accentColor))
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(Bundle.localizedString(forKey: "features_detail_note"))
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.primary)

                                Text(note)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemBackground))
                        )
                        .padding(.horizontal, horizontalPadding)
                    }
                }
                .frame(maxWidth: maxContentWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .padding(.bottom, 44)
            }
            .background(Color(uiColor: .systemBackground))
        }
        .fullScreenCover(isPresented: Binding(
            get: { previewingIndex != nil },
            set: { if !$0 { previewingIndex = nil } }
        )) {
            if let startIndex = previewingIndex, !examples.isEmpty {
                RetroGoFeatureExampleLightboxView(
                    examples: examples,
                    initialIndex: startIndex,
                    onDismiss: { previewingIndex = nil }
                )
            }
        }
    }

    private struct RetroGoFeatureExamplesSection: View {
        let examples: [ResolvedExample]
        let customHeight: CGFloat?
        let innerWidth: CGFloat
        let horizontalPadding: CGFloat
        let isWideLayout: Bool
        let onSelect: (Int) -> Void
        @State private var scrolledID: Int?

        private var activeIndex: Int {
            scrolledID ?? 0
        }

        private var isTallCards: Bool {
            (customHeight ?? 0) >= 300
        }

        private var cardWidth: CGFloat {
            if examples.count == 1 {
                if isWideLayout {
                    return min(innerWidth, isTallCards ? 360 : 480)
                }
                return innerWidth
            }
            if isTallCards {
                // Portrait-style UI cards look best with a tighter width so there is minimal side padding.
                return isWideLayout ? min(260, max(220, (innerWidth - 36) / 2)) : min(268, max(220, innerWidth - 52))
            }
            if isWideLayout {
                if examples.count == 2 {
                    return max(240, (innerWidth - 12) / 2)
                }
                // Show ~2 cards side by side while peeking the next card on wide screens.
                return min(380, max(280, (innerWidth - 36) / 2))
            }
            return max(240, innerWidth - 16)
        }

        private var stageHeight: CGFloat {
            if let customHeight, customHeight > 0 {
                return customHeight
            }
            if examples.count == 1 {
                return isWideLayout ? min(300, max(230, cardWidth * 0.62)) : 230
            }
            return isWideLayout ? 230 : 210
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Bundle.localizedString(forKey: "features_detail_examples"))
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Spacer()

                    if examples.count > 1 {
                        Text("\(activeIndex + 1) / \(examples.count)")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, horizontalPadding)

                if examples.count == 1, let single = examples.first {
                    Button {
                        onSelect(0)
                    } label: {
                        VStack(alignment: .center, spacing: 10) {
                            ZStack {
                                Color.black
                                Image(uiImage: single.image)
                                    .resizable()
                                    .scaledToFit()
                                    .padding(12)
                            }
                            .frame(height: stageHeight)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                            )

                            if let caption = single.caption {
                                Text(caption)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }
                        }
                        .frame(width: cardWidth)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, horizontalPadding)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(examples.enumerated()), id: \.element.id) { index, example in
                                Button {
                                    onSelect(index)
                                } label: {
                                    VStack(alignment: .leading, spacing: 10) {
                                        ZStack {
                                            Color.black
                                            Image(uiImage: example.image)
                                                .resizable()
                                                .scaledToFit()
                                                .padding(12)
                                        }
                                        .frame(height: stageHeight)
                                        .frame(maxWidth: .infinity)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                                        )

                                        if let caption = example.caption {
                                            Text(caption)
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                                .multilineTextAlignment(.leading)
                                                .lineSpacing(3)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .frame(width: cardWidth, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .id(index)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, horizontalPadding, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $scrolledID)
                }
            }
        }
    }

    private struct RetroGoFeatureExampleLightboxView: View {
        let examples: [ResolvedExample]
        @State private var currentIndex: Int
        let onDismiss: () -> Void

        init(examples: [ResolvedExample], initialIndex: Int, onDismiss: @escaping () -> Void) {
            self.examples = examples
            self._currentIndex = State(initialValue: initialIndex)
            self.onDismiss = onDismiss
        }

        var body: some View {
            ZStack {
                Color.black.ignoresSafeArea()

                TabView(selection: $currentIndex) {
                    ForEach(Array(examples.enumerated()), id: \.element.id) { index, example in
                        ZoomableExampleImage(image: example.image)
                            // Leave the screenshot's own top controls and bottom tab bar unobstructed.
                            .padding(.top, example.guideStep == nil ? 0 : 52)
                            .padding(.bottom, example.guideStep == nil ? 0 : 108)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: examples.count > 1 ? .automatic : .never))

                VStack {
                    HStack {
                        if examples.count > 1 {
                            Text("\(currentIndex + 1) / \(examples.count)")
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }

                        Spacer()

                        Button {
                            Vibration.selection.vibrate()
                            onDismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                    Spacer()

                    if examples.indices.contains(currentIndex), let caption = examples[currentIndex].caption {
                        Text(caption)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)
                            .padding(.horizontal, 24)
                            .padding(.bottom, examples.count > 1 ? 44 : 24)
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    private struct ZoomableExampleImage: View {
        let image: UIImage
        @State private var scale: CGFloat = 1.0
        @State private var lastScale: CGFloat = 1.0

        var body: some View {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .padding(.horizontal, 16)
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in
                            scale = min(max(lastScale * value.magnification, 1.0), 4.0)
                        }
                        .onEnded { _ in
                            lastScale = scale
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        if scale > 1.05 {
                            scale = 1.0
                            lastScale = 1.0
                        } else {
                            scale = 2.0
                            lastScale = 2.0
                        }
                    }
                }
        }
    }
}
