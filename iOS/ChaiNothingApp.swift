import SwiftUI
import UIKit
import Combine

@main
struct ChaiNothingApp: App {
    @StateObject private var model = PlayModel()
    @StateObject private var gameCenter = GameCenterAccess()
    @StateObject private var ownerSync = OwnerSyncSession()
    var body: some Scene {
        WindowGroup { ContentView(model: model, gameCenter: gameCenter, ownerSync: ownerSync) }
    }
}

@MainActor
final class PlayModel: ObservableObject {
    @Published private(set) var state = PlayState()
    @Published private(set) var storageIssue = false
    private var engine = PlayEngine()
    private let store = LocalStore()
    private let origin = ContinuousClock.now
    private var lastSave: Int64 = 0
    private var nextSaveAttempt: Int64 = 0
    private var lastSavedTaps: Int64 = 0
    private var loaded = false
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private var lastHaptic: Int64 = -1_000_000_000

    private func tick() -> Int64 {
        let c = origin.duration(to: .now).components
        return c.seconds * 1_000_000_000 + c.attoseconds / 1_000_000_000
    }

    private var competitionPlayerID: String? {
        guard engine.owner != nil, AttestDeviceDiagnostic.visible else { return nil }
        return GameCenterIdentityProof.currentPlayerID
    }

    func setActive(_ active: Bool) {
        if active {
            if !loaded {
                do {
                    engine = PlayEngine(save: try store.load())
                    state = engine.state
                    lastSavedTaps = state.taps
                    loaded = true
                    storageIssue = false
                } catch {
                    storageIssue = true
                    return
                }
            }
            guard !engine.active else { return }
            let now = tick()
            engine.start(at: now, wall: Date(), playerID: competitionPlayerID)
            lastSave = now
            feedback.prepare()
        } else {
            guard engine.active else { return }
            engine.stop(at: tick(), wall: Date(), playerID: competitionPlayerID)
            state = engine.state
            try? persist()
        }
    }

    func sample() {
        guard engine.active else { return }
        let now = tick()
        let previousAnomalies = engine.state.clockAnomalies
        advance(to: now)
        guard now >= nextSaveAttempt else { return }
        let interval: Int64 = state.taps == lastSavedTaps ? 5_000_000_000 : 1_000_000_000
        if storageIssue || now - lastSave >= interval || state.clockAnomalies != previousAnomalies {
            try? persist()
        }
    }

    private func advance(to now: Int64) {
        engine.sample(at: now, wall: Date(), playerID: competitionPlayerID)
        if state != engine.state { state = engine.state }
    }

    func poke(_ count: Int, haptics: Bool) {
        guard engine.active, count > 0 else { return }
        engine.poke(count: Int64(count), playerID: competitionPlayerID)
        state = engine.state
        let now = tick()
        // Coalesce rapid taps, but persist dirty tap counts at least once per second.
        if now >= nextSaveAttempt && now - lastSave >= 1_000_000_000 { sample() }
        if haptics && now - lastHaptic >= 50_000_000 {
            feedback.impactOccurred()
            feedback.prepare()
            lastHaptic = now
        }
    }

    private func persist() throws {
        guard loaded else { throw LocalStore.StoreError.invalidData }
        do {
            try store.save(engine.save)
            lastSave = tick()
            nextSaveAttempt = 0
            lastSavedTaps = engine.state.taps
            storageIssue = false
        } catch {
            nextSaveAttempt = tick() + 1_000_000_000
            storageIssue = true
            throw error
        }
    }

    func prepareCompetition(_ checkpoint: CompetitionCheckpoint) {
        guard loaded, engine.owner == nil,
              GameCenterIdentityProof.isCurrentPlayer(checkpoint.playerID) else { return }
        advance(to: tick())
        engine.restoreOwner(from: checkpoint)
    }

    func competitionState(for playerID: String) -> PlayState? {
        guard engine.owner?.playerID == playerID else { return nil }
        return engine.owner?.state
    }

    func invalidateCompetitionInterval() {
        engine.invalidateOwnerInterval()
    }

    func persistedCompetitionSnapshot(playerID: String, enrolling: Bool) throws -> PlayState {
        guard loaded, engine.active else { throw LocalStore.StoreError.invalidData }
        guard GameCenterIdentityProof.isCurrentPlayer(playerID) else { throw CompetitionSyncRunner.Failure.wrongAccount }
        advance(to: tick())
        if enrolling { engine.bindOwner(playerID, initial: state) }
        guard let snapshot = competitionState(for: playerID) else { throw CompetitionCheckpoint.Failure.localRollback }
        try persist()
        return snapshot
    }

    var displayTime: String {
        let s = state.seconds
        return String(format: "%02lld:%02lld:%02lld", s / 3600, (s / 60) % 60, s % 60)
    }
}

struct ContentView: View {
    @ObservedObject var model: PlayModel
    @ObservedObject var gameCenter: GameCenterAccess
    @ObservedObject var ownerSync: OwnerSyncSession
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("haptics") private var haptics = true
    @AppStorage("keepAwake") private var keepAwake = false
    @StateObject private var commerce = CommerceModel()
    @AppStorage("nothingPlusColor") private var selectedColor = "white"
    @AppStorage("nothingPlusFont") private var selectedFont = "mono"
    @State private var showStore = false
    @State private var showAchievements = false
    @State private var requestedOnline: GameCenterAccess.Destination?
    @State private var settings = false
    @State private var pulse: Int64 = 0
    @State private var pulseCount = 0
    @State private var pulseVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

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
    private func poke(_ count: Int) {
        let before = model.state.taps
        model.poke(count, haptics: haptics)
        let delta = model.state.taps - before
        guard delta > 0 else { return }
        pulseCount = Int(delta)
        pulse &+= 1
        pulseVisible = true
    }
    private var spending: String { commerce.displayedSpending }
    private func toolbarButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .light))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                toolbarButton("trophy", label: commerceText("成就", "Achievements")) { showAchievements = true }
                Spacer()
                if model.storageIssue || commerce.ledgerIssue || commerce.ledger.missingAmount(production: commerce.displayProduction) {
                    Button { settings = true } label: {
                        Image(systemName: "exclamationmark.circle").frame(width: 44, height: 44)
                    }.accessibilityLabel(commerceText("紀錄需要確認", "Records need attention"))
                }
                toolbarButton("cart", label: commerceText("商店", "Store")) { showStore = true }
                toolbarButton("gearshape", label: commerceText("設定", "Settings")) { settings = true }
            }.foregroundStyle(.secondary).padding(.horizontal, 16)
            ZStack {
                VStack(spacing: 18) {
                    Text(model.displayTime)
                        .font(.system(size: 48, weight: .regular, design: displayFont))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.35)
                        .accessibilityLabel(commerceText("你浪費的時間", "Time wasted"))
                        .accessibilityValue(model.displayTime)
                    Text(model.state.taps.formatted())
                        .font(.system(size: 26, weight: .regular, design: displayFont))
                        .monospacedDigit().foregroundStyle(displayColor.opacity(0.75))
                        .accessibilityLabel(commerceText("累計戳擊", "Total pokes"))
                        .accessibilityValue(model.state.taps.formatted())
                        .overlay(alignment: .trailing) {
                            if pulseVisible {
                                Text("+\(pulseCount)").font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary).fixedSize().offset(x: 34)
                                    .accessibilityHidden(true)
                            }
                        }
                    Text(spending)
                        .font(.system(size: 18, weight: .regular, design: displayFont))
                        .monospacedDigit().lineLimit(2).minimumScaleFactor(0.5)
                        .foregroundStyle(displayColor.opacity(0.62))
                        .accessibilityLabel(commerce.displayProduction ? commerceText("你浪費的金錢", "Money wasted") : commerceText("測試消費", "Test spending"))
                        .accessibilityValue(spending)
                        .overlay(alignment: .bottom) {
                            if !commerce.displayProduction {
                                Text(commerceText("測試", "Test")).font(.system(size: 9)).foregroundStyle(displayColor.opacity(0.45))
                                    .offset(y: 13).accessibilityHidden(true)
                            }
                        }
                }.foregroundStyle(displayColor).padding(.horizontal, 48).allowsHitTesting(false)
                TouchSurface { poke($0) }
                    .accessibilityLabel(Text(commerceText("戳戳", "Poke")))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { poke(1) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.black.ignoresSafeArea())
        .task(id: pulse) {
            guard pulseVisible else { return }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            if reduceMotion { pulseVisible = false }
            else { withAnimation(.easeOut(duration: 0.12)) { pulseVisible = false } }
        }
        .preferredColorScheme(.dark)
        .onAppear { commerce.start(); gameCenter.activate() }
        .task { await commerce.refresh() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
                if scenePhase == .active { await commerce.refreshEntitlements() }
            }
        }
        .fullScreenCover(isPresented: $showStore) { CommerceView(model: commerce) }
        .fullScreenCover(isPresented: $showAchievements, onDismiss: {
            guard let destination = requestedOnline else { return }
            requestedOnline = nil
            gameCenter.open(destination)
        }) {
            LocalAchievementsView(model: model, gameCenter: gameCenter) { destination in
                requestedOnline = destination
                showAchievements = false
            }
        }
        .alert(commerceText("Game Center 無法使用", "Game Center unavailable"), isPresented: Binding(
            get: { gameCenter.showError },
            set: { if !$0 { gameCenter.dismissError() } }
        )) {
            Button(commerceText("確定", "OK")) { gameCenter.dismissError() }
        } message: {
            Text(commerceText("請確認網路連線與 Game Center 登入。", "Check your connection and Game Center sign-in."))
        }
        .fullScreenCover(isPresented: $settings) {
            NothingSettings(model: commerce, play: model, gameCenter: gameCenter, ownerSync: ownerSync)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            model.setActive(phase == .active)
            if phase == .active {
                gameCenter.activate()
                ownerSync.activate(gameCenter: gameCenter, play: model)
                Task { await commerce.refresh() }
            }
            UIApplication.shared.isIdleTimerDisabled = phase == .active && keepAwake
        }
        .onChange(of: keepAwake) { _, value in
            UIApplication.shared.isIdleTimerDisabled = scenePhase == .active && value
        }
        .onChange(of: gameCenter.accountID) { _, _ in
            model.sample()
            ownerSync.activate(gameCenter: gameCenter, play: model)
        }
        .onReceive(gameCenter.$accountID.removeDuplicates()) { id in
            if ownerSync.observeAccountChange(id) { model.invalidateCompetitionInterval() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if UIApplication.shared.applicationState == .active {
                model.setActive(true)
                gameCenter.activate()
                ownerSync.activate(gameCenter: gameCenter, play: model)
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
        .onReceive(timer) { _ in
            if scenePhase == .active {
                model.setActive(UIApplication.shared.applicationState == .active)
                gameCenter.activate()
                model.sample()
                ownerSync.tick(gameCenter: gameCenter, play: model)
            }
        }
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
