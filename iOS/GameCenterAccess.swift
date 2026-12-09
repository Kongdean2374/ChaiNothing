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
    private var accountID: String?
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
        authenticated = player.isAuthenticated
        displayName = authenticated ? player.displayName : nil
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
    private var started = false
    private var requested: Destination?
    private var loginController: UIViewController?

    private func start() {
        guard !started || (!GKLocalPlayer.local.isAuthenticated && loginController == nil && unavailable) else { return }
        unavailable = false
        started = true
        GKLocalPlayer.local.authenticateHandler = { [weak self] controller, error in
            Task { @MainActor in
                guard let self else { return }
                self.loginController = controller
                self.refreshAuthentication()
                self.unavailable = error != nil && !GKLocalPlayer.local.isAuthenticated
                if self.requested != nil { self.presentRequested() }
            }
        }
    }

    func open(_ destination: Destination = .overview) {
        refreshAuthentication()
        requested = destination
        start()
        presentRequested()
    }

    private func presentRequested() {
        guard let destination = requested else { return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
            let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController { presenter = next }
        if let login = loginController {
            guard login.presentingViewController == nil else { return }
            loginController = nil
            requested = nil
            presenter.present(login, animated: true)
        } else if GKLocalPlayer.local.isAuthenticated {
            requested = nil
            let controller = GKGameCenterViewController(state: destination.state)
            controller.gameCenterDelegate = self
            presenter.present(controller, animated: true)
        } else if unavailable {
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
