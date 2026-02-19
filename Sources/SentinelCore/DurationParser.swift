import Foundation

public enum DurationParser {
    public static func parse(_ input: String) throws -> TimeInterval {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            throw SentinelError.invalidDuration("duration is empty")
        }

        let pattern = "^([0-9]+(?:\\.[0-9]+)?)([smhd])$"
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(location: 0, length: trimmed.utf16.count)
        guard let match = regex.firstMatch(in: trimmed, range: range),
              let numberRange = Range(match.range(at: 1), in: trimmed),
              let unitRange = Range(match.range(at: 2), in: trimmed),
              let value = Double(trimmed[numberRange])
        else {
            throw SentinelError.invalidDuration("invalid format: \(input). Use forms like 30s, 10m, 1h")
        }

        let unit = trimmed[unitRange]
        let multiplier: Double
        switch unit {
        case "s": multiplier = 1
        case "m": multiplier = 60
        case "h": multiplier = 3600
        case "d": multiplier = 86_400
        default:
            throw SentinelError.invalidDuration("unsupported duration unit: \(unit)")
        }

        return value * multiplier
    }
}

public enum SentinelError: Error, CustomStringConvertible {
    case commandFailure(String)
    case invalidDuration(String)
    case parseFailure(String)
    case ioFailure(String)

    public var description: String {
        switch self {
        case .commandFailure(let text): return "Command failure: \(text)"
        case .invalidDuration(let text): return "Invalid duration: \(text)"
        case .parseFailure(let text): return "Parse failure: \(text)"
        case .ioFailure(let text): return "I/O failure: \(text)"
        }
    }
}
