import XCTest
@testable import ChaiNothing

@MainActor
final class CompetitionSyncRunnerTests: XCTestCase {
    private let key = Data(repeating: 0, count: 32).base64EncodedString()
    private func remote(_ sequence: Int64 = 0, _ ms: Int64 = 0, _ taps: Int64 = 0) -> CompetitionStatus {
        CompetitionStatus(status: "active", sequence: sequence, elapsedMs: ms, taps: taps,
                          version: sequence, publishedVersion: 0, lastSyncMs: 1, resetGeneration: 0)
    }
    private func proof(_ id: String = "T:fixture") throws -> GameCenterIdentityProof {
        try GameCenterIdentityProof(teamPlayerId: id, timestamp: 1, publicKeyURL: URL(string: "https://static.gc.apple.com/test")!,
                                   salt: Data([1]), signature: Data([2]))
    }
    func testLostAcknowledgementReconcilesWithoutDuplicateSubmit() async throws {
        var saved: CompetitionCheckpoint? = try CompetitionCheckpoint(playerID: "T:fixture", keyID: key,
                                                                       local: PlayState(), remote: remote())
        let identity = try proof()
        var accepted = false
        var submits = 0
        let runner = CompetitionSyncRunner(dependencies: .init(load: { saved }, save: { saved = $0 },
            snapshot: { PlayState(elapsedNanoseconds: 1_000_000_000, taps: 3) },
            proof: { identity }, status: { _, _ in accepted ? self.remote(1, 1000, 3) : self.remote() },
            challenge: { _, _ in CompetitionAPI.Challenge(ok: true, nonce: String(repeating: "a", count: 64), expiresMs: 1000) },
            assertion: { _, _ in Data([1]) }, submit: { _, _, _, batch, _ in
                XCTAssertEqual(saved?.pending?.batch, batch)
                submits += 1
                accepted = true
                throw URLError(.timedOut)
            }))
        do { _ = try await runner.runExplicitSync(); XCTFail("Expected simulated timeout") } catch {}
        XCTAssertNotNil(saved?.pending)
        let result = try await runner.runExplicitSync()
        XCTAssertEqual(result, .synchronized)
        XCTAssertNil(saved?.pending)
        XCTAssertEqual(saved?.sequence, 1)
        XCTAssertEqual(submits, 1)
    }
    func testMissingCheckpointDoesNotAuthenticateOrSend() async throws {
        let runner = CompetitionSyncRunner(dependencies: .init(load: { nil }, save: { _ in XCTFail() },
            snapshot: { XCTFail(); return PlayState() },
            proof: { XCTFail(); return try self.proof() },
            status: { _, _ in XCTFail(); return self.remote() },
            challenge: { _, _ in XCTFail(); throw URLError(.badServerResponse) },
            assertion: { _, _ in XCTFail(); return Data() },
            submit: { _, _, _, _, _ in XCTFail() }))
        let result = try await runner.runExplicitSync()
        XCTAssertEqual(result, .notEnrolled)
    }
    func testCooldownDoesNotFreezeNewBatchAndChallengeUsesFreshTapTotals() async throws {
        var saved: CompetitionCheckpoint? = try CompetitionCheckpoint(playerID: "T:fixture", keyID: key,
                                                                       local: PlayState(), remote: remote())
        let identity = try proof()
        var clock: Int64 = 100_000
        var play = PlayState(elapsedNanoseconds: 1_000_000_000, taps: 3)
        var challenges = 0
        var submitted: CompetitionBatch?
        let runner = CompetitionSyncRunner(dependencies: .init(load: { saved }, save: { saved = $0 },
            snapshot: { play }, proof: { identity },
            status: { _, _ in
                if let submitted { return self.remote(submitted.sequence, submitted.elapsedMs, submitted.taps) }
                return self.remote()
            }, challenge: { _, _ in
                challenges += 1
                // Gameplay continues during network request.
                play = PlayState(elapsedNanoseconds: 8_000_000_000, taps: 33)
                return CompetitionAPI.Challenge(ok: true, nonce: String(repeating: "a", count: 64), expiresMs: 900_000)
            }, assertion: { _, _ in Data([1]) }, submit: { _, _, _, batch, _ in
                XCTAssertEqual(saved?.pending?.batch, batch)
                submitted = batch
            }, nowMs: { clock }))
        let first = try await runner.runExplicitSync()
        XCTAssertEqual(first, .coolingDown(200_001))
        XCTAssertNil(saved?.pending)
        XCTAssertEqual(challenges, 0)
        clock = 400_000
        let second = try await runner.runExplicitSync()
        XCTAssertEqual(second, .synchronized)
        XCTAssertEqual(submitted?.taps, 33)
        XCTAssertEqual(submitted?.elapsedMs, 8000)
        XCTAssertEqual(saved?.remoteTaps, 33)
        XCTAssertNil(saved?.pending)
        XCTAssertEqual(challenges, 1)
    }

    func testRejectedChallengeDoesNotFreezeNewPendingData() async throws {
        var saved: CompetitionCheckpoint? = try CompetitionCheckpoint(playerID: "T:fixture", keyID: key,
                                                                       local: PlayState(), remote: remote())
        let identity = try proof()
        let runner = CompetitionSyncRunner(dependencies: .init(load: { saved }, save: { saved = $0 },
            snapshot: { PlayState(elapsedNanoseconds: 1_000_000_000, taps: 3) },
            proof: { identity }, status: { _, _ in self.remote() },
            challenge: { _, _ in throw CompetitionAPI.Failure.rejected(409, "unavailable") },
            assertion: { _, _ in XCTFail(); return Data() },
            submit: { _, _, _, _, _ in XCTFail() }, nowMs: { 400_000 }))
        do { _ = try await runner.runExplicitSync(); XCTFail("Expected rejected challenge") } catch {}
        XCTAssertNil(saved?.pending)
        XCTAssertEqual(saved?.sequence, 0)
    }

    func testAccountChangeAfterChallengeDoesNotFreezeOrSubmit() async throws {
        var saved: CompetitionCheckpoint? = try CompetitionCheckpoint(playerID: "T:fixture", keyID: key,
                                                                       local: PlayState(), remote: remote())
        let identity = try proof()
        var current = true
        let runner = CompetitionSyncRunner(dependencies: .init(load: { saved }, save: { saved = $0 },
            snapshot: { PlayState(elapsedNanoseconds: 1_000_000_000, taps: 30) },
            proof: { identity }, status: { _, _ in self.remote() },
            challenge: { _, _ in
                current = false
                return CompetitionAPI.Challenge(ok: true, nonce: String(repeating: "a", count: 64), expiresMs: 900_000)
            }, assertion: { _, _ in XCTFail(); return Data() },
            submit: { _, _, _, _, _ in XCTFail() }, nowMs: { 400_000 },
            identityStillCurrent: { _ in current }))
        do { _ = try await runner.runExplicitSync(); XCTFail("Expected account change") }
        catch CompetitionSyncRunner.Failure.wrongAccount {}
        catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertNil(saved?.pending)
        XCTAssertEqual(saved?.sequence, 0)
    }
}
