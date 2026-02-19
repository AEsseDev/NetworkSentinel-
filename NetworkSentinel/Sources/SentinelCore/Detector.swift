import Foundation

public struct BaselineModel {
    private let entriesByKey: [String: BaselineEntry]
    private let entriesByName: [String: BaselineEntry]

    public init(store: BaselineStore?) {
        var keyed: [String: BaselineEntry] = [:]
        var byName: [String: BaselineEntry] = [:]
        store?.entries.forEach {
            keyed[Self.key(for: $0.processName, weekday: $0.weekday, hour: $0.hour)] = $0
            byName[$0.processName] = $0
        }
        entriesByKey = keyed
        entriesByName = byName
    }

    public func entry(for processName: String) -> BaselineEntry? {
        entriesByName[processName]
    }

    public func entry(for processName: String, weekday: Int, hour: Int) -> BaselineEntry? {
        entriesByKey[Self.key(for: processName, weekday: weekday, hour: hour)] ?? entriesByName[processName]
    }

    public func isKnown(_ processName: String) -> Bool {
        entriesByName[processName] != nil
    }

    private static func key(for processName: String, weekday: Int, hour: Int) -> String {
        "\(processName)|\(weekday)|\(hour)"
    }
}

public struct RiskAssessment {
    public let score: Int
    public let reasons: [String]
    public let confidence: Double
}

public struct Detector {
    public init() {}

    public func assess(
        aggregate: ProcessMetrics,
        context: ProcessContext?,
        baseline: BaselineModel,
        endpointFrequency: [String: Int],
        activeHour: Int,
        activeWeekday: Int
    ) -> RiskAssessment {
        var score = 0
        var reasons: [String] = []
        var confidence = 0.3

        let ratio = Double(aggregate.totalBytesOut) / max(1.0, Double(aggregate.totalBytesIn))
        if ratio >= 3.0 && aggregate.totalBytesOut > 10_000_000 {
            score += 25
            reasons.append(String(format: "High upload ratio: %.2f (out=%.2fMB in=%.2fMB)", ratio, Double(aggregate.totalBytesOut) / 1_000_000, Double(aggregate.totalBytesIn) / 1_000_000))
            confidence += 0.1
        }

        if aggregate.peakUploadBps > 8_000_000 {
            score += 20
            reasons.append(String(format: "Sustained high upload: peak %.2f MB/s", aggregate.peakUploadBps / 1_000_000))
            confidence += 0.1
        }

        if !baseline.isKnown(aggregate.process.name) {
            score += 15
            reasons.append("New process not seen in baseline")
            confidence += 0.05
        }

        if let b = baseline.entry(for: aggregate.process.name, weekday: activeWeekday, hour: activeHour), b.seenCount >= 5 {
            let baselineUpload = max(1.0, b.ewmaUploadBps)
            let deviation = aggregate.avgUploadBps / baselineUpload
            if deviation >= 2.5 && aggregate.avgUploadBps > 300_000 {
                score += 15
                reasons.append(String(format: "Upload deviation %.2fx vs baseline EWMA %.2f MB/s", deviation, baselineUpload / 1_000_000))
                confidence += 0.15
            }
        }

        let rareCount = aggregate.endpoints.filter { endpointFrequency[$0, default: 0] <= 2 }.count
        if rareCount > 0 {
            score += min(20, rareCount * 5)
            reasons.append("Rare endpoint usage: \(rareCount) endpoint(s)")
            confidence += 0.05
        }

        if activeHour < 6 || activeHour > 23 {
            score += 10
            reasons.append("Unusual activity hour")
            confidence += 0.05
        }

        if let signature = context?.codeSignature,
           signature.contains("unsigned") || signature.contains("unreadable") {
            score += 20
            reasons.append("Unsigned or unreadable signature")
            confidence += 0.1
        }

        if let spctl = context?.spctlAssessment?.lowercased(), spctl.contains("rejected") {
            score += 15
            reasons.append("spctl rejected execution (\(spctl))")
            confidence += 0.1
        }

        return RiskAssessment(score: min(score, 100), reasons: reasons, confidence: min(1.0, confidence))
    }

    public func buildUpdatedBaseline(from samples: [ProcessRateSample]) -> BaselineStore {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: samples, by: { sample in
            let weekday = calendar.component(.weekday, from: sample.timestamp)
            let hour = calendar.component(.hour, from: sample.timestamp)
            return "\(sample.process.name)|\(weekday)|\(hour)"
        })
        let entries: [BaselineEntry] = grouped.compactMap { key, values in
            guard !values.isEmpty else { return nil }
            let parts = key.split(separator: "|")
            guard parts.count == 3 else { return nil }
            let name = String(parts[0])
            let weekday = Int(parts[1]) ?? -1
            let hour = Int(parts[2]) ?? -1
            let count = values.count
            let avgUpload = values.reduce(0.0, { $0 + $1.outBytesPerSecond }) / Double(max(1, count))
            let avgTalk = values.reduce(0.0, { $0 + $1.talkBytesPerSecond }) / Double(max(1, count))
            let ordered = values.sorted(by: { $0.timestamp < $1.timestamp })
            let ewmaAlpha = 0.3
            var ewmaUpload = ordered.first?.outBytesPerSecond ?? avgUpload
            var ewmaTalk = ordered.first?.talkBytesPerSecond ?? avgTalk
            for sample in ordered.dropFirst() {
                ewmaUpload = (ewmaAlpha * sample.outBytesPerSecond) + ((1 - ewmaAlpha) * ewmaUpload)
                ewmaTalk = (ewmaAlpha * sample.talkBytesPerSecond) + ((1 - ewmaAlpha) * ewmaTalk)
            }
            return BaselineEntry(
                processName: name,
                weekday: weekday,
                hour: hour,
                seenCount: count,
                avgUploadBps: avgUpload,
                avgTalkBps: avgTalk,
                ewmaUploadBps: ewmaUpload,
                ewmaTalkBps: ewmaTalk
            )
        }.sorted(by: { $0.processName < $1.processName })

        return BaselineStore(updatedAt: Date(), entries: entries)
    }
}

public struct ProcessMetrics {
    public let process: ProcessIdentity
    public let normalizedIdentity: String
    public let totalBytesIn: Int64
    public let totalBytesOut: Int64
    public let peakUploadBps: Double
    public let peakTalkBps: Double
    public let avgUploadBps: Double
    public let avgTalkBps: Double
    public let endpoints: [String]
}
