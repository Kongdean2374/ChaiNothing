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
    @Published private(set) var remoteProgress = GameCenterRemoteProgress()
    @Published private(set) var syncState: GameCenterRemoteProgress.State = .signedOut
    @Published private(set) var accountID: String?
    private var syncTask: Task<Void, Never>?
    private var syncGeneration = UUID()

    var actionTitle: String {
        authenticated ? commerceText("開啟 Game Center", "Open Game Center")
            : commerceText("登入 Game Center", "Sign in to Game Center")
    }

    // Read published Apple records only. Never import them into local play
    // counters or submit unverified guest history to competitive leaderboards.
    func refreshAuthentication() {
        let player = GKLocalPlayer.local
        let next = player.isAuthenticated ? player.teamPlayerID : nil
        let changed = accountID != next || authenticated != player.isAuthenticated
        if changed {
            syncTask?.cancel()
            syncTask = nil
            syncGeneration = UUID()
            remoteProgress = GameCenterRemoteProgress()
            syncState = next == nil ? .signedOut : .idle
            accountID = next
        }
        if authenticated != player.isAuthenticated { authenticated = player.isAuthenticated }
        let name = authenticated ? player.displayName : nil
        if displayName != name { displayName = name }
        if authenticated {
            if authenticationPending { authenticationPending = false }
            if unavailable { unavailable = false }
        }
        if changed && authenticated { refreshProgress() }
    }

    func refreshProgress() {
        guard authenticated, let accountID, syncTask == nil else { return }
        let generation = UUID()
        syncGeneration = generation
        syncState = .loading
        syncTask = Task { [weak self] in
            let result = await GameCenterRemoteProgress.load()
            guard let self, self.syncGeneration == generation else { return }
            self.syncTask = nil
            guard !Task.isCancelled, GKLocalPlayer.local.isAuthenticated,
                  GKLocalPlayer.local.teamPlayerID == accountID else {
                self.refreshAuthentication()
                return
            }
            self.remoteProgress = result
            self.syncState = result.state
        }
    }

    @Published private(set) var unavailable = false
    @Published private(set) var showError = false
    func dismissError() { showError = false }
    @Published private(set) var authenticationPending = false
    private var started = false
    private var lastHandlerInstall: TimeInterval = -1000
    private static var automaticPromptUsed = false
    private var handlerGeneration = UUID()
    private weak var presentedLogin: UIViewController?
    var verifiedPlayerID: String? { GameCenterIdentityProof.currentPlayerID }
    private var requested: Destination?
    private var loginController: UIViewController?

    // GameKit owns the credentials and persistent sign-in. Never restore a
    // cached authenticated Boolean or submit on behalf of a stale player.
    func activate() {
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
                guard let self, self.handlerGeneration == generation else { return }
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
        refreshAuthentication()
        requested = destination
        if !started || (!authenticated && loginController == nil && presentedLogin == nil &&
                        (!authenticationPending || ProcessInfo.processInfo.systemUptime - lastHandlerInstall >= 15)) {
            start(force: true)
        }
        presentRequested()
    }

    private func presentRequested() {
        guard UIApplication.shared.applicationState == .active,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController { presenter = next }
        guard !presenter.isBeingDismissed, !presenter.isBeingPresented,
              presenter.viewIfLoaded?.window != nil else { return }
        if let login = loginController {
            guard requested != nil || (!Self.automaticPromptUsed && presenter === root),
                  login.presentingViewController == nil, presentedLogin == nil else { return }
            Self.automaticPromptUsed = true
            presentedLogin = login
            loginController = nil
            requested = nil
            presenter.present(login, animated: true)
        } else if let destination = requested, GKLocalPlayer.local.isAuthenticated {
            guard !(presenter is GKGameCenterViewController), presentedLogin == nil else { return }
            requested = nil
            let controller = GKGameCenterViewController(state: destination.state)
            controller.gameCenterDelegate = self
            presenter.present(controller, animated: true)
        } else if requested != nil && unavailable {
            showError = true
            requested = nil
        }
    }

    func gameCenterViewControllerDidFinish(_ gameCenterViewController: GKGameCenterViewController) {
        gameCenterViewController.dismiss(animated: true) { [weak self] in
            self?.refreshAuthentication()
            self?.refreshProgress()
        }
    }
}
