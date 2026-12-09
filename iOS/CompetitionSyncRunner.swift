import Foundation

// The internal runner is not called on launch and has no configured remote
// origin. It will be enabled only after a user opts in and the server passes
// genuine Apple-device verification. No Game Center proof is persisted.
@MainActor
final class CompetitionSyncRunner {
    enum Outcome: Equatable {
        case notEnrolled, noNewData, synchronized, restricted, resetRequired, mismatch
    }
    enum Failure: Error { case busy, wrongAccount, invalidCheckpoint, unconfirmed }

    struct Dependencies {
        var load: () throws -> CompetitionCheckpoint?
        var save: (CompetitionCheckpoint) throws -> Void
        // Must flush the local play snapshot to disk before returning it.
        var snapshot: () throws -> PlayState
        var proof: () async throws -> GameCenterIdentityProof
        var status: (GameCenterIdentityProof, String) async throws -> CompetitionStatus
        var challenge: (GameCenterIdentityProof, String) async throws -> CompetitionAPI.Challenge
        var assertion: (String, Data) async throws -> Data
        var submit: (GameCenterIdentityProof, String, CompetitionAPI.Challenge, CompetitionBatch, Data) async throws -> Void
    }

    private let deps: Dependencies
    private var busy = false
    init(dependencies: Dependencies) { deps = dependencies }
    convenience init(api: CompetitionAPI, snapshot: @escaping () throws -> PlayState) {
        let store = CompetitionCheckpointStore(ownerMode: api.ownerMode)
        self.init(dependencies: Dependencies(load: { try store.load() }, save: { try store.save($0) },
            snapshot: snapshot,
            proof: { try await GameCenterIdentityProof.fetchForCompetition() },
            status: { try await api.status(proof: $0, keyID: $1) },
            challenge: { try await api.challenge(proof: $0, keyID: $1, enrollment: false) },
            assertion: { try await DeviceAttestation.assert(keyId: $0, requestBytes: $1) },
            submit: { try await api.sync(proof: $0, keyID: $1, challenge: $2, batch: $3, assertion: $4) }))
    }

    func runExplicitSync() async throws -> Outcome {
        guard !busy else { throw Failure.busy }
        busy = true
        defer { busy = false }
        guard var checkpoint = try deps.load() else { return .notEnrolled }
        guard checkpoint.valid else { throw Failure.invalidCheckpoint }
        let proof = try await deps.proof()
        guard proof.teamPlayerId == checkpoint.playerID else { throw Failure.wrongAccount }
        let remote = try await deps.status(proof, checkpoint.keyID)
        switch checkpoint.reconcile(remote) {
        case .restricted: return .restricted
        case .resetRequired: return .resetRequired
        case .mismatch: return .mismatch
        case .accepted:
            try deps.save(checkpoint)
            // One accepted batch per invocation. Further deltas wait for the next interval.
            return .synchronized
        case .current, .retryPending: break
        }
        guard let pending = try checkpoint.prepare(local: deps.snapshot()) else { return .noNewData }
        // Persist immutable pending first. A crash or timeout cannot cause
        // the next run to construct a different batch for the same sequence.
        try deps.save(checkpoint)
        let challenge = try await deps.challenge(proof, checkpoint.keyID)
        let bytes = try pending.batch.signingBytes(nonce: challenge.nonce,
                                                  playerID: checkpoint.playerID, keyID: checkpoint.keyID)
        let assertion = try await deps.assertion(checkpoint.keyID, bytes)
        try Task.checkCancellation()
        // No automatic network retry: if Apple or the server fails, leave the
        // pending batch intact and reconcile on the next explicit invocation.
        try await deps.submit(proof, checkpoint.keyID, challenge, pending.batch, assertion)
        let after = try await deps.status(proof, checkpoint.keyID)
        switch checkpoint.reconcile(after) {
        case .accepted:
            try deps.save(checkpoint)
            return .synchronized
        case .restricted: return .restricted
        case .resetRequired: return .resetRequired
        case .mismatch: return .mismatch
        case .current, .retryPending: throw Failure.unconfirmed
        }
    }
}
