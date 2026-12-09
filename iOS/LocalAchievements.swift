import SwiftUI
import Foundation

struct LocalAchievement: Identifiable {
    enum Metric: Hashable { case seconds, taps }
    let id: String
    let metric: Metric
    let threshold: Int64
    let zh: String
    let en: String
    var points: Int { 50 }
    func earned(in state: PlayState) -> Bool {
        (metric == .seconds ? state.seconds : state.taps) >= threshold
    }
    var title: String { commerceText(zh, en) }
    var requirement: String {
        if metric == .taps {
            return commerceText("累計戳戳 " + threshold.formatted() + " 次", "Poke " + threshold.formatted() + " times")
        }
        let value = threshold < 3600 ? threshold / 60 : threshold / 3600
        let unit = threshold < 3600 ? commerceText(" 分鐘", " min") : commerceText(" 小時", " hr")
        return commerceText("累計浪費 ", "Waste ") + value.formatted() + unit
    }
}

enum LocalAchievementCatalog {
    static let all: [LocalAchievement] = {
        let times: [(Int64, String, String)] = [
            (60,"毫無意義的開始","A Meaningless Beginning"),
            (600,"十分無聊","Ten Minutes of Nothing"),
            (1800,"半小時消失了","Half an Hour Gone"),
            (3600,"一小時的虛無","An Hour of Nothing"),
            (36000,"十小時毫無成果","Ten Hours, Zero Results"),
            (86400,"人生少了一天","A Day Gone"),
            (360000,"百小時的虛無","A Hundred Hours of Nothing"),
            (1800000,"五百小時沒有進展","500 Hours, Zero Progress"),
            (3600000,"千小時的虛無","A Thousand Hours of Nothing"),
            (36000000,"虛無本身","Nothing Itself")]
        let taps: [(Int64, String, String)] = [
            (1,"第一次戳戳","First Poke"), (10,"再戳九下","Nine More Pokes"),
            (100,"百次毫無變化","A Hundred Pokes"), (1000,"手指開始上班","Finger at Work"),
            (10000,"你真的很閒","Ten Thousand Pokes"), (50000,"毫無意義的毅力","Meaningless Persistence"),
            (100000,"十萬次的虛無","A Hundred Thousand Pokes"), (500000,"手指的職業生涯","A Finger Career"),
            (1000000,"百萬次什麼都沒有","A Million Pokes"), (10000000,"戳戳之神","God of Pokes")]
        return times.map { LocalAchievement(id: "nothing.time.\($0.0)", metric: .seconds, threshold: $0.0, zh: $0.1, en: $0.2) }
        + taps.map { LocalAchievement(id: "nothing.taps.\($0.0)", metric: .taps, threshold: $0.0, zh: $0.1, en: $0.2) }
    }()
    static func points(for state: PlayState) -> Int {
        all.filter { $0.earned(in: state) }.reduce(0) { $0 + $1.points }
    }
}

struct LocalAchievementsView: View {
    @ObservedObject var model: PlayModel
    let displayName: String?
    let openOnline: (GameCenterAccess.Destination) -> Void

    var body: some View {
        NothingPage(title: commerceText("成就", "Achievements")) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(LocalAchievementCatalog.points(for: model.state)) / 1000")
                    .font(.title.monospacedDigit())
                    .accessibilityLabel(commerceText("本機成就點數", "Local achievement points"))
                Spacer()
                Button { openOnline(.overview) } label: {
                    Image(systemName: "globe").font(.title3).frame(width: 44, height: 44)
                }.accessibilityLabel(commerceText("開啟 Game Center（選用）", "Open Game Center (optional)"))
            }
            NothingLabel(commerceText("本機成就 · 全球戰績同步尚未開放", "Local achievements · Global score sync not available"))
            VStack(alignment: .leading, spacing: 4) {
                if let displayName {
                    NothingLabel("Game Center · " + displayName)
                }
                Button { openOnline(.achievements) } label: {
                    NothingRow {
                        Text(commerceText("Game Center 成就", "Game Center achievements"))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }
                Button { openOnline(.leaderboards) } label: {
                    NothingRow {
                        Text(commerceText("全球排行榜", "Global leaderboards"))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }
                NothingLabel(commerceText("選用 Apple 原生頁面。若首次登入，完成登入後可再次開啟；本機紀錄不會直接上傳。", "Optional Apple-native views. If sign-in is required, reopen after signing in; local records are not uploaded directly."))
            }
            ForEach([LocalAchievement.Metric.seconds, .taps], id: \.self) { metric in
                VStack(alignment: .leading, spacing: 6) {
                    NothingLabel(metric == .seconds ? commerceText("時間", "Time") : commerceText("戳戳", "Pokes"))
                    ForEach(LocalAchievementCatalog.all.filter { $0.metric == metric }) { achievement in
                        let earned = achievement.earned(in: model.state)
                        HStack {
                            Text(achievement.title)
                            Spacer(minLength: 12)
                            Text(shortRequirement(achievement)).monospacedDigit()
                            Image(systemName: earned ? "checkmark" : "circle").font(.caption).frame(width: 18).accessibilityHidden(true)
                        }.font(.subheadline)
                         .foregroundStyle(earned ? Color.white : Color.secondary)
                         .frame(minHeight: 34).accessibilityElement(children: .combine)
                         .accessibilityValue(earned ? commerceText("已解鎖", "Unlocked") : commerceText("尚未解鎖", "Locked"))
                    }
                }
            }
        }
    }
    private func shortRequirement(_ achievement: LocalAchievement) -> String {
        if achievement.metric == .taps { return achievement.threshold.formatted() }
        if achievement.threshold < 3600 { return (achievement.threshold / 60).formatted() + commerceText(" 分鐘", " min") }
        return (achievement.threshold / 3600).formatted() + commerceText(" 小時", " hr")
    }
}
