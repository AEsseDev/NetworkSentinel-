import XCTest
@testable import SentinelCore

final class DurationParserTests: XCTestCase {
    func testParsesValidDurations() throws {
        XCTAssertEqual(try DurationParser.parse("30s"), 30, accuracy: 0.001)
        XCTAssertEqual(try DurationParser.parse("10m"), 600, accuracy: 0.001)
        XCTAssertEqual(try DurationParser.parse("1.5h"), 5400, accuracy: 0.001)
    }

    func testRejectsInvalidDuration() {
        XCTAssertThrowsError(try DurationParser.parse("10"))
        XCTAssertThrowsError(try DurationParser.parse("abc"))
    }
}
