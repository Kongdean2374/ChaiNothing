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
        e.start(at: 0, wall: epoch, gameCenterID: "G:first")
        XCTAssertFalse(e.sample(at: 1_000_000_000, wall: epoch.addingTimeInterval(86401), gameCenterID: "G:first"))
        XCTAssertFalse(e.sample(at: 2_000_000_000, wall: epoch.addingTimeInterval(2), gameCenterID: "G:first"))
        XCTAssertEqual(e.state.seconds, 0)
        XCTAssertEqual(e.state.clockAnomalies, 2)
        XCTAssertNil(e.gameCenter["G:first"])
        e.stop(at: 3_000_000_000, wall: epoch.addingTimeInterval(3), gameCenterID: "G:first")
        XCTAssertEqual(e.state.seconds, 1)
        XCTAssertEqual(e.gameCenter["G:first"]?.seconds, 1)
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

    func testGameCenterProgressSurvivesDisconnectAndKeepsAccountsSeparate() throws {
        let old = PlayState(elapsedNanoseconds: 60_000_000_000, taps: 100)
        let legacy = try JSONDecoder().decode(PlaySave.self, from: JSONEncoder().encode(old))
        XCTAssertTrue(legacy.gameCenter.isEmpty)
        var engine = PlayEngine(save: legacy)
        engine.start(at: 0, wall: epoch, gameCenterID: "G:first")
        engine.poke(count: 2, gameCenterID: "G:first")
        engine.sample(at: 1_000_000_000, wall: epoch.addingTimeInterval(1), gameCenterID: "G:first")
        engine.sample(at: 2_000_000_000, wall: epoch.addingTimeInterval(2))
        engine.poke(count: 9)
        engine.sample(at: 3_000_000_000, wall: epoch.addingTimeInterval(3), gameCenterID: "G:second")
        engine.poke(count: 5, gameCenterID: "G:second")
        engine.stop(at: 4_000_000_000, wall: epoch.addingTimeInterval(4), gameCenterID: "G:second")
        let encoded = try JSONEncoder().encode(engine.save)
        let saved = try JSONDecoder().decode(PlaySave.self, from: encoded)
        XCTAssertTrue(saved.isValid)
        XCTAssertEqual(saved.gameCenter["G:first"]?.taps, 2)
        XCTAssertEqual(saved.gameCenter["G:second"]?.taps, 5)

        var restored = PlayEngine(save: saved)
        restored.start(at: 0, wall: epoch, gameCenterID: "G:first")
        restored.poke(gameCenterID: "G:first")
        restored.stop(at: 2_000_000_000, wall: epoch.addingTimeInterval(2), gameCenterID: "G:first")
        XCTAssertEqual(restored.state.taps, 117)
        XCTAssertEqual(restored.state.seconds, 66)
        XCTAssertEqual(restored.gameCenter["G:first"]?.taps, 3)
        XCTAssertEqual(restored.gameCenter["G:first"]?.seconds, 3)
        XCTAssertEqual(restored.gameCenter["G:second"]?.seconds, 1)
    }

    func testOwnerPlaySurvivesAccountChangesSignOutAndRelaunch() throws {
        var engine = PlayEngine()
        engine.bindOwner("T:owner", initial: engine.state)
        engine.start(at: 0, wall: epoch, playerID: "T:owner")
        engine.poke(count: 800, playerID: "T:owner")
        engine.sample(at: 1_000_000_000, wall: epoch.addingTimeInterval(1), playerID: "T:owner")
        engine.poke(count: 39, playerID: "T:other")
        engine.poke(count: 2)
        engine.poke(count: 17, playerID: "T:owner")
        engine.sample(at: 3_000_000_000, wall: epoch.addingTimeInterval(3), playerID: "T:owner")
        engine.stop(at: 4_000_000_000, wall: epoch.addingTimeInterval(4), playerID: "T:owner")
        XCTAssertEqual(engine.state.taps, 858)
        XCTAssertEqual(engine.owner?.state.taps, 817)
        XCTAssertEqual(engine.owner?.state.seconds, 2)

        let encoded = try JSONEncoder().encode(engine.save)
        let saved = try JSONDecoder().decode(PlaySave.self, from: encoded)
        XCTAssertTrue(saved.isValid)
        XCTAssertEqual(try JSONDecoder().decode(PlayState.self, from: encoded), engine.state)
        var relaunched = PlayEngine(save: saved)
        relaunched.start(at: 0, wall: epoch.addingTimeInterval(100))
        relaunched.poke(count: 5)
        relaunched.sample(at: 1_000_000_000, wall: epoch.addingTimeInterval(101), playerID: "T:owner")
        relaunched.stop(at: 2_000_000_000, wall: epoch.addingTimeInterval(102), playerID: "T:owner")
        XCTAssertEqual(relaunched.state.taps, 863)
        XCTAssertEqual(relaunched.state.seconds, 6)
        XCTAssertEqual(relaunched.owner?.state.taps, 817)
        XCTAssertEqual(relaunched.owner?.state.seconds, 3)

        let privateHistory = relaunched.save.owner
        relaunched.start(at: 3_000_000_000, wall: epoch.addingTimeInterval(103))
        relaunched.poke(count: 10)
        relaunched.stop(at: 4_000_000_000, wall: epoch.addingTimeInterval(104))
        XCTAssertEqual(relaunched.state.taps, 873)
        XCTAssertEqual(relaunched.state.seconds, 7)
        XCTAssertEqual(relaunched.save.owner, privateHistory)
    }

    func testLegacyGuestSaveAndFrozenZeroTapBatchMigrateWithoutCreditingAmbiguousTaps() throws {
        let old = PlayState(elapsedNanoseconds: 30_000_000_000, taps: 21)
        let legacy = try JSONDecoder().decode(PlaySave.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(legacy.guest, old)
        XCTAssertNil(legacy.owner)
        var engine = PlayEngine(save: legacy)
        let key = Data(repeating: 0, count: 32).base64EncodedString()
        var checkpoint = try CompetitionCheckpoint(playerID: "T:owner", keyID: key, local: PlayState(),
            remote: CompetitionStatus(status: "active", sequence: 0, elapsedMs: 0, taps: 0,
                version: 0, publishedVersion: 0, lastSyncMs: 0, resetGeneration: 0))
        let frozen = try XCTUnwrap(checkpoint.prepare(local: PlayState(elapsedNanoseconds: 3_000_000_000)))

        engine.restoreOwner(from: checkpoint)
        engine.start(at: 0, wall: epoch, playerID: "T:owner")
        engine.poke(count: 33, playerID: "T:owner")
        engine.sample(at: 2_000_000_000, wall: epoch.addingTimeInterval(2), playerID: "T:owner")
        let scoped = try XCTUnwrap(engine.owner?.state)
        XCTAssertEqual(try checkpoint.prepare(local: scoped), frozen)
        let accepted = CompetitionStatus(status: "active", sequence: 1, elapsedMs: 3_000, taps: 0,
            version: 1, publishedVersion: 0, lastSyncMs: 100, resetGeneration: 0)
        XCTAssertEqual(checkpoint.reconcile(accepted), .accepted)
        let next = try XCTUnwrap(checkpoint.prepare(local: scoped))
        XCTAssertEqual(next.batch.sequence, 2)
        XCTAssertEqual(next.batch.taps, 33)
        XCTAssertEqual(next.batch.elapsedMs, 2_000)
        XCTAssertEqual(engine.state.taps, 54)
        XCTAssertTrue(engine.save.isValid)
    }
}
