import Foundation
import Observation
import os
import StoreKit

/// The one-off unlock (Plus), bought once through the App Store. StoreKit 2 checks it on
/// every launch and follows purchases, refunds and Family Sharing as they happen; the
/// last answer is remembered so features are right straight away, before StoreKit replies.
///
/// In Debug, `-plusUnlocked YES` or `NO` overrides it for testing. Purchases themselves
/// are tested by running from Xcode, whose scheme uses `Products.storekit`.
@MainActor @Observable
final class PlusStore {
    static let shared = PlusStore()
    static let productID = "me.gillbanks.everyframe.plus"

    private(set) var isUnlocked: Bool
    /// The product, with its price in the user's currency, once the App Store has sent it.
    private(set) var product: Product?
    private(set) var isPurchasing = false

    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "everyframe", category: "store")

    private init() {
        isUnlocked = UserDefaults.standard.bool(forKey: AppSettings.plusUnlocked)
        #if DEBUG
        if UserDefaults.standard.object(forKey: "plusUnlocked") != nil {
            isUnlocked = UserDefaults.standard.bool(forKey: "plusUnlocked")
        }
        #endif
    }

    /// Call once at launch: loads the product, checks what's owned and follows changes.
    func start() {
        guard updates == nil else { return }
        updates = Task {
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await refresh()
            }
        }
        Task {
            await refresh()
            await loadProduct()
        }
    }

    func loadProduct() async {
        guard product == nil else { return }
        do {
            product = try await Product.products(for: [Self.productID]).first
        } catch {
            log.error("Couldn't load Plus: \(error.localizedDescription)")
        }
    }

    enum Outcome {
        case unlocked
        case pending
        case cancelled
    }

    func purchase() async throws -> Outcome {
        await loadProduct()
        guard let product else { throw StoreError.unavailable }
        isPurchasing = true
        defer { isPurchasing = false }
        switch try await product.purchase() {
        case .success(let result):
            guard case .verified(let transaction) = result else { throw StoreError.unverified }
            await transaction.finish()
            await refresh()
            return .unlocked
        case .pending:
            // Ask to Buy, or a payment that needs approving: it arrives through `updates`.
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    /// Restore Purchases: asks the App Store for the latest, which can prompt for the
    /// Apple Account password.
    func restore() async throws {
        try await AppStore.sync()
        await refresh()
    }

    private func refresh() async {
        var owned = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.productID == Self.productID, transaction.revocationDate == nil {
                owned = true
            }
        }
        #if DEBUG
        if UserDefaults.standard.object(forKey: "plusUnlocked") != nil { return }
        #endif
        isUnlocked = owned
        UserDefaults.standard.set(owned, forKey: AppSettings.plusUnlocked)
    }

    enum StoreError: LocalizedError {
        case unavailable
        case unverified

        var errorDescription: String? {
            switch self {
            case .unavailable: String(localized: "The App Store couldn't be reached. Check your connection and try again.")
            case .unverified: String(localized: "The App Store couldn't confirm the purchase. If you were charged, try Restore Purchases.")
            }
        }
    }
}
