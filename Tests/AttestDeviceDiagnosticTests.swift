import XCTest
@testable import ChaiNothing

final class AttestDeviceDiagnosticTests: XCTestCase {
    func testBoundedCBORReadsTextAndBytes() throws {
        let value = try AttestDiagnosticCBOR.decode(Data([0xa2,0x61,0x61,0x42,1,2,0x61,0x62,0x61,0x78]))
        XCTAssertEqual(value.field("a")?.bytes, Data([1,2]))
        XCTAssertEqual(value.field("b")?.text, "x")
        XCTAssertNil(value.field("unknown"))
    }
    func testMalformedAndDuplicateInput() throws {
        let malformed: [[UInt8]] = [[0xa1,0x61,0x61], [0x9f,0x01,0xff], [0x01,0x02], [0x5a,0xff,0xff,0xff,0xff]]
        for bytes in malformed {
            XCTAssertThrowsError(try AttestDiagnosticCBOR.decode(Data(bytes)))
        }
        let duplicate = try AttestDiagnosticCBOR.decode(Data([0xa2,0x61,0x61,0x01,0x61,0x61,0x02]))
        XCTAssertNil(duplicate.field("a"))
    }
}
