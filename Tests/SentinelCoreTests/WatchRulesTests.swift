import XCTest
@testable import SentinelCore

final class WatchRulesTests: XCTestCase {
    func testSuppressionWindowMatchesOvernight() {
        let window = SuppressionWindow(
            name: "night",
            enabled: true,
            weekdays: nil,
            startHour: 23,
            endHour: 5,
            processNameContains: ["nsurl"]
        )

        var date = DateComponents(calendar: .current, year: 2026, month: 2, day: 19, hour: 1).date!
        XCTAssertTrue(window.matches(date: date, processName: "nsurlsessiond"))

        date = DateComponents(calendar: .current, year: 2026, month: 2, day: 19, hour: 12).date!
        XCTAssertFalse(window.matches(date: date, processName: "nsurlsessiond"))
    }

    func testRuleMatchesProcessFilter() {
        let rule = WatchRule(
            id: "r1",
            name: "test",
            enabled: true,
            level: .warn,
            priority: 100,
            overrideLowerPriority: false,
            uploadThresholdMBps: 1.0,
            sustainSeconds: 2,
            cooldownSeconds: 10,
            processNameContains: ["cloud"]
        )

        XCTAssertTrue(rule.matches(processName: "cloudd"))
        XCTAssertFalse(rule.matches(processName: "LeagueClient"))
    }

    func testEvaluatorOrdersByPriority() {
        let evaluator = RuleEvaluator()
        let rules = [
            WatchRule(id: "low", name: "low", enabled: true, level: .warn, priority: 10, overrideLowerPriority: false, uploadThresholdMBps: 1, sustainSeconds: 1, cooldownSeconds: 1, processNameContains: nil),
            WatchRule(id: "high", name: "high", enabled: true, level: .critical, priority: 100, overrideLowerPriority: true, uploadThresholdMBps: 1, sustainSeconds: 1, cooldownSeconds: 1, processNameContains: nil)
        ]

        let ordered = evaluator.orderedMatchingRules(for: "abc", from: rules)
        XCTAssertEqual(ordered.first?.id, "high")
        XCTAssertEqual(ordered.last?.id, "low")
    }
}
