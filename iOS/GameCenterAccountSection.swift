import SwiftUI

struct GameCenterAccountSection: View {
    @ObservedObject var gameCenter: GameCenterAccess
    let openOnline: (GameCenterAccess.Destination) -> Void
    @State private var showProgress = false

    private var status: String {
        switch gameCenter.syncState {
        case .signedOut: return gameCenter.authenticationPending ? commerceText("正在恢復登入…", "Restoring sign-in…") : commerceText("尚未登入，可離線遊玩", "Not signed in; offline play available")
        case .idle: return commerceText("等待讀取", "Waiting to refresh")
        case .loading: return commerceText("正在讀取線上紀錄…", "Loading online records…")
        case .complete: return commerceText("已讀取線上紀錄", "Online records loaded")
        case .partial: return commerceText("部分 Apple 紀錄尚未取得", "Some Apple records unavailable")
        case .unavailable: return commerceText("暫時無法讀取 Apple 紀錄", "Apple records unavailable")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NothingLabel("Game Center")
            Button { openOnline(.overview) } label: {
                NothingRow {
                    Text(gameCenter.actionTitle)
                    Spacer()
                    Image(systemName: gameCenter.authenticated ? "checkmark.circle" : "person.crop.circle")
                }
            }
            if !gameCenter.authenticated { NothingLabel(status) }
            if gameCenter.authenticated {
                if let name = gameCenter.displayName { NothingLabel(commerceText("已登入 · ", "Signed in · ") + name) }
                HStack {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if gameCenter.syncState == .loading { ProgressView() }
                    else {
                        Button(commerceText("重新讀取", "Reload")) { gameCenter.refreshProgress() }
                            .font(.caption).frame(minHeight: 44)
                    }
                }
                DisclosureGroup(commerceText("線上紀錄", "Online records"), isExpanded: $showProgress) {
                let progress = gameCenter.remoteProgress
                NothingRow {
                    Text(commerceText("線上成就", "Online achievements"))
                    Spacer()
                    Text(progress.unlockedCount.map { "\($0) / 20" } ?? "—").monospacedDigit()
                }
                NothingRow {
                    Text(commerceText("線上時間（秒）", "Online time (seconds)"))
                    Spacer()
                    Text(progress.scoreText(GameCenterRemoteProgress.timeID)).monospacedDigit()
                }
                NothingRow {
                    Text(commerceText("線上戳戳", "Online pokes"))
                    Spacer()
                    Text(progress.scoreText(GameCenterRemoteProgress.tapsID)).monospacedDigit()
                }
                NothingRow {
                    Text(commerceText("線上成就點數", "Online achievement points"))
                    Spacer()
                    Text(progress.scoreText(GameCenterRemoteProgress.pointsID)).monospacedDigit()
                }
                NothingLabel(commerceText("線上紀錄僅供瀏覽。本機成就與戰績保存在此裝置。", "Online records are read-only. Local achievements and scores are stored on this device."))
                }.font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .onAppear { gameCenter.activate() }
    }
}
