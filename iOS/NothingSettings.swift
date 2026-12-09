import SwiftUI

struct NothingSettings: View {
    @ObservedObject var model: CommerceModel
    let storageIssue: Bool
    let competitionSnapshot: () throws -> PlayState
    @ObservedObject var gameCenter: GameCenterAccess
    @AppStorage("haptics") private var haptics = true
    @AppStorage("keepAwake") private var keepAwake = false
    @AppStorage("nothingPlusColor") private var color = "white"
    @AppStorage("nothingPlusFont") private var font = "mono"
    @State private var document: NothingLegalDocument?
    @State private var showDiagnostics = false
    @State private var showAbout = false

    var body: some View {
        NothingPage(title: commerceText("設定", "Settings")) {
            VStack(spacing: 4) {
                Toggle(commerceText("震動", "Vibration"), isOn: $haptics).tint(.gray)
                Toggle(commerceText("防止自動鎖定", "Keep screen awake"), isOn: $keepAwake).tint(.gray)
            }
            VStack(alignment: .leading, spacing: 4) {
                NothingLabel("Nothing+")
                NothingRow {
                    Text(commerceText("顏色", "Color"))
                    Spacer()
                    if model.plusActive {
                        Picker(commerceText("顏色", "Color"), selection: $color) {
                            Text(commerceText("白色", "White")).tag("white")
                            Text(commerceText("薄荷綠", "Mint")).tag("mint")
                            Text(commerceText("青色", "Cyan")).tag("cyan")
                            Text(commerceText("橘色", "Orange")).tag("orange")
                            Text(commerceText("粉色", "Pink")).tag("pink")
                        }.labelsHidden().pickerStyle(.menu)
                    } else { Image(systemName: "lock").foregroundStyle(.secondary) }
                }
                NothingRow {
                    Text(commerceText("字型", "Font"))
                    Spacer()
                    if model.plusActive {
                        Picker(commerceText("字型", "Font"), selection: $font) {
                            Text(commerceText("等寬", "Monospaced")).tag("mono")
                            Text(commerceText("圓體", "Rounded")).tag("rounded")
                            Text(commerceText("襯線", "Serif")).tag("serif")
                            Text(commerceText("系統", "System")).tag("system")
                        }.labelsHidden().pickerStyle(.menu)
                    } else { Image(systemName: "lock").foregroundStyle(.secondary) }
                }
            }
            if storageIssue || model.ledgerIssue || model.ledger.missingAmount(production: model.displayProduction) {
                VStack(alignment: .leading, spacing: 8) {
                    if storageIssue { Text(commerceText("存檔暫時無法驗證或保存。", "Save unavailable or unverified.")) }
                    if model.ledgerIssue { Text(commerceText("消費紀錄無法驗證，購買已暫停。", "Spending record unavailable; purchases paused.")) }
                    if model.ledger.missingAmount(production: model.displayProduction) { Text(commerceText("部分交易金額未知", "Some transaction amounts unknown")) }
                }.font(.footnote).foregroundStyle(.orange)
            }
            GameCenterAccountSection(gameCenter: gameCenter) { gameCenter.open($0) }
            if AttestDeviceDiagnostic.visible {
                DisclosureGroup(commerceText("診斷", "Diagnostics"), isExpanded: $showDiagnostics) {
                    AttestDeviceDiagnosticView()
                    GameCenterProofDiagnosticView(gameCenter: gameCenter)
                    OwnerCompetitionView(gameCenter: gameCenter, snapshot: competitionSnapshot)
                }.font(.subheadline).foregroundStyle(.secondary)
            }
            DisclosureGroup(commerceText("關於", "About"), isExpanded: $showAbout) {
                ForEach(NothingLegalDocument.allCases) { item in
                    Button { document = item } label: {
                        NothingRow { Text(item.title); Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Link(destination: NothingWebsite.url()) {
                    NothingRow { Text(commerceText("官網", "Official Website")); Spacer(); Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary) }
                }
                Link(destination: NothingWebsite.url(for: "support")) {
                    NothingRow { Text(commerceText("支援", "Support")); Spacer(); Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary) }
                }
                Link(destination: URL(string: "mailto:a0908259159@icloud.com")!) {
                    NothingRow { Text(commerceText("聯絡", "Contact")); Spacer(); Image(systemName: "envelope").font(.caption).foregroundStyle(.secondary) }
                }
                NothingLabel("Nothing. " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"))
            }.font(.subheadline).foregroundStyle(.secondary)
        }.fullScreenCover(item: $document) { NothingLegalView(document: $0) }
    }
}


// Visible only in the existing sandbox diagnostic section. The server token
// is the actual authorization boundary, not the receipt filename.
@MainActor
private struct OwnerCompetitionView: View {
    @ObservedObject var gameCenter: GameCenterAccess
    let snapshot: () throws -> PlayState
    @Environment(\.scenePhase) private var scenePhase
    @State private var token = ""
    @State private var busy = false
    @State private var result = ""
    @State private var confirmEnrollment = false

    private var ready: Bool {
        gameCenter.authenticated && CompetitionAPI.validOwnerToken(token) && !busy && scenePhase == .active
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NothingLabel(commerceText("私人同步驗收", "Private sync test"))
            SecureField(commerceText("限時授權金鑰", "Temporary access token"), text: $token)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(.caption.monospaced())
            Button(commerceText("註冊測試裝置", "Enroll test device")) {
                confirmEnrollment = true
            }.disabled(!ready)
            Button(commerceText("同步測試紀錄", "Sync test records")) {
                Task { await run(enroll: false) }
            }.disabled(!ready)
            if busy { ProgressView() }
            if !result.isEmpty { Text(verbatim: result).font(.caption).textSelection(.enabled) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { token = "" }
        }
        .onDisappear { token = "" }
        .confirmationDialog(commerceText("註冊私人測試裝置？", "Enroll private test device?"),
            isPresented: $confirmEnrollment, titleVisibility: .visible) {
            Button(commerceText("註冊", "Enroll")) { Task { await run(enroll: true) } }
            Button(commerceText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(commerceText("此操作將使用 Game Center 與 Apple 裝置驗證。僅寫入私人測試紀錄，不影響正式排行榜。", "Uses Game Center and Apple device attestation. Writes private test records only, not public rankings."))
        }
    }
    private func run(enroll: Bool) async {
        guard ready, AttestDeviceDiagnostic.visible else { return }
        busy = true
        defer { busy = false }
        do {
            let api = try CompetitionAPI(origin: CompetitionAPI.ownerOrigin, ownerToken: token)
            if enroll {
                let runner = CompetitionEnrollmentRunner(api: api, snapshot: snapshot)
                switch try await runner.runExplicitEnrollment() {
                case .enrolled: result = commerceText("測試裝置已註冊", "Test device enrolled")
                case .alreadyEnrolled: result = commerceText("測試裝置已註冊，無須重複", "Already enrolled")
                case .recovered: result = commerceText("已確認先前的註冊", "Enrollment recovered")
                }
            } else {
                let runner = CompetitionSyncRunner(api: api, snapshot: snapshot)
                switch try await runner.runExplicitSync() {
                case .notEnrolled: result = commerceText("請先註冊", "Enroll first")
                case .noNewData: result = commerceText("沒有新紀錄", "No new data")
                case .synchronized: result = commerceText("私人同步成功", "Private sync succeeded")
                case .restricted: result = commerceText("測試帳號受限", "Test account restricted")
                case .resetRequired, .mismatch: result = commerceText("紀錄不一致，已停止", "Record mismatch; stopped")
                }
            }
        } catch let CompetitionAPI.Failure.rejected(status, code) {
            // Only known bounded server error codes; never display credentials,
            // raw proof, server response, or full transport error.
            let safe = code.utf8.count <= 64 && code.utf8.allSatisfy {
                (97...122).contains($0) || (48...57).contains($0) || $0 == 95
            } ? code : "unavailable"
            result = "HTTP \(status) · \(safe)"
        } catch {
            let e = error as NSError
            result = commerceText("驗收未完成", "Test incomplete") + " (\(e.code))"
        }
    }
}
