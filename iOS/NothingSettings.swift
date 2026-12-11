import SwiftUI

struct NothingSettings: View {
    @ObservedObject var model: CommerceModel
    @ObservedObject var play: PlayModel
    @ObservedObject var gameCenter: GameCenterAccess
    @ObservedObject var ownerSync: OwnerSyncSession
    private var storageIssue: Bool { play.storageIssue }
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
                    OwnerCompetitionView(gameCenter: gameCenter, play: play, session: ownerSync)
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


// Private testing remains isolated from the public App Store experience.
@MainActor
private struct OwnerCompetitionView: View {
    @ObservedObject var gameCenter: GameCenterAccess
    @ObservedObject var play: PlayModel
    @ObservedObject var session: OwnerSyncSession
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmEnrollment = false

    private var ready: Bool {
        gameCenter.authenticated && CompetitionAPI.validOwnerToken(session.currentToken) &&
        !session.busy && scenePhase == .active
    }
    private var local: CompetitionTotals { CompetitionTotals(play: play.state) }
    private var checkpoint: CompetitionCheckpoint? {
        guard let checkpoint = session.checkpoint,
              checkpoint.playerID == gameCenter.verifiedPlayerID else { return nil }
        return checkpoint
    }
    private var disabledReason: String? {
        if session.busy { return commerceText("正在同步，請勿重複操作", "Sync in progress") }
        if !gameCenter.authenticated { return commerceText("等待 Game Center 登入", "Waiting for Game Center sign-in") }
        if !CompetitionAPI.validOwnerToken(session.currentToken) { return commerceText("請輸入有效的私人授權金鑰", "Enter a valid private access token") }
        if checkpoint == nil { return commerceText("請先註冊測試裝置", "Enroll the test device first") }
        return nil
    }
    private func time(_ ms: Int64) -> String {
        let s = ms / 1000
        return String(format: "%02lld:%02lld:%02lld.%03lld", s / 3600, (s / 60) % 60, s % 60, ms % 1000)
    }
    private func totals(_ title: String, ms: Int64, taps: Int64) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(time(ms)).monospacedDigit()
                Spacer()
                Text(taps.formatted() + commerceText(" 次", " pokes")).monospacedDigit()
            }.font(.caption)
        }.padding(.vertical, 3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NothingLabel(commerceText("私人同步驗收", "Private sync test"))
            SecureField(commerceText("限時授權金鑰", "Temporary access token"), text: Binding(
                get: { session.currentToken },
                set: { session.updateToken($0) }))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(.caption.monospaced()).disabled(session.busy || !gameCenter.authenticated)
            Toggle(commerceText("記住測試金鑰（僅本機）", "Remember test token on this device"), isOn: Binding(
                get: { session.remembering }, set: { session.rememberToken($0) }))
                .disabled(session.busy || !CompetitionAPI.validOwnerToken(session.currentToken))
            Toggle(commerceText("自動同步（前景）", "Automatic sync in foreground"), isOn: Binding(
                get: { session.automatic }, set: { session.setAutomatic($0) }))
                .disabled(session.busy || !CompetitionAPI.validOwnerToken(session.currentToken))
            Button(commerceText("清除記住的金鑰", "Forget saved token")) { session.forget() }
                .disabled(session.busy || !gameCenter.authenticated)
            Divider()
            totals(commerceText("本機總紀錄", "Local total"), ms: local.elapsedMs, taps: local.taps)
            if let checkpoint {
                totals(commerceText("上次確認的伺服器紀錄", "Last confirmed server totals"), ms: checkpoint.remoteElapsedMs, taps: checkpoint.remoteTaps)
                if let scoped = play.competitionState(for: checkpoint.playerID),
                   let delta = CompetitionTotals(play: scoped).delta(from: checkpoint.baseline) {
                    totals(commerceText("尚未確認（含待傳送）", "Not yet confirmed (including pending)"), ms: delta.elapsedMs, taps: delta.taps)
                    if checkpoint.resetGeneration == 0,
                       local.elapsedMs >= checkpoint.remoteElapsedMs,
                       local.taps >= checkpoint.remoteTaps,
                       local.elapsedMs - checkpoint.remoteElapsedMs >= delta.elapsedMs,
                       local.taps - checkpoint.remoteTaps >= delta.taps {
                        totals(commerceText("僅保留於本機（不列入競賽）", "Local only (not competitive)"),
                               ms: local.elapsedMs - checkpoint.remoteElapsedMs - delta.elapsedMs,
                               taps: local.taps - checkpoint.remoteTaps - delta.taps)
                    }
                } else {
                    Text(commerceText("本機與基準不一致，請勿清除存檔", "Local totals differ from baseline; do not erase saves"))
                        .foregroundStyle(.orange).font(.caption)
                }
                if let pending = checkpoint.pending {
                    totals(commerceText("已固定的待確認批次", "Frozen unconfirmed batch"), ms: pending.batch.elapsedMs, taps: pending.batch.taps)
                }
                if let stamp = checkpoint.lastSyncMs, checkpoint.sequence > 0 {
                    Text(commerceText("上次成功同步：", "Last successful sync: ") +
                         Date(timeIntervalSince1970: Double(stamp) / 1000).formatted())
                        .font(.caption)
                }
                if session.remainingSeconds > 0 {
                    Text(commerceText("下次同步：", "Next sync: ") +
                         String(format: "%02d:%02d", session.remainingSeconds / 60, session.remainingSeconds % 60))
                        .monospacedDigit().font(.caption)
                }
            }
            Button(checkpoint == nil ? commerceText("註冊測試裝置", "Enroll test device") :
                   commerceText("已註冊測試裝置", "Test device enrolled")) {
                confirmEnrollment = true
            }.disabled(!ready || checkpoint != nil)
            Button(session.remainingSeconds > 0 ? commerceText("同步冷卻中", "Sync cooling down") :
                   commerceText("同步測試紀錄", "Sync test records")) {
                Task { await session.run(enroll: false, gameCenter: gameCenter, play: play) }
            }.disabled(!ready || checkpoint == nil || session.remainingSeconds > 0)
            if let disabledReason { Text(disabledReason).font(.caption).foregroundStyle(.secondary) }
            if session.busy { ProgressView() }
            if !session.result.isEmpty { Text(verbatim: session.result).font(.caption).textSelection(.enabled) }
            Text(commerceText("測試紀錄與正式排行榜分離；離線遊玩仍會保存至本機。", "Test records are isolated from public rankings; offline play remains local."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { session.activate(gameCenter: gameCenter, play: play) }
        .confirmationDialog(commerceText("註冊私人測試裝置？", "Enroll private test device?"),
            isPresented: $confirmEnrollment, titleVisibility: .visible) {
            Button(commerceText("註冊", "Enroll")) {
                Task { await session.run(enroll: true, gameCenter: gameCenter, play: play) }
            }
            Button(commerceText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(commerceText("此操作將使用 Game Center 與 Apple 裝置驗證。僅寫入私人測試紀錄，不影響正式排行榜。", "Uses Game Center and Apple device attestation. Writes private test records only, not public rankings."))
        }
    }
}
