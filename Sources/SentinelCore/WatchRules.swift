import Foundation

public enum RuleLevel: String, Codable {
    case allow
    case warn
    case critical
}

public enum WatchProfile: String, Codable {
    case gaming
    case balanced
    case investigation
}

public struct SuppressionWindow: Codable {
    public let name: String
    public let enabled: Bool
    public let weekdays: [Int]? // 1...7 (Sun...Sat)
    public let startHour: Int // 0...23
    public let endHour: Int // 0...23
    public let processNameContains: [String]?

    public init(name: String, enabled: Bool, weekdays: [Int]?, startHour: Int, endHour: Int, processNameContains: [String]?) {
        self.name = name
        self.enabled = enabled
        self.weekdays = weekdays
        self.startHour = startHour
        self.endHour = endHour
        self.processNameContains = processNameContains
    }

    public func matches(date: Date, processName: String, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let hour = calendar.component(.hour, from: date)
        let weekday = calendar.component(.weekday, from: date)

        if let weekdays, !weekdays.contains(weekday) {
            return false
        }

        if startHour <= endHour {
            guard hour >= startHour && hour <= endHour else { return false }
        } else {
            // Overnight window, e.g. 23..5.
            guard hour >= startHour || hour <= endHour else { return false }
        }

        guard let needles = processNameContains, !needles.isEmpty else {
            return true
        }

        let lower = processName.lowercased()
        return needles.contains { lower.contains($0.lowercased()) }
    }
}

public struct WatchRule: Codable {
    public let id: String
    public let name: String
    public let enabled: Bool
    public let level: RuleLevel
    public let priority: Int
    public let overrideLowerPriority: Bool
    public let uploadThresholdMBps: Double
    public let sustainSeconds: Int
    public let cooldownSeconds: Int
    public let processNameContains: [String]?

    public init(
        id: String,
        name: String,
        enabled: Bool,
        level: RuleLevel,
        priority: Int,
        overrideLowerPriority: Bool,
        uploadThresholdMBps: Double,
        sustainSeconds: Int,
        cooldownSeconds: Int,
        processNameContains: [String]?
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.level = level
        self.priority = priority
        self.overrideLowerPriority = overrideLowerPriority
        self.uploadThresholdMBps = uploadThresholdMBps
        self.sustainSeconds = sustainSeconds
        self.cooldownSeconds = cooldownSeconds
        self.processNameContains = processNameContains
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case enabled
        case level
        case priority
        case overrideLowerPriority
        case uploadThresholdMBps
        case sustainSeconds
        case cooldownSeconds
        case processNameContains
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        level = try c.decodeIfPresent(RuleLevel.self, forKey: .level) ?? .warn
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 100
        overrideLowerPriority = try c.decodeIfPresent(Bool.self, forKey: .overrideLowerPriority) ?? false
        uploadThresholdMBps = try c.decode(Double.self, forKey: .uploadThresholdMBps)
        sustainSeconds = try c.decode(Int.self, forKey: .sustainSeconds)
        cooldownSeconds = try c.decodeIfPresent(Int.self, forKey: .cooldownSeconds) ?? 10
        processNameContains = try c.decodeIfPresent([String].self, forKey: .processNameContains)
    }

    public func matches(processName: String) -> Bool {
        guard enabled else { return false }
        guard let filters = processNameContains, !filters.isEmpty else { return true }
        let lower = processName.lowercased()
        return filters.contains { lower.contains($0.lowercased()) }
    }
}

public struct RuleEvaluator {
    public init() {}

    public func orderedMatchingRules(for processName: String, from rules: [WatchRule]) -> [WatchRule] {
        rules
            .filter { $0.matches(processName: processName) }
            .sorted {
                if $0.priority == $1.priority {
                    return $0.id < $1.id
                }
                return $0.priority > $1.priority
            }
    }
}

public struct WatchRulesConfig: Codable {
    public let schemaVersion: Int
    public let updatedAt: Date
    public let profile: WatchProfile
    public let notificationsEnabled: Bool
    public let rules: [WatchRule]
    public let suppressionWindows: [SuppressionWindow]

    public init(
        schemaVersion: Int,
        updatedAt: Date,
        profile: WatchProfile,
        notificationsEnabled: Bool,
        rules: [WatchRule],
        suppressionWindows: [SuppressionWindow]
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.profile = profile
        self.notificationsEnabled = notificationsEnabled
        self.rules = rules
        self.suppressionWindows = suppressionWindows
    }

    public static func defaults(profile: WatchProfile) -> WatchRulesConfig {
        switch profile {
        case .gaming:
            return WatchRulesConfig(
                schemaVersion: 1,
                updatedAt: Date(),
                profile: profile,
                notificationsEnabled: false,
                rules: [
                    WatchRule(id: "gaming-allow-riot", name: "Allow Riot processes", enabled: true, level: .allow, priority: 1000, overrideLowerPriority: true, uploadThresholdMBps: 0.1, sustainSeconds: 1, cooldownSeconds: 10, processNameContains: ["riot", "league"]),
                    WatchRule(id: "gaming-critical", name: "Gaming severe upload", enabled: true, level: .critical, priority: 500, overrideLowerPriority: true, uploadThresholdMBps: 8.0, sustainSeconds: 2, cooldownSeconds: 20, processNameContains: nil),
                    WatchRule(id: "gaming-warn", name: "Gaming upload spike", enabled: true, level: .warn, priority: 300, overrideLowerPriority: false, uploadThresholdMBps: 3.5, sustainSeconds: 3, cooldownSeconds: 30, processNameContains: nil)
                ],
                suppressionWindows: []
            )
        case .balanced:
            return WatchRulesConfig(
                schemaVersion: 1,
                updatedAt: Date(),
                profile: profile,
                notificationsEnabled: false,
                rules: [
                    WatchRule(id: "balanced-critical", name: "Strong upload anomaly", enabled: true, level: .critical, priority: 500, overrideLowerPriority: true, uploadThresholdMBps: 6.0, sustainSeconds: 2, cooldownSeconds: 15, processNameContains: nil),
                    WatchRule(id: "balanced-warn", name: "Upload anomaly", enabled: true, level: .warn, priority: 300, overrideLowerPriority: false, uploadThresholdMBps: 2.5, sustainSeconds: 3, cooldownSeconds: 20, processNameContains: nil)
                ],
                suppressionWindows: []
            )
        case .investigation:
            return WatchRulesConfig(
                schemaVersion: 1,
                updatedAt: Date(),
                profile: profile,
                notificationsEnabled: false,
                rules: [
                    WatchRule(id: "investigation-critical", name: "Persistent upload", enabled: true, level: .critical, priority: 500, overrideLowerPriority: true, uploadThresholdMBps: 3.0, sustainSeconds: 2, cooldownSeconds: 8, processNameContains: nil),
                    WatchRule(id: "investigation-warn", name: "Low-threshold upload", enabled: true, level: .warn, priority: 300, overrideLowerPriority: false, uploadThresholdMBps: 1.0, sustainSeconds: 2, cooldownSeconds: 10, processNameContains: nil)
                ],
                suppressionWindows: []
            )
        }
    }
}

public struct AlertEnvelope: Codable {
    public let event: AlertEvent
    public let ruleID: String
    public let ruleName: String
    public let level: RuleLevel
    public let dedupKey: String
}
