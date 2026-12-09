import Foundation
import StoreKit
import SwiftUI
import Combine
import UIKit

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
    @Published private(set) var verifiedAppProduction: Bool?
    var displayProduction: Bool {
        SpendingDisplay.production(verifiedAppEnvironment: verifiedAppProduction,
            sandboxReceiptHint: Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt")
    }
    var displayedSpending: String {
        SpendingDisplay.text(ledger: ledger, production: displayProduction, checked: checked, issue: ledgerIssue)
    }

    @Published private(set) var message: String?
    @Published private(set) var diagnosing = false
    @Published private(set) var diagnosticReport = ""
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
        guard !loading, !diagnosing else { return }
        loading = true
        message = nil
        defer { loading = false }
        do {
            let values = try await Product.products(for: CommerceCatalog.all)
            products = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) })
            if products.count != CommerceCatalog.all.count {
                message = products.isEmpty
                    ? commerceText("未取得任何商品，請執行商店診斷。", "No products returned. Run store diagnostics.")
                    : commerceText("部分商品暫時無法取得，請稍後重試。", "Some products are unavailable. Try again later.")
            }
        } catch {
            message = commerceText("商店暫時無法連線。", "The store is temporarily unavailable.")
        }
    }

    // Read-only, on-demand diagnostics; no purchases, account identifiers or uploads.
    func diagnoseStore() async {
        guard !diagnosing, !loading, !busy else { return }
        diagnosing = true
        defer { diagnosing = false }
        let ids = CommerceCatalog.all
        let bundle = Bundle.main
        var lines = [
            "ChaiNothing StoreKit diagnostic v1",
            "UTC: \(ISO8601DateFormatter().string(from: Date()))",
            "Bundle ID: \(bundle.bundleIdentifier ?? "unknown")",
            "Expected Bundle ID: cc.chaihome.nothing",
            "Version: \(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")",
            "Build: \(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown")",
            "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Can make payments: \(AppStore.canMakePayments)",
            "Requested IDs (\(ids.count)): \(ids.joined(separator: ", "))"
        ]
        diagnosticReport = lines.joined(separator: "\n")
        if let storefront = await Storefront.current {
            lines.append("Storefront: \(storefront.countryCode) (ID: \(storefront.id))")
        } else {
            lines.append("Storefront: unavailable")
        }
        // Receipt contents are never read; the filename is only an environment hint.
        lines.append("Receipt hint: \(bundle.appStoreReceiptURL?.lastPathComponent ?? "unavailable")")
        let start = Date()
        do {
            let values = try await Product.products(for: ids)
            let returned = values.map(\.id).sorted()
            lines.append("StoreKit 2 batch: \(returned.count)/\(ids.count) in \(Self.elapsed(start))")
            lines.append("Returned: \(returned.isEmpty ? "(none)" : returned.joined(separator: ", "))")
            lines.append("Missing: \(ids.filter { !returned.contains($0) }.joined(separator: ", "))")
            products = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) })
            message = returned.count == ids.count ? nil : commerceText("部分或全部商品未取得。", "Some or all products are unavailable.")
        } catch {
            lines.append("StoreKit 2 batch error (\(Self.elapsed(start))): \(Self.describe(error))")
        }
        diagnosticReport = lines.joined(separator: "\n")
        // Individual requests are sequential and only run after an explicit user action.
        for id in ids {
            let start = Date()
            do {
                let values = try await Product.products(for: [id])
                let matched = values.first { $0.id == id }
                if let matched { products[id] = matched }
                lines.append("SK2 \(id): \(matched == nil ? "EMPTY" : "OK") (\(Self.elapsed(start)))")
            } catch {
                lines.append("SK2 \(id): \(Self.describe(error)) (\(Self.elapsed(start)))")
            }
            diagnosticReport = lines.joined(separator: "\n")
        }
        lines.append("StoreKit 1 cross-check (read-only):")
        diagnosticReport = lines.joined(separator: "\n")
        let legacy = LegacyProductProbe()
        lines.append(await legacy.query(ids))
        lines.append("Final available IDs: \(products.keys.sorted().joined(separator: ", "))")
        lines.append("Final count: \(products.count)/\(ids.count)")
        if products.count == ids.count { message = nil }
        lines.append("Complete. No purchase was attempted.")
        diagnosticReport = lines.joined(separator: "\n")
    }

    private static func elapsed(_ start: Date) -> String {
        String(format: "%.2fs", max(0, Date().timeIntervalSince(start)))
    }

    fileprivate nonisolated static func describe(_ error: Error) -> String {
        let e = error as NSError
        // Only domain/code and system descriptions; never include arbitrary userInfo.
        var result = "\(e.domain) (\(e.code)): \(e.localizedDescription)"
        if let underlying = e.userInfo[NSUnderlyingErrorKey] as? NSError {
            result += " | underlying: \(underlying.domain) (\(underlying.code)): \(underlying.localizedDescription)"
        }
        return result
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
        if case .verified(let app) = try? await AppTransaction.shared {
            verifiedAppProduction = app.environment == .production
        }
        await refreshEntitlements()
        for await result in StoreKit.Transaction.unfinished { await handle(result, finish: true) }
        // Finished consumables are retained locally; other verified history and refunds are reconciled.
        for await result in StoreKit.Transaction.all { await handle(result, finish: false) }
        await refreshEntitlements()
    }

    func purchase(_ product: Product) async {
        guard !busy, !diagnosing, !ledgerIssue, CommerceCatalog.all.contains(product.id) else { return }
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
        guard !busy, !diagnosing else { return }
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
    @Environment(\.openURL) private var openURL
    @State private var document: NothingLegalDocument?
    @State private var showDetails = false
    @State private var showDiagnostics = false
    private var missing: Int { CommerceCatalog.all.count - model.products.count }

    var body: some View {
        NothingPage(title: commerceText("商店", "Store")) {
            if !model.displayProduction {
                NothingLabel(commerceText("測試消費 · ", "Test spending · ") + model.displayedSpending)
            }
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
            if model.loading || model.busy || model.diagnosing {
                ProgressView().frame(maxWidth: .infinity).accessibilityLabel(commerceText("處理中", "Loading"))
            }
            if missing > 0 && !model.loading && !model.diagnosing {
                Button { Task { await model.loadProducts() } } label: {
                    NothingRow {
                        Text(commerceText("重新載入", "Reload"))
                        Spacer()
                        Text("\(model.products.count)/\(CommerceCatalog.all.count)").monospacedDigit()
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
                }.disabled(model.busy || model.diagnosing).frame(minHeight: 44, alignment: .leading)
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
                DisclosureGroup(isExpanded: $showDiagnostics) {
                    Button(commerceText("執行診斷", "Run diagnostics")) {
                        Task { await model.diagnoseStore() }
                    }.disabled(model.loading || model.busy || model.diagnosing).frame(minHeight: 44)
                    if !model.diagnosticReport.isEmpty {
                        Text(verbatim: model.diagnosticReport)
                            .font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(commerceText("複製診斷報告", "Copy diagnostic report")) {
                            UIPasteboard.general.setItems(
                                [["public.utf8-plain-text": model.diagnosticReport]],
                                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                        }.frame(minHeight: 44).disabled(model.diagnosing)
                    }
                } label: {
                    Text(commerceText("商店診斷", "Store diagnostics")).font(.footnote)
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
        }.disabled(model.busy || model.ledgerIssue || model.diagnosing || !model.plusAccess.canPurchase(product.id))
         .accessibilityLabel((title ?? "Nothing") + " " + product.displayPrice)
    }
}

// Legacy StoreKit is intentionally used only for the invalid-ID response.
@MainActor
private final class LegacyProductProbe: NSObject, SKProductsRequestDelegate {
    private var request: SKProductsRequest?
    private var completion: CheckedContinuation<String, Never>?
    private var timeout: Task<Void, Never>?

    func query(_ ids: [String]) async -> String {
        await withCheckedContinuation { continuation in
            completion = continuation
            let req = SKProductsRequest(productIdentifiers: Set(ids))
            request = req
            req.delegate = self
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish("SK1 timed out (20s)")
            }
            req.start()
        }
    }

    nonisolated func productsRequest(_ request: SKProductsRequest, didReceive response: SKProductsResponse) {
        let valid = response.products.map(\.productIdentifier).sorted()
        let invalid = response.invalidProductIdentifiers.sorted()
        let result = "SK1 returned: \(valid.isEmpty ? "(none)" : valid.joined(separator: ", "))\nSK1 invalid IDs: \(invalid.isEmpty ? "(none)" : invalid.joined(separator: ", "))"
        Task { @MainActor in self.finish(result) }
    }

    nonisolated func request(_ request: SKRequest, didFailWithError error: Error) {
        let result = "SK1 error: \(CommerceModel.describe(error))"
        Task { @MainActor in self.finish(result) }
    }

    private func finish(_ result: String) {
        guard let continuation = completion else { return }
        completion = nil
        timeout?.cancel()
        timeout = nil
        request?.delegate = nil
        request?.cancel()
        request = nil
        continuation.resume(returning: result)
    }
}
