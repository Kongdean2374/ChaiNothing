import Foundation

// Deliberately not wired to a public UI or startup. This state machine may be
// used by an explicitly opted-in user after the server's trust gates pass.
struct CompetitionEnrollmentJournal: Codable, Equatable {
    enum Phase: String, Codable { case keyReady, attesting, submitted }
    let playerID: String
    let keyID: String
    var phase: Phase
    var valid: Bool {
        CompetitionCheckpoint.validPlayer(playerID) && CompetitionCheckpoint.validKey(keyID)
    }
}

struct CompetitionEnrollmentJournalStore {
    private let store: LocalStore
    init(ownerMode: Bool = false) {
        store = LocalStore(account: ownerMode ? "competition-owner-enrollment-v1" : "competition-enrollment-v1")
    }
    func load() throws -> CompetitionEnrollmentJournal? {
        let journal = try store.loadValue(Optional<CompetitionEnrollmentJournal>.self, defaultValue: nil)
        guard journal?.valid != false else { throw CompetitionCheckpoint.Failure.invalid }
        return journal
    }
    func save(_ journal: CompetitionEnrollmentJournal?) throws {
        guard journal?.valid != false else { throw CompetitionCheckpoint.Failure.invalid }
        try store.saveValue(journal)
    }
}

@MainActor
final class CompetitionEnrollmentRunner {
    enum Outcome: Equatable { case enrolled, alreadyEnrolled, recovered }
    enum Failure: Error { case busy, wrongAccount, invalidJournal, recoveryRequired, unsupported }
    struct Dependencies {
        var loadJournal: () throws -> CompetitionEnrollmentJournal?
        var saveJournal: (CompetitionEnrollmentJournal?) throws -> Void
        var loadCheckpoint: () throws -> CompetitionCheckpoint?
        var saveCheckpoint: (CompetitionCheckpoint) throws -> Void
        var snapshot: () throws -> PlayState
        var proof: () async throws -> GameCenterIdentityProof
        var supported: () -> Bool
        var generateKey: () async throws -> String
        var challenge: (GameCenterIdentityProof, String) async throws -> CompetitionAPI.Challenge
        var attest: (String, Data) async throws -> Data
        var enroll: (GameCenterIdentityProof, String, CompetitionAPI.Challenge, Data) async throws -> Void
        var status: (GameCenterIdentityProof, String) async throws -> CompetitionStatus
        var identityStillCurrent: (String) -> Bool = { _ in true }
    }
    private let deps: Dependencies
    private var busy = false
    init(dependencies: Dependencies) { deps = dependencies }
    convenience init(api: CompetitionAPI, snapshot: @escaping () throws -> PlayState,
                     identityStillCurrent: @escaping (String) -> Bool) {
        let journal = CompetitionEnrollmentJournalStore(ownerMode: api.ownerMode)
        let checkpoint = CompetitionCheckpointStore(ownerMode: api.ownerMode)
        self.init(dependencies: .init(loadJournal: { try journal.load() },
            saveJournal: { try journal.save($0) }, loadCheckpoint: { try checkpoint.load() },
            saveCheckpoint: { try checkpoint.save($0) }, snapshot: snapshot,
            proof: { try await GameCenterIdentityProof.fetchForCompetition() },
            supported: { DeviceAttestation.supported },
            generateKey: { try await DeviceAttestation.generateKey() },
            challenge: { try await api.challenge(proof: $0, keyID: $1, enrollment: true) },
            attest: { try await DeviceAttestation.attest(keyId: $0, challenge: $1) },
            enroll: { proof, key, challenge, attestation in
                _ = try await api.enroll(proof: proof, keyID: key, challenge: challenge, attestation: attestation)
            }, status: { try await api.status(proof: $0, keyID: $1) },
            identityStillCurrent: identityStillCurrent))
    }

    // Enrollment is explicit. Never repeat a potentially consumed Apple
    // attestation, replace a key, or infer success from a network error.
    func runExplicitEnrollment() async throws -> Outcome {
        guard !busy else { throw Failure.busy }
        busy = true
        defer { busy = false }
        let identity = try await deps.proof()
        guard deps.identityStillCurrent(identity.teamPlayerId) else { throw Failure.wrongAccount }
        let prior = try deps.loadJournal()
        if let prior {
            guard prior.valid else { throw Failure.invalidJournal }
            guard prior.playerID == identity.teamPlayerId else { throw Failure.wrongAccount }
        }
        if let existing = try deps.loadCheckpoint() {
            guard existing.valid else { throw Failure.invalidJournal }
            guard existing.playerID == identity.teamPlayerId else { throw Failure.wrongAccount }
            if let prior {
                guard prior.keyID == existing.keyID, prior.phase == .submitted else { throw Failure.invalidJournal }
                try deps.saveJournal(nil)
            }
            return .alreadyEnrolled
        }
        if let prior, prior.phase != .keyReady {
            // A crash during attestKey is ambiguous: the key might be consumed,
            // but no enrollment request was sent. Never silently start over.
            guard prior.phase == .submitted else { throw Failure.recoveryRequired }
            let remote = try await deps.status(identity, prior.keyID)
            try confirm(identity: identity, journal: prior, remote: remote)
            return .recovered
        }
        guard deps.supported() else { throw Failure.unsupported }
        guard try deps.snapshot().isValid else { throw Failure.invalidJournal }
        var journal: CompetitionEnrollmentJournal
        if let prior { journal = prior }
        else {
            let key = try await deps.generateKey()
            journal = .init(playerID: identity.teamPlayerId, keyID: key, phase: .keyReady)
            guard journal.valid else { throw Failure.invalidJournal }
            try deps.saveJournal(journal)
        }
        guard deps.identityStillCurrent(identity.teamPlayerId) else { throw Failure.wrongAccount }
        let challenge = try await deps.challenge(identity, journal.keyID)
        let challengeBytes = try challenge.bytes()
        try Task.checkCancellation()
        guard deps.identityStillCurrent(identity.teamPlayerId) else { throw Failure.wrongAccount }
        journal.phase = .attesting
        try deps.saveJournal(journal)
        let attestation = try await deps.attest(journal.keyID, challengeBytes)
        guard !attestation.isEmpty, attestation.count <= 65536 else { throw Failure.recoveryRequired }
        try Task.checkCancellation()
        guard deps.identityStillCurrent(identity.teamPlayerId) else { throw Failure.wrongAccount }
        // Save before the request. Only the key and phase are kept, not the
        // Game Center proof, attestation blob, or challenge.
        journal.phase = .submitted
        try deps.saveJournal(journal)
        try await deps.enroll(identity, journal.keyID, challenge, attestation)
        guard deps.identityStillCurrent(identity.teamPlayerId) else { throw Failure.wrongAccount }
        let remote = try await deps.status(identity, journal.keyID)
        try confirm(identity: identity, journal: journal, remote: remote)
        return .enrolled
    }
    private func confirm(identity: GameCenterIdentityProof, journal: CompetitionEnrollmentJournal,
                         remote: CompetitionStatus) throws {
        guard journal.phase == .submitted, identity.teamPlayerId == journal.playerID else { throw Failure.invalidJournal }
        guard deps.identityStillCurrent(identity.teamPlayerId) else { throw Failure.wrongAccount }
        // Take the baseline only AFTER authenticated zero totals are confirmed.
        // Guest play and play while an enrollment request is pending are excluded.
        let checkpoint = try CompetitionCheckpoint(playerID: journal.playerID, keyID: journal.keyID,
                                                    local: deps.snapshot(), remote: remote)
        try deps.saveCheckpoint(checkpoint)
        try deps.saveJournal(nil)
    }
}
