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
