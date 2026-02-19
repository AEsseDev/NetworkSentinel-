import XCTest
@testable import SentinelCore

final class ExplainTests: XCTestCase {
    func testExplainReturnsMatchedProcess() {
        let now = Date()
        let p = ProcessIdentity(pid: 123, name: "nsurlsessiond")
        let samples = [
            ProcessRateSample(timestamp: now, process: p, totalBytesIn: 1000, totalBytesOut: 2000, deltaBytesIn: 1000, deltaBytesOut: 2000, inBytesPerSecond: 100, outBytesPerSecond: 200)
        ]
        let endpoints = [
            EndpointObservation(timestamp: now, process: p, protocolName: "TCP", state: "ESTABLISHED", endpoint: "1.1.1.1:443")
        ]
        let alerts = [
            AlertEnvelope(
                event: AlertEvent(timestamp: now, process: p, uploadBps: 200, thresholdBps: 100, sustainedSeconds: 2),
                ruleID: "r1",
                ruleName: "Upload",
                level: .warn,
                dedupKey: "k"
            )
        ]
        let contexts = [
            p: ProcessContext(process: p, executablePath: "/usr/libexec/nsurlsessiond", bundleID: nil, parentPID: nil, parentProcess: nil, codeSignature: "signed", spctlAssessment: nil, pkgInfo: nil)
        ]

        let service = ExplainService()
        let result = service.explain(
            query: "nsurl",
            samples: samples,
            endpoints: endpoints,
            alerts: alerts,
            contexts: contexts,
            persistenceHintsProvider: { _, _ in ["/Library/LaunchAgents/com.example.test.plist"] }
        )

        XCTAssertTrue(result.title.contains("Explain"))
        XCTAssertTrue(result.body.contains("nsurlsessiond"))
        XCTAssertTrue(result.body.contains("Alerts in range: 1"))
        XCTAssertTrue(result.body.contains("Persistence hints:"))
    }
}
