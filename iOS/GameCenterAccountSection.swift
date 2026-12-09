import SwiftUI

struct GameCenterAccountSection: View {
    @ObservedObject var gameCenter: GameCenterAccess
    let openOnline: (GameCenterAccess.Destination) -> Void

    private var status: String {
        switch gameCenter.syncState {
        case .signedOut: return commerceText("尚未登入", "Not signed in")
        case .idle: return commerceText("等待讀取", "Waiting to refresh")
        case .loading: return commerceText("正在同步 Apple 紀錄…", "Refreshing Apple records…")
        case .complete: return commerceText("Apple 紀錄已更新", "Apple records refreshed")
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
            if gameCenter.authenticated {
                if let name = gameCenter.displayName { NothingLabel(commerceText("已登入 · ", "Signed in · ") + name) }
                HStack {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if gameCenter.syncState == .loading { ProgressView() }
                    else {
                        Button(commerceText("重新同步", "Refresh")) { gameCenter.refreshProgress() }
                            .font(.caption).frame(minHeight: 44)
                    }
                }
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
                NothingLabel(commerceText("已讀取的 Apple 紀錄與本機進度分開顯示。正式戰績上傳尚未開放。", "Apple records are displayed separately from local progress. Competitive uploads are not yet enabled."))
            }
        }
        .onAppear { gameCenter.refreshAuthentication() }
    }
}
