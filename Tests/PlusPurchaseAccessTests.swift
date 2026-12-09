import XCTest
@testable import ChaiNothing

final class PlusPurchaseAccessTests: XCTestCase {
    func testLifetimeCoversAllPlansButDoesNotBlockConsumables() {
        var access = PlusPurchaseAccess()
        access.observe(productID: CommerceCatalog.lifetime, verified: true, revoked: false, upgraded: false)
        access.checked = true
        XCTAssertTrue(access.active)
        XCTAssertTrue(access.lifetimeOwned)
        for id in CommerceCatalog.plus {
            XCTAssertTrue(access.includedByLifetime(id))
            XCTAssertFalse(access.canPurchase(id))
        }
        for id in CommerceCatalog.tips {
            XCTAssertFalse(access.includedByLifetime(id))
            XCTAssertTrue(access.canPurchase(id))
        }
    }

    func testUnverifiedLifetimeDoesNotUnlockAndPausesPlusPurchases() {
        var access = PlusPurchaseAccess()
        access.observe(productID: CommerceCatalog.lifetime, verified: false, revoked: false, upgraded: false)
        access.checked = true
        XCTAssertFalse(access.active)
        XCTAssertFalse(access.lifetimeOwned)
        XCTAssertFalse(access.canPurchase(CommerceCatalog.monthly))
        XCTAssertFalse(access.canPurchase(CommerceCatalog.yearly))
        XCTAssertFalse(access.canPurchase(CommerceCatalog.lifetime))
    }

    func testRefundedOrUpgradedEntitlementDoesNotBlockNewPurchase() {
        var access = PlusPurchaseAccess()
        access.observe(productID: CommerceCatalog.lifetime, verified: true, revoked: true, upgraded: false)
        access.observe(productID: CommerceCatalog.monthly, verified: true, revoked: false, upgraded: true)
        access.checked = true
        XCTAssertFalse(access.active)
        XCTAssertTrue(access.canPurchase(CommerceCatalog.lifetime))
        XCTAssertTrue(access.canPurchase(CommerceCatalog.monthly))
    }

    func testSubscriptionAlonePreservesUpgradePathAndInitialCheckBlocksPlus() {
        var access = PlusPurchaseAccess()
        XCTAssertFalse(access.canPurchase(CommerceCatalog.lifetime))
        XCTAssertTrue(access.canPurchase(CommerceCatalog.tips[0]))
        access.observe(productID: CommerceCatalog.monthly, verified: true, revoked: false, upgraded: false)
        access.checked = true
        XCTAssertTrue(access.active)
        XCTAssertFalse(access.lifetimeOwned)
        XCTAssertTrue(access.canPurchase(CommerceCatalog.lifetime))
        XCTAssertTrue(access.canPurchase(CommerceCatalog.yearly))
        XCTAssertFalse(access.canPurchase("unknown"))
    }

    func testFreshEntitlementSnapshotClearsLifetimeAfterRefund() {
        var access = PlusPurchaseAccess()
        access.observe(productID: CommerceCatalog.lifetime, verified: true, revoked: false, upgraded: false)
        access.checked = true
        XCTAssertFalse(access.canPurchase(CommerceCatalog.yearly))
        access = PlusPurchaseAccess()
        access.checked = true
        XCTAssertFalse(access.lifetimeOwned)
        XCTAssertTrue(access.canPurchase(CommerceCatalog.yearly))
    }
}
