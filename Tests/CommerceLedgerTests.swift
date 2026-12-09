import XCTest
@testable import ChaiNothing

final class CommerceLedgerTests: XCTestCase {
    private func tx(_ id: UInt64 = 1, price: Decimal? = 33, currency: String? = "TWD", revoked: Bool = false, timestamp: Double = 100, production: Bool = true) -> SpendingRecord {
        SpendingRecord(id: id, productID: "nothing.tip.33", price: price, currency: currency, signedDate: Date(timeIntervalSince1970: timestamp), revoked: revoked, production: production)
    }
    func testDeduplicationAndRefund() {
        var ledger = SpendingLedger()
        ledger.record(tx())
        ledger.record(tx())
        XCTAssertEqual(ledger.totals(production: true)["TWD"], 33)
        ledger.record(tx(revoked: true, timestamp: 200))
        ledger.record(tx(timestamp: 100))
        XCTAssertNil(ledger.totals(production: true)["TWD"])
        XCTAssertTrue(ledger.valid)
    }
    func testSeparateCurrenciesAndTestTransactions() {
        var ledger = SpendingLedger()
        ledger.record(tx())
        ledger.record(tx(2, price: 1, currency: "USD"))
        ledger.record(tx(production: false))
        XCTAssertEqual(ledger.totals(production: true), ["TWD": 33, "USD": 1])
        XCTAssertEqual(ledger.totals(production: false), ["TWD": 33])
    }
    func testTestFlightDisplayUsesOnlyTestLedger() {
        var ledger = SpendingLedger()
        ledger.record(tx(1, price: 100, production: false))
        ledger.record(tx(2, price: 170, production: false))
        ledger.record(tx(3, price: 33, production: true))
        let test = SpendingDisplay.production(verifiedAppEnvironment: false, sandboxReceiptHint: false)
        XCTAssertFalse(test)
        XCTAssertEqual(SpendingDisplay.text(ledger: ledger, production: test, checked: true, issue: false),
                       Decimal(270).formatted(.currency(code: "TWD")))
        XCTAssertEqual(SpendingDisplay.text(ledger: ledger, production: true, checked: true, issue: false),
                       Decimal(33).formatted(.currency(code: "TWD")))
        XCTAssertTrue(SpendingDisplay.production(verifiedAppEnvironment: true, sandboxReceiptHint: true))
        XCTAssertFalse(SpendingDisplay.production(verifiedAppEnvironment: nil, sandboxReceiptHint: true))
        XCTAssertTrue(SpendingDisplay.production(verifiedAppEnvironment: nil, sandboxReceiptHint: false))
        XCTAssertEqual(SpendingDisplay.text(ledger: ledger, production: test, checked: true, issue: true), "—")
    }
    func testUnknownPriceNotInventedAndSerialization() throws {
        var ledger = SpendingLedger()
        ledger.record(tx(price: nil))
        XCTAssertTrue(ledger.missingAmount(production: true))
        XCTAssertTrue(ledger.totals(production: true).isEmpty)
        ledger.record(tx(timestamp: 200))
        XCTAssertFalse(ledger.missingAmount(production: true))
        let decoded = try JSONDecoder().decode(SpendingLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(decoded, ledger)
    }
}
