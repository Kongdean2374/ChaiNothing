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
    @Environment(\.dismiss) private var dismiss
    let openOnline: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(commerceText("本機成就點數", "Local achievement points"))
                        Spacer()
                        Text("\(LocalAchievementCatalog.points(for: model.state)) / 1000").monospacedDigit()
                    }
                    Button(action: openOnline) {
                        Label(commerceText("開啟 Game Center（選用）", "Open Game Center (optional)"), systemImage: "globe")
                    }
                } footer: {
                    Text(commerceText("不必登入也能解鎖本機成就。全球排行榜需使用 Game Center；目前戰績同步尚未開放。", "Local achievements do not require sign-in. Global rankings use Game Center; score synchronization is not yet available."))
                }
                ForEach([LocalAchievement.Metric.seconds, .taps], id: \.self) { metric in
                    Section(metric == .seconds ? commerceText("時間", "Time") : commerceText("戳戳", "Pokes")) {
                        ForEach(LocalAchievementCatalog.all.filter { $0.metric == metric }) { achievement in
                            let earned = achievement.earned(in: model.state)
                            HStack {
                                Image(systemName: earned ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(earned ? Color.green : Color.secondary)
                                VStack(alignment: .leading) {
                                    Text(achievement.title)
                                    Text(achievement.requirement).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(earned ? "+50" : "50").font(.caption).monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityValue(earned ? commerceText("已解鎖", "Unlocked") : commerceText("尚未解鎖", "Locked"))
                        }
                    }
                }
            }
            .navigationTitle(commerceText("成就", "Achievements"))
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button(commerceText("完成", "Done")) { dismiss() }
            }}
        }
    }
}
