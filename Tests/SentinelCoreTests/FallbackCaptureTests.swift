import XCTest
@testable import SentinelCore

private struct FailingNettopCollector: NetworkCollecting {
    let process: ProcessIdentity

    func collectNettopSnapshot(at timestamp: Date) throws -> [NettopSample] {
        throw SentinelError.commandFailure("forced nettop failure")
    }

    func collectEndpointSnapshot(at timestamp: Date) throws -> [EndpointObservation] {
        [
            EndpointObservation(
                timestamp: timestamp,
                process: process,
                protocolName: "TCP",
                state: "ESTABLISHED",
                endpoint: "1.1.1.1:443",
                quality: .full
            )
        ]
    }
}

final class FallbackCaptureTests: XCTestCase {
    func testCaptureUsesFallbackWhenNettopFails() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sentinel-fallback-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let process = ProcessIdentity(pid: ProcessInfo.processInfo.processIdentifier.intValue, name: "fallbackd")
        let collector = FailingNettopCollector(process: process)
        let storage = Storage(paths: AppPaths(home: tmp))
        let runtime = SentinelRuntime(collector: collector, storage: storage)

        let result = try runtime.capture(duration: 1.0, interval: 0.2)
        XCTAssertGreaterThan(result.report.sampleCount, 0)
        XCTAssertGreaterThan(result.report.qualitySummary[DataQuality.limitedPermissions.rawValue] ?? 0, 0)
    }
}

private extension Int32 {
    var intValue: Int { Int(self) }
}
