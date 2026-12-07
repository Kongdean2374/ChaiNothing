import Foundation

struct PlayState: Codable, Equatable {
    var elapsedNanoseconds: Int64 = 0
    var taps: Int64 = 0
    var clockAnomalies: Int64 = 0
    var seconds: Int64 { elapsedNanoseconds / 1_000_000_000 }
    var isValid: Bool { elapsedNanoseconds >= 0 && taps >= 0 && clockAnomalies >= 0 }
}

struct PlayEngine {
    private(set) var state: PlayState
    private var anchor: Int64?
    private var wallAnchor: Date?
    var active: Bool { anchor != nil }
    init(state: PlayState = PlayState()) { self.state = state }

    mutating func start(at now: Int64, wall: Date) {
        guard !active else { return }
        anchor = now
        wallAnchor = wall
    }

    mutating func sample(at now: Int64, wall: Date) {
        guard let previous = anchor, let previousWall = wallAnchor else { return }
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
        anchor = now
        wallAnchor = wall
    }

    mutating func stop(at now: Int64, wall: Date) {
        sample(at: now, wall: wall)
        anchor = nil
        wallAnchor = nil
    }

    mutating func poke(count: Int64 = 1) {
        guard active, count > 0 else { return }
        state.taps = Self.add(state.taps, count)
    }

    private static func add(_ a: Int64, _ b: Int64) -> Int64 {
        let result = a.addingReportingOverflow(b)
        return result.overflow ? Int64.max : result.partialValue
    }
}
