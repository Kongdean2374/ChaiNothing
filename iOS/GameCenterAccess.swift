import SwiftUI
import GameKit
import UIKit

@MainActor
final class GameCenterAccess: NSObject, ObservableObject, GKGameCenterControllerDelegate {
    enum Destination {
        case overview, achievements, leaderboards
        var state: GKGameCenterViewControllerState {
            switch self {
            case .overview: return .default
            case .achievements: return .achievements
            case .leaderboards: return .leaderboards
            }
        }
    }
    @Published private(set) var displayName: String?
    @Published private(set) var authenticated = false
    @Published private(set) var connected = !UserDefaults.standard.bool(forKey: "gameCenterDisconnected")
    private var accountID: String?
    private var syncTask: Task<Void, Never>?
    private var syncGeneration = UUID()
    private var nextSync: TimeInterval = 0
    private var lastSynced: GameCenterSubmission?

    var currentPlayerID: String? {
        let player = GKLocalPlayer.local
        guard connected, player.isAuthenticated, PlaySave.validGameCenterID(player.gamePlayerID) else { return nil }
        return player.gamePlayerID
    }

    func refreshAuthentication() {
        let next = currentPlayerID
        if accountID != next {
            syncTask?.cancel()
            syncTask = nil
            syncGeneration = UUID()
            nextSync = 0
            lastSynced = nil
            accountID = next
        }
        if authenticated != (next != nil) { authenticated = next != nil }
        let name = authenticated ? GKLocalPlayer.local.displayName : nil
        if displayName != name { displayName = name }
        if authenticated {
            if authenticationPending { authenticationPending = false }
            requestedSignIn = false
            if unavailable { unavailable = false }
        }
    }

    func synchronize(play: PlayModel) {
        let uptime = ProcessInfo.processInfo.systemUptime
        guard syncTask == nil, uptime >= nextSync, let id = currentPlayerID, accountID == id,
              UIApplication.shared.applicationState == .active, let progress = play.gameCenterProgress(for: id) else { return }
        let submission = GameCenterSubmission(play: progress)
        guard submission != lastSynced, play.flushGameCenterProgress() else { return }
        nextSync = uptime + 30
        let generation = syncGeneration
        syncTask = Task { [weak self] in
            guard let self else { return }
            let complete = await self.submit(submission, playerID: id, generation: generation)
            guard self.syncGeneration == generation else { return }
            self.syncTask = nil
            if complete, self.currentPlayerID == id { self.lastSynced = submission }
        }
    }

    private func submit(_ submission: GameCenterSubmission, playerID: String, generation: UUID) async -> Bool {
        func current() -> Bool {
            !Task.isCancelled && syncGeneration == generation && currentPlayerID == playerID &&
                UIApplication.shared.applicationState == .active
        }
        guard current() else { return false }
        let remote = await GameCenterRemoteProgress.load(for: playerID)
        guard current() else { return false }
        var complete = remote.state == .complete
        for board in [GameCenterRemoteProgress.timeID, GameCenterRemoteProgress.tapsID] {
            guard let score = submission.scoreToSend(for: board, comparedWith: remote) else { continue }
            guard current() else { return false }
            do {
                try await GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local,
                                                     leaderboardIDs: [board])
            } catch { complete = false }
        }
        guard current() else { return false }
        let achievements = submission.achievementsToSend(comparedWith: remote).map { id in
            let achievement = GKAchievement(identifier: id)
            achievement.percentComplete = 100
            achievement.showsCompletionBanner = false
            return achievement
        }
        if !achievements.isEmpty {
            do { try await GKAchievement.report(achievements) }
            catch { return false }
        }
        let pointsBoard = GameCenterRemoteProgress.pointsID
        if let score = submission.scoreToSend(for: pointsBoard, comparedWith: remote) {
            guard current() else { return false }
            do {
                try await GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local,
                                                     leaderboardIDs: [pointsBoard])
            } catch { complete = false }
        }
        return complete && current()
    }

    func disconnect() {
        connected = false
        UserDefaults.standard.set(true, forKey: "gameCenterDisconnected")
        handlerGeneration = UUID()
        GKLocalPlayer.local.authenticateHandler = nil
        started = false
        loginController = nil
        requested = nil
        requestedSignIn = false
        authenticationPending = false
        unavailable = false
        showError = false
        refreshAuthentication()
    }

    func connect() {
        connected = true
        UserDefaults.standard.removeObject(forKey: "gameCenterDisconnected")
        refreshAuthentication()
        guard !authenticated else { return }
        requestedSignIn = true
        if !authenticationPending { start(force: true) }
        activate()
    }

    private var unavailable = false
    @Published private(set) var showError = false
    func dismissError() { showError = false }
    @Published private(set) var authenticationPending = false
    private var started = false
    private var lastHandlerInstall: TimeInterval = -1000
    private static var automaticPromptUsed = false
    private var handlerGeneration = UUID()
    private weak var presentedLogin: UIViewController?
    private var requested: Destination?
    private var requestedSignIn = false
    private var loginController: UIViewController?

    // GameKit owns the credentials and persistent sign-in. Never restore a
    // cached authenticated Boolean or submit on behalf of a stale player.
    func activate() {
        guard connected else { return }
        refreshAuthentication()
        guard UIApplication.shared.applicationState == .active else { return }
        if let login = presentedLogin, login.presentingViewController == nil,
           !login.isBeingPresented, login.viewIfLoaded?.window == nil {
            presentedLogin = nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        if authenticationPending && now - lastHandlerInstall >= 15 {
            authenticationPending = false
        }
        if !started || (!authenticated && !authenticationPending &&
                        loginController == nil && presentedLogin == nil &&
                        now - lastHandlerInstall >= 30) {
            start(force: true)
        }
        presentRequested()
    }

    private func start(force: Bool = false) {
        guard !started || force else { return }
        if presentedLogin != nil || loginController != nil { return }
        unavailable = false
        authenticationPending = !GKLocalPlayer.local.isAuthenticated
        started = true
        lastHandlerInstall = ProcessInfo.processInfo.systemUptime
        let generation = UUID()
        handlerGeneration = generation
        GKLocalPlayer.local.authenticateHandler = { [weak self] controller, _ in
            Task { @MainActor in
                guard let self, self.connected, self.handlerGeneration == generation else { return }
                self.loginController = controller
                self.refreshAuthentication()
                self.authenticationPending = controller != nil && !self.authenticated
                self.unavailable = controller == nil && !self.authenticated
                if self.authenticated { self.loginController = nil }
                self.presentRequested()
            }
        }
    }

    func open(_ destination: Destination = .overview) {
        guard connected else { return }
        refreshAuthentication()
        requested = destination
        if !started || (!authenticated && loginController == nil && presentedLogin == nil &&
                        (!authenticationPending || ProcessInfo.processInfo.systemUptime - lastHandlerInstall >= 15)) {
            start(force: true)
        }
        presentRequested()
    }

    private func presentRequested() {
        guard connected, UIApplication.shared.applicationState == .active,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController { presenter = next }
        guard !presenter.isBeingDismissed, !presenter.isBeingPresented,
              presenter.viewIfLoaded?.window != nil else { return }
        if let login = loginController {
            guard requestedSignIn || requested != nil || (!Self.automaticPromptUsed && presenter === root),
                  login.presentingViewController == nil, presentedLogin == nil else { return }
            Self.automaticPromptUsed = true
            presentedLogin = login
            loginController = nil
            requested = nil
            requestedSignIn = false
            presenter.present(login, animated: true)
        } else if let destination = requested, GKLocalPlayer.local.isAuthenticated {
            guard !(presenter is GKGameCenterViewController), presentedLogin == nil else { return }
            requested = nil
            let controller = GKGameCenterViewController(state: destination.state)
            controller.gameCenterDelegate = self
            presenter.present(controller, animated: true)
        } else if (requestedSignIn || requested != nil) && unavailable {
            showError = true
            requested = nil
            requestedSignIn = false
        }
    }

    func gameCenterViewControllerDidFinish(_ gameCenterViewController: GKGameCenterViewController) {
        gameCenterViewController.dismiss(animated: true) { [weak self] in
            self?.refreshAuthentication()
        }
    }
}
