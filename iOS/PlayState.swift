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
    let gameCenter: [String: PlayState]

    init(guest: PlayState = PlayState(), owner: OwnerPlay? = nil, gameCenter: [String: PlayState] = [:]) {
        self.guest = guest
        self.owner = owner
        self.gameCenter = gameCenter
    }

    private enum CodingKeys: String, CodingKey { case owner, gameCenter }

    init(from decoder: Decoder) throws {
        guest = try PlayState(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        owner = try container.decodeIfPresent(OwnerPlay.self, forKey: .owner)
        gameCenter = try container.decodeIfPresent([String: PlayState].self, forKey: .gameCenter) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        try guest.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(owner, forKey: .owner)
        if !gameCenter.isEmpty { try container.encode(gameCenter, forKey: .gameCenter) }
    }

    var isValid: Bool {
        guard guest.isValid, gameCenter.allSatisfy({ id, state in
            Self.validGameCenterID(id) && state.isValid &&
                state.elapsedNanoseconds <= guest.elapsedNanoseconds && state.taps <= guest.taps &&
                state.clockAnomalies == 0
        }) else { return false }
        guard let owner else { return true }
        return CompetitionCheckpoint.validPlayer(owner.playerID) && owner.state.isValid &&
            owner.state.elapsedNanoseconds <= guest.elapsedNanoseconds &&
            owner.state.taps <= guest.taps && owner.state.clockAnomalies <= guest.clockAnomalies
    }

    static func validGameCenterID(_ id: String) -> Bool {
        (1...512).contains(id.utf8.count)
    }
}

struct PlayEngine {
    private(set) var state: PlayState
    private(set) var owner: OwnerPlay?
    private(set) var gameCenter: [String: PlayState]
    private var gameCenterPlayerAtAnchor: String?
    private var ownerVerifiedAtAnchor = false
    private var anchor: Int64?
    private var wallAnchor: Date?
    var active: Bool { anchor != nil }
    var save: PlaySave { PlaySave(guest: state, owner: owner, gameCenter: gameCenter) }

    init(save: PlaySave = PlaySave()) {
        state = save.guest
        owner = save.owner
        gameCenter = save.gameCenter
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

    mutating func start(at now: Int64, wall: Date, playerID: String? = nil, gameCenterID: String? = nil) {
        guard !active else { return }
        anchor = now
        wallAnchor = wall
        ownerVerifiedAtAnchor = isOwner(playerID)
        gameCenterPlayerAtAnchor = gameCenterID
    }

    @discardableResult
    mutating func sample(at now: Int64, wall: Date, playerID: String? = nil, gameCenterID: String? = nil) -> Bool {
        guard let previous = anchor, let previousWall = wallAnchor else { return false }
        let ownerIsCurrent = isOwner(playerID)
        let creditOwner = ownerVerifiedAtAnchor && ownerIsCurrent
        let before = state
        let delta = now.subtractingReportingOverflow(previous)
        let wallDelta = wall.timeIntervalSince(previousWall)
        let valid = !delta.overflow && delta.partialValue >= 0 && wallDelta.isFinite &&
            abs(wallDelta - Double(delta.partialValue) / 1e9) <= 5
        if valid {
            state.elapsedNanoseconds = Self.add(state.elapsedNanoseconds, delta.partialValue)
        } else {
            state.clockAnomalies = Self.add(state.clockAnomalies, 1)
        }
        if creditOwner {
            owner?.state.elapsedNanoseconds += state.elapsedNanoseconds - before.elapsedNanoseconds
            owner?.state.clockAnomalies += state.clockAnomalies - before.clockAnomalies
        }
        let credited = state.elapsedNanoseconds - before.elapsedNanoseconds
        if let id = gameCenterID, id == gameCenterPlayerAtAnchor, credited > 0 {
            gameCenter[id, default: PlayState()].elapsedNanoseconds += credited
        }
        anchor = now
        wallAnchor = wall
        ownerVerifiedAtAnchor = ownerIsCurrent
        gameCenterPlayerAtAnchor = gameCenterID
        return valid
    }

    mutating func stop(at now: Int64, wall: Date, playerID: String? = nil, gameCenterID: String? = nil) {
        sample(at: now, wall: wall, playerID: playerID, gameCenterID: gameCenterID)
        anchor = nil
        wallAnchor = nil
        gameCenterPlayerAtAnchor = nil
    }

    mutating func poke(count: Int64 = 1, playerID: String? = nil, gameCenterID: String? = nil) {
        guard active, count > 0 else { return }
        let before = state.taps
        state.taps = Self.add(state.taps, count)
        if isOwner(playerID) {
            owner?.state.taps += state.taps - before
        } else {
            ownerVerifiedAtAnchor = false
        }
        let credited = state.taps - before
        if let id = gameCenterID, credited > 0 {
            gameCenter[id, default: PlayState()].taps += credited
        }
    }

    private static func add(_ a: Int64, _ b: Int64) -> Int64 {
        let result = a.addingReportingOverflow(b)
        return result.overflow ? Int64.max : result.partialValue
    }
}
