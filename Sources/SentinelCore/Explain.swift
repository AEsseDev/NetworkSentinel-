import Foundation

public struct ExplainResult {
    public let title: String
    public let body: String
}

public struct ExplainService {
    public init() {}

    public func explain(
        query: String,
        samples: [ProcessRateSample],
        endpoints: [EndpointObservation],
        alerts: [AlertEnvelope],
        contexts: [ProcessIdentity: ProcessContext],
        persistenceHintsProvider: ((ProcessIdentity, ProcessContext?) -> [String])? = nil
    ) -> ExplainResult {
        let lowerQuery = query.lowercased()
        let matchedSamples = samples.filter {
            if let pid = Int(query) {
                return $0.process.pid == pid
            }
            return $0.process.name.lowercased().contains(lowerQuery)
        }

        guard !matchedSamples.isEmpty else {
            return ExplainResult(title: "No matches", body: "No process matched query '\(query)' in selected time range.")
        }

        let grouped = Dictionary(grouping: matchedSamples, by: { $0.process })
        guard let best = grouped.max(by: { $0.value.count < $1.value.count }) else {
            return ExplainResult(title: "No matches", body: "No process matched query '\(query)'.")
        }

        let process = best.key
        let rows = best.value
        let totalOut = rows.reduce(Int64(0), { $0 + $1.deltaBytesOut })
        let totalIn = rows.reduce(Int64(0), { $0 + $1.deltaBytesIn })
        let peakUp = rows.map(\.outBytesPerSecond).max() ?? 0
        let peakTalk = rows.map(\.talkBytesPerSecond).max() ?? 0

        let procEndpoints = Array(Set(endpoints.filter { $0.process == process }.map(\.endpoint))).sorted()
        let procAlerts = alerts.filter { $0.event.process == process }
        let context = contexts[process]
        let persistenceHints = persistenceHintsProvider?(process, context) ?? []

        var lines: [String] = []
        lines.append("Process: \(process.name) (pid \(process.pid))")
        lines.append("Total in/out: \(fmtMB(totalIn)) MB / \(fmtMB(totalOut)) MB")
        lines.append("Peak upload: \(fmtMBps(peakUp)) MB/s")
        lines.append("Peak talk: \(fmtMBps(peakTalk)) MB/s")

        if let bundle = context?.bundleID {
            lines.append("Bundle: \(bundle)")
        }
        if let exec = context?.executablePath {
            lines.append("Executable: \(exec)")
        }
        if let signature = context?.codeSignature {
            lines.append("Signature: \(signature)")
        }
        if let spctl = context?.spctlAssessment {
            lines.append("SPCTL: \(spctl)")
        }

        lines.append("Alerts in range: \(procAlerts.count)")
        for alert in procAlerts.prefix(5) {
            lines.append("- [\(alert.level.rawValue.uppercased())] \(alert.ruleName): \(fmtMBps(alert.event.uploadBps)) MB/s at \(iso(alert.event.timestamp))")
        }

        if procEndpoints.isEmpty {
            lines.append("Endpoints: none")
        } else {
            lines.append("Endpoints:")
            for endpoint in procEndpoints.prefix(8) {
                lines.append("- \(endpoint)")
            }
        }

        if persistenceHints.isEmpty {
            lines.append("Persistence hints: none found in LaunchAgents/LaunchDaemons")
        } else {
            lines.append("Persistence hints:")
            for path in persistenceHints.prefix(8) {
                lines.append("- \(path)")
            }
        }

        return ExplainResult(title: "Explain \(process.name).\(process.pid)", body: lines.joined(separator: "\n"))
    }

    private func fmtMB(_ bytes: Int64) -> String {
        String(format: "%.2f", Double(bytes) / 1_000_000)
    }

    private func fmtMBps(_ bps: Double) -> String {
        String(format: "%.2f", bps / 1_000_000)
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: date)
    }
}
