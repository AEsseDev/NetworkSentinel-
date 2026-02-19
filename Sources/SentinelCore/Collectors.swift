import Foundation

public protocol NetworkCollecting {
    func collectNettopSnapshot(at timestamp: Date) throws -> [NettopSample]
    func collectEndpointSnapshot(at timestamp: Date) throws -> [EndpointObservation]
}

public struct Collector: NetworkCollecting {
    public init() {}

    public func collectNettopSnapshot(at timestamp: Date = Date()) throws -> [NettopSample] {
        let result = try Shell.run("/usr/bin/nettop", args: ["-P", "-x", "-L", "1", "-n"], timeout: 10)
        guard result.status == 0 else {
            throw SentinelError.commandFailure("nettop returned status \(result.status): \(result.stderr)")
        }

        return Collector.parseNettopCSV(result.stdout, timestamp: timestamp)
    }

    public func collectEndpointSnapshot(at timestamp: Date = Date()) throws -> [EndpointObservation] {
        let result = try Shell.run("/usr/sbin/lsof", args: ["-nP", "-i"], timeout: 10)
        guard result.status == 0 else {
            throw SentinelError.commandFailure("lsof returned status \(result.status): \(result.stderr)")
        }

        return Collector.parseLsofOutput(result.stdout, timestamp: timestamp)
    }

    public static func parseNettopCSV(_ text: String, timestamp: Date) -> [NettopSample] {
        var samples: [NettopSample] = []

        for line in text.split(separator: "\n") {
            let row = String(line)
            if row.hasPrefix("time,") || row.isEmpty {
                continue
            }

            let cols = row.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count >= 6 else { continue }
            let processField = String(cols[1])
            guard let process = parseProcessField(processField) else { continue }

            let bytesIn = Int64(cols[4]) ?? 0
            let bytesOut = Int64(cols[5]) ?? 0
            samples.append(NettopSample(timestamp: timestamp, process: process, bytesIn: bytesIn, bytesOut: bytesOut, quality: .full))
        }

        return samples
    }

    public static func parseLsofOutput(_ text: String, timestamp: Date) -> [EndpointObservation] {
        let lines = text.split(separator: "\n")
        guard !lines.isEmpty else { return [] }

        var observations: [EndpointObservation] = []
        for raw in lines.dropFirst() {
            let line = String(raw)
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 9 else { continue }

            let command = parts[0]
            guard let pid = Int(parts[1]) else { continue }
            let nameField = parts.suffix(from: 8).joined(separator: " ")

            let proto = parts.count > 7 ? parts[7] : "?"
            let endpoint = extractEndpoint(fromNameField: nameField)
            let state = extractState(fromNameField: nameField)

            observations.append(
                EndpointObservation(
                    timestamp: timestamp,
                    process: ProcessIdentity(pid: pid, name: command),
                    protocolName: proto,
                    state: state,
                    endpoint: endpoint,
                    quality: .full
                )
            )
        }

        return observations
    }

    private static func parseProcessField(_ field: String) -> ProcessIdentity? {
        let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let idx = trimmed.lastIndex(of: ".") {
            let name = String(trimmed[..<idx])
            let pidPart = String(trimmed[trimmed.index(after: idx)...])
            if let pid = Int(pidPart) {
                return ProcessIdentity(pid: pid, name: name)
            }
        }

        return nil
    }

    private static func extractEndpoint(fromNameField field: String) -> String {
        if let arrowRange = field.range(of: "->") {
            let tail = field[arrowRange.upperBound...]
            let endpoint = tail.split(separator: " ").first.map(String.init) ?? "unknown"
            return endpoint
        }

        if let listenRange = field.range(of: ":") {
            return String(field[listenRange.lowerBound...]).trimmingCharacters(in: .whitespaces)
        }

        return field.trimmingCharacters(in: .whitespaces)
    }

    private static func extractState(fromNameField field: String) -> String? {
        guard let open = field.lastIndex(of: "("),
              let close = field.lastIndex(of: ")"),
              open < close
        else {
            return nil
        }

        return String(field[field.index(after: open)..<close])
    }
}
