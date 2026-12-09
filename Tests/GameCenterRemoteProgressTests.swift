import XCTest
@testable import ChaiNothing

final class GameCenterRemoteProgressTests: XCTestCase {
    func testMissingScoreIsDistinctFromUnavailableAndZero() {
        var progress = GameCenterRemoteProgress()
        XCTAssertEqual(progress.scoreText(GameCenterRemoteProgress.timeID), "—")
        progress.availableBoards.insert(GameCenterRemoteProgress.timeID)
        XCTAssertNotEqual(progress.scoreText(GameCenterRemoteProgress.timeID), "—")
        progress.scores[GameCenterRemoteProgress.timeID] = 0
        XCTAssertEqual(progress.scoreText(GameCenterRemoteProgress.timeID), 0.formatted())
    }

    func testRemoteCatalogUsesThreeDistinctLeaderboards() {
        XCTAssertEqual(Set(GameCenterRemoteProgress.leaderboardIDs).count, 3)
        XCTAssertEqual(GameCenterRemoteProgress().scores.count, 0)
        XCTAssertNil(GameCenterRemoteProgress().unlockedCount)
    }
}
