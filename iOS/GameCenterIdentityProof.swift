import Foundation
import GameKit

// Only invoked from an explicit competitive opt-in flow. Does not initialize
// Game Center authentication, store the proof, log identifiers, or make a
// request to our backend. The unsigned gamePlayerID is deliberately omitted.
struct GameCenterIdentityProof: Encodable, Sendable {
    let teamPlayerId: String
    let timestamp: UInt64
    let publicKeyURL: String
    let salt: String
    let signature: String

    enum Failure: Error { case invalidProof, notAuthenticated, playerChanged }

    init(teamPlayerId: String, timestamp: UInt64, publicKeyURL: URL,
         salt: Data, signature: Data) throws {
        guard !teamPlayerId.isEmpty, teamPlayerId.utf8.count <= 256,
              timestamp > 0, timestamp <= 9_007_199_254_740_991,
              let url = URLComponents(url: publicKeyURL, resolvingAgainstBaseURL: false),
              url.scheme == "https", url.host == "static.gc.apple.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.query == nil, url.fragment == nil,
              publicKeyURL.absoluteString.utf8.count <= 2048,
              !salt.isEmpty, salt.count <= 256,
              !signature.isEmpty, signature.count <= 1024 else { throw Failure.invalidProof }
        self.teamPlayerId = teamPlayerId
        self.timestamp = timestamp
        self.publicKeyURL = publicKeyURL.absoluteString
        self.salt = salt.base64EncodedString()
        self.signature = signature.base64EncodedString()
    }

    @MainActor
    static var currentPlayerID: String? {
        let player = GKLocalPlayer.local
        return player.isAuthenticated ? player.teamPlayerID : nil
    }

    @MainActor
    static func isCurrentPlayer(_ id: String) -> Bool {
        currentPlayerID == id
    }

    @MainActor
    static func fetchForCompetition() async throws -> Self {
        let player = GKLocalPlayer.local
        guard player.isAuthenticated else { throw Failure.notAuthenticated }
        let id = player.teamPlayerID
        let (url, signature, salt, timestamp) = try await player.fetchItemsForIdentityVerificationSignature()
        guard player.isAuthenticated, player.teamPlayerID == id else { throw Failure.playerChanged }
        return try Self(teamPlayerId: id, timestamp: timestamp, publicKeyURL: url,
                        salt: salt, signature: signature)
    }
}
