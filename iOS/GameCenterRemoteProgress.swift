import Foundation
import GameKit

struct GameCenterRemoteProgress: Equatable {
    enum State: Equatable { case signedOut, idle, loading, complete, partial, unavailable }
    static let timeID = "nothing.total.time"
    static let tapsID = "nothing.total.taps"
    static let pointsID = "nothing.total.achievements"
    static let leaderboardIDs = [timeID, tapsID, pointsID]
    var scores: [String: Int] = [:]
    var availableBoards: Set<String> = []
    var unlockedCount: Int?
    var state: State = .idle

    @MainActor
    static func load() async -> Self {
        var result = Self()
        let player = GKLocalPlayer.local
        guard player.isAuthenticated else { result.state = .signedOut; return result }
        let id = player.teamPlayerID
        func current() -> Bool {
            !Task.isCancelled && player.isAuthenticated && player.teamPlayerID == id
        }
        do {
            let achievements = try await GKAchievement.loadAchievements()
            guard current() else { return Self() }
            let allowed = Set(LocalAchievementCatalog.all.map(\.id))
            result.unlockedCount = Set(achievements.filter { $0.isCompleted && allowed.contains($0.identifier) }.map(\.identifier)).count
        } catch {}
        guard current() else { return Self() }
        do {
            let boards = try await GKLeaderboard.loadLeaderboards(IDs: leaderboardIDs)
            guard current() else { return Self() }
            for board in boards where leaderboardIDs.contains(board.baseLeaderboardID) {
                guard current() else { return Self() }
                do {
                    let (entry, _) = try await board.loadEntries(for: [player as GKPlayer], timeScope: .allTime)
                    guard current() else { return Self() }
                    // A successful nil entry means the player has no published score.
                    // It is not the same as an unavailable board or failed request.
                    if let entry {
                        guard entry.player.teamPlayerID == id, entry.score >= 0 else { continue }
                        result.scores[board.baseLeaderboardID] = entry.score
                    }
                    result.availableBoards.insert(board.baseLeaderboardID)
                } catch {}
            }
        } catch {}
        guard current() else { return Self() }
        result.state = result.unlockedCount != nil && result.availableBoards.count == leaderboardIDs.count
            ? .complete : (result.unlockedCount != nil || !result.availableBoards.isEmpty ? .partial : .unavailable)
        return result
    }

    func scoreText(_ id: String) -> String {
        if let score = scores[id] { return score.formatted() }
        return availableBoards.contains(id) ? commerceText("尚無戰績", "No score yet") : "—"
    }
}
