import XCTest
@testable import ChaiNothing

final class NothingWebsiteTests: XCTestCase {
    func testOfficialRoutes() {
        for page in ["", "privacy", "terms", "support"] {
            let suffix = page.isEmpty ? "" : page + "/"
            XCTAssertEqual(NothingWebsite.url(for: page, preferredLocalizations: ["zh-Hant"]).absoluteString, "https://nothing.chaihome.cc/" + suffix)
            XCTAssertEqual(NothingWebsite.url(for: page, preferredLocalizations: ["en"]).absoluteString, "https://nothing.chaihome.cc/en/" + suffix)
        }
    }
}
