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
    var completedAchievementIDs: Set<String>?
    var unlockedCount: Int? { completedAchievementIDs?.count }
    var state: State = .idle

    @MainActor
    static func load(for id: String) async -> Self {
        var result = Self()
        let player = GKLocalPlayer.local
        func current() -> Bool {
            !Task.isCancelled && player.isAuthenticated && player.gamePlayerID == id
        }
        guard current() else { result.state = .signedOut; return result }
        do {
            let achievements = try await GKAchievement.loadAchievements()
            guard current() else { return Self() }
            let allowed = Set(LocalAchievementCatalog.all.map(\.id))
            result.completedAchievementIDs = Set(achievements.filter { $0.isCompleted && allowed.contains($0.identifier) }.map(\.identifier))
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
                        guard entry.score >= 0 else { continue }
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

struct GameCenterSubmission: Equatable {
    let scores: [String: Int]
    let achievementIDs: Set<String>

    init(play: PlayState) {
        let earned = LocalAchievementCatalog.all.filter { $0.earned(in: play) }
        scores = [
            GameCenterRemoteProgress.timeID: Int(clamping: play.seconds),
            GameCenterRemoteProgress.tapsID: Int(clamping: play.taps),
        ]
        achievementIDs = Set(earned.map(\.id))
    }

    func scoreToSend(for board: String, comparedWith remote: GameCenterRemoteProgress) -> Int? {
        guard remote.availableBoards.contains(board) else { return nil }
        let score: Int
        if board == GameCenterRemoteProgress.pointsID {
            guard let completed = remote.completedAchievementIDs else { return nil }
            let earned = achievementIDs.union(completed)
            score = LocalAchievementCatalog.all.filter { earned.contains($0.id) }.reduce(0) { $0 + $1.points }
        } else {
            guard let proposed = scores[board] else { return nil }
            score = proposed
        }
        guard score > (remote.scores[board] ?? 0) else { return nil }
        return score
    }

    func achievementsToSend(comparedWith remote: GameCenterRemoteProgress) -> [String] {
        guard let completed = remote.completedAchievementIDs else { return [] }
        return achievementIDs.subtracting(completed).sorted()
    }
}
