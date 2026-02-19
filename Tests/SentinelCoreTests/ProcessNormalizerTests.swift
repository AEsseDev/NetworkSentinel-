import XCTest
@testable import SentinelCore

final class ProcessNormalizerTests: XCTestCase {
    func testNormalizedIdentityUsesNameExecParent() {
        let process = ProcessIdentity(pid: 42, name: "Agent")
        let context = ProcessContext(
            process: process,
            executablePath: "/usr/local/bin/agentd",
            bundleID: nil,
            parentPID: 1,
            parentProcess: "/sbin/launchd",
            codeSignature: nil,
            spctlAssessment: nil,
            pkgInfo: nil
        )

        let normalizer = ProcessNormalizer()
        let identity = normalizer.normalizedIdentity(process: process, context: context)
        XCTAssertEqual(identity, "agent|agentd|launchd")
    }
}
