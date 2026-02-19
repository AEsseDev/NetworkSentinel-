import Foundation
import SentinelCore

struct CLI {
    static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {
            printHelp()
            return
        }

        let runtime = SentinelRuntime()

        switch command {
        case "capture":
            let durationText = try parseValue("--duration", in: args, defaultValue: "10m")
            let duration = try DurationParser.parse(durationText)
            let result = try runtime.capture(duration: duration)
            print("Capture finished")
            print("Samples: \(result.report.sampleCount)")
            print("Report JSON: \(result.reportJSON.path)")
            print("Report MD: \(result.reportMarkdown.path)")

        case "report":
            let durationText = try parseValue("--last", in: args, defaultValue: "10m")
            let duration = try DurationParser.parse(durationText)
            let result = try runtime.report(last: duration)
            print("Report generated")
            print("Samples: \(result.report.sampleCount)")
            print("Report JSON: \(result.reportJSON.path)")
            print("Report MD: \(result.reportMarkdown.path)")

        case "watch":
            let watchDurationText = optionalValue("--duration", in: args)
            let watchDuration = try watchDurationText.map { try DurationParser.parse($0) }

            let profileText = parseValueNoThrow("--profile", in: args, defaultValue: "balanced")
            let profile = parseProfile(profileText)

            let notify = args.contains("--notify") ? true : (args.contains("--no-notify") ? false : nil)

            let thresholdText = optionalValue("--upload-threshold-mbps", in: args)
            let sustainText = optionalValue("--sustain-seconds", in: args)

            var threshold: Double?
            var sustain: Int?
            if let thresholdText {
                guard let parsed = Double(thresholdText), parsed > 0 else {
                    throw SentinelError.parseFailure("--upload-threshold-mbps must be > 0")
                }
                threshold = parsed
            }
            if let sustainText {
                guard let parsed = Int(sustainText), parsed > 0 else {
                    throw SentinelError.parseFailure("--sustain-seconds must be > 0")
                }
                sustain = parsed
            }

            if (threshold == nil) != (sustain == nil) {
                throw SentinelError.parseFailure("set both --upload-threshold-mbps and --sustain-seconds together")
            }

            print("Watch mode started. profile=\(profile.rawValue)")
            try runtime.watch(
                config: WatchConfig(
                    uploadThresholdMBps: threshold,
                    sustainedSeconds: sustain,
                    duration: watchDuration,
                    profile: profile,
                    notificationsEnabled: notify
                )
            )

        case "explain":
            guard args.count >= 2 else {
                throw SentinelError.parseFailure("usage: sentinel explain <pid|process> [--last 10m]")
            }
            let query = args[1]
            let durationText = try parseValue("--last", in: args, defaultValue: "10m")
            let duration = try DurationParser.parse(durationText)
            let explained = try runtime.explain(query: query, last: duration)
            print("# \(explained.title)")
            print(explained.body)

        case "case":
            guard args.count >= 2, args[1] == "export" else {
                throw SentinelError.parseFailure("usage: sentinel case export --last 10m")
            }
            let durationText = try parseValue("--last", in: args, defaultValue: "10m")
            let duration = try DurationParser.parse(durationText)
            let archive = try runtime.caseExport(last: duration)
            print("Case bundle created")
            print("Archive: \(archive.path)")

        case "live":
            let durationText = try parseValue("--duration", in: args, defaultValue: "30s")
            let duration = try DurationParser.parse(durationText)
            let refreshText = parseValueNoThrow("--refresh", in: args, defaultValue: "1")
            guard let refresh = Double(refreshText), refresh > 0 else {
                throw SentinelError.parseFailure("--refresh must be > 0")
            }
            let process = optionalValue("--process", in: args)
            try runtime.live(config: LiveConfig(duration: duration, refreshSeconds: refresh, processFilter: process))

        case "help", "--help", "-h":
            printHelp()

        default:
            print("Unknown command: \(command)")
            printHelp()
            throw SentinelError.parseFailure("unknown command")
        }
    }

    private static func parseProfile(_ raw: String) -> WatchProfile {
        WatchProfile(rawValue: raw.lowercased()) ?? .balanced
    }

    private static func parseValue(_ flag: String, in args: [String], defaultValue: String) throws -> String {
        if let value = optionalValue(flag, in: args) {
            return value
        }
        return defaultValue
    }

    private static func parseValueNoThrow(_ flag: String, in args: [String], defaultValue: String) -> String {
        optionalValue(flag, in: args) ?? defaultValue
    }

    private static func optionalValue(_ flag: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else {
            return nil
        }
        return args[index + 1]
    }

    private static func printHelp() {
        print(
            """
            macOS Network Sentinel

            Usage:
              sentinel capture --duration 10m
              sentinel report --last 10m
              sentinel watch [--profile gaming|balanced|investigation] [--notify]
              sentinel watch --upload-threshold-mbps 5 --sustain-seconds 3
              sentinel explain <pid|process> [--last 10m]
              sentinel case export --last 10m
              sentinel live [--duration 30s] [--refresh 1] [--process codex]

            Notes:
              - watch supports optional --duration (for smoke runs).
              - rules are persisted in ~/Library/Application Support/NetworkSentinel/data/watch-rules.json
              - no process termination is performed by default.
            """
        )
    }
}

do {
    try CLI.run()
} catch {
    fputs("error: \(error)\n", stderr)
    exit(1)
}
