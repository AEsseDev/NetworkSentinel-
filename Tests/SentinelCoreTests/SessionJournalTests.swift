import XCTest
@testable import SentinelCore

final class SessionJournalTests: XCTestCase {
    func testRecoverDanglingSessionMarksRecovered() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sentinel-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let storage = Storage(paths: AppPaths(home: tmp))
        try storage.prepare()

        let sessionID = try storage.startSession(kind: .watch)
        try storage.heartbeatSession(sessionID: sessionID, kind: .watch, sampleCount: 3)

        let recovered = try storage.recoverDanglingSessions(staleAfter: 0)
        XCTAssertTrue(recovered.contains(sessionID))

        let events = try loadEvents(from: storage.paths.sessionJournalFile)
        XCTAssertTrue(events.contains { $0.sessionID == sessionID && $0.action == .recoveredIncomplete })
    }

    func testEndedSessionIsNotRecovered() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sentinel-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let storage = Storage(paths: AppPaths(home: tmp))
        try storage.prepare()

        let sessionID = try storage.startSession(kind: .capture)
        try storage.endSession(sessionID: sessionID, kind: .capture, status: .completed, note: nil)

        let recovered = try storage.recoverDanglingSessions(staleAfter: 0)
        XCTAssertFalse(recovered.contains(sessionID))
    }

    private func loadEvents(from url: URL) throws -> [SessionJournalEvent] {
        let data = try Data(contentsOf: url)
        let text = String(data: data, encoding: .utf8) ?? ""
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return text
            .split(separator: "\n")
            .compactMap { try? decoder.decode(SessionJournalEvent.self, from: Data($0.utf8)) }
    }
}
