import XCTest
@testable import ChaiNothing

final class AppLanguageTests: XCTestCase {
    func testLanguageSelectionUsesLanguageNotRegion() {
        for identifier in ["zh-Hant", "zh-TW", "zh-Hant-TW", "zh-Hans", "zh_HK"] {
            XCTAssertTrue(AppLanguage.isChinese([identifier]))
        }
        XCTAssertFalse(AppLanguage.isChinese(["en-TW", "zh-Hant"]))
        XCTAssertFalse(AppLanguage.isChinese(["en"]))
        XCTAssertTrue(AppLanguage.isChinese([]))
    }

    func testBothNativeLanguageResourcesArePackaged() throws {
        for (language, expected) in [("zh-Hant", "你浪費的時間"), ("en", "Time wasted")] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            XCTAssertEqual(bundle.localizedString(forKey: "Time wasted", value: nil, table: nil), expected)
        }
    }
}
