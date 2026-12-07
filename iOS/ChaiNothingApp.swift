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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 32) {
                VStack(spacing: 8) {
                    Text(tr("你浪費的時間", "你浪费的时间", "Time wasted"))
                        .foregroundStyle(.gray)
                    Text(model.displayTime).font(.system(.largeTitle, design: .monospaced)).monospacedDigit()
                }
                VStack(spacing: 8) {
                    Text(tr("戳戳。", "戳戳。", "Poke.")).font(.title2)
                    if model.didPoke {
                        Text(tr("你戳了一下。", "你戳了一下。", "You poked.")).foregroundStyle(.gray)
                    }
                    Text(model.state.taps.formatted()).monospacedDigit().foregroundStyle(.gray)
                }
                VStack(spacing: 8) {
                    Text(tr("你浪費的金錢", "你浪费的钱", "Money wasted")).foregroundStyle(.gray)
                    Text("—").font(.title2)
                    Text(tr("尚未接入商店", "尚未接入商店", "Store not connected")).font(.caption).foregroundStyle(.gray)
                }
                if model.storageIssue {
                    Text(tr("存檔暫時無法驗證或保存。", "存档暂时无法验证或保存。", "Save unavailable or unverified."))
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .padding()
            .foregroundStyle(.white)
            .allowsHitTesting(false)
            TouchSurface { model.poke($0, haptics: haptics) }
                .accessibilityLabel(Text(tr("戳戳", "戳戳", "Poke")))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.poke(1, haptics: haptics) }
            VStack {
                HStack {
                    Button { gameCenter.open() } label: {
                        Image(systemName: "trophy").font(.title3).padding(14)
                    }
                    .accessibilityLabel(Text(tr("排行榜與成就", "排行榜与成就", "Leaderboards and achievements")))
                    if let name = gameCenter.displayName {
                        Text(name).font(.caption).lineLimit(1)
                    }
                    Spacer()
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
        .onAppear { gameCenter.start() }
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
