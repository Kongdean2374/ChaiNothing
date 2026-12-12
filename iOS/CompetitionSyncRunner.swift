import Foundation

// The owner session invokes this runner for manual sync or opt-in foreground
// sync. No Game Center proof is persisted.
@MainActor
final class CompetitionSyncRunner {
    enum Outcome: Equatable {
        case notEnrolled, noNewData, synchronized, restricted, resetRequired, mismatch
        case coolingDown(Int64)
    }
    enum Failure: Error { case busy, wrongAccount, invalidCheckpoint, unconfirmed, interrupted }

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
        var nowMs: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
        var observedStatus: (CompetitionStatus) -> Void = { _ in }
        var identityStillCurrent: (String) -> Bool = { _ in true }
    }

    private let deps: Dependencies
    private var busy = false
    init(dependencies: Dependencies) { deps = dependencies }
    convenience init(api: CompetitionAPI, snapshot: @escaping () throws -> PlayState,
                     observedStatus: @escaping (CompetitionStatus) -> Void = { _ in },
                     identityStillCurrent: @escaping (String) -> Bool) {
        let store = CompetitionCheckpointStore(ownerMode: api.ownerMode)
        self.init(dependencies: Dependencies(load: { try store.load() }, save: { try store.save($0) },
            snapshot: snapshot,
            proof: { try await GameCenterIdentityProof.fetchForCompetition() },
            status: { try await api.status(proof: $0, keyID: $1) },
            challenge: { try await api.challenge(proof: $0, keyID: $1, enrollment: false) },
            assertion: { try await DeviceAttestation.assert(keyId: $0, requestBytes: $1) },
            submit: { try await api.sync(proof: $0, keyID: $1, challenge: $2, batch: $3, assertion: $4) },
            nowMs: { api.serverTimeMs ?? Int64(Date().timeIntervalSince1970 * 1000) },
            observedStatus: observedStatus,
            identityStillCurrent: identityStillCurrent))
    }

    func runExplicitSync() async throws -> Outcome {
        guard !busy else { throw Failure.busy }
        busy = true
        defer { busy = false }
        guard var checkpoint = try deps.load() else { return .notEnrolled }
        guard checkpoint.valid else { throw Failure.invalidCheckpoint }
        let proof = try await deps.proof()
        guard proof.teamPlayerId == checkpoint.playerID, deps.identityStillCurrent(proof.teamPlayerId) else { throw Failure.wrongAccount }
        let remote = try await deps.status(proof, checkpoint.keyID)
        guard deps.identityStillCurrent(proof.teamPlayerId) else { throw Failure.wrongAccount }
        deps.observedStatus(remote)
        let priorLastSync = checkpoint.lastSyncMs
        switch checkpoint.reconcile(remote) {
        case .restricted: return .restricted
        case .resetRequired: return .resetRequired
        case .mismatch: return .mismatch
        case .accepted:
            try deps.save(checkpoint)
            // One accepted batch per invocation. Further deltas wait for the next interval.
            return .synchronized
        case .current, .retryPending:
            if checkpoint.lastSyncMs != priorLastSync { try deps.save(checkpoint) }
        }
        // Reconcile before checking cooldown, so a lost response is still recoverable.
        let remaining = remote.lastSyncMs + 300_000 - deps.nowMs()
        if remaining > 0 { return .coolingDown(min(remaining, 300_000)) }
        // Preview without mutating durable pending state. Obtain server permission
        // before freezing new data; clicks during cooldown are included next time.
        var preview = checkpoint
        guard try preview.prepare(local: deps.snapshot()) != nil else { return .noNewData }
        let challenge = try await deps.challenge(proof, checkpoint.keyID)
        try Task.checkCancellation()
        guard deps.identityStillCurrent(proof.teamPlayerId) else { throw Failure.wrongAccount }
        guard let pending = try checkpoint.prepare(local: deps.snapshot()) else { return .noNewData }
        try deps.save(checkpoint)
        let bytes = try pending.batch.signingBytes(nonce: challenge.nonce,
                                                  playerID: checkpoint.playerID, keyID: checkpoint.keyID)
        let assertion = try await deps.assertion(checkpoint.keyID, bytes)
        try Task.checkCancellation()
        guard deps.identityStillCurrent(proof.teamPlayerId) else { throw Failure.wrongAccount }
        // No automatic network retry: if Apple or the server fails, leave the
        // pending batch intact and reconcile on the next explicit invocation.
        try await deps.submit(proof, checkpoint.keyID, challenge, pending.batch, assertion)
        guard deps.identityStillCurrent(proof.teamPlayerId) else { throw Failure.wrongAccount }
        let after = try await deps.status(proof, checkpoint.keyID)
        guard deps.identityStillCurrent(proof.teamPlayerId) else { throw Failure.wrongAccount }
        deps.observedStatus(after)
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
