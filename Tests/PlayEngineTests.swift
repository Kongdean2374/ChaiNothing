import XCTest
@testable import ChaiNothing

final class PlayEngineTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)
    func testBackgroundNeverCounts() {
        var e = PlayEngine()
        e.start(at: 0, wall: epoch)
        e.stop(at: 2_000_000_000, wall: epoch.addingTimeInterval(2))
        e.start(at: 100_000_000_000, wall: epoch.addingTimeInterval(100))
        e.stop(at: 103_000_000_000, wall: epoch.addingTimeInterval(103))
        XCTAssertEqual(e.state.seconds, 5)
    }
    func testClockJumpAndReturnDoNotCreditTime() {
        var e = PlayEngine()
        e.start(at: 0, wall: epoch)
        e.sample(at: 1_000_000_000, wall: epoch.addingTimeInterval(86401))
        e.stop(at: 2_000_000_000, wall: epoch.addingTimeInterval(2))
        XCTAssertEqual(e.state.seconds, 2)
        XCTAssertEqual(e.state.clockAnomalies, 2)
    }
    func testInactiveTapsAndRepeatedStart() {
        var e = PlayEngine()
        e.poke()
        e.start(at: 0, wall: epoch)
        e.start(at: 1_000_000_000, wall: epoch.addingTimeInterval(1))
        e.poke(count: 3)
        e.stop(at: 2_000_000_000, wall: epoch.addingTimeInterval(2))
        e.poke()
        XCTAssertEqual(e.state.taps, 3)
        XCTAssertEqual(e.state.seconds, 2)
    }
    func testFractionalTimeSurvivesSessions() {
        var e = PlayEngine()
        e.start(at: 0, wall: epoch)
        e.stop(at: 600_000_000, wall: epoch.addingTimeInterval(0.6))
        e.start(at: 4_000_000_000, wall: epoch.addingTimeInterval(4))
        e.stop(at: 4_500_000_000, wall: epoch.addingTimeInterval(4.5))
        XCTAssertEqual(e.state.seconds, 1)
    }
}
