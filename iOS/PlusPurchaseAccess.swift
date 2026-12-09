import Foundation

// Derived only from the current StoreKit entitlement enumeration, never
// from purchase history, the spending ledger, or an unverified receipt.
struct PlusPurchaseAccess: Equatable {
    var checked = false
    private(set) var verifiedIDs: Set<String> = []
    private(set) var uncertainLifetime = false

    var lifetimeOwned: Bool { verifiedIDs.contains(CommerceCatalog.lifetime) }
    var active: Bool { !verifiedIDs.isEmpty }

    mutating func observe(productID: String, verified: Bool, revoked: Bool, upgraded: Bool) {
        guard CommerceCatalog.plus.contains(productID) else { return }
        guard verified else {
            if productID == CommerceCatalog.lifetime { uncertainLifetime = true }
            return
        }
        guard !revoked, !upgraded else { return }
        verifiedIDs.insert(productID)
    }

    func includedByLifetime(_ productID: String) -> Bool {
        lifetimeOwned && CommerceCatalog.plus.contains(productID)
    }

    func canPurchase(_ productID: String) -> Bool {
        guard CommerceCatalog.all.contains(productID) else { return false }
        if CommerceCatalog.tips.contains(productID) { return true }
        return checked && !lifetimeOwned && !uncertainLifetime
    }
}
