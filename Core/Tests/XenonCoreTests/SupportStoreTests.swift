#if !SWIFT_PACKAGE && os(iOS)
import StoreKit
import StoreKitTest
import UIKit
import XCTest
import XenonCore
@testable import Xenon

@MainActor
final class SupportStoreTests: XCTestCase {
    private func choices(_ store: SupportStore) -> Set<String> {
        Set(store.availableIcons(in: .bundled).icons.map(\.id))
    }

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

    func testPrideIsAvailableWithoutAnyPurchases() {
        XCTAssertTrue(choices(SupportStore()).contains("PrideIcon"), "Pride must be available before any purchase")
    }

    func testFailedIconChangeStillRetiresAnUnavailableIcon() async throws {
        final class App: IconApplication {
            var alternateIconName: String? = "AuroraIcon"
            let applicationState = UIApplication.State.active
            func setAlternateIconName(_ name: String?) async throws {
                if name == "PrideIcon" { throw CocoaError(.userCancelled) }
                alternateIconName = name
            }
        }
        let fixture = try BrowserFixture()
        defer { fixture.remove() }
        let app = App()
        let store = SupportStore(defaults: fixture.defaults, application: { app })
        let catalog = AppIconCatalog.bundled
        let pride = try XCTUnwrap(catalog.icons.first { $0.id == "PrideIcon" })
        do {
            try await store.choose(pride, from: catalog)
            XCTFail("The failed selection must still be reported")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .userCancelled)
        }
        XCTAssertNil(app.alternateIconName, "The unavailable icon must fall back to the primary icon")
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

    func testVerifiedPurchaseSurvivesCancellationOfThePresentingScene() async throws {
        let session = try session()
        let store = SupportStore()
        await store.load()
        let plan = try XCTUnwrap(store.plans.first { $0.id == monthly })
        let result = try await buy(plan, in: session)
        let delivery = Task {
            await store.purchase(plan) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return result
            }
        }
        await delivery.value
        XCTAssertTrue(store.active, "A verified purchase must grant access before delivery returns")
    }

    func testBillingGraceKeepsSupporterAccess() async throws {
        let session = try session()
        let receipt = try await session.buyProduct(identifier: monthly)
        session.shouldEnterBillingRetryOnRenewal = true
        session.billingGracePeriodIsEnabled = true
        try session.forceRenewalOfSubscription(productIdentifier: monthly)
        try await AppStore.sync()
        let status = await receipt.subscriptionStatus
        let grace = try XCTUnwrap(status)
        XCTAssertEqual(grace.state, .inGracePeriod)
        let renewal = try grace.renewalInfo.payloadValue
        let deadline = try XCTUnwrap(renewal.gracePeriodExpirationDate)
        let store = SupportStore()
        await store.refresh()
        XCTAssertEqual(store.accessUntil, deadline, "Access must follow the verified grace deadline")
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
