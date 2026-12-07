import XCTest
@testable import ChaiNothing

final class GameCenterIdentityProofTests: XCTestCase {
    func testProofEncodingMatchesServerContract() throws {
        let proof = try GameCenterIdentityProof(teamPlayerId: "synthetic", timestamp: 1_700_000_000_000,
            publicKeyURL: URL(string: "https://static.gc.apple.com/fixture.cer")!,
            salt: Data([1, 2]), signature: Data([3, 4]))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(proof)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(["teamPlayerId", "timestamp", "publicKeyURL", "salt", "signature"]))
        XCTAssertEqual(object["teamPlayerId"] as? String, "synthetic")
        XCTAssertEqual(object["timestamp"] as? Int64, 1_700_000_000_000)
        XCTAssertEqual(object["salt"] as? String, "AQI=")
        XCTAssertEqual(object["signature"] as? String, "AwQ=")
    }
    func testProofRejectsUntrustedURLAndInvalidInputs() {
        for address in ["http://static.gc.apple.com/key", "https://static.gc.apple.com.evil.example/key",
                        "https://user@static.gc.apple.com/key", "https://static.gc.apple.com/key?x=1",
                        "https://static.gc.apple.com:8443/key"] {
            XCTAssertThrowsError(try GameCenterIdentityProof(teamPlayerId: "fixture", timestamp: 1,
                publicKeyURL: URL(string: address)!, salt: Data([1]), signature: Data([1])))
        }
        XCTAssertThrowsError(try GameCenterIdentityProof(teamPlayerId: "", timestamp: 1,
            publicKeyURL: URL(string: "https://static.gc.apple.com/key")!, salt: Data([1]), signature: Data([1])))
    }
}
