import SwiftUI

struct NothingSettings: View {
    @ObservedObject var model: CommerceModel
    @ObservedObject var play: PlayModel
    @ObservedObject var gameCenter: GameCenterAccess
    private var storageIssue: Bool { play.storageIssue }
    @AppStorage("haptics") private var haptics = true
    @AppStorage("keepAwake") private var keepAwake = false
    @AppStorage("nothingPlusColor") private var color = "white"
    @AppStorage("nothingPlusFont") private var font = "mono"
    @State private var document: NothingLegalDocument?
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
            if storageIssue || model.ledgerIssue || model.ledger.missingAmount(production: true) {
                VStack(alignment: .leading, spacing: 8) {
                    if storageIssue { Text(commerceText("存檔暫時無法驗證或保存。", "Save unavailable or unverified.")) }
                    if model.ledgerIssue { Text(commerceText("消費紀錄無法驗證，購買已暫停。", "Spending record unavailable; purchases paused.")) }
                    if model.ledger.missingAmount(production: true) { Text(commerceText("部分交易金額未知", "Some transaction amounts unknown")) }
                }.font(.footnote).foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 4) {
                NothingLabel("Game Center")
                Button {
                    if gameCenter.authenticated {
                        gameCenter.disconnect()
                        play.sample(gameCenterID: nil)
                    } else {
                        gameCenter.connect()
                    }
                } label: {
                    NothingRow {
                        Text(gameCenter.authenticated
                             ? commerceText("登出 Game Center", "Sign Out of Game Center")
                             : commerceText("登入 Game Center", "Sign In to Game Center"))
                        Spacer(minLength: 8)
                        if let name = gameCenter.displayName {
                            Text(name).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        } else if gameCenter.authenticationPending {
                            ProgressView()
                        }
                    }
                }
                .disabled(gameCenter.authenticationPending)
                .accessibilityHint(gameCenter.authenticated
                    ? commerceText("暫停此 App 的 Game Center 同步，保留紀錄。", "Pause Game Center for this app and keep records.")
                    : commerceText("登入後會自動同步線上成績。", "Sign in to sync online scores automatically."))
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
