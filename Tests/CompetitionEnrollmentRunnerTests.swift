import XCTest
@testable import ChaiNothing

@MainActor
final class CompetitionEnrollmentRunnerTests: XCTestCase {
    private final class Fixture {
        var journal: CompetitionEnrollmentJournal?
        var checkpoint: CompetitionCheckpoint?
        var player = "T:fixture"
        var keys = 0
        var challenges = 0
        var attestations = 0
        var submissions = 0
        var statuses = 0
        var accepted = false
        var loseResponse = false
        var failAttestation = false
        var local = PlayState(elapsedNanoseconds: 9_000_000_000, taps: 5)
        let key = Data(repeating: 1, count: 32).base64EncodedString()
        @MainActor func runner() -> CompetitionEnrollmentRunner {
            CompetitionEnrollmentRunner(dependencies: .init(
                loadJournal: { self.journal }, saveJournal: { self.journal = $0 },
                loadCheckpoint: { self.checkpoint }, saveCheckpoint: { self.checkpoint = $0 },
                snapshot: { self.local }, proof: {
                    try GameCenterIdentityProof(teamPlayerId: self.player, timestamp: 1,
                        publicKeyURL: URL(string: "https://static.gc.apple.com/test")!,
                        salt: Data([1]), signature: Data([2]))
                }, supported: { true }, generateKey: { self.keys += 1; return self.key },
                challenge: { _, _ in
                    self.challenges += 1
                    XCTAssertEqual(self.journal?.phase, .keyReady)
                    return .init(ok: true, nonce: String(repeating: "a", count: 64), expiresMs: 123)
                }, attest: { _, data in
                    self.attestations += 1
                    XCTAssertEqual(self.journal?.phase, .attesting)
                    XCTAssertEqual(data.count, 32)
                    if self.failAttestation { throw URLError(.timedOut) }
                    return Data([1])
                }, enroll: { _, _, _, _ in
                    self.submissions += 1
                    XCTAssertEqual(self.journal?.phase, .submitted)
                    self.accepted = true
                    if self.loseResponse { throw URLError(.timedOut) }
                }, status: { _, _ in
                    self.statuses += 1
                    guard self.accepted else { throw URLError(.badServerResponse) }
                    return .init(status: "active", sequence: 0, elapsedMs: 0, taps: 0, version: 0,
                                 publishedVersion: 0, lastSyncMs: 1, resetGeneration: 0)
                }))
        }
    }
    func testSuccessfulEnrollmentExcludesGuestHistoryAndIsIdempotent() async throws {
        let f = Fixture()
        let outcome = try await f.runner().runExplicitEnrollment()
        XCTAssertEqual(outcome, .enrolled)
        XCTAssertNil(f.journal)
        XCTAssertEqual(f.checkpoint?.baseline.elapsedMs, 9000)
        XCTAssertEqual(f.checkpoint?.baseline.taps, 5)
        XCTAssertEqual(f.checkpoint?.remoteTaps, 0)
        let again = try await f.runner().runExplicitEnrollment()
        XCTAssertEqual(again, .alreadyEnrolled)
        XCTAssertEqual(f.keys, 1)
        XCTAssertEqual(f.submissions, 1)
    }
    func testLostEnrollmentResponseRecoversWithoutReattestingOrReenrolling() async throws {
        let f = Fixture()
        f.loseResponse = true
        do { _ = try await f.runner().runExplicitEnrollment(); XCTFail("Expected timeout") } catch {}
        XCTAssertEqual(f.journal?.phase, .submitted)
        XCTAssertNil(f.checkpoint)
        f.local = PlayState(elapsedNanoseconds: 12_000_000_000, taps: 8)
        let recovered = try await f.runner().runExplicitEnrollment()
        XCTAssertEqual(recovered, .recovered)
        XCTAssertEqual(f.checkpoint?.baseline.taps, 8)
        XCTAssertNil(f.journal)
        XCTAssertEqual(f.keys, 1)
        XCTAssertEqual(f.attestations, 1)
        XCTAssertEqual(f.submissions, 1)
    }
    func testAmbiguousAttestationNeverReplacesKeyOrRetriesAttestation() async throws {
        let f = Fixture()
        f.failAttestation = true
        do { _ = try await f.runner().runExplicitEnrollment(); XCTFail("Expected timeout") } catch {}
        XCTAssertEqual(f.journal?.phase, .attesting)
        do { _ = try await f.runner().runExplicitEnrollment(); XCTFail("Expected recovery gate") }
        catch CompetitionEnrollmentRunner.Failure.recoveryRequired {}
        catch { XCTFail("Unexpected error") }
        XCTAssertEqual(f.keys, 1)
        XCTAssertEqual(f.attestations, 1)
        XCTAssertEqual(f.submissions, 0)
    }
    func testJournalCannotBeReusedByDifferentGameCenterAccount() async throws {
        let f = Fixture()
        f.journal = .init(playerID: "T:other", keyID: f.key, phase: .keyReady)
        do { _ = try await f.runner().runExplicitEnrollment(); XCTFail("Expected account mismatch") }
        catch CompetitionEnrollmentRunner.Failure.wrongAccount {}
        catch { XCTFail("Unexpected error") }
        XCTAssertEqual(f.keys, 0)
        XCTAssertEqual(f.challenges, 0)
    }
}
