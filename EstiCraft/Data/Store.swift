import StoreKit
import SwiftUI

/// Pro, through StoreKit 2. Apple signs every purchase, so no server is involved.
@Observable final class Store {
    private(set) var products: [Product] = []
    private(set) var isPro = false
    private(set) var trialAvailable = false
    private(set) var busy = false
    var problem: String?
    @ObservationIgnored private var updates: Task<Void, Never>?

    var yearly: Product? { products.first { $0.id == AppConfig.yearlyID } }
    var monthly: Product? { products.first { $0.id == AppConfig.monthlyID } }

    init() {
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                if case let .verified(t) = update { await t.finish() }
                await self?.refresh()
            }
        }
        // Subscriptions are known on the phone, prices need the network. A paying person must not wait for prices.
        Task { await refresh(); await load() }
    }

    func load() async {
        products = (try? await Product.products(for: [AppConfig.yearlyID, AppConfig.monthlyID])) ?? []
        trialAvailable = await yearly?.subscription?.isEligibleForIntroOffer ?? false
        await refresh()
    }

    func refresh() async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugPro") { isPro = true; return }
        #endif
        var active = false
        for await entitlement in Transaction.currentEntitlements {
            if case let .verified(t) = entitlement, t.revocationDate == nil, [AppConfig.yearlyID, AppConfig.monthlyID].contains(t.productID) { active = true }
        }
        isPro = active
    }

    /// Returns true once Pro is active.
    func buy(_ product: Product) async -> Bool {
        busy = true; defer { busy = false }
        do {
            switch try await product.purchase() {
            case let .success(.verified(t)): await t.finish(); await refresh()
            case .success(.unverified): problem = "The App Store could not confirm this purchase. You have not been given Pro. Please try again."
            case .pending: problem = "This purchase is waiting for approval. Pro turns on by itself once it is approved."
            case .userCancelled: break
            @unknown default: break
            }
        } catch { problem = error.localizedDescription }
        return isPro
    }

    func restore() async {
        busy = true; defer { busy = false }
        do { try await AppStore.sync(); await refresh(); if !isPro { problem = "No active subscription was found for this Apple Account." } }
        catch StoreKitError.userCancelled {} catch { problem = error.localizedDescription }
    }
}
