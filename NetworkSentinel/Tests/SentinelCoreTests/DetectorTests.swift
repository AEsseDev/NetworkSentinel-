import XCTest
@testable import SentinelCore

final class DetectorTests: XCTestCase {
    func testRiskScoreIncreasesForUploadAndUnknownProcess() {
        let detector = Detector()
        let aggregate = ProcessMetrics(
            process: ProcessIdentity(pid: 42, name: "suspiciousd"),
            normalizedIdentity: "suspiciousd|bin|parent",
            totalBytesIn: 1_000,
            totalBytesOut: 25_000_000,
            peakUploadBps: 9_000_000,
            peakTalkBps: 9_500_000,
            avgUploadBps: 4_000_000,
            avgTalkBps: 4_500_000,
            endpoints: ["10.0.0.1:443"]
        )

        let baseline = BaselineModel(store: BaselineStore(updatedAt: Date(), entries: [
            BaselineEntry(processName: "knownproc", seenCount: 10, avgUploadBps: 1000, avgTalkBps: 2000)
        ]))

        let risk = detector.assess(
            aggregate: aggregate,
            context: nil,
            baseline: baseline,
            endpointFrequency: ["10.0.0.1:443": 1],
            activeHour: 2,
            activeWeekday: 5
        )

        XCTAssertGreaterThanOrEqual(risk.score, 50)
        XCTAssertFalse(risk.reasons.isEmpty)
    }
}
