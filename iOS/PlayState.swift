import Foundation

struct PlayState: Codable, Equatable {
    var elapsedNanoseconds: Int64 = 0
    var taps: Int64 = 0
    var clockAnomalies: Int64 = 0
    var seconds: Int64 { elapsedNanoseconds / 1_000_000_000 }
    var isValid: Bool { elapsedNanoseconds >= 0 && taps >= 0 && clockAnomalies >= 0 }
}

struct OwnerPlay: Codable, Equatable {
    let playerID: String
    var state: PlayState
}

// Keep the existing guest keys at the root so older saves still decode.
struct PlaySave: Codable {
    let guest: PlayState
    let owner: OwnerPlay?

    init(guest: PlayState = PlayState(), owner: OwnerPlay? = nil) {
        self.guest = guest
        self.owner = owner
    }

    private enum CodingKeys: String, CodingKey { case owner }

    init(from decoder: Decoder) throws {
        guest = try PlayState(from: decoder)
        owner = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(OwnerPlay.self, forKey: .owner)
    }

    func encode(to encoder: Encoder) throws {
        try guest.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(owner, forKey: .owner)
    }

    var isValid: Bool {
        guard guest.isValid else { return false }
        guard let owner else { return true }
        return CompetitionCheckpoint.validPlayer(owner.playerID) && owner.state.isValid &&
            owner.state.elapsedNanoseconds <= guest.elapsedNanoseconds &&
            owner.state.taps <= guest.taps && owner.state.clockAnomalies <= guest.clockAnomalies
    }
}

struct PlayEngine {
    private(set) var state: PlayState
    private(set) var owner: OwnerPlay?
    private var ownerVerifiedAtAnchor = false
    private var anchor: Int64?
    private var wallAnchor: Date?
    var active: Bool { anchor != nil }
    var save: PlaySave { PlaySave(guest: state, owner: owner) }

    init(save: PlaySave = PlaySave()) {
        state = save.guest
        owner = save.owner
    }

    mutating func bindOwner(_ playerID: String, initial: PlayState) {
        guard owner?.playerID != playerID else { return }
        owner = OwnerPlay(playerID: playerID, state: initial)
        ownerVerifiedAtAnchor = false
    }

    mutating func restoreOwner(from checkpoint: CompetitionCheckpoint) {
        guard owner == nil else { return }
        // Preserve the coordinates of a batch that may already be on the
        // server. Legacy activity beyond this floor remains visible as guest.
        let floor = checkpoint.pending?.target ?? checkpoint.baseline
        guard CompetitionTotals(play: state).delta(from: floor) != nil else { return }
        bindOwner(checkpoint.playerID, initial: PlayState(
            elapsedNanoseconds: floor.elapsedMs * 1_000_000, taps: floor.taps,
            clockAnomalies: floor.clockAnomalies))
    }

    private func isOwner(_ playerID: String?) -> Bool {
        guard let owner, let playerID else { return false }
        return owner.playerID == playerID
    }

    mutating func invalidateOwnerInterval() {
        ownerVerifiedAtAnchor = false
    }

    mutating func start(at now: Int64, wall: Date, playerID: String? = nil) {
        guard !active else { return }
        anchor = now
        wallAnchor = wall
        ownerVerifiedAtAnchor = isOwner(playerID)
    }

    mutating func sample(at now: Int64, wall: Date, playerID: String? = nil) {
        guard let previous = anchor, let previousWall = wallAnchor else { return }
        let ownerIsCurrent = isOwner(playerID)
        let creditOwner = ownerVerifiedAtAnchor && ownerIsCurrent
        let before = state
        let delta = now.subtractingReportingOverflow(previous)
        if delta.overflow || delta.partialValue < 0 {
            state.clockAnomalies = Self.add(state.clockAnomalies, 1)
        } else {
            let ns = delta.partialValue
            let wallDelta = wall.timeIntervalSince(previousWall)
            if !wallDelta.isFinite || abs(wallDelta - Double(ns) / 1e9) > 5 {
                state.clockAnomalies = Self.add(state.clockAnomalies, 1)
            }
            state.elapsedNanoseconds = Self.add(state.elapsedNanoseconds, ns)
        }
        if creditOwner {
            owner?.state.elapsedNanoseconds += state.elapsedNanoseconds - before.elapsedNanoseconds
            owner?.state.clockAnomalies += state.clockAnomalies - before.clockAnomalies
        }
        anchor = now
        wallAnchor = wall
        ownerVerifiedAtAnchor = ownerIsCurrent
    }

    mutating func stop(at now: Int64, wall: Date, playerID: String? = nil) {
        sample(at: now, wall: wall, playerID: playerID)
        anchor = nil
        wallAnchor = nil
    }

    mutating func poke(count: Int64 = 1, playerID: String? = nil) {
        guard active, count > 0 else { return }
        let before = state.taps
        state.taps = Self.add(state.taps, count)
        if isOwner(playerID) {
            owner?.state.taps += state.taps - before
        } else {
            ownerVerifiedAtAnchor = false
        }
    }

    private static func add(_ a: Int64, _ b: Int64) -> Int64 {
        let result = a.addingReportingOverflow(b)
        return result.overflow ? Int64.max : result.partialValue
    }
}
