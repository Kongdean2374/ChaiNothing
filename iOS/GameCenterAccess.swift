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
                self.displayName = GKLocalPlayer.local.isAuthenticated ? GKLocalPlayer.local.displayName : nil
                self.unavailable = error != nil && !GKLocalPlayer.local.isAuthenticated
                if self.requested != nil { self.presentRequested() }
            }
        }
    }

    func open(_ destination: Destination = .overview) {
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
        gameCenterViewController.dismiss(animated: true)
    }
}
