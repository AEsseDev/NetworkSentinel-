import Foundation
import CryptoKit

public struct AppPaths {
    public let root: URL
    public let dataDir: URL
    public let reportDir: URL
    public let caseDir: URL
    public let logDir: URL
    public let eventLog: URL
    public let alertLog: URL
    public let baselineFile: URL
    public let rulesFile: URL
    public let sessionJournalFile: URL
    public let healthLog: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        root = home.appendingPathComponent("Library/Application Support/NetworkSentinel", isDirectory: true)
        dataDir = root.appendingPathComponent("data", isDirectory: true)
        reportDir = root.appendingPathComponent("reports", isDirectory: true)
        caseDir = root.appendingPathComponent("cases", isDirectory: true)
        logDir = home.appendingPathComponent("Library/Logs/NetworkSentinel", isDirectory: true)
        eventLog = dataDir.appendingPathComponent("events.jsonl")
        alertLog = logDir.appendingPathComponent("alerts.log")
        baselineFile = dataDir.appendingPathComponent("baseline.json")
        rulesFile = dataDir.appendingPathComponent("watch-rules.json")
        sessionJournalFile = dataDir.appendingPathComponent("sessions.jsonl")
        healthLog = logDir.appendingPathComponent("health.jsonl")
    }
}

public final class Storage {
    private let fm = FileManager.default
    private let encoder: JSONEncoder
    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
    }

    public func prepare() throws {
        try ensure(paths.root)
        try ensure(paths.dataDir)
        try ensure(paths.reportDir)
        try ensure(paths.caseDir)
        try ensure(paths.logDir)
    }

    public func rotateIfNeeded(file: URL, maxSizeBytes: Int64 = 4 * 1024 * 1024, keep: Int = 3) throws {
        guard fm.fileExists(atPath: file.path) else { return }
        let attrs = try fm.attributesOfItem(atPath: file.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size >= maxSizeBytes else { return }

        for i in stride(from: keep, through: 1, by: -1) {
            let src = URL(fileURLWithPath: "\(file.path).\(i)")
            let dst = URL(fileURLWithPath: "\(file.path).\(i + 1)")
            if fm.fileExists(atPath: src.path) {
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.moveItem(at: src, to: dst)
            }
        }

        let first = URL(fileURLWithPath: "\(file.path).1")
        if fm.fileExists(atPath: first.path) {
            try fm.removeItem(at: first)
        }
        try fm.moveItem(at: file, to: first)
    }

    public func appendJSONLine<T: Encodable>(_ value: T, to file: URL, durable: Bool = false) throws {
        try rotateIfNeeded(file: file)
        let data = try encoder.encode(value)

        if !fm.fileExists(atPath: file.path) {
            fm.createFile(atPath: file.path, contents: nil)
        }

        guard let handle = FileHandle(forWritingAtPath: file.path) else {
            throw SentinelError.ioFailure("cannot open \(file.path) for writing")
        }

        defer { try? handle.close() }
        try handle.seekToEnd()
        handle.write(data)
        handle.write(Data("\n".utf8))
        if durable {
            try handle.synchronize()
        }
    }

    public func appendTextLine(_ line: String, to file: URL) throws {
        try rotateIfNeeded(file: file)
        if !fm.fileExists(atPath: file.path) {
            fm.createFile(atPath: file.path, contents: nil)
        }
        guard let handle = FileHandle(forWritingAtPath: file.path) else {
            throw SentinelError.ioFailure("cannot open \(file.path) for writing")
        }
        defer { try? handle.close() }
        try handle.seekToEnd()
        handle.write(Data((line + "\n").utf8))
    }

    public func saveReport(_ report: Report, markdown: String) throws -> (json: URL, markdown: URL) {
        let iso = ISO8601DateFormatter()
        let stamp = iso.string(from: report.generatedAt)
            .replacingOccurrences(of: ":", with: "-")

        let jsonURL = paths.reportDir.appendingPathComponent("report-\(stamp).json")
        let mdURL = paths.reportDir.appendingPathComponent("report-\(stamp).md")

        let data = try encoder.encode(report)
        try data.write(to: jsonURL)
        try Data(markdown.utf8).write(to: mdURL)

        return (jsonURL, mdURL)
    }

    public func loadEvents(since: Date) throws -> (samples: [ProcessRateSample], endpoints: [EndpointObservation]) {
        guard fm.fileExists(atPath: paths.eventLog.path) else {
            return ([], [])
        }

        let data = try Data(contentsOf: paths.eventLog)
        guard let text = String(data: data, encoding: .utf8) else {
            return ([], [])
        }

        var samples: [ProcessRateSample] = []
        var endpoints: [EndpointObservation] = []

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for line in text.split(separator: "\n") {
            guard !line.isEmpty else { continue }
            if let wrapped = try? decoder.decode(AnyEvent.self, from: Data(line.utf8)) {
                if wrapped.kind == .sample, let sample = wrapped.sample, sample.timestamp >= since {
                    samples.append(sample)
                }
                if wrapped.kind == .endpoint, let endpoint = wrapped.endpoint, endpoint.timestamp >= since {
                    endpoints.append(endpoint)
                }
            }
        }

        return (samples, endpoints)
    }

    public func loadBaseline() -> BaselineStore? {
        guard fm.fileExists(atPath: paths.baselineFile.path) else { return nil }
        guard let data = try? Data(contentsOf: paths.baselineFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(BaselineStore.self, from: data)
    }

    public func saveBaseline(_ baseline: BaselineStore) throws {
        let data = try encoder.encode(baseline)
        try data.write(to: paths.baselineFile)
    }

    public func loadRulesConfig() -> WatchRulesConfig? {
        guard fm.fileExists(atPath: paths.rulesFile.path) else { return nil }
        guard let data = try? Data(contentsOf: paths.rulesFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WatchRulesConfig.self, from: data)
    }

    public func saveRulesConfig(_ config: WatchRulesConfig) throws {
        let data = try encoder.encode(config)
        try data.write(to: paths.rulesFile)
    }

    public func loadAlertEnvelopes(since: Date) throws -> [AlertEnvelope] {
        guard fm.fileExists(atPath: paths.alertLog.path) else { return [] }
        let data = try Data(contentsOf: paths.alertLog)
        guard let text = String(data: data, encoding: .utf8) else { return [] }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var out: [AlertEnvelope] = []

        for line in text.split(separator: "\n") {
            guard !line.isEmpty else { continue }
            if let envelope = try? decoder.decode(AlertEnvelope.self, from: Data(line.utf8)),
               envelope.event.timestamp >= since {
                out.append(envelope)
                continue
            }
            // Backward compatibility with older plain AlertEvent lines.
            if let event = try? decoder.decode(AlertEvent.self, from: Data(line.utf8)),
               event.timestamp >= since {
                out.append(
                    AlertEnvelope(
                        event: event,
                        ruleID: "legacy",
                        ruleName: "Legacy upload threshold",
                        level: .warn,
                        dedupKey: "\(event.process.key)-legacy"
                    )
                )
            }
        }

        return out
    }

    public func appendHealthSummary(_ summary: RuntimeHealthSummary) throws {
        try appendJSONLine(summary, to: paths.healthLog)
    }

    public func writeJSONFile<T: Encodable>(_ value: T, to file: URL) throws {
        let data = try encoder.encode(value)
        try data.write(to: file)
    }

    public func sha256(for file: URL) -> String? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    public func recoverDanglingSessions(staleAfter: TimeInterval = 20) throws -> [String] {
        let states = try loadSessionStates()
        let now = Date()
        var recovered: [String] = []

        for (_, state) in states {
            guard !state.ended else { continue }
            if now.timeIntervalSince(state.lastSeen) < staleAfter {
                continue
            }
            let event = SessionJournalEvent(
                timestamp: now,
                sessionID: state.sessionID,
                kind: state.kind,
                action: .recoveredIncomplete,
                pid: ProcessInfo.processInfo.processIdentifier,
                sampleCount: nil,
                note: "Recovered after stale session detection"
            )
            try appendJSONLine(event, to: paths.sessionJournalFile, durable: true)
            recovered.append(state.sessionID)
        }

        return recovered
    }

    public func startSession(kind: SessionKind) throws -> String {
        let sessionID = UUID().uuidString
        let event = SessionJournalEvent(
            timestamp: Date(),
            sessionID: sessionID,
            kind: kind,
            action: .start,
            pid: ProcessInfo.processInfo.processIdentifier,
            sampleCount: nil,
            note: nil
        )
        try appendJSONLine(event, to: paths.sessionJournalFile, durable: true)
        return sessionID
    }

    public func heartbeatSession(sessionID: String, kind: SessionKind, sampleCount: Int?) throws {
        let event = SessionJournalEvent(
            timestamp: Date(),
            sessionID: sessionID,
            kind: kind,
            action: .heartbeat,
            pid: ProcessInfo.processInfo.processIdentifier,
            sampleCount: sampleCount,
            note: nil
        )
        try appendJSONLine(event, to: paths.sessionJournalFile, durable: true)
    }

    public func endSession(sessionID: String, kind: SessionKind, status: SessionEndStatus, note: String?) throws {
        let event = SessionJournalEvent(
            timestamp: Date(),
            sessionID: sessionID,
            kind: kind,
            action: .end,
            pid: ProcessInfo.processInfo.processIdentifier,
            sampleCount: nil,
            note: status.rawValue + (note.map { " \($0)" } ?? "")
        )
        try appendJSONLine(event, to: paths.sessionJournalFile, durable: true)
    }

    private func loadSessionStates() throws -> [String: SessionState] {
        guard fm.fileExists(atPath: paths.sessionJournalFile.path) else { return [:] }
        let data = try Data(contentsOf: paths.sessionJournalFile)
        guard let text = String(data: data, encoding: .utf8) else { return [:] }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var states: [String: SessionState] = [:]

        for line in text.split(separator: "\n") {
            guard !line.isEmpty else { continue }
            guard let event = try? decoder.decode(SessionJournalEvent.self, from: Data(line.utf8)) else {
                continue
            }
            var state = states[event.sessionID] ?? SessionState(
                sessionID: event.sessionID,
                kind: event.kind,
                lastSeen: event.timestamp,
                ended: false
            )
            state.lastSeen = max(state.lastSeen, event.timestamp)
            if event.action == .end || event.action == .recoveredIncomplete {
                state.ended = true
            }
            states[event.sessionID] = state
        }

        return states
    }

    private func ensure(_ url: URL) throws {
        if !fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

public enum SessionKind: String, Codable {
    case capture
    case watch
}

public enum SessionJournalAction: String, Codable {
    case start
    case heartbeat
    case end
    case recoveredIncomplete
}

public enum SessionEndStatus: String, Codable {
    case completed
    case failed
}

public struct SessionJournalEvent: Codable {
    public let timestamp: Date
    public let sessionID: String
    public let kind: SessionKind
    public let action: SessionJournalAction
    public let pid: Int32
    public let sampleCount: Int?
    public let note: String?
}

private struct SessionState {
    let sessionID: String
    let kind: SessionKind
    var lastSeen: Date
    var ended: Bool
}

public struct AnyEvent: Codable {
    public enum Kind: String, Codable {
        case sample
        case endpoint
    }

    public let kind: Kind
    public let schemaVersion: Int
    public let sample: ProcessRateSample?
    public let endpoint: EndpointObservation?

    public static func sample(_ sample: ProcessRateSample) -> AnyEvent {
        AnyEvent(kind: .sample, schemaVersion: 1, sample: sample, endpoint: nil)
    }

    public static func endpoint(_ endpoint: EndpointObservation) -> AnyEvent {
        AnyEvent(kind: .endpoint, schemaVersion: 1, sample: nil, endpoint: endpoint)
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case schemaVersion
        case sample
        case endpoint
    }

    public init(kind: Kind, schemaVersion: Int = 1, sample: ProcessRateSample?, endpoint: EndpointObservation?) {
        self.kind = kind
        self.schemaVersion = schemaVersion
        self.sample = sample
        self.endpoint = endpoint
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        sample = try c.decodeIfPresent(ProcessRateSample.self, forKey: .sample)
        endpoint = try c.decodeIfPresent(EndpointObservation.self, forKey: .endpoint)
    }
}
