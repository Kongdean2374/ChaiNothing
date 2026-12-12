import Foundation

// All server numbers must be representable exactly in JavaScript.
let competitiveMax: Int64 = 9_007_199_254_740_991

struct CompetitionTotals: Codable, Equatable {
    var elapsedMs: Int64
    var taps: Int64
    var clockAnomalies: Int64
    init(play: PlayState) {
        elapsedMs = play.elapsedNanoseconds / 1_000_000
        taps = play.taps
        clockAnomalies = play.clockAnomalies
    }
    var valid: Bool { [elapsedMs, taps, clockAnomalies].allSatisfy { (0...competitiveMax).contains($0) } }
    func delta(from previous: Self) -> Self? {
        guard valid, previous.valid, elapsedMs >= previous.elapsedMs, taps >= previous.taps,
              clockAnomalies >= previous.clockAnomalies else { return nil }
        var result = self
        result.elapsedMs -= previous.elapsedMs
        result.taps -= previous.taps
        result.clockAnomalies -= previous.clockAnomalies
        return result
    }
}

struct CompetitionBatch: Codable, Equatable {
    let sequence: Int64
    let elapsedMs: Int64
    let taps: Int64
    let clockAnomalies: Int64
    var valid: Bool {
        sequence > 0 && [sequence, elapsedMs, taps, clockAnomalies].allSatisfy { (0...competitiveMax).contains($0) }
    }
    func signingBytes(nonce: String, playerID: String, keyID: String) throws -> Data {
        guard valid, nonce.utf8.count == 64,
              nonce.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              CompetitionCheckpoint.validPlayer(playerID), CompetitionCheckpoint.validKey(keyID)
        else { throw CompetitionCheckpoint.Failure.invalid }
        // Apple scoped identifiers are constrained to visible ASCII here.
        // Match JSON.stringify of the backend's canonical array, including /.
        return try JSONSerialization.data(withJSONObject: [
            "chai-nothing-sync-v1", nonce, playerID, keyID,
            sequence, elapsedMs, taps, clockAnomalies
        ], options: [.withoutEscapingSlashes])
    }
}

struct CompetitionStatus: Codable, Equatable {
    let status: String
    let sequence: Int64
    let elapsedMs: Int64
    let taps: Int64
    let version: Int64
    let publishedVersion: Int64
    let lastSyncMs: Int64
    let resetGeneration: Int64
    var valid: Bool {
        ["active", "review", "banned"].contains(status) &&
        [sequence, elapsedMs, taps, version, publishedVersion, lastSyncMs, resetGeneration].allSatisfy {
            (0...competitiveMax).contains($0)
        } && publishedVersion <= version
    }
}

struct CompetitionCheckpoint: Codable, Equatable {
    enum Failure: Error { case invalid, restricted, mismatch, localRollback }
    enum Recovery: Equatable { case current, retryPending, accepted, restricted, resetRequired, mismatch }
    struct Pending: Codable, Equatable {
        let batch: CompetitionBatch
        let target: CompetitionTotals
    }

    let playerID: String
    let keyID: String
    private(set) var baseline: CompetitionTotals
    private(set) var sequence: Int64
    private(set) var remoteElapsedMs: Int64
    private(set) var remoteTaps: Int64
    private(set) var resetGeneration: Int64
    private(set) var pending: Pending?
    // Optional for backwards compatibility with already installed builds.
    private(set) var lastSyncMs: Int64? = nil

    static func validPlayer(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 256 && id.utf8.allSatisfy { (33...126).contains($0) }
    }
    static func validKey(_ id: String) -> Bool {
        guard id.utf8.count == 44, let bytes = Data(base64Encoded: id), bytes.count == 32 else { return false }
        return bytes.base64EncodedString() == id
    }
    init(playerID: String, keyID: String, local: PlayState, remote: CompetitionStatus) throws {
        let baseline = CompetitionTotals(play: local)
        guard Self.validPlayer(playerID), Self.validKey(keyID), local.isValid, baseline.valid,
              remote.valid, remote.status == "active", remote.sequence == 0,
              remote.elapsedMs == 0, remote.taps == 0, remote.resetGeneration == 0
        else { throw Failure.invalid }
        self.playerID = playerID
        self.keyID = keyID
        self.baseline = baseline
        sequence = 0
        remoteElapsedMs = 0
        remoteTaps = 0
        resetGeneration = 0
        lastSyncMs = remote.lastSyncMs
    }
    var valid: Bool {
        guard Self.validPlayer(playerID), Self.validKey(keyID), baseline.valid,
              [sequence, remoteElapsedMs, remoteTaps, resetGeneration].allSatisfy({ (0...competitiveMax).contains($0) })
        else { return false }
        if let lastSyncMs, !(0...competitiveMax).contains(lastSyncMs) { return false }
        guard let pending else { return true }
        guard sequence < competitiveMax, pending.batch.valid,
              pending.batch.sequence == sequence + 1, let delta = pending.target.delta(from: baseline)
        else { return false }
        return delta.elapsedMs == pending.batch.elapsedMs && delta.taps == pending.batch.taps &&
            delta.clockAnomalies == pending.batch.clockAnomalies &&
            delta.elapsedMs <= competitiveMax - remoteElapsedMs && delta.taps <= competitiveMax - remoteTaps
    }
    mutating func prepare(local: PlayState) throws -> Pending? {
        guard valid, local.isValid else { throw Failure.invalid }
        // Never mutate a pending batch, even if additional gameplay occurred.
        if let pending {
            guard CompetitionTotals(play: local).delta(from: pending.target) != nil else { throw Failure.localRollback }
            return pending
        }
        let target = CompetitionTotals(play: local)
        guard let delta = target.delta(from: baseline) else { throw Failure.localRollback }
        guard delta.elapsedMs > 0 else { return nil }
        guard sequence < competitiveMax, delta.elapsedMs <= competitiveMax - remoteElapsedMs,
              delta.taps <= competitiveMax - remoteTaps else { throw Failure.invalid }
        let batch = CompetitionBatch(sequence: sequence + 1, elapsedMs: delta.elapsedMs,
                                     taps: delta.taps, clockAnomalies: delta.clockAnomalies)
        let value = Pending(batch: batch, target: target)
        pending = value
        return value
    }
    // Lost response recovery: acknowledge ONLY exact server totals and sequence.
    // Caller must supply status from an authenticated same-player, same-key session.
    mutating func reconcile(_ remote: CompetitionStatus) -> Recovery {
        guard valid, remote.valid else { return .mismatch }
        if remote.resetGeneration > resetGeneration { return .resetRequired }
        guard remote.resetGeneration == resetGeneration else { return .mismatch }
        guard remote.status == "active" else { return .restricted }
        if remote.sequence == sequence && remote.elapsedMs == remoteElapsedMs && remote.taps == remoteTaps {
            lastSyncMs = remote.lastSyncMs
            return pending == nil ? .current : .retryPending
        }
        guard let pending, remote.sequence == pending.batch.sequence,
              remote.elapsedMs == remoteElapsedMs + pending.batch.elapsedMs,
              remote.taps == remoteTaps + pending.batch.taps else { return .mismatch }
        sequence = remote.sequence
        remoteElapsedMs = remote.elapsedMs
        remoteTaps = remote.taps
        baseline = pending.target
        lastSyncMs = remote.lastSyncMs
        self.pending = nil
        return .accepted
    }
}

// Separate authenticated local file. A missing/corrupt checkpoint never resets
// the guest play file, and does not silently re-enroll or overwrite a key.
struct CompetitionCheckpointStore {
    private let store: LocalStore
    init(ownerMode: Bool = false) {
        store = LocalStore(account: ownerMode ? "competition-owner-v1" : "competition-v1")
    }
    func load() throws -> CompetitionCheckpoint? {
        let state = try store.loadValue(Optional<CompetitionCheckpoint>.self, defaultValue: nil)
        guard state?.valid != false else { throw CompetitionCheckpoint.Failure.invalid }
        return state
    }
    func save(_ state: CompetitionCheckpoint) throws {
        guard state.valid else { throw CompetitionCheckpoint.Failure.invalid }
        try store.saveValue(Optional(state))
    }
}
