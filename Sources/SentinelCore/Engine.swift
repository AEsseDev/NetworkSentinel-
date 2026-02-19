import Foundation

public final class RateTracker {
    private var previous: [ProcessIdentity: NettopSample] = [:]

    public init() {}

    public func buildRateSamples(from snapshot: [NettopSample]) -> [ProcessRateSample] {
        var output: [ProcessRateSample] = []

        for sample in snapshot {
            if let old = previous[sample.process] {
                let dt = max(0.001, sample.timestamp.timeIntervalSince(old.timestamp))
                let dIn = max(0, sample.bytesIn - old.bytesIn)
                let dOut = max(0, sample.bytesOut - old.bytesOut)

                output.append(
                    ProcessRateSample(
                        timestamp: sample.timestamp,
                        process: sample.process,
                        totalBytesIn: sample.bytesIn,
                        totalBytesOut: sample.bytesOut,
                        deltaBytesIn: dIn,
                        deltaBytesOut: dOut,
                        inBytesPerSecond: Double(dIn) / dt,
                        outBytesPerSecond: Double(dOut) / dt,
                        quality: sample.quality
                    )
                )
            }
            previous[sample.process] = sample
        }

        return output
    }
}

public struct WatchConfig {
    public let uploadThresholdMBps: Double?
    public let sustainedSeconds: Int?
    public let duration: TimeInterval?
    public let profile: WatchProfile
    public let notificationsEnabled: Bool?

    public init(
        uploadThresholdMBps: Double? = nil,
        sustainedSeconds: Int? = nil,
        duration: TimeInterval? = nil,
        profile: WatchProfile = .balanced,
        notificationsEnabled: Bool? = nil
    ) {
        self.uploadThresholdMBps = uploadThresholdMBps
        self.sustainedSeconds = sustainedSeconds
        self.duration = duration
        self.profile = profile
        self.notificationsEnabled = notificationsEnabled
    }
}

public struct LiveConfig {
    public let duration: TimeInterval
    public let refreshSeconds: TimeInterval
    public let processFilter: String?

    public init(duration: TimeInterval = 30, refreshSeconds: TimeInterval = 1, processFilter: String? = nil) {
        self.duration = duration
        self.refreshSeconds = refreshSeconds
        self.processFilter = processFilter
    }
}

public final class SentinelRuntime {
    private let collector: any NetworkCollecting
    private let enricher: ProcessEnricher
    private let reporter: Reporter
    private let detector: Detector
    private let storage: Storage
    private let explainService: ExplainService
    private let persistenceScanner: PersistenceScanner
    private let ruleEvaluator: RuleEvaluator
    private let endpointEnricher: EndpointEnricher

    public init(
        collector: any NetworkCollecting = Collector(),
        enricher: ProcessEnricher = ProcessEnricher(),
        reporter: Reporter = Reporter(),
        detector: Detector = Detector(),
        storage: Storage = Storage(),
        explainService: ExplainService = ExplainService(),
        persistenceScanner: PersistenceScanner = PersistenceScanner(),
        ruleEvaluator: RuleEvaluator = RuleEvaluator(),
        endpointEnricher: EndpointEnricher = EndpointEnricher()
    ) {
        self.collector = collector
        self.enricher = enricher
        self.reporter = reporter
        self.detector = detector
        self.storage = storage
        self.explainService = explainService
        self.persistenceScanner = persistenceScanner
        self.ruleEvaluator = ruleEvaluator
        self.endpointEnricher = endpointEnricher
    }

    public func capture(duration: TimeInterval, interval: TimeInterval = 1.0) throws -> (report: Report, reportJSON: URL, reportMarkdown: URL) {
        try storage.prepare()
        _ = try storage.recoverDanglingSessions()
        let sessionID = try storage.startSession(kind: .capture)
        var sessionStatus: SessionEndStatus = .completed
        defer { try? storage.endSession(sessionID: sessionID, kind: .capture, status: sessionStatus, note: nil) }

        let start = Date()
        let end = start.addingTimeInterval(duration)

        let tracker = RateTracker()
        var samples: [ProcessRateSample] = []
        var endpoints: [EndpointObservation] = []
        var collectorErrors = 0
        var fallbackSamples = 0
        var droppedSamples = 0
        var collectorLatencyMsTotal = 0.0
        var collectorCalls = 0

        var nextEndpointScan = start

        do {
            while Date() < end {
                let now = Date()
                let loopStarted = Date()
                let collectStarted = Date()
                let net = try collectNettopSnapshotResilient(at: now)
                if net.usedFallback { collectorErrors += 1 }
                fallbackSamples += net.usedFallback ? net.snapshot.count : 0
                droppedSamples += net.snapshot.isEmpty ? 1 : 0
                let snapshot = net.snapshot
                var rates = tracker.buildRateSamples(from: snapshot)
                let budget = samplingBudget()
                if rates.count > budget {
                    rates = Array(rates.sorted(by: { $0.talkBytesPerSecond > $1.talkBytesPerSecond }).prefix(budget))
                    droppedSamples += (snapshot.count - budget)
                }
                collectorCalls += 1
                collectorLatencyMsTotal += Date().timeIntervalSince(collectStarted) * 1000.0
                samples.append(contentsOf: rates)
                try rates.forEach { try storage.appendJSONLine(AnyEvent.sample($0), to: storage.paths.eventLog) }
                try storage.heartbeatSession(sessionID: sessionID, kind: .capture, sampleCount: samples.count)

                if now >= nextEndpointScan {
                    let ep = try collectEndpointSnapshotResilient(at: now)
                    if ep.usedFallback { collectorErrors += 1 }
                    let endpointRows = Array(ep.rows.prefix(endpointBudget()))
                    endpoints.append(contentsOf: endpointRows)
                    try endpointRows.forEach { try storage.appendJSONLine(AnyEvent.endpoint($0), to: storage.paths.eventLog) }
                    nextEndpointScan = now.addingTimeInterval(max(3, interval * 3))
                }

                let elapsed = Date().timeIntervalSince(loopStarted)
                let sleepFor = max(0, interval - elapsed)
                Thread.sleep(forTimeInterval: sleepFor)
            }

            let contexts = buildContexts(from: samples.map(\.process))
            let persistence = buildPersistenceHints(for: contexts)
            let baseline = storage.loadBaseline()
            let enrichment = maybeEnrichEndpoints(from: endpoints)
            let report = reporter.makeReport(from: samples, endpoints: endpoints, contexts: contexts, persistenceHintsByProcess: persistence, endpointEnrichment: enrichment, baseline: baseline)
            let markdown = reporter.renderMarkdown(report)
            let files = try storage.saveReport(report, markdown: markdown)

            if !samples.isEmpty {
                let updatedBaseline = detector.buildUpdatedBaseline(from: samples)
                try storage.saveBaseline(updatedBaseline)
            }
            try storage.appendHealthSummary(
                RuntimeHealthSummary(
                    timestamp: Date(),
                    operation: "capture",
                    sessionID: sessionID,
                    collectorErrors: collectorErrors,
                    fallbackSamples: fallbackSamples,
                    droppedSamples: droppedSamples,
                    avgCollectorLatencyMs: collectorCalls > 0 ? (collectorLatencyMsTotal / Double(collectorCalls)) : 0
                )
            )

            return (report, files.json, files.markdown)
        } catch {
            sessionStatus = .failed
            try? storage.appendHealthSummary(
                RuntimeHealthSummary(
                    timestamp: Date(),
                    operation: "capture",
                    sessionID: sessionID,
                    collectorErrors: collectorErrors + 1,
                    fallbackSamples: fallbackSamples,
                    droppedSamples: droppedSamples,
                    avgCollectorLatencyMs: collectorCalls > 0 ? (collectorLatencyMsTotal / Double(collectorCalls)) : 0
                )
            )
            throw error
        }
    }

    public func report(last duration: TimeInterval) throws -> (report: Report, reportJSON: URL, reportMarkdown: URL) {
        try storage.prepare()
        _ = try storage.recoverDanglingSessions()
        let since = Date().addingTimeInterval(-duration)

        let loaded = try storage.loadEvents(since: since)
        let contexts = buildContexts(from: loaded.samples.map(\.process))
        let persistence = buildPersistenceHints(for: contexts)
        let baseline = storage.loadBaseline()
        let enrichment = maybeEnrichEndpoints(from: loaded.endpoints)

        let report = reporter.makeReport(from: loaded.samples, endpoints: loaded.endpoints, contexts: contexts, persistenceHintsByProcess: persistence, endpointEnrichment: enrichment, baseline: baseline)
        let markdown = reporter.renderMarkdown(report)
        let files = try storage.saveReport(report, markdown: markdown)

        return (report, files.json, files.markdown)
    }

    public func explain(query: String, last duration: TimeInterval) throws -> ExplainResult {
        try storage.prepare()
        _ = try storage.recoverDanglingSessions()
        let since = Date().addingTimeInterval(-duration)
        let loaded = try storage.loadEvents(since: since)
        let alerts = try storage.loadAlertEnvelopes(since: since)
        let contexts = buildContexts(from: loaded.samples.map(\.process))

        return explainService.explain(
            query: query,
            samples: loaded.samples,
            endpoints: loaded.endpoints,
            alerts: alerts,
            contexts: contexts,
            persistenceHintsProvider: { [self] process, context in
                self.persistenceScanner.scan(process: process, context: context)
            }
        )
    }

    public func caseExport(last duration: TimeInterval) throws -> URL {
        try storage.prepare()
        _ = try storage.recoverDanglingSessions()

        let reportResult = try report(last: duration)
        let since = Date().addingTimeInterval(-duration)
        let loaded = try storage.loadEvents(since: since)
        let alerts = try storage.loadAlertEnvelopes(since: since)

        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let caseFolder = storage.paths.caseDir.appendingPathComponent("case-\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: caseFolder, withIntermediateDirectories: true)

        let reportJSONDst = caseFolder.appendingPathComponent("report.json")
        let reportMDDst = caseFolder.appendingPathComponent("report.md")
        try FileManager.default.copyItem(at: reportResult.reportJSON, to: reportJSONDst)
        try FileManager.default.copyItem(at: reportResult.reportMarkdown, to: reportMDDst)

        try storage.writeJSONFile(loaded.samples, to: caseFolder.appendingPathComponent("samples.json"))
        try storage.writeJSONFile(loaded.endpoints, to: caseFolder.appendingPathComponent("endpoints.json"))
        try storage.writeJSONFile(alerts, to: caseFolder.appendingPathComponent("alerts.json"))

        let sessionDst = caseFolder.appendingPathComponent("sessions.jsonl")
        if FileManager.default.fileExists(atPath: storage.paths.sessionJournalFile.path) {
            try? FileManager.default.copyItem(at: storage.paths.sessionJournalFile, to: sessionDst)
        }
        let healthDst = caseFolder.appendingPathComponent("health.jsonl")
        if FileManager.default.fileExists(atPath: storage.paths.healthLog.path) {
            try? FileManager.default.copyItem(at: storage.paths.healthLog, to: healthDst)
        }

        var hashes: [CaseFileHash] = []
        for file in (try FileManager.default.contentsOfDirectory(at: caseFolder, includingPropertiesForKeys: nil)).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if let digest = storage.sha256(for: file) {
                hashes.append(CaseFileHash(file: file.lastPathComponent, sha256: digest))
            }
        }
        let manifest = CaseManifest(generatedAt: Date(), rangeSeconds: Int(duration), files: hashes)
        try storage.writeJSONFile(manifest, to: caseFolder.appendingPathComponent("manifest.json"))

        let archive = storage.paths.caseDir.appendingPathComponent("case-\(stamp).tar.gz")
        let result = try Shell.run("/usr/bin/tar", args: ["-czf", archive.path, "-C", storage.paths.caseDir.path, caseFolder.lastPathComponent], timeout: 30)
        guard result.status == 0 else {
            throw SentinelError.commandFailure("tar failed: \(result.stderr)")
        }

        return archive
    }

    public func watch(config: WatchConfig = WatchConfig()) throws {
        try storage.prepare()
        _ = try storage.recoverDanglingSessions()
        let sessionID = try storage.startSession(kind: .watch)
        var sessionStatus: SessionEndStatus = .completed
        defer { try? storage.endSession(sessionID: sessionID, kind: .watch, status: sessionStatus, note: nil) }

        let rulesConfig = try resolveRulesConfig(for: config)

        let tracker = RateTracker()
        var sustained: [String: Int] = [:]
        var lastAlertAt: [String: Date] = [:]
        var collectorErrors = 0
        var fallbackSamples = 0
        var droppedSamples = 0
        var collectorLatencyMsTotal = 0.0
        var collectorCalls = 0

        let startedAt = Date()

        do {
            while true {
                let now = Date()
                let loopStarted = Date()
                let collectStarted = Date()
                let net = try collectNettopSnapshotResilient(at: now)
                if net.usedFallback { collectorErrors += 1 }
                fallbackSamples += net.usedFallback ? net.snapshot.count : 0
                droppedSamples += net.snapshot.isEmpty ? 1 : 0
                let snapshot = net.snapshot
                var rates = tracker.buildRateSamples(from: snapshot)
                let budget = samplingBudget()
                if rates.count > budget {
                    rates = Array(rates.sorted(by: { $0.talkBytesPerSecond > $1.talkBytesPerSecond }).prefix(budget))
                    droppedSamples += (snapshot.count - budget)
                }
                collectorCalls += 1
                collectorLatencyMsTotal += Date().timeIntervalSince(collectStarted) * 1000.0
                try storage.heartbeatSession(sessionID: sessionID, kind: .watch, sampleCount: rates.count)

            for sample in rates {
                let matchingRules = ruleEvaluator.orderedMatchingRules(for: sample.process.name, from: rulesConfig.rules)
                for rule in matchingRules {
                    let key = "\(sample.process.key)::\(rule.id)"
                    let thresholdBps = rule.uploadThresholdMBps * 1_000_000

                    if sample.outBytesPerSecond >= thresholdBps {
                        sustained[key, default: 0] += 1
                    } else {
                        sustained[key] = 0
                    }

                    let count = sustained[key, default: 0]
                    if count < rule.sustainSeconds {
                        continue
                    }

                    if rule.level == .allow {
                        sustained[key] = 0
                        if rule.overrideLowerPriority {
                            break
                        }
                        continue
                    }

                    if isSuppressed(processName: sample.process.name, date: now, windows: rulesConfig.suppressionWindows) {
                        sustained[key] = 0
                        continue
                    }

                    if let last = lastAlertAt[key], now.timeIntervalSince(last) < Double(rule.cooldownSeconds) {
                        sustained[key] = 0
                        continue
                    }

                    let alert = AlertEvent(
                        timestamp: now,
                        process: sample.process,
                        uploadBps: sample.outBytesPerSecond,
                        thresholdBps: thresholdBps,
                        sustainedSeconds: count
                    )
                    let envelope = AlertEnvelope(
                        event: alert,
                        ruleID: rule.id,
                        ruleName: rule.name,
                        level: rule.level,
                        dedupKey: key
                    )

                    try storage.appendJSONLine(envelope, to: storage.paths.alertLog)
                    print("[ALERT][\(rule.level.rawValue.uppercased())] \(iso(now)) process=\(sample.process.name).\(sample.process.pid) upload=\(String(format: "%.2f", sample.outBytesPerSecond / 1_000_000)) MB/s rule=\(rule.id)")

                    if rulesConfig.notificationsEnabled {
                        sendNotification(title: "Network Sentinel Alert", body: "\(sample.process.name) upload \(String(format: "%.2f", sample.outBytesPerSecond / 1_000_000)) MB/s (\(rule.level.rawValue))")
                    }

                    lastAlertAt[key] = now
                    sustained[key] = 0

                    if rule.overrideLowerPriority {
                        break
                    }
                }
            }

                if let maxDuration = config.duration, Date().timeIntervalSince(startedAt) >= maxDuration {
                    try storage.appendHealthSummary(
                        RuntimeHealthSummary(
                            timestamp: Date(),
                            operation: "watch",
                            sessionID: sessionID,
                            collectorErrors: collectorErrors,
                            fallbackSamples: fallbackSamples,
                            droppedSamples: droppedSamples,
                            avgCollectorLatencyMs: collectorCalls > 0 ? (collectorLatencyMsTotal / Double(collectorCalls)) : 0
                        )
                    )
                    return
                }

                let elapsed = Date().timeIntervalSince(loopStarted)
                Thread.sleep(forTimeInterval: max(0, 1.0 - elapsed))
            }
        } catch {
            sessionStatus = .failed
            try? storage.appendHealthSummary(
                RuntimeHealthSummary(
                    timestamp: Date(),
                    operation: "watch",
                    sessionID: sessionID,
                    collectorErrors: collectorErrors + 1,
                    fallbackSamples: fallbackSamples,
                    droppedSamples: droppedSamples,
                    avgCollectorLatencyMs: collectorCalls > 0 ? (collectorLatencyMsTotal / Double(collectorCalls)) : 0
                )
            )
            throw error
        }
    }

    public func live(config: LiveConfig = LiveConfig()) throws {
        try storage.prepare()
        _ = try storage.recoverDanglingSessions()

        let tracker = RateTracker()
        let startedAt = Date()
        let endAt = startedAt.addingTimeInterval(config.duration)

        while Date() < endAt {
            let tickStart = Date()
            let now = Date()
            let net = try collectNettopSnapshotResilient(at: now)
            var rates = tracker.buildRateSamples(from: net.snapshot)
            if let filter = config.processFilter?.lowercased(), !filter.isEmpty {
                rates = rates.filter { $0.process.name.lowercased().contains(filter) || "\($0.process.pid)" == filter }
            }
            let topTalkers = rates.sorted(by: { $0.talkBytesPerSecond > $1.talkBytesPerSecond }).prefix(8)
            let topUploaders = rates.sorted(by: { $0.outBytesPerSecond > $1.outBytesPerSecond }).prefix(8)
            let alerts = try storage.loadAlertEnvelopes(since: startedAt).suffix(5)

            var endpointSection: [String] = []
            if let filter = config.processFilter, !filter.isEmpty {
                let endpoints = try collectEndpointSnapshotResilient(at: now).rows.filter {
                    $0.process.name.lowercased().contains(filter.lowercased()) || "\($0.process.pid)" == filter
                }
                endpointSection = endpoints.prefix(8).map { "\($0.process.name).\($0.process.pid) -> \($0.endpoint)" }
            }

            print("\u{001B}[2J\u{001B}[H", terminator: "")
            print("Network Sentinel Live")
            print("Time: \(iso(now))  window: \(Int(Date().timeIntervalSince(startedAt)))s/\(Int(config.duration))s")
            print("Data quality tick: \(net.usedFallback ? "limitedPermissions(fallback)" : "full")")
            print("")
            print("Top Talkers (MB/s)")
            for row in topTalkers {
                print(String(format: "- %@.%d talk=%.3f up=%.3f", row.process.name, row.process.pid, row.talkBytesPerSecond / 1_000_000, row.outBytesPerSecond / 1_000_000))
            }
            print("")
            print("Top Uploaders (MB/s)")
            for row in topUploaders {
                print(String(format: "- %@.%d up=%.3f", row.process.name, row.process.pid, row.outBytesPerSecond / 1_000_000))
            }
            print("")
            print("Active Alerts")
            if alerts.isEmpty {
                print("- none")
            } else {
                for alert in alerts {
                    print(String(format: "- [%@] %@.%d up=%.3f MB/s rule=%@", alert.level.rawValue.uppercased(), alert.event.process.name, alert.event.process.pid, alert.event.uploadBps / 1_000_000, alert.ruleID))
                }
            }
            if !endpointSection.isEmpty {
                print("")
                print("Drill-down Endpoints")
                for line in endpointSection {
                    print("- \(line)")
                }
            }

            let elapsed = Date().timeIntervalSince(tickStart)
            Thread.sleep(forTimeInterval: max(0, config.refreshSeconds - elapsed))
        }
    }

    private func resolveRulesConfig(for config: WatchConfig) throws -> WatchRulesConfig {
        var base = storage.loadRulesConfig() ?? WatchRulesConfig.defaults(profile: config.profile)

        if storage.loadRulesConfig() == nil {
            try storage.saveRulesConfig(base)
        }

        if let threshold = config.uploadThresholdMBps, let sustain = config.sustainedSeconds {
            let overrideRule = WatchRule(
                id: "cli-override",
                name: "CLI override threshold",
                enabled: true,
                level: .warn,
                priority: 999,
                overrideLowerPriority: true,
                uploadThresholdMBps: threshold,
                sustainSeconds: sustain,
                cooldownSeconds: 10,
                processNameContains: nil
            )
            base = WatchRulesConfig(
                schemaVersion: base.schemaVersion,
                updatedAt: Date(),
                profile: base.profile,
                notificationsEnabled: config.notificationsEnabled ?? base.notificationsEnabled,
                rules: [overrideRule],
                suppressionWindows: base.suppressionWindows
            )
            return base
        }

        if let notify = config.notificationsEnabled {
            base = WatchRulesConfig(
                schemaVersion: base.schemaVersion,
                updatedAt: Date(),
                profile: base.profile,
                notificationsEnabled: notify,
                rules: base.rules,
                suppressionWindows: base.suppressionWindows
            )
        }

        return base
    }

    private func isSuppressed(processName: String, date: Date, windows: [SuppressionWindow]) -> Bool {
        windows.contains { $0.matches(date: date, processName: processName) }
    }

    private func collectNettopSnapshotResilient(at timestamp: Date) throws -> (snapshot: [NettopSample], usedFallback: Bool) {
        if ProcessInfo.processInfo.environment["SENTINEL_FORCE_NETTOP_FAILURE"] == "1" {
            let endpoints = try collectEndpointSnapshotResilient(at: timestamp).rows
            let uniqueProcesses = Set(endpoints.map(\.process))
            let synthetic = uniqueProcesses.map {
                NettopSample(timestamp: timestamp, process: $0, bytesIn: 0, bytesOut: 0, quality: .limitedPermissions)
            }
            return (synthetic, true)
        }

        if let snapshot = try? collector.collectNettopSnapshot(at: timestamp), !snapshot.isEmpty {
            return (snapshot, false)
        }

        // Fallback path when nettop is unavailable/empty: create partial process rows from lsof.
        let endpoints = try collectEndpointSnapshotResilient(at: timestamp).rows
        let uniqueProcesses = Set(endpoints.map(\.process))
        let synthetic = uniqueProcesses.map {
            NettopSample(timestamp: timestamp, process: $0, bytesIn: 0, bytesOut: 0, quality: .limitedPermissions)
        }
        return (synthetic, true)
    }

    private func collectEndpointSnapshotResilient(at timestamp: Date) throws -> (rows: [EndpointObservation], usedFallback: Bool) {
        if let rows = try? collector.collectEndpointSnapshot(at: timestamp) {
            return (rows, false)
        }
        return ([], true)
    }

    private func samplingBudget() -> Int {
        if let value = ProcessInfo.processInfo.environment["SENTINEL_MAX_PROCESSES_PER_TICK"], let intVal = Int(value), intVal > 0 {
            return intVal
        }
        return 500
    }

    private func endpointBudget() -> Int {
        if let value = ProcessInfo.processInfo.environment["SENTINEL_MAX_ENDPOINTS_PER_SCAN"], let intVal = Int(value), intVal > 0 {
            return intVal
        }
        return 1200
    }

    private func sendNotification(title: String, body: String) {
        let escapedTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
        let escapedBody = body.replacingOccurrences(of: "\"", with: "\\\"")
        _ = try? Shell.run("/usr/bin/osascript", args: ["-e", "display notification \"\(escapedBody)\" with title \"\(escapedTitle)\""], timeout: 3)
    }

    private func buildContexts(from processes: [ProcessIdentity]) -> [ProcessIdentity: ProcessContext] {
        var result: [ProcessIdentity: ProcessContext] = [:]
        for process in Set(processes) {
            result[process] = enricher.context(for: process)
        }
        return result
    }

    private func buildPersistenceHints(for contexts: [ProcessIdentity: ProcessContext]) -> [ProcessIdentity: [String]] {
        var out: [ProcessIdentity: [String]] = [:]
        for (process, context) in contexts {
            let hits = persistenceScanner.scan(process: process, context: context)
            if !hits.isEmpty {
                out[process] = hits
            }
        }
        return out
    }

    private func maybeEnrichEndpoints(from endpoints: [EndpointObservation]) -> [String: String] {
        guard ProcessInfo.processInfo.environment["SENTINEL_ENABLE_ENDPOINT_ENRICHMENT"] == "1" else {
            return [:]
        }
        let top = Dictionary(grouping: endpoints, by: { $0.endpoint })
            .sorted(by: { $0.value.count > $1.value.count })
            .prefix(6)
            .map { $0.key }
        return endpointEnricher.enrich(endpoints: top, maxCount: 6)
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: date)
    }
}
