import XCTest
@testable import ChaiNothing

final class CompetitionAPITests: XCTestCase {
    func testRejectsUnsafeOriginsAndInvalidChallenges() throws {
        for address in ["http://example.invalid", "https://user@example.invalid", "https://example.invalid/path", "https://example.invalid?test=1", "https://example.invalid:444"] {
            XCTAssertThrowsError(try CompetitionAPI(origin: URL(string: address)!))
        }
        let nonce = String(repeating: "ab", count: 32)
        let c = CompetitionAPI.Challenge(ok: true, nonce: nonce, expiresMs: 123)
        XCTAssertEqual(try c.bytes(), Data(repeating: 0xab, count: 32))
        XCTAssertThrowsError(try CompetitionAPI.Challenge(ok: true, nonce: "bad", expiresMs: 123).bytes())
    }
}
