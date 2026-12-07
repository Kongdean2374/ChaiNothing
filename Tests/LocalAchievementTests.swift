import XCTest
@testable import ChaiNothing

final class LocalAchievementTests: XCTestCase {
    func testCatalogAndThresholds() {
        XCTAssertEqual(LocalAchievementCatalog.all.count, 20)
        XCTAssertEqual(Set(LocalAchievementCatalog.all.map(\.id)).count, 20)
        XCTAssertEqual(LocalAchievementCatalog.points(for: PlayState()), 0)
        var state = PlayState()
        state.elapsedNanoseconds = 60_000_000_000 - 1
        XCTAssertEqual(LocalAchievementCatalog.points(for: state), 0)
        state.elapsedNanoseconds += 1
        state.taps = 1
        XCTAssertEqual(LocalAchievementCatalog.points(for: state), 100)
        state.elapsedNanoseconds = 36_000_000_000_000_000
        state.taps = 10_000_000
        XCTAssertEqual(LocalAchievementCatalog.points(for: state), 1000)
    }
}
