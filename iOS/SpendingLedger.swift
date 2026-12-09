import Foundation

enum CommerceCatalog {
    static let tips = [33, 70, 170, 330, 690].map { "nothing.tip.\($0)" }
    static let monthly = "nothing.monthly"
    static let yearly = "nothing.yearly"
    static let lifetime = "nothing.lifetime"
    static let plus = [monthly, yearly, lifetime]
    static let all = tips + plus
}

struct SpendingRecord: Codable, Equatable {
    let id: UInt64
    let productID: String
    let price: Decimal?
    let currency: String?
    let signedDate: Date
    let revoked: Bool
    let production: Bool

    var valid: Bool {
        CommerceCatalog.all.contains(productID) &&
        (price.map { !$0.isNaN && $0 >= 0 } ?? true) &&
        (currency.map { $0.utf8.count == 3 && $0.utf8.allSatisfy { $0 >= 65 && $0 <= 90 } } ?? true) &&
        signedDate.timeIntervalSince1970.isFinite
    }
}

struct SpendingLedger: Codable, Equatable {
    private(set) var records: [String: SpendingRecord] = [:]
    private func key(_ r: SpendingRecord) -> String { (r.production ? "live:" : "test:") + String(r.id) }
    var valid: Bool { records.allSatisfy { $0.key == key($0.value) && $0.value.valid } }

    mutating func record(_ value: SpendingRecord) {
        guard value.valid else { return }
        let k = key(value)
        if let previous = records[k] {
            guard previous.productID == value.productID, value.signedDate >= previous.signedDate else { return }
            if previous.revoked && value.signedDate == previous.signedDate && !value.revoked { return }
            records[k] = SpendingRecord(id: value.id, productID: value.productID,
                price: value.price ?? previous.price, currency: value.currency ?? previous.currency,
                signedDate: value.signedDate, revoked: value.revoked, production: value.production)
        } else { records[k] = value }
    }

    func totals(production: Bool) -> [String: Decimal] {
        var result: [String: Decimal] = [:]
        for r in records.values where r.production == production && !r.revoked {
            guard let price = r.price, let currency = r.currency else { continue }
            result[currency, default: 0] += price
        }
        return result
    }

    func missingAmount(production: Bool) -> Bool {
        records.values.contains { $0.production == production && !$0.revoked && ($0.price == nil || $0.currency == nil) }
    }
}

// Presentation only. The verified transaction environment always determines
// the ledger partition. A receipt filename can select a test display, but
// cannot confer an entitlement or turn test spending into real spending.
enum SpendingDisplay {
    static func production(verifiedAppEnvironment: Bool?, sandboxReceiptHint: Bool) -> Bool {
        verifiedAppEnvironment ?? !sandboxReceiptHint
    }
    static func text(ledger: SpendingLedger, production: Bool, checked: Bool, issue: Bool) -> String {
        guard !issue else { return "—" }
        let values = ledger.totals(production: production).sorted { $0.key < $1.key }
            .map { $0.value.formatted(.currency(code: $0.key)) }
        if ledger.missingAmount(production: production) {
            return values.isEmpty ? "—" : values.joined(separator: " · ") + "…"
        }
        return values.isEmpty ? (checked ? "0" : "—") : values.joined(separator: " · ")
    }
}
