//
//  AppStorePurchaseViewController.swift
//  RetroGo
//
//  Created by haharsw on 2026/5/10.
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
import Observation
import SafariServices
import ObjcHelper

/// Only the lifetime product being offered may appear in the list or be selected.
struct PurchasePlanSelection {
    private(set) var kinds: [AppStoreProductKind] = []
    private(set) var selectedKind: AppStoreProductKind?
    private var userPickedPlan = false

    mutating func update(available: Set<AppStoreProductKind>, welcomeActive: Bool) {
        let welcome = welcomeActive && available.contains(.proLifetimeWelcome)
        let order: [AppStoreProductKind] = welcome
            ? [.proLifetimeWelcome, .proYearly, .proMonthly]
            : [.proYearly, .proMonthly, .proLifetime]
        kinds = order.filter(available.contains)

        if welcome && !userPickedPlan {
            selectedKind = .proLifetimeWelcome
        } else if let selectedKind, kinds.contains(selectedKind) {
            return
        } else if let lifetime = kinds.first(where: \.isLifetime) {
            selectedKind = lifetime
            userPickedPlan = false
        } else {
            selectedKind = kinds.first
            userPickedPlan = false
        }
    }

    mutating func select(_ kind: AppStoreProductKind) {
        guard kinds.contains(kind) else { return }
        selectedKind = kind
        userPickedPlan = true
    }
}

@MainActor @Observable
final class PurchasePageState {
    var plans = PurchasePlanSelection()
    var products: [AppStoreProductKind: AppStoreProductInfo] = [:]
    var entitlement: AppStoreProEntitlementInfo?
    var flow: AppStorePurchaseFlowState = .idle
    var countdown: String?
    var loadError: String?
    var isVisible = false

    var selectedInfo: AppStoreProductInfo? {
        plans.selectedKind.flatMap { products[$0] }
    }
}

enum PurchasePageAction: Equatable {
    case close, restore, retry, privacy, terms, manage, contact
    case select(AppStoreProductKind)
    case buy(AppStoreProductKind)
}

final class AppStorePurchaseViewController: UIViewController {
    private var gamePauseLease: GamePauseCoordinator.Lease?
    private let origin: AnalyticsEvent.Origin
    private var recordedView = false
    private let state = PurchasePageState()
    private let purchaseManager = AppStorePurchaseManager.shared
    private var refreshTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?

    init(origin: AnalyticsEvent.Origin = .other) {
        self.origin = origin
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        refreshTask?.cancel()
        countdownTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        gamePauseLease = acquireGamePause(reason: "purchase")
        attachGamePauseLeaseToPresentation(gamePauseLease)

        // Both entry points present a dedicated navigation controller. Keep the
        // sheet controls inside the artwork without changing global bar appearance.
        navigationController?.setNavigationBarHidden(true, animated: false)
        view.backgroundColor = .systemBackground
        let page = PurchasePageView(state: state, origin: origin) { [weak self] action in
            self?.handle(action)
        }
        let host = UIHostingController(rootView: page)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        NotificationCenter.default.addObserver(self, selector: #selector(reloadState),
                                               name: .appStorePurchaseStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadState),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        purchaseManager.ensureBootstrapped()
        reloadState()
        refreshProducts()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        state.isVisible = true
        if !recordedView {
            recordedView = true
            record(.view)
        }
        attachGamePauseLeaseToPresentation(gamePauseLease)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        state.isVisible = false
        if isClosingOrBeingDismissedFromGamePauseContext() {
            if recordedView {
                record(.dismiss)
                recordedView = false
            }
            refreshTask?.cancel()
            countdownTask?.cancel()
            NotificationCenter.default.removeObserver(self)
            gamePauseLease?.release()
            gamePauseLease = nil
        }
    }

    // MARK: - StoreKit state

    @objc private func reloadState() {
        state.entitlement = purchaseManager.activeProEntitlement
        state.flow = purchaseManager.flowState
        state.products = Dictionary(uniqueKeysWithValues: purchaseManager.productInfos().map { ($0.kind, $0) })
        // Only start the one-time window when a non-Pro customer can see its product.
        if state.entitlement == nil, state.products[.proLifetimeWelcome] != nil {
            AppStoreWelcomeOffer.startIfNeeded()
        }
        let remaining = state.entitlement == nil && state.products[.proLifetimeWelcome] != nil
            ? AppStoreWelcomeOffer.remaining : nil
        state.plans.update(available: Set(state.products.keys), welcomeActive: remaining != nil)
        updateCountdown(remaining)
        state.loadError = nil
        if state.plans.kinds.isEmpty && state.entitlement == nil {
            switch purchaseManager.bootstrapState {
            case .idle, .loading: break
            case .failed(let message):
                state.loadError = String(format: Bundle.localizedString(forKey: "iap_failed_load_products"), message)
            case .ready:
                state.loadError = Bundle.localizedString(forKey: "iap_no_subscription_products")
            }
        }
    }

    private func updateCountdown(_ remaining: TimeInterval?) {
        guard let remaining else {
            countdownTask?.cancel()
            countdownTask = nil
            state.countdown = nil
            return
        }
        state.countdown = AppStoreWelcomeOffer.formattedRemaining(remaining)
        guard countdownTask == nil else { return }
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                guard let remaining = AppStoreWelcomeOffer.remaining else {
                    self.reloadState()
                    return
                }
                self.state.countdown = AppStoreWelcomeOffer.formattedRemaining(remaining)
            }
        }
    }

    private func refreshProducts() {
        refreshTask?.cancel()
        let manager = purchaseManager
        refreshTask = Task { [weak self] in
            await manager.refreshEntitlements()
            guard !Task.isCancelled else { return }
            do {
                try await manager.loadProducts()
                await manager.refreshEntitlements()
            } catch {
                guard !Task.isCancelled else { return }
                AppToastManager.shared.toast(error.localizedDescription, context: .ui, level: .warning)
            }
            guard !Task.isCancelled else { return }
            self?.reloadState()
        }
    }

    private func record(_ action: AnalyticsEvent.Action) {
        let info = state.selectedInfo
        AnalyticsService.shared.paywall(action, origin: origin, kind: state.plans.selectedKind,
                                        trial: info?.hasFreeTrial == true && info?.isEligibleForIntroOffer == true)
    }

    // MARK: - Actions

    private func handle(_ action: PurchasePageAction) {
        Vibration.selection.vibrate()
        switch action {
        case .close:
            if let navigationController, navigationController.viewControllers.count > 1 {
                navigationController.popViewController(animated: true)
            } else {
                dismiss(animated: true)
            }
        case .restore:
            restoreAction()
        case .retry:
            state.loadError = nil
            refreshProducts()
        case .select(let kind):
            guard !purchaseManager.flowState.isLoading, state.plans.kinds.contains(kind) else { return }
            state.plans.select(kind)
            record(.selectPlan)
        case .buy(let kind):
            subscribeAction(kind)
        case .privacy, .terms:
            let path = action == .privacy ? "policy" : "eula"
            if let url = URL(string: "https://matrix4x4.com/retrogo/\(path)") {
                present(SFSafariViewController(url: url), animated: true)
            }
        case .manage:
            if let url = URL(string: "itms-apps://apps.apple.com/account/subscriptions") {
                UIApplication.shared.open(url)
            }
        case .contact:
            if let url = URL(string: "mailto:askrsw@163.com?subject=RetroGo%20Feedback") {
                UIApplication.shared.open(url)
            }
        }
    }

    private func restoreAction() {
        guard !purchaseManager.flowState.isLoading else { return }

        if purchaseManager.activeProEntitlement != nil {
            let alert = UIAlertController(
                title: Bundle.localizedString(forKey: "iap_retrogo_pro_is_active"),
                message: Bundle.localizedString(forKey: "iap_retrogo_pro_active_alert_text"),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: Bundle.localizedString(forKey: "ok"), style: .default))
            present(alert, animated: true)
            return
        }

        Task { @MainActor in
            do {
                try await purchaseManager.restorePurchases(origin: origin)
                AppToastManager.shared.toast(Bundle.localizedString(forKey: "iap_purchases_restored"), context: .ui, level: .success)
            } catch {
                AppToastManager.shared.toast(error.localizedDescription, context: .ui, level: .warning)
            }
            reloadState()
        }
    }

    private func subscribeAction(_ selectedKind: AppStoreProductKind) {
        guard !purchaseManager.flowState.isLoading, selectedKind == state.selectedInfo?.kind else { return }
        if purchaseManager.isPurchased(selectedKind) {
            AppToastManager.shared.toast(Bundle.localizedString(forKey: "iap_plan_already_unlocked"), context: .ui, level: .info)
            return
        }
        Task { @MainActor in
            // The offer may have expired between the last tick and this tap.
            // Show the new price first. Never substitute a different product here.
            guard state.selectedInfo?.kind == selectedKind,
                  selectedKind != .proLifetimeWelcome || AppStoreWelcomeOffer.isActive else {
                reloadState()
                return
            }
            do {
                let result = try await purchaseManager.purchase(selectedKind, origin: origin)
                switch result {
                case .success:
                    AppToastManager.shared.toast(Bundle.localizedString(forKey: "iap_purchase_successful"), context: .ui, level: .success)
                case .pending:
                    AppToastManager.shared.toast(Bundle.localizedString(forKey: "iap_purchase_pending_approval"), context: .ui, level: .info)
                case .userCancelled:
                    AppToastManager.shared.toast(Bundle.localizedString(forKey: "iap_purchase_cancelled"), context: .ui, level: .warning)
                }
            } catch {
                AppToastManager.shared.toast(error.localizedDescription, context: .ui, level: .error)
            }
            reloadState()
        }
    }
}
