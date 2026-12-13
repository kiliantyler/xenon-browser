import Foundation
import Observation
import StoreKit
import UIKit
import XenonCore

/// One StoreKit listener and one entitlement shared by all browser windows.
@MainActor @Observable
final class SupportStore {
    static let shared = SupportStore()
    private static let subscriptions = ["dev.kil.xenon.supporter.monthly", "dev.kil.xenon.supporter.annual"]
    private static let consumables = [199, 499, 999, 2499, 4999].map { "dev.kil.xenon.tip.\($0)" }

    private(set) var active = false
    private(set) var plans: [Product] = []
    private(set) var tips: [Product] = []
    var message: String?
    private var pendingID: String?
    private(set) var busy = false
    private(set) var loading = false
    private static let freeIconKey = "xenon.support.freeIcon"
    private(set) var iconName: String?
    private var changingIcon = false
    private var revision = 0
    private var expiry: Task<Void, Never>?

    func start() {
        Task {
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await deliver(transaction)
                } else {
                    await refresh()
                }
            }
        }
        Task {
            for await case .verified(let transaction) in Transaction.unfinished {
                await deliver(transaction)
            }
        }
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let products = AppStore.canMakePayments
            ? (try? await Product.products(for: Self.subscriptions + Self.consumables)) ?? []
            : []
        plans = Self.subscriptions.compactMap { id in products.first { $0.id == id && $0.type == .autoRenewable } }
        tips = Self.consumables.compactMap { id in products.first { $0.id == id && $0.type == .consumable } }
    }

    func purchase(_ product: Product, using buy: (Product) async throws -> Product.PurchaseResult) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            switch try await buy(product) {
            case .success(.verified(let transaction)):
                await deliver(transaction)
                message = product.type == .consumable ? "Thank you for the tip!" : nil
            case .pending:
                pendingID = product.id
                message = "Waiting for approval."
            case .userCancelled: break
            default: message = "Couldn’t verify this purchase."
            }
        } catch StoreKitError.userCancelled {
        } catch {
            message = error.localizedDescription
        }
    }

    private func deliver(_ transaction: Transaction) async {
        guard Self.subscriptions.contains(transaction.productID) || Self.consumables.contains(transaction.productID)
        else { return }
        if pendingID == transaction.productID {
            pendingID = nil
            message = nil
        }
        await refresh()
        await transaction.finish()
    }

    func restore() async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        try await AppStore.sync()
        await refresh()
        message = active ? "Subscription restored." : "No active subscription found."
    }

    // Never infer access from the purchase result, a cached preference or the last transaction.
    func refresh() async {
        revision += 1
        let request = revision
        var validUntil: Date?
        for await case .verified(let transaction) in Transaction.currentEntitlements {
            guard Self.subscriptions.contains(transaction.productID), transaction.productType == .autoRenewable,
                  transaction.revocationDate == nil, !transaction.isUpgraded,
                  let end = transaction.expirationDate, end > .now else { continue }
            validUntil = max(validUntil ?? end, end)
        }
        guard request == revision, !Task.isCancelled else { return }
        expiry?.cancel()
        active = validUntil != nil
        if !active { await restoreFreeIcon() }
        if let validUntil {
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(0, validUntil.timeIntervalSinceNow))) }
                catch { return }
                await self?.refresh()
            }
        }
    }

    func choose(_ icon: AppIconEntry, from catalog: AppIconCatalog) async throws {
        let app = UIApplication.shared
        guard !changingIcon, catalog.available(toSupporter: active).icons.contains(icon) else { return }
        changingIcon = true
        let free = catalog.available(toSupporter: false)
        if let previous = free.icons.first(where: { $0.alternateIconName == app.alternateIconName }) {
            UserDefaults.standard.set(previous.id, forKey: Self.freeIconKey)
        }
        do {
            try await app.setAlternateIconName(icon.alternateIconName)
        } catch {
            changingIcon = false
            throw error
        }
        changingIcon = false
        iconName = app.alternateIconName
        if !active, !free.icons.contains(icon) { await restoreFreeIcon() }
    }

    private func restoreFreeIcon() async {
        let app = UIApplication.shared
        guard app.alternateIconName != nil, app.applicationState == .active else { return }
        let catalog = await Task.detached { AppIconCatalog.bundled }.value
        let free = catalog.available(toSupporter: false)
        guard !active, !changingIcon, let name = app.alternateIconName,
              catalog.icons.contains(where: { $0.id == name }),
              !free.icons.contains(where: { $0.id == name }) else { return }
        let saved = UserDefaults.standard.string(forKey: Self.freeIconKey)
        let fallback = free.icons.first { $0.id == saved } ?? free.primaryIcon
        guard let fallback else { return }
        // UIKit may decline a change while a sheet is closing. The next active scene retries it.
        try? await choose(fallback, from: catalog)
    }
}
