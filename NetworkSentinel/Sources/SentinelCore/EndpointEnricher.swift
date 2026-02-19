import Foundation

public struct EndpointEnricher {
    public init() {}

    public func enrich(endpoints: [String], maxCount: Int = 6) -> [String: String] {
        let unique = Array(Set(endpoints)).prefix(maxCount)
        var result: [String: String] = [:]

        for endpoint in unique {
            guard let host = extractHost(from: endpoint) else { continue }
            guard host.first?.isNumber == true else { continue }
            guard let whois = try? Shell.run("/usr/bin/whois", args: [host], timeout: 5), whois.status == 0 else { continue }
            let summary = parseWhoisSummary(whois.stdout)
            if !summary.isEmpty {
                result[endpoint] = summary
            }
        }

        return result
    }

    private func extractHost(from endpoint: String) -> String? {
        let clean = endpoint
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
        if let idx = clean.lastIndex(of: ":") {
            return String(clean[..<idx])
        }
        return clean.isEmpty ? nil : clean
    }

    private func parseWhoisSummary(_ text: String) -> String {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let origin = lines.first(where: { $0.lowercased().hasPrefix("origin") || $0.lowercased().hasPrefix("originas") })
        let org = lines.first(where: { $0.lowercased().hasPrefix("org-name") || $0.lowercased().hasPrefix("orgname") || $0.lowercased().hasPrefix("descr") || $0.lowercased().hasPrefix("as-name") })
        let country = lines.first(where: { $0.lowercased().hasPrefix("country") })

        let parts = [origin, org, country].compactMap { $0 }
        return parts.joined(separator: " | ")
    }
}
