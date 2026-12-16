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

    func testSubmissionKeepsHigherRemoteScoresAndSkipsCompletedAchievements() {
        let timeID = GameCenterRemoteProgress.timeID
        let tapsID = GameCenterRemoteProgress.tapsID
        let pointsID = GameCenterRemoteProgress.pointsID
        let submission = GameCenterSubmission(play: PlayState(elapsedNanoseconds: 62_000_000_000, taps: 11))
        var remote = GameCenterRemoteProgress()
        XCTAssertNil(submission.scoreToSend(for: timeID, comparedWith: remote))
        XCTAssertTrue(submission.achievementsToSend(comparedWith: remote).isEmpty)

        remote.availableBoards = Set(GameCenterRemoteProgress.leaderboardIDs)
        remote.scores = [timeID: 80, tapsID: 5, pointsID: 150]
        remote.completedAchievementIDs = ["nothing.time.60", "nothing.taps.1"]
        XCTAssertNil(submission.scoreToSend(for: timeID, comparedWith: remote))
        XCTAssertEqual(submission.scoreToSend(for: tapsID, comparedWith: remote), 11)
        XCTAssertNil(submission.scoreToSend(for: pointsID, comparedWith: remote))
        XCTAssertEqual(submission.achievementsToSend(comparedWith: remote), ["nothing.taps.10"])
    }
}
