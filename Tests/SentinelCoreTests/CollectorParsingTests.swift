import XCTest
@testable import SentinelCore

final class CollectorParsingTests: XCTestCase {
    func testParseNettopCSV() {
        let sample = """
        time,,interface,state,bytes_in,bytes_out
        14:29:16.365390,nsurlsessiond.9653,,,185466,80093906
        14:29:16.365391,RiotClientServices.9611,,,6329,3231
        """

        let out = Collector.parseNettopCSV(sample, timestamp: Date())
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].process.name, "nsurlsessiond")
        XCTAssertEqual(out[0].process.pid, 9653)
        XCTAssertEqual(out[0].bytesOut, 80_093_906)
    }

    func testParseLsofOutput() {
        let sample = """
        COMMAND     PID USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
        LeagueCli  5060 test   15u  IPv4 0x0      0t0  TCP 192.168.0.115:56921->104.16.56.40:443 (ESTABLISHED)
        """

        let out = Collector.parseLsofOutput(sample, timestamp: Date())
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].process.name, "LeagueCli")
        XCTAssertEqual(out[0].process.pid, 5060)
        XCTAssertEqual(out[0].endpoint, "104.16.56.40:443")
        XCTAssertEqual(out[0].state, "ESTABLISHED")
    }
}
