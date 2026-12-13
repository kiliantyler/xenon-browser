#if !SWIFT_PACKAGE && os(iOS)
import StoreKit
import StoreKitTest
import XCTest
@testable import Xenon

@MainActor
final class SupportStoreTests: XCTestCase {
    private let monthly = "dev.kil.xenon.supporter.monthly"
    private let annual = "dev.kil.xenon.supporter.annual"
    private let tip = "dev.kil.xenon.tip.199"

    private func session() throws -> SKTestSession {
        let session = try SKTestSession(configurationFileNamed: "Support")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        addTeardownBlock {
            session.clearTransactions()
            session.resetToDefaultState()
        }
        return session
    }

    private func buy(_ product: Product, in session: SKTestSession) async throws -> Product.PurchaseResult {
        let transaction = try await session.buyProduct(identifier: product.id)
        // The local session returns before the app's transaction cache sees its changes.
        try await AppStore.sync()
        return .success(.verified(transaction))
    }

    func testSubscriptionRestoresAndFallsBackAfterExpiration() async throws {
        let session = try session()
        let store = SupportStore()
        await store.load()
        XCTAssertEqual(store.plans.map { $0.price * 100 }, [299, 2999])
        let plan = try XCTUnwrap(store.plans.first { $0.id == monthly })
        await store.purchase(plan) { try await self.buy($0, in: session) }
        XCTAssertTrue(store.active, "A verified monthly purchase must unlock supporter choices")
        let restored = SupportStore()
        try await restored.restore()
        XCTAssertTrue(restored.active)
        try session.expireSubscription(productIdentifier: monthly)
        try await AppStore.sync()
        await restored.refresh()
        XCTAssertFalse(restored.active)
    }

    func testAnnualRefundRemovesAccess() async throws {
        let session = try session()
        let transaction = try await session.buyProduct(identifier: annual)
        let store = SupportStore()
        try await AppStore.sync()
        await store.refresh()
        XCTAssertTrue(store.active)
        try session.refundTransaction(identifier: UInt(transaction.id))
        try await AppStore.sync()
        await store.refresh()
        XCTAssertFalse(store.active)
    }

    func testUnverifiedPurchaseCannotGrantAccess() async throws {
        let session = try session()
        let store = SupportStore()
        await store.load()
        let product = try XCTUnwrap(store.plans.first { $0.id == monthly })
        let receipt = try await session.buyProduct(identifier: product.id)
        try await AppStore.sync()
        await store.purchase(product) { _ in .success(.unverified(receipt, .invalidSignature)) }
        XCTAssertFalse(store.active)
        XCTAssertEqual(store.message, "Couldn’t verify this purchase.")
    }

    func testConsumablesCanBeRepeatedWithoutUnlockingChoices() async throws {
        let session = try session()
        let store = SupportStore()
        await store.load()
        XCTAssertEqual(store.tips.map { $0.price * 100 }, [199, 499, 999, 2499, 4999])
        let product = try XCTUnwrap(store.tips.first { $0.id == tip })
        for _ in 0..<2 { await store.purchase(product) { try await self.buy($0, in: session) } }
        XCTAssertEqual(session.allTransactions().filter { $0.productIdentifier == tip }.count, 2)
        await store.refresh()
        XCTAssertFalse(store.active)
    }

    func testCancelledFailedAndPendingPurchasesStayFree() async throws {
        _ = try session()
        let store = SupportStore()
        await store.load()
        let plan = try XCTUnwrap(store.plans.first { $0.id == annual })
        await store.purchase(plan) { _ in .userCancelled }
        XCTAssertNil(store.message)
        XCTAssertFalse(store.active)
        await store.purchase(plan) { _ in throw StoreKitError.notAvailableInStorefront }
        XCTAssertNotNil(store.message)
        XCTAssertFalse(store.active)
        await store.purchase(plan) { _ in .pending }
        XCTAssertEqual(store.message, "Waiting for approval.")
        XCTAssertFalse(store.active)
    }
}
#endif
