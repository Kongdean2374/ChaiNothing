import Foundation
import StoreKit
import SwiftUI
import Combine

func commerceText(_ zh: String, _ en: String) -> String {
    Locale.current.language.languageCode?.identifier == "zh" ? zh : en
}

@MainActor
final class CommerceModel: ObservableObject {
    @Published private(set) var products: [String: Product] = [:]
    @Published private(set) var ledger = SpendingLedger()
    @Published private(set) var plusActive = false
    @Published private(set) var busy = false
    @Published private(set) var loading = false
    @Published private(set) var ledgerIssue = false
    @Published private(set) var checked = false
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
        defer { loading = false }
        do {
            let values = try await Product.products(for: CommerceCatalog.all)
            products = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) })
            if products.count != CommerceCatalog.all.count {
                message = commerceText("部分商品暫時無法取得，請稍後重試。", "Some products are unavailable. Try again later.")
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

    func refreshEntitlements() async {
        entitlementRevision += 1
        let revision = entitlementRevision
        var entitled = false
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let t) = result,
                  CommerceCatalog.plus.contains(t.productID),
                  t.revocationDate == nil, !t.isUpgraded else { continue }
            entitled = true
        }
        guard revision == entitlementRevision else { return }
        plusActive = entitled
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
        do {
            switch try await product.purchase() {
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

    func formattedTotals(production: Bool) -> [String] {
        ledger.totals(production: production).sorted { $0.key < $1.key }.map { $0.value.formatted(.currency(code: $0.key)) }
    }
}

struct CommerceView: View {
    @ObservedObject var model: CommerceModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(commerceText("完全免費。付費是自願的，不會增加遊玩時間、戳戳數、排名或成就。", "Completely free. Payments are optional and do not increase time, taps, rankings or achievements."))
                        .font(.footnote)
                }
                Section {
                    ForEach(CommerceCatalog.tips, id: \.self) { id in
                        purchaseRow(id, title: "Nothing")
                    }
                } header: { Text(commerceText("自願支持", "Optional support")) }
                footer: { Text(commerceText("每次付款都是獨立的消耗型支持，沒有額外功能。", "Each tip is a separate consumable purchase with no extra features.")) }
                Section {
                    if model.plusActive { Label(commerceText("Nothing+ 已啟用", "Nothing+ active"), systemImage: "checkmark.circle") }
                    purchaseRow(CommerceCatalog.monthly, title: commerceText("Nothing+ 月費", "Nothing+ Monthly"))
                    purchaseRow(CommerceCatalog.yearly, title: commerceText("Nothing+ 年費", "Nothing+ Yearly"))
                    purchaseRow(CommerceCatalog.lifetime, title: commerceText("Nothing+ 永久版", "Nothing+ Lifetime"))
                } header: { Text("Nothing+") }
                footer: {
                    Text(commerceText("解鎖色彩與字型。月費與年費會自動續訂，可在 Apple 帳號管理或取消；永久版不會續訂。買斷不會自動取消既有訂閱。", "Unlock colors and fonts. Monthly and yearly subscriptions renew automatically; manage or cancel in your Apple Account. Lifetime is a one-time purchase and does not cancel existing subscriptions."))
                }
                Section {
                    Button(commerceText("恢復購買", "Restore Purchases")) { Task { await model.restore() } }.disabled(model.busy)
                    Button(commerceText("管理訂閱", "Manage Subscriptions")) {
                        if let url = URL(string: "https://apps.apple.com/account/subscriptions") { openURL(url) }
                    }
                    Link(commerceText("使用條款", "Terms of Use"), destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    Button(commerceText("重新載入商品", "Reload Products")) { Task { await model.loadProducts() } }.disabled(model.loading)
                    if model.loading || model.busy { ProgressView() }
                    if let message = model.message { Text(message).font(.footnote) }
                    if model.ledgerIssue { Text(commerceText("本機消費紀錄無法驗證或保存，購買已暫停。", "Local spending record unavailable; purchases paused.")).font(.footnote).foregroundStyle(.orange) }
                }
            }
            .navigationTitle(commerceText("商店", "Store"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(commerceText("完成", "Done")) { dismiss() } } }
            .task { await model.loadProducts() }
        }
    }
    @ViewBuilder
    private func purchaseRow(_ id: String, title: String) -> some View {
        if let product = model.products[id] {
            Button {
                Task { await model.purchase(product) }
            } label: {
                HStack {
                    Text(title).foregroundStyle(.primary)
                    Spacer()
                    Text(product.displayPrice).monospacedDigit()
                }
            }.disabled(model.busy || model.ledgerIssue)
        } else {
            HStack {
                Text(title)
                Spacer()
                Text("—").foregroundStyle(.secondary)
            }.foregroundStyle(.secondary)
        }
    }
}
