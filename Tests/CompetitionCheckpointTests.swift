import XCTest
@testable import ChaiNothing

final class CompetitionCheckpointTests: XCTestCase {
    private let key = Data(repeating: 0, count: 32).base64EncodedString()
    private func status(_ seq: Int64 = 0, _ elapsed: Int64 = 0, _ taps: Int64 = 0, _ generation: Int64 = 0, _ state: String = "active") -> CompetitionStatus {
        CompetitionStatus(status: state, sequence: seq, elapsedMs: elapsed, taps: taps, version: seq, publishedVersion: 0, lastSyncMs: 1, resetGeneration: generation)
    }
    private func play(_ ms: Int64, _ taps: Int64, _ anomalies: Int64 = 0) -> PlayState {
        PlayState(elapsedNanoseconds: ms * 1_000_000, taps: taps, clockAnomalies: anomalies)
    }
    func testNoGuestHistoryImportAndPendingRecovery() throws {
        var s = try CompetitionCheckpoint(playerID: "T:fixture", keyID: key, local: play(50000, 80), remote: status())
        let pending = try XCTUnwrap(s.prepare(local: play(51000, 90)))
        XCTAssertEqual(pending.batch, CompetitionBatch(sequence: 1, elapsedMs: 1000, taps: 10, clockAnomalies: 0))
        XCTAssertEqual(try s.prepare(local: play(53000, 100)), pending)
        XCTAssertEqual(s.reconcile(status()), .retryPending)
        XCTAssertEqual(s.reconcile(status(1, 1000, 11)), .mismatch)
        XCTAssertEqual(s.reconcile(status(1, 1000, 10)), .accepted)
        XCTAssertNil(s.pending)
        XCTAssertEqual(try s.prepare(local: play(53000, 100))?.batch.taps, 10)
    }
    func testRollbackAndModerationDoNotSilentlyClearGuestData() throws {
        var s = try CompetitionCheckpoint(playerID: "T:fixture", keyID: key, local: play(500, 4), remote: status())
        XCTAssertThrowsError(try s.prepare(local: play(400, 4)))
        _ = try s.prepare(local: play(600, 5, 1))
        XCTAssertEqual(s.reconcile(status(0, 0, 0, 0, "review")), .restricted)
        XCTAssertEqual(s.reconcile(status(0, 0, 0, 1, "banned")), .resetRequired)
        XCTAssertNotNil(s.pending)
    }
    func testCanonicalBytesAndRoundTrip() throws {
        var s = try CompetitionCheckpoint(playerID: "T:fixture", keyID: key, local: play(0, 0), remote: status())
        let p = try XCTUnwrap(s.prepare(local: play(100, 3)))
        let n = String(repeating: "a", count: 64)
        let encoded = try p.batch.signingBytes(nonce: n, playerID: s.playerID, keyID: key)
        XCTAssertEqual(String(decoding: encoded, as: UTF8.self), "[\"chai-nothing-sync-v1\",\"\(n)\",\"T:fixture\",\"\(key)\",1,100,3,0]")
        XCTAssertEqual(try JSONDecoder().decode(CompetitionCheckpoint.self, from: JSONEncoder().encode(s)), s)
        XCTAssertThrowsError(try p.batch.signingBytes(nonce: "bad", playerID: s.playerID, keyID: key))
    }

    func testLegacyCheckpointWithoutLastSyncDecodesAndKeepsPending() throws {
        var state = try CompetitionCheckpoint(playerID: "T:fixture", keyID: key, local: play(1000, 5), remote: status())
        let pending = try XCTUnwrap(state.prepare(local: play(5000, 35)))
        let encoded = try JSONEncoder().encode(state)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "lastSyncMs")
        let old = try JSONSerialization.data(withJSONObject: json)
        var restored = try JSONDecoder().decode(CompetitionCheckpoint.self, from: old)
        XCTAssertTrue(restored.valid)
        XCTAssertNil(restored.lastSyncMs)
        XCTAssertEqual(restored.pending, pending)
        XCTAssertEqual(restored.reconcile(status()), .retryPending)
        XCTAssertEqual(restored.lastSyncMs, 1)
        XCTAssertEqual(try restored.prepare(local: play(6000, 45)), pending)
    }
}
