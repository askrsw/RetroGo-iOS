//
//  AppStorePurchaseManager.swift
//  RetroGo
//
//  Created by haharsw on 2026/5/8.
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

import Combine
import StoreKit
import Foundation
import ObjcHelper
import os

enum IAPProductID {
    static let monthly: String = {
        guard let dict = inAppPurchaseDict else { return "" }
        return dict["ProMonthly"] ?? ""
    }()

    static let yearly: String = {
        guard let dict = inAppPurchaseDict else { return "" }
        return dict["ProYearly"] ?? ""
    }()

    static let lifetime: String = {
        guard let dict = inAppPurchaseDict else { return "" }
        return dict["ProLifetime"] ?? ""
    }()

    /// Welcome-offer price of the lifetime unlock; same entitlement as `lifetime`.
    static let lifetimeWelcome: String = {
        guard let dict = inAppPurchaseDict else { return "" }
        return dict["ProLifetimeWelcome"] ?? ""
    }()

    private static let inAppPurchaseDict = Bundle.main.object(forInfoDictionaryKey: "InAppPurchase") as? Dictionary<String, String>
}

enum AppStoreProductKind: CaseIterable {
    case proMonthly
    case proYearly
    case proLifetime
    case proLifetimeWelcome

    var productID: String {
        switch self {
        case .proMonthly:  return IAPProductID.monthly
        case .proYearly:   return IAPProductID.yearly
        case .proLifetime: return IAPProductID.lifetime
        case .proLifetimeWelcome: return IAPProductID.lifetimeWelcome
        }
    }

    init?(productID: String) {
        guard !productID.isEmpty else { return nil }
        switch productID {
        case IAPProductID.monthly:  self = .proMonthly
        case IAPProductID.yearly:   self = .proYearly
        case IAPProductID.lifetime: self = .proLifetime
        case IAPProductID.lifetimeWelcome: self = .proLifetimeWelcome
        default: return nil
        }
    }

    var isLifetime: Bool {
        self == .proLifetime || self == .proLifetimeWelcome
    }
}

struct AppStoreProductInfo {
    let kind: AppStoreProductKind
    let productID: String
    let displayName: String
    let displayDescription: String
    let displayPrice: String
    let price: Decimal
    let isPurchased: Bool

    // Subscription trial info
    let hasFreeTrial: Bool
    let freeTrialDisplayText: String?          // e.g. "7-day free trial"
    let isEligibleForIntroOffer: Bool          // Whether the current Apple ID can use the trial
}

struct AppStoreProEntitlementInfo {
    let kind: AppStoreProductKind
    let productID: String
    let isInFreeTrial: Bool
    let expirationDate: Date?
    /// The transaction behind this entitlement; nil for caches written before it
    /// was recorded.
    var transactionID: UInt64? = nil

    var displayName: String {
        Self.localizedDisplayName(for: kind)
    }

    var isLifetime: Bool {
        kind.isLifetime
    }

    private static func localizedDisplayName(for kind: AppStoreProductKind) -> String {
        switch kind {
        case .proMonthly:  return Bundle.localizedString(forKey: "iap_retrogo_pro_monthly")
        case .proYearly:   return Bundle.localizedString(forKey: "iap_retrogo_pro_yearly")
        case .proLifetime, .proLifetimeWelcome: return Bundle.localizedString(forKey: "iap_retrogo_pro_lifetime")
        }
    }
}

private struct CachedProEntitlement: Codable {
    let productID: String
    let isInFreeTrial: Bool
    let expirationDate: Date?
    let transactionID: UInt64?

    init(entitlement: AppStoreProEntitlementInfo) {
        productID = entitlement.productID
        isInFreeTrial = entitlement.isInFreeTrial
        expirationDate = entitlement.expirationDate
        transactionID = entitlement.transactionID
    }
}

enum AppStorePurchaseResult {
    case success
    case pending
    case userCancelled
}

enum AppStorePurchaseError: LocalizedError {
    case invalidProductID
    case productNotLoaded
    case verificationFailed
    case operationInProgress
    case noActiveEntitlements
    case purchaseNotActive
    case unknown

    var errorDescription: String? {
        switch self {
        case .invalidProductID:
            return Bundle.localizedString(forKey: "iap_error_invalid_product_id")
        case .productNotLoaded:
            return Bundle.localizedString(forKey: "iap_error_product_not_loaded")
        case .verificationFailed:
            return Bundle.localizedString(forKey: "iap_error_transaction_verifi_failed")
        case .operationInProgress:
            return Bundle.localizedString(forKey: "iap_error_another_purchase_in_progress")
        case .noActiveEntitlements:
            return Bundle.localizedString(forKey: "iap_error_no_purchase_available_to_restore")
        case .purchaseNotActive:
            return Bundle.localizedString(forKey: "iap_error_purchase_not_active")
        case .unknown:
            return Bundle.localizedString(forKey: "iap_error_unknown_purchase_error")
        }
    }
}

extension Notification.Name {
    static let appStorePurchaseStateDidChange = Notification.Name("appStorePurchaseStateDidChange")
}

enum AppStorePurchaseFlowState: Equatable {
    case idle
    case purchasing(AppStoreProductKind)
    case restoring
    case pending(AppStoreProductKind)
    case cancelled
    case purchased(AppStoreProductKind)
    case restored
    case failed(String)
}

extension AppStorePurchaseFlowState {
    var isLoading: Bool {
        switch self {
        case .purchasing, .restoring:
            return true
        default:
            return false
        }
    }

    var isPurchasing: Bool {
        if case .purchasing = self { return true }
        return false
    }

    var isRestoring: Bool {
        if case .restoring = self { return true }
        return false
    }
}

enum AppStoreBootstrapState: Equatable {
    case idle
    case loading
    case ready
    case failed(String)
}

fileprivate let cachedProEntitlementKey = "AppStorePurchaseManager.cachedProEntitlement"
fileprivate let hadProEntitlementKey = "AppStorePurchaseManager.hadProEntitlement"

@MainActor
final class AppStorePurchaseManager: ObservableObject {
    static let shared = AppStorePurchaseManager()
    private init() {
        storedProEntitlement = Self.loadCachedProEntitlement()
        if let activeProEntitlement {
            purchasedProductIDs.insert(activeProEntitlement.productID)
            Self.markHadProEntitlement()
        }
        transactionUpdatesTask = observeTransactionUpdates()
        ensureBootstrapped()
    }

    deinit {
        transactionUpdatesTask?.cancel()
    }

    func ensureBootstrapped() {
        guard bootstrapState != .ready, bootstrapTask == nil else { return } // Idempotent
        bootstrapTask = Task { [weak self] in
            await self?.bootstrap()
        }
    }

    func retryBootstrapIfNeeded() {
        guard !isReady else { return }
        bootstrapTask = nil
        ensureBootstrapped()
    }

    // MARK: - State

    @Published private(set) var flowState: AppStorePurchaseFlowState = .idle
    @Published private(set) var bootstrapState: AppStoreBootstrapState = .idle

    private var transactionUpdatesTask: Task<Void, Never>?
    private var bootstrapTask: Task<Void, Never>?
    private var productsByKind: [AppStoreProductKind: Product] = [:]
    private(set) var purchasedProductIDs = Set<String>()
    private var storedProEntitlement: AppStoreProEntitlementInfo?
    /// UI and feature gates must agree even if a subscription expires between StoreKit updates.
    var activeProEntitlement: AppStoreProEntitlementInfo? {
        guard let entitlement = storedProEntitlement,
              Self.isLocallyValidEntitlement(kind: entitlement.kind, expirationDate: entitlement.expirationDate) else { return nil }
        return entitlement
    }
    private var introOfferEligibilityByKind: [AppStoreProductKind: Bool] = [:]
    /// Set once this launch has checked the entitlements against StoreKit, so a
    /// missing entitlement is known rather than not loaded yet.
    private var hasVerifiedEntitlements = false

    var onStateChanged: (() -> Void)?

    var isProPurchased: Bool {
        activeProEntitlement != nil
    }

    var isReady: Bool {
        if case .ready = bootstrapState { return true }
        return false
    }

    nonisolated static var hasLocallyValidCachedProEntitlement: Bool {
        loadCachedProEntitlement() != nil
    }

    /// Whether Pro was bought on this Apple ID and has since expired or been
    /// refunded, as StoreKit confirmed this launch. False for anyone who never had
    /// Pro, and while StoreKit has not answered yet.
    var isProLapsed: Bool {
        hasVerifiedEntitlements && !isProPurchased && UserDefaults.standard.bool(forKey: hadProEntitlementKey)
    }

    // MARK: - Public API

    func loadProducts() async throws {
        let ids = Set(AppStoreProductKind.allCases.map(\.productID).filter { !$0.isEmpty })
        guard !ids.isEmpty else {
            throw AppStorePurchaseError.invalidProductID
        }

        let products = try await Product.products(for: ids)
        let missing = ids.subtracting(products.map(\.id))
        if !missing.isEmpty {
            RetroGoLogger.iap.notice("Products not returned by the App Store: \(missing.sorted().joined(separator: ", "), privacy: .public)")
        }
        var map: [AppStoreProductKind: Product] = [:]

        for product in products {
            guard let kind = AppStoreProductKind(productID: product.id) else { continue }
            // A lifetime unlock must be non-consumable: a consumable leaves no
            // entitlement once finished, so Pro would vanish right after purchase.
            if kind.isLifetime, product.type != .nonConsumable {
                RetroGoLogger.iap.notice("Ignoring \(product.id, privacy: .public): lifetime product must be non-consumable, got \(product.type.rawValue, privacy: .public)")
                continue
            }
            map[kind] = product
        }

        productsByKind = map
        await refreshIntroOfferEligibilityCache()
        notifyStateChanged()
    }

    func productInfos() -> [AppStoreProductInfo] {
        AppStoreProductKind.allCases.compactMap { kind in
            guard let product = productsByKind[kind] else { return nil }
            return makeProductInfo(kind: kind, product: product)
        }
    }

    func productInfo(for kind: AppStoreProductKind) -> AppStoreProductInfo? {
        guard let product = productsByKind[kind] else { return nil }
        return makeProductInfo(kind: kind, product: product)
    }

    private func analyticsCode(_ error: Error) -> AnalyticsEvent.ErrorCode {
        if let failure = error as? AppStorePurchaseError {
            switch failure {
            case .invalidProductID, .productNotLoaded: return .unavailable
            case .verificationFailed: return .verification
            case .purchaseNotActive, .noActiveEntitlements: return .inactive
            case .operationInProgress: return .busy
            case .unknown: return .unknown
            }
        }
        if error is URLError { return .network }
        if let storeError = error as? StoreKitError {
            if case .networkError = storeError { return .network }
            return .store
        }
        return .unknown
    }

    func purchase(_ kind: AppStoreProductKind, origin: AnalyticsEvent.Origin = .other) async throws -> AppStorePurchaseResult {
        guard !flowState.isLoading else {
            throw AppStorePurchaseError.operationInProgress
        }

        let info = productInfo(for: kind)
        let trial = info?.hasFreeTrial == true && info?.isEligibleForIntroOffer == true
        func record(_ action: AnalyticsEvent.Action, error: AnalyticsEvent.ErrorCode? = nil) {
            AnalyticsService.shared.paywall(action, origin: origin, kind: kind, trial: trial, error: error)
        }
        record(.startPurchase)
        setFlowState(.purchasing(kind))

        do {
            if productsByKind[kind] == nil {
                try await loadProducts()
            }

            guard let product = productsByKind[kind] else {
                setFlowState(.failed(AppStorePurchaseError.productNotLoaded.localizedDescription))
                throw AppStorePurchaseError.productNotLoaded
            }

            let result = try await product.purchase()

            switch result {
            case .success(let verification):
                var transaction = try verified(verification)

                if !isUsablePurchasedTransaction(transaction, fallbackKind: kind) {
                    // Subscribing again after a lapse can hand back the lapsed
                    // transaction while the new one is still on its way; wait for
                    // it in the current entitlements instead of failing.
                    RetroGoLogger.iap.notice("Purchase of \(transaction.productID, privacy: .public) returned inactive transaction \(transaction.id), expired \(String(describing: transaction.expirationDate), privacy: .public); waiting for the new one")
                    await transaction.finish()
                    guard let current = await waitForActiveTransaction(productID: product.id, fallbackKind: kind) else {
                        await refreshEntitlements(allowClearingActiveEntitlement: true)
                        setFlowState(.failed(AppStorePurchaseError.purchaseNotActive.localizedDescription))
                        throw AppStorePurchaseError.purchaseNotActive
                    }
                    transaction = current
                }

                RetroGoLogger.iap.notice("Purchased \(transaction.productID, privacy: .public) (transaction \(transaction.id))")
                applyPurchasedTransaction(transaction, fallbackKind: kind)
                await transaction.finish()
                await refreshEntitlements()
                setFlowState(.purchased(kind))
                record(.purchaseSuccess)
                return .success

            case .pending:
                setFlowState(.pending(kind))
                return .pending

            case .userCancelled:
                setFlowState(.cancelled)
                record(.purchaseCancelled)
                return .userCancelled

            @unknown default:
                setFlowState(.pending(kind))
                return .pending
            }
        } catch {
            setFlowState(.failed(error.localizedDescription))
            if let storeError = error as? StoreKitError, case .userCancelled = storeError {
                record(.purchaseCancelled)
            } else {
                record(.purchaseFailed, error: analyticsCode(error))
            }
            throw error
        }
    }

    func restorePurchases(origin: AnalyticsEvent.Origin = .other) async throws {
        guard !flowState.isLoading else {
            throw AppStorePurchaseError.operationInProgress
        }

        setFlowState(.restoring)

        do {
            try await AppStore.sync()
            await refreshEntitlements(allowClearingActiveEntitlement: true)

            guard isProPurchased else {
                throw AppStorePurchaseError.noActiveEntitlements
            }

            setFlowState(.restored)
            AnalyticsService.shared.paywall(.restoreSuccess, origin: origin, kind: activeProEntitlement?.kind,
                                            trial: activeProEntitlement?.isInFreeTrial == true)
        } catch {
            setFlowState(.failed(error.localizedDescription))
            if let failure = error as? AppStorePurchaseError, case .noActiveEntitlements = failure {
                AnalyticsService.shared.paywall(.restoreEmpty, origin: origin)
            } else {
                AnalyticsService.shared.paywall(.restoreFailed, origin: origin, error: analyticsCode(error))
            }
            throw error
        }
    }

    func refreshEntitlements(allowClearingActiveEntitlement: Bool = false) async {
        if allowClearingActiveEntitlement {
            RetroGoLogger.iap.info("Refreshing entitlements (clearing allowed)")
        }
        var ids = Set<String>()
        var entitlements: [AppStoreProEntitlementInfo] = []

        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }

            guard transaction.revocationDate == nil,
                  let kind = AppStoreProductKind(productID: transaction.productID) else {
                continue
            }

            Self.markHadProEntitlement()
            guard isUsablePurchasedTransaction(transaction, fallbackKind: kind) else {
                RetroGoLogger.iap.notice("Ignoring expired entitlement for \(transaction.productID, privacy: .public), expiration \(String(describing: transaction.expirationDate), privacy: .public)")
                continue
            }

            ids.insert(transaction.productID)
            entitlements.append(makeProEntitlementInfo(kind: kind, transaction: transaction))
        }

        var keepsActiveEntitlement = !allowClearingActiveEntitlement
        if !keepsActiveEntitlement, entitlements.isEmpty, let activeProEntitlement {
            keepsActiveEntitlement = await isTransactionStillValid(activeProEntitlement.transactionID)
        }

        if let entitlement = preferredProEntitlement(from: entitlements) {
            purchasedProductIDs = ids
            storedProEntitlement = entitlement
            cacheActiveProEntitlement()
        } else if let activeProEntitlement,
                  Self.isLocallyValidEntitlement(kind: activeProEntitlement.kind, expirationDate: activeProEntitlement.expirationDate),
                  keepsActiveEntitlement {
            // currentEntitlements can lag right after a purchase (seen in the
            // sandbox after clearing purchase history); only drop Pro once the
            // transaction behind it is itself revoked or expired.
            purchasedProductIDs = [activeProEntitlement.productID]
            cacheActiveProEntitlement()
        } else {
            if let activeProEntitlement {
                Self.markHadProEntitlement()
                RetroGoLogger.iap.notice("Clearing Pro entitlement \(activeProEntitlement.productID, privacy: .public) (transaction \(activeProEntitlement.transactionID.map { String($0) } ?? "unknown", privacy: .public))")
            }
            purchasedProductIDs = []
            storedProEntitlement = nil
            Self.clearCachedProEntitlement()
        }

        if activeProEntitlement != nil {
            Self.markHadProEntitlement()
        } else if allowClearingActiveEntitlement {
            await recordPastProTransactions()
            hasVerifiedEntitlements = true
        }

        if !productsByKind.isEmpty {
            await refreshIntroOfferEligibilityCache()
        }
        notifyStateChanged()
    }

    func isPurchased(_ kind: AppStoreProductKind) -> Bool {
        guard isProPurchased else { return false }
        return purchasedProductIDs.contains(kind.productID)
    }

    // MARK: - Private

    /// Polls the current entitlements for an active transaction of the product,
    /// for up to `timeout` seconds.
    private func waitForActiveTransaction(productID: String,
                                          fallbackKind: AppStoreProductKind,
                                          timeout: TimeInterval = 8) async -> Transaction? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for await result in Transaction.currentEntitlements {
                guard case .verified(let transaction) = result,
                      transaction.productID == productID,
                      isUsablePurchasedTransaction(transaction, fallbackKind: fallbackKind) else { continue }
                RetroGoLogger.iap.info("Found active transaction \(transaction.id) of \(productID, privacy: .public) after purchase")
                return transaction
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        } while Date() < deadline
        RetroGoLogger.iap.error("No active transaction of \(productID, privacy: .public) within \(Int(timeout))s after purchase")
        return nil
    }

    /// Remembers that this Apple ID has had Pro when its history holds a Pro
    /// transaction, expired or refunded ones included, e.g. a subscription that
    /// lapsed before this version.
    private func recordPastProTransactions() async {
        guard !UserDefaults.standard.bool(forKey: hadProEntitlementKey) else { return }
        for await result in Transaction.all {
            guard case .verified(let transaction) = result,
                  AppStoreProductKind(productID: transaction.productID) != nil else { continue }
            RetroGoLogger.iap.notice("Found past Pro transaction \(transaction.productID, privacy: .public) (transaction \(transaction.id))")
            Self.markHadProEntitlement()
            return
        }
    }

    private nonisolated static func markHadProEntitlement() {
        UserDefaults.standard.set(true, forKey: hadProEntitlementKey)
    }

    /// Whether the given transaction is still unrevoked and unexpired according
    /// to the full transaction history.
    private func isTransactionStillValid(_ transactionID: UInt64?) async -> Bool {
        guard let transactionID else { return false }
        for await result in Transaction.all {
            guard case .verified(let transaction) = result, transaction.id == transactionID else { continue }
            if let revocationDate = transaction.revocationDate {
                RetroGoLogger.iap.notice("Transaction \(transactionID) revoked at \(String(describing: revocationDate), privacy: .public)")
                return false
            }
            if let expirationDate = transaction.expirationDate, expirationDate <= Date() {
                RetroGoLogger.iap.notice("Transaction \(transactionID) expired at \(String(describing: expirationDate), privacy: .public)")
                return false
            }
            return true
        }
        RetroGoLogger.iap.notice("Transaction \(transactionID) not found in transaction history")
        return false
    }

    private func makeProductInfo(kind: AppStoreProductKind, product: Product) -> AppStoreProductInfo {
        let trialText = freeTrialDisplayText(for: product)
        let hasFreeTrial = trialText != nil
        let eligible = introOfferEligibilityByKind[kind] ?? false

        return AppStoreProductInfo(
            kind: kind,
            productID: product.id,
            displayName: fallbackDisplayName(for: kind),
            displayDescription: product.description,
            displayPrice: product.displayPrice,
            price: product.price,
            isPurchased: isPurchased(kind),
            hasFreeTrial: hasFreeTrial,
            freeTrialDisplayText: trialText,
            isEligibleForIntroOffer: hasFreeTrial ? eligible : false
        )
    }

    private func applyPurchasedTransaction(_ transaction: Transaction, fallbackKind: AppStoreProductKind) {
        guard transaction.revocationDate == nil else { return }

        let kind = AppStoreProductKind(productID: transaction.productID) ?? fallbackKind
        Self.markHadProEntitlement()
        guard isUsablePurchasedTransaction(transaction, fallbackKind: kind) else { return }
        purchasedProductIDs.insert(transaction.productID)

        let entitlement = makeProEntitlementInfo(kind: kind, transaction: transaction)
        if let current = activeProEntitlement {
            storedProEntitlement = preferredProEntitlement(from: [current, entitlement])
        } else {
            storedProEntitlement = entitlement
        }
        cacheActiveProEntitlement()
    }

    private func isUsablePurchasedTransaction(_ transaction: Transaction, fallbackKind: AppStoreProductKind) -> Bool {
        guard transaction.revocationDate == nil else { return false }

        let kind = AppStoreProductKind(productID: transaction.productID) ?? fallbackKind
        return Self.isLocallyValidEntitlement(kind: kind, expirationDate: transaction.expirationDate)
    }

    private func makeProEntitlementInfo(kind: AppStoreProductKind, transaction: Transaction) -> AppStoreProEntitlementInfo {
        return AppStoreProEntitlementInfo(
            kind: kind,
            productID: transaction.productID,
            isInFreeTrial: isFreeTrialEntitlement(kind: kind, transaction: transaction),
            expirationDate: transaction.expirationDate,
            transactionID: transaction.id
        )
    }

    private func isFreeTrialEntitlement(kind: AppStoreProductKind, transaction: Transaction) -> Bool {
        guard transaction.offerType == .introductory else {
            return false
        }

        if let paymentMode = productsByKind[kind]?.subscription?.introductoryOffer?.paymentMode {
            return paymentMode == .freeTrial
        }

        // Product metadata may not be loaded when the app restores cached/current
        // entitlements during launch. RetroGo currently only offers an introductory
        // free trial on the yearly plan, so keep the entitlement state consistent
        // before Product.products(for:) finishes.
        return kind == .proYearly
    }

    private func preferredProEntitlement(from entitlements: [AppStoreProEntitlementInfo]) -> AppStoreProEntitlementInfo? {
        entitlements.filter {
            Self.isLocallyValidEntitlement(kind: $0.kind, expirationDate: $0.expirationDate)
        }.sorted { lhs, rhs in
            let leftPriority = entitlementPriority(lhs.kind)
            let rightPriority = entitlementPriority(rhs.kind)
            if leftPriority != rightPriority { return leftPriority > rightPriority }
            // A renewal of the same plan must replace its older cached transaction.
            return (lhs.expirationDate ?? .distantFuture) > (rhs.expirationDate ?? .distantFuture)
        }.first
    }

    private func entitlementPriority(_ kind: AppStoreProductKind) -> Int {
        switch kind {
        case .proLifetime, .proLifetimeWelcome: return 3
        case .proYearly:   return 2
        case .proMonthly:  return 1
        }
    }

    private func fallbackDisplayName(for kind: AppStoreProductKind) -> String {
        switch kind {
        case .proMonthly:  return Bundle.localizedString(forKey: "iap_retrogo_pro_monthly")
        case .proYearly:   return Bundle.localizedString(forKey: "iap_retrogo_pro_yearly")
        case .proLifetime, .proLifetimeWelcome: return Bundle.localizedString(forKey: "iap_retrogo_pro_lifetime")
        }
    }

    private nonisolated static func isLocallyValidEntitlement(kind: AppStoreProductKind, expirationDate: Date?) -> Bool {
        if kind.isLifetime {
            return true
        }

        guard let expirationDate else {
            return true
        }

        return expirationDate > Date()
    }

    private func cacheActiveProEntitlement() {
        guard let activeProEntitlement else {
            Self.clearCachedProEntitlement()
            return
        }

        let cache = CachedProEntitlement(entitlement: activeProEntitlement)
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: cachedProEntitlementKey)
        }
    }

    private nonisolated static func clearCachedProEntitlement() {
        UserDefaults.standard.removeObject(forKey: cachedProEntitlementKey)
    }

    private nonisolated static func loadCachedProEntitlement() -> AppStoreProEntitlementInfo? {
        guard let data = UserDefaults.standard.data(forKey: cachedProEntitlementKey),
              let cache = try? JSONDecoder().decode(CachedProEntitlement.self, from: data),
              let kind = AppStoreProductKind(productID: cache.productID) else {
            return nil
        }

        if !isLocallyValidEntitlement(kind: kind, expirationDate: cache.expirationDate) {
            clearCachedProEntitlement()
            return nil
        }

        return AppStoreProEntitlementInfo(
            kind: kind,
            productID: cache.productID,
            isInFreeTrial: cache.isInFreeTrial,
            expirationDate: cache.expirationDate,
            transactionID: cache.transactionID
        )
    }

    private func refreshIntroOfferEligibilityCache() async {
        var cache: [AppStoreProductKind: Bool] = [:]

        for (kind, product) in productsByKind {
            guard let subscription = product.subscription,
                  subscription.introductoryOffer != nil else {
                continue
            }
            cache[kind] = await subscription.isEligibleForIntroOffer
        }

        introOfferEligibilityByKind = cache
    }

    private func freeTrialDisplayText(for product: Product) -> String? {
        guard let offer = product.subscription?.introductoryOffer else { return nil }

        switch offer.paymentMode {
        case .freeTrial:
            return formatSubscriptionPeriod(offer.period) + Bundle.localizedString(forKey: "iap_free_trial")
        default:
            return nil
        }
    }

    private func formatSubscriptionPeriod(_ period: Product.SubscriptionPeriod) -> String {
        let value = period.value
        switch period.unit {
        case .day:
            return Bundle.localizedString(forKey: "iap_period_unit_day", count: value)
        case .week:
            return Bundle.localizedString(forKey: "iap_period_unit_week", count: value)
        case .month:
            return Bundle.localizedString(forKey: "iap_period_unit_month", count: value)
        case .year:
            return Bundle.localizedString(forKey: "iap_period_unit_year", count: value)
        @unknown default:
            return ""
        }
    }

    private func bootstrap() async {
        defer { bootstrapTask = nil }
        setBootstrapState(.loading)

        await consumeUnfinishedTransactions()
        await refreshEntitlements(allowClearingActiveEntitlement: true)

        do {
            try await loadProducts()
            setBootstrapState(.ready)
        } catch {
            setBootstrapState(.failed(error.localizedDescription))
        }
    }

    private func setBootstrapState(_ state: AppStoreBootstrapState) {
        bootstrapState = state
        notifyStateChanged()
    }

    private func setFlowState(_ state: AppStorePurchaseFlowState) {
        flowState = state
        notifyStateChanged()
    }

    func clearFlowState() {
        guard !flowState.isLoading else { return }
        setFlowState(.idle)
    }

    private func observeTransactionUpdates() -> Task<Void, Never> {
        Task.detached(priority: .background) { [weak self] in
            guard let self else { return }

            for await result in Transaction.updates {
                do {
                    let transaction = try await self.verified(result)
                    RetroGoLogger.iap.info("Transaction update \(transaction.productID, privacy: .public) (transaction \(transaction.id)), revoked: \(transaction.revocationDate.map { "\($0)" } ?? "no", privacy: .public)")
                    if transaction.revocationDate == nil,
                       let kind = AppStoreProductKind(productID: transaction.productID) {
                        await self.applyPurchasedTransaction(transaction, fallbackKind: kind)
                    }
                    await transaction.finish()
                    // Only a revocation of the transaction behind the active
                    // entitlement may clear it; revocations of older ones (e.g.
                    // a refunded earlier plan) must not take Pro away.
                    let activeTransactionID = await self.activeProEntitlement?.transactionID
                    let allowsClearing = transaction.revocationDate != nil &&
                        AppStoreProductKind(productID: transaction.productID) != nil &&
                        (activeTransactionID == nil || activeTransactionID == transaction.id)
                    await self.refreshEntitlements(allowClearingActiveEntitlement: allowsClearing)
                } catch {
                    // Ignore invalid transaction update
                }
            }
        }
    }

    private func verified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let value):
            return value
        case .unverified:
            throw AppStorePurchaseError.verificationFailed
        }
    }

    private func consumeUnfinishedTransactions() async {
        for await result in Transaction.unfinished {
            do {
                let transaction = try verified(result)
                await transaction.finish()
            } catch {
                // ignore unverified unfinished transactions
            }
        }
    }

    private func notifyStateChanged() {
        onStateChanged?()
        NotificationCenter.default.post(name: .appStorePurchaseStateDidChange, object: nil)
    }
}
