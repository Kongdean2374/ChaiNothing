import Foundation
import StoreKit
import SwiftUI
import Combine

@MainActor
final class CommerceModel: ObservableObject {
    @Published private(set) var products: [String: Product] = [:]
    @Published private(set) var ledger = SpendingLedger()
    @Published private(set) var plusAccess = PlusPurchaseAccess()
    var plusActive: Bool { plusAccess.active }
    @Published private(set) var busy = false
    @Published private(set) var loading = false
    @Published private(set) var ledgerIssue = false
    @Published private(set) var checked = false
    var displayedSpending: String {
        SpendingDisplay.text(ledger: ledger, checked: checked, issue: ledgerIssue)
    }

    @Published private(set) var message: String?
    private let store = LocalStore(account: "commerce-v1")
    private var listener: Task<Void, Never>?
    private var refreshing = false
    private var entitlementRevision = 0

    init() {
        do {
            ledger = try store.loadValue(SpendingLedger.self, defaultValue: SpendingLedger())
            guard ledger.valid else { throw LocalStore.StoreError.invalidData }
        } catch { ledger = SpendingLedger(); ledgerIssue = true }
    }
    deinit { listener?.cancel() }

    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                guard !Task.isCancelled, let self else { return }
                await self.handle(result, finish: true)
                await self.refreshEntitlements()
            }
        }
    }

    func loadProducts() async {
        guard !loading else { return }
        loading = true
        message = nil
        defer { loading = false }
        do {
            let values = try await Product.products(for: CommerceCatalog.all)
            products = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) })
            if products.count != CommerceCatalog.all.count {
                message = products.isEmpty
                    ? commerceText("商店商品暫時無法載入，請稍後重試。", "Store products are temporarily unavailable. Try again later.")
                    : commerceText("部分商品暫時無法取得，請稍後重試。", "Some products are unavailable. Try again later.")
            }
        } catch {
            message = commerceText("商店暫時無法連線。", "The store is temporarily unavailable.")
        }
    }

    private func save(_ transaction: StoreKit.Transaction) -> Bool {
        guard CommerceCatalog.all.contains(transaction.productID) else { return false }
        // Shared family entitlements do not represent the user's spending.
        guard transaction.ownershipType == .purchased else { return true }
        guard !ledgerIssue else { return false }
        var next = ledger
        let record = SpendingRecord(id: transaction.id, productID: transaction.productID,
            price: transaction.price, currency: transaction.currency?.identifier,
            signedDate: transaction.signedDate, revoked: transaction.revocationDate != nil,
            production: transaction.environment == .production)
        guard record.valid else { return false }
        next.record(record)
        if next == ledger { return true }
        do {
            try store.saveValue(next)
            ledger = next
            return true
        } catch {
            ledgerIssue = true
            message = commerceText("交易已驗證，但本機消費紀錄無法保存。請勿重複購買。", "Verified transaction could not be saved. Do not purchase again.")
            return false
        }
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>, finish: Bool) async {
        switch result {
        case .verified(let transaction):
            guard CommerceCatalog.all.contains(transaction.productID) else { return }
            if save(transaction), finish { await transaction.finish() }
        case .unverified:
            message = commerceText("交易驗證失敗，未計入消費。", "Transaction not verified; spending not counted.")
        }
    }

    @discardableResult
    func refreshEntitlements() async -> Bool {
        entitlementRevision += 1
        let revision = entitlementRevision
        var access = PlusPurchaseAccess()
        for await result in StoreKit.Transaction.currentEntitlements {
            switch result {
            case .verified(let t):
                access.observe(productID: t.productID, verified: true,
                               revoked: t.revocationDate != nil, upgraded: t.isUpgraded)
            case .unverified(let t, _):
                access.observe(productID: t.productID, verified: false,
                               revoked: false, upgraded: false)
            }
        }
        guard revision == entitlementRevision, !Task.isCancelled else { return false }
        access.checked = true
        plusAccess = access
        return true
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false; checked = true }
        await refreshEntitlements()
        for await result in StoreKit.Transaction.unfinished { await handle(result, finish: true) }
        // Finished consumables are retained locally; other verified history and refunds are reconciled.
        for await result in StoreKit.Transaction.all { await handle(result, finish: false) }
        await refreshEntitlements()
    }

    func purchase(_ product: Product) async {
        guard !busy, !ledgerIssue, CommerceCatalog.all.contains(product.id) else { return }
        busy = true
        message = nil
        defer { busy = false }
        // UI disabling alone is not sufficient. Re-read verified current
        // entitlements under the purchase lock immediately before StoreKit.
        if CommerceCatalog.plus.contains(product.id) {
            guard await refreshEntitlements(), plusAccess.canPurchase(product.id) else {
                message = plusAccess.lifetimeOwned
                    ? commerceText("永久版已購買，無須再次購買 Nothing+。", "Lifetime is already owned. No additional Nothing+ purchase is needed.")
                    : commerceText("尚未確認購買權限，請稍後重試或恢復購買。", "Purchase access could not be confirmed. Retry or restore purchases.")
                return
            }
        }
        guard !Task.isCancelled else { return }
        do {
            let purchaseResult = try await product.purchase()
            switch purchaseResult {
            case .success(let result):
                await handle(result, finish: true)
                await refreshEntitlements()
            case .pending:
                message = commerceText("交易等待核准，尚未計入消費。", "Purchase pending approval; not counted yet.")
            case .userCancelled: break
            @unknown default:
                message = commerceText("未知交易狀態。", "Unknown purchase result.")
            }
        } catch { message = commerceText("購買未完成，請確認 App Store 交易狀態。", "Purchase incomplete. Check your App Store transaction status.") }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh()
            if !ledgerIssue { message = commerceText("已重新檢查購買權限。", "Purchase entitlements checked.") }
        } catch { message = commerceText("恢復購買失敗，請稍後重試。", "Restore failed. Try again later.") }
    }
}

struct CommerceView: View {
    @ObservedObject var model: CommerceModel
    @Environment(\.openURL) private var openURL
    @State private var document: NothingLegalDocument?
    @State private var showDetails = false
    private var missing: Int { CommerceCatalog.all.count - model.products.count }

    var body: some View {
        NothingPage(title: commerceText("商店", "Store")) {
            VStack(alignment: .leading, spacing: 0) {
                NothingLabel(commerceText("Nothing · 自願支持", "Nothing · Voluntary support"))
                ForEach(CommerceCatalog.tips, id: \.self) { id in
                    if let product = model.products[id] { purchaseRow(product, title: nil) }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    NothingLabel("Nothing+ · " + commerceText("色彩、字型", "Colors, fonts"))
                    if model.plusActive {
                        Image(systemName: "checkmark").font(.caption)
                            .accessibilityLabel(commerceText("已啟用", "Active"))
                    }
                }
                plusRow(CommerceCatalog.monthly, title: commerceText("月費", "Monthly"))
                plusRow(CommerceCatalog.yearly, title: commerceText("年費", "Yearly"))
                plusRow(CommerceCatalog.lifetime, title: commerceText("永久版", "Lifetime"))
                if !model.plusAccess.lifetimeOwned {
                    NothingLabel(commerceText("訂閱自動續訂；永久版一次付費。", "Subscriptions auto-renew; lifetime is a one-time purchase."))
                } else if model.plusAccess.verifiedIDs.contains(CommerceCatalog.monthly) || model.plusAccess.verifiedIDs.contains(CommerceCatalog.yearly) {
                    NothingLabel(commerceText("永久版不會取消現有訂閱。", "Lifetime does not cancel existing subscriptions."))
                }
            }
            if model.loading || model.busy {
                ProgressView().frame(maxWidth: .infinity).accessibilityLabel(commerceText("處理中", "Loading"))
            }
            if missing > 0 && !model.loading {
                Button { Task { await model.loadProducts() } } label: {
                    NothingRow {
                        Text(commerceText("重新載入", "Reload"))
                        Spacer()
                        Image(systemName: "arrow.clockwise")
                    }.font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let message = model.message { NothingLabel(message) }
            if model.ledgerIssue {
                Text(commerceText("消費紀錄無法驗證，購買已暫停。", "Spending record unavailable; purchases paused.")).font(.footnote).foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 0) {
                Button(commerceText("恢復購買", "Restore Purchases")) {
                    Task { await model.restore() }
                }.disabled(model.busy).frame(minHeight: 44, alignment: .leading)
                Button(commerceText("管理訂閱", "Manage Subscriptions")) {
                    openURL(URL(string: "https://apps.apple.com/account/subscriptions")!)
                }.frame(minHeight: 44, alignment: .leading)
                HStack(spacing: 20) {
                    ForEach(NothingLegalDocument.allCases) { item in
                        Button(item.title) { document = item }.frame(minHeight: 44)
                    }
                }.font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup(isExpanded: $showDetails) {
                    NothingLabel(commerceText("贊助沒有額外功能。月費、年費自動續訂，可在 Apple 帳號取消。永久版包含全部 Nothing+ 功能，但不會取消既有訂閱。", "Support purchases add no features. Monthly and yearly plans auto-renew and can be canceled in your Apple Account. Lifetime includes all Nothing+ features but does not cancel existing subscriptions."))
                } label: {
                    Text(commerceText("購買說明", "Purchase details")).font(.footnote)
                        .frame(minHeight: 44, alignment: .leading)
                }.foregroundStyle(.secondary)
            }.font(.subheadline)
        }.fullScreenCover(item: $document) { NothingLegalView(document: $0) }
         .task {
            await model.refreshEntitlements()
            await model.loadProducts()
         }
    }

    @ViewBuilder
    private func plusRow(_ id: String, title: String) -> some View {
        if model.plusAccess.includedByLifetime(id) {
            NothingRow {
                Text(title)
                Spacer()
                Text(commerceText("已購買", "Purchased")).font(.footnote)
                Image(systemName: "checkmark").font(.caption)
            }.foregroundStyle(.secondary).accessibilityElement(children: .combine)
        } else if let product = model.products[id] {
            purchaseRow(product, title: title)
        }
    }
    private func purchaseRow(_ product: Product, title: String?) -> some View {
        Button { Task { await model.purchase(product) } } label: {
            NothingRow {
                if let title { Text(title); Spacer() }
                Text(product.displayPrice).monospacedDigit()
                if title == nil { Spacer() }
            }
        }.disabled(model.busy || model.ledgerIssue || !model.plusAccess.canPurchase(product.id))
         .accessibilityLabel((title ?? "Nothing") + " " + product.displayPrice)
    }
}
