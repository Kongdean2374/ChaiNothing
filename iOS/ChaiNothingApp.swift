import SwiftUI
import UIKit
import Combine

@main
struct ChaiNothingApp: App {
    @StateObject private var model = PlayModel()
    var body: some Scene {
        WindowGroup { ContentView(model: model) }
    }
}

@MainActor
final class PlayModel: ObservableObject {
    @Published private(set) var state = PlayState()
    @Published private(set) var storageIssue = false
    @Published private(set) var didPoke = false
    private var engine = PlayEngine()
    private let store = LocalStore()
    private let origin = ContinuousClock.now
    private var lastSave: Int64 = 0
    private var loaded = false
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private var lastHaptic: Int64 = -1_000_000_000

    private func tick() -> Int64 {
        let c = origin.duration(to: .now).components
        return c.seconds * 1_000_000_000 + c.attoseconds / 1_000_000_000
    }

    func setActive(_ active: Bool) {
        if active {
            if !loaded {
                do {
                    engine = PlayEngine(state: try store.load())
                    state = engine.state
                    loaded = true
                    storageIssue = false
                } catch {
                    storageIssue = true
                    return
                }
            }
            guard !engine.active else { return }
            let now = tick()
            engine.start(at: now, wall: Date())
            lastSave = now
            feedback.prepare()
        } else {
            guard engine.active else { return }
            engine.stop(at: tick(), wall: Date())
            state = engine.state
            persist()
        }
    }

    func sample() {
        guard engine.active else { return }
        let now = tick()
        let previousAnomalies = engine.state.clockAnomalies
        engine.sample(at: now, wall: Date())
        if state != engine.state { state = engine.state }
        if now - lastSave >= 5_000_000_000 || state.clockAnomalies != previousAnomalies {
            persist()
            lastSave = now
        }
    }

    func poke(_ count: Int, haptics: Bool) {
        guard engine.active, count > 0 else { return }
        engine.poke(count: Int64(count))
        state = engine.state
        didPoke = true
        let now = tick()
        if haptics && now - lastHaptic >= 50_000_000 {
            feedback.impactOccurred()
            feedback.prepare()
            lastHaptic = now
        }
    }

    private func persist() {
        guard loaded else { return }
        do { try store.save(engine.state); storageIssue = false }
        catch { storageIssue = true }
    }

    // Internal competitive sync snapshot; never invoked for guest play.
    func persistedCompetitionSnapshot() throws -> PlayState {
        guard loaded else { throw LocalStore.StoreError.invalidData }
        sample()
        try store.save(engine.state)
        storageIssue = false
        return engine.state
    }

    var displayTime: String {
        let s = state.seconds
        return String(format: "%02lld:%02lld:%02lld", s / 3600, (s / 60) % 60, s % 60)
    }
}

struct ContentView: View {
    @ObservedObject var model: PlayModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("haptics") private var haptics = true
    @AppStorage("keepAwake") private var keepAwake = false
    @StateObject private var gameCenter = GameCenterAccess()
    @StateObject private var commerce = CommerceModel()
    @AppStorage("nothingPlusColor") private var selectedColor = "white"
    @AppStorage("nothingPlusFont") private var selectedFont = "mono"
    @State private var showStore = false
    @State private var showAchievements = false
    @State private var requestedOnline = false
    @State private var settings = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var taiwanese: Bool {
        let identifier = Locale.current.identifier.lowercased()
        return identifier.contains("hant") || identifier.contains("_tw") || identifier.contains("_hk") || identifier.contains("_mo")
    }
    private func tr(_ traditional: String, _ simplified: String, _ english: String) -> String {
        guard Locale.current.language.languageCode?.identifier == "zh" else { return english }
        return taiwanese ? traditional : simplified
    }

    private var displayColor: Color {
        guard commerce.plusActive else { return .white }
        switch selectedColor {
        case "mint": return .mint
        case "cyan": return .cyan
        case "orange": return .orange
        case "pink": return .pink
        default: return .white
        }
    }
    private var displayFont: Font.Design {
        guard commerce.plusActive else { return .monospaced }
        switch selectedFont {
        case "rounded": return .rounded
        case "serif": return .serif
        case "system": return .default
        default: return .monospaced
        }
    }
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 32) {
                VStack(spacing: 8) {
                    Text(tr("你浪費的時間", "你浪费的时间", "Time wasted"))
                        .foregroundStyle(.gray)
                    Text(model.displayTime).font(.system(.largeTitle, design: displayFont)).monospacedDigit()
                }
                VStack(spacing: 8) {
                    Text(tr("戳戳。", "戳戳。", "Poke.")).font(.system(.title2, design: displayFont))
                    if model.didPoke {
                        Text(tr("你戳了一下。", "你戳了一下。", "You poked.")).foregroundStyle(.gray)
                    }
                    Text(model.state.taps.formatted()).monospacedDigit().foregroundStyle(.gray)
                }
                VStack(spacing: 8) {
                    Text(tr("你浪費的金錢", "你浪费的钱", "Money wasted")).foregroundStyle(.gray)
                    if commerce.ledgerIssue {
                        Text("—").font(.title2)
                        Text(commerceText("消費紀錄無法驗證", "Spending record unavailable")).font(.caption).foregroundStyle(.orange)
                    } else {
                        let live = commerce.formattedTotals(production: true)
                        let test = commerce.formattedTotals(production: false)
                        Text(live.isEmpty ? (commerce.checked ? "0" : "—") : live.joined(separator: " · "))
                            .font(.system(.title2, design: displayFont)).minimumScaleFactor(0.5)
                        if commerce.ledger.missingAmount(production: true) {
                            Text(commerceText("部分交易金額未知", "Some transaction amounts unknown")).font(.caption).foregroundStyle(.gray)
                        }
                        if !test.isEmpty {
                            Text(commerceText("測試交易：", "Test purchases: ") + test.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.gray)
                        }
                    }
                }
                if model.storageIssue {
                    Text(tr("存檔暫時無法驗證或保存。", "存档暂时无法验证或保存。", "Save unavailable or unverified."))
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .padding()
            .foregroundStyle(displayColor)
            .allowsHitTesting(false)
            TouchSurface { model.poke($0, haptics: haptics) }
                .accessibilityLabel(Text(tr("戳戳", "戳戳", "Poke")))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.poke(1, haptics: haptics) }
            VStack {
                HStack {
                    Button { showAchievements = true } label: {
                        Image(systemName: "trophy").font(.title3).padding(14)
                    }
                    .accessibilityLabel(Text(tr("排行榜與成就", "排行榜与成就", "Leaderboards and achievements")))
                    if let name = gameCenter.displayName {
                        Text(name).font(.caption).lineLimit(1)
                    }
                    Spacer()
                    Button { showStore = true } label: {
                        Image(systemName: "cart").font(.title3).padding(14)
                    }
                    .accessibilityLabel(Text(commerceText("商店", "Store")))
                    Button { settings = true } label: {
                        Image(systemName: "gearshape").font(.title3).padding(14)
                    }
                    .accessibilityLabel(Text(tr("設定", "设置", "Settings")))
                }
                Spacer()
            }
            .foregroundStyle(.gray)
            .padding(.horizontal, 8)
        }
        .preferredColorScheme(.dark)
        .onAppear { commerce.start() }
        .task { await commerce.refresh() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
                if scenePhase == .active { await commerce.refreshEntitlements() }
            }
        }
        .sheet(isPresented: $showStore) { CommerceView(model: commerce) }
        .sheet(isPresented: $showAchievements, onDismiss: {
            guard requestedOnline else { return }
            requestedOnline = false
            gameCenter.open()
        }) {
            LocalAchievementsView(model: model) {
                requestedOnline = true
                showAchievements = false
            }
        }
        .alert(tr("Game Center 無法使用", "Game Center 无法使用", "Game Center unavailable"), isPresented: Binding(
            get: { gameCenter.showError },
            set: { if !$0 { gameCenter.dismissError() } }
        )) {
            Button("OK") { gameCenter.dismissError() }
        } message: {
            Text(tr("請確認網路連線與 Game Center 登入。", "请确认网络连接与 Game Center 登录。", "Check your connection and Game Center sign-in."))
        }
        .sheet(isPresented: $settings) {
            NavigationStack {
                Form {
                    Toggle(tr("震動回饋", "震动反馈", "Haptics"), isOn: $haptics)
                    Toggle(tr("防止自動鎖定", "防止自动锁定", "Keep screen awake"), isOn: $keepAwake)
                    Section("Nothing+") {
                        if commerce.plusActive {
                            Picker(commerceText("文字色彩", "Text color"), selection: $selectedColor) {
                                Text(commerceText("白色", "White")).tag("white")
                                Text(commerceText("薄荷綠", "Mint")).tag("mint")
                                Text(commerceText("青色", "Cyan")).tag("cyan")
                                Text(commerceText("橘色", "Orange")).tag("orange")
                                Text(commerceText("粉色", "Pink")).tag("pink")
                            }
                            Picker(commerceText("字型", "Font"), selection: $selectedFont) {
                                Text(commerceText("等寬", "Monospaced")).tag("mono")
                                Text(commerceText("圓體", "Rounded")).tag("rounded")
                                Text(commerceText("襯線", "Serif")).tag("serif")
                                Text(commerceText("系統", "System")).tag("system")
                            }
                        } else {
                            Text(commerceText("Nothing+ 可解鎖色彩及字型。請由商店購買或恢復購買。", "Nothing+ unlocks colors and fonts. Purchase or restore in the store."))
                                .font(.footnote)
                        }
                    }
                    Text("Nothing. 1.0.0").foregroundStyle(.secondary)
                }
                .navigationTitle(tr("設定", "设置", "Settings"))
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button(tr("完成", "完成", "Done")) { settings = false }
                }}
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            model.setActive(phase == .active)
            if phase == .active { Task { await commerce.refresh() } }
            UIApplication.shared.isIdleTimerDisabled = phase == .active && keepAwake
        }
        .onChange(of: keepAwake) { _, value in
            UIApplication.shared.isIdleTimerDisabled = scenePhase == .active && value
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if UIApplication.shared.applicationState == .active {
                model.setActive(true)
                UIApplication.shared.isIdleTimerDisabled = keepAwake
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            model.setActive(false)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            model.sample()
        }
        .onReceive(timer) { _ in model.sample() }
    }
}

struct TouchSurface: UIViewRepresentable {
    let onPoke: (Int) -> Void
    func makeUIView(context: Context) -> PokeView {
        let view = PokeView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        view.onPoke = onPoke
        return view
    }
    func updateUIView(_ uiView: PokeView, context: Context) { uiView.onPoke = onPoke }
    final class PokeView: UIView {
        var onPoke: ((Int) -> Void)?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            onPoke?(touches.count)
        }
    }
}
