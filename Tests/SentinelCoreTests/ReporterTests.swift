import XCTest
@testable import SentinelCore

final class ReporterTests: XCTestCase {
    func testReporterBuildsTopTalkers() {
        let now = Date()
        let process = ProcessIdentity(pid: 1, name: "procA")

        let samples = [
            ProcessRateSample(
                timestamp: now,
                process: process,
                totalBytesIn: 1000,
                totalBytesOut: 2000,
                deltaBytesIn: 1000,
                deltaBytesOut: 2000,
                inBytesPerSecond: 100,
                outBytesPerSecond: 200
            )
        ]

        let endpoints = [
            EndpointObservation(timestamp: now, process: process, protocolName: "TCP", state: "ESTABLISHED", endpoint: "1.1.1.1:443")
        ]

        let contexts = [process: ProcessContext(
            process: process,
            executablePath: "/bin/procA",
            bundleID: "com.example.procA",
            parentPID: 0,
            parentProcess: nil,
            codeSignature: "signed",
            spctlAssessment: nil,
            pkgInfo: nil
        )]

        let reporter = Reporter()
        let report = reporter.makeReport(from: samples, endpoints: endpoints, contexts: contexts, baseline: nil, now: now)

        XCTAssertEqual(report.sampleCount, 1)
        XCTAssertEqual(report.topTalkers.first?.process.name, "procA")
        XCTAssertEqual(report.endpointSummary["1.1.1.1:443"], 1)
    }

    func testMarkdownContainsHumanFriendlySections() {
        let now = Date()
        let process = ProcessIdentity(pid: 42, name: "syncd")
        let samples = [
            ProcessRateSample(
                timestamp: now,
                process: process,
                totalBytesIn: 10_000,
                totalBytesOut: 20_000,
                deltaBytesIn: 10_000,
                deltaBytesOut: 20_000,
                inBytesPerSecond: 5_000,
                outBytesPerSecond: 10_000
            )
        ]
        let reporter = Reporter()
        let report = reporter.makeReport(from: samples, endpoints: [], contexts: [:], baseline: nil, now: now)
        let markdown = reporter.renderMarkdown(report)

        XCTAssertTrue(markdown.contains("## Простыми словами"))
        XCTAssertTrue(markdown.contains("### Что не так"))
        XCTAssertTrue(markdown.contains("### Как починить"))
    }
}
