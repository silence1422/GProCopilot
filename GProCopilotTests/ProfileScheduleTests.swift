import XCTest
@testable import GProCopilot

/// 定时调度时间窗（日间/跨午夜）、优先级裁决、时区转换与离开时段自动还原测试。
final class ProfileScheduleTests: XCTestCase {
    func testDailyAndOvernightWindowsIncludeStartAndExcludeEnd() {
        let daytime = ProfileScheduleWindow(startMinute: 9 * 60, endMinute: 18 * 60)
        XCTAssertTrue(daytime.isValid)
        XCTAssertFalse(daytime.isOvernight)
        XCTAssertFalse(daytime.contains(minute: 8 * 60 + 59))
        XCTAssertTrue(daytime.contains(minute: 9 * 60))
        XCTAssertTrue(daytime.contains(minute: 17 * 60 + 59))
        XCTAssertFalse(daytime.contains(minute: 18 * 60))

        let overnight = ProfileScheduleWindow(startMinute: 22 * 60, endMinute: 7 * 60)
        XCTAssertTrue(overnight.isValid)
        XCTAssertTrue(overnight.isOvernight)
        XCTAssertFalse(overnight.contains(minute: 21 * 60 + 59))
        XCTAssertTrue(overnight.contains(minute: 22 * 60))
        XCTAssertTrue(overnight.contains(minute: 0))
        XCTAssertTrue(overnight.contains(minute: 6 * 60 + 59))
        XCTAssertFalse(overnight.contains(minute: 7 * 60))
    }

    func testInvalidEqualAndDisabledRulesNeverMatch() {
        let equal = ProfileScheduleWindow(startMinute: 600, endMinute: 600)
        XCTAssertFalse(equal.isValid)
        XCTAssertFalse(equal.contains(minute: 600))

        let outOfRange = ProfileScheduleWindow(startMinute: -1, endMinute: 1500)
        XCTAssertFalse(outOfRange.isValid)
        XCTAssertFalse(outOfRange.contains(minute: 0))

        let disabled = ProfileScheduleRule(
            profileID: "p1",
            window: ProfileScheduleWindow(startMinute: 0, endMinute: 1439),
            enabled: false
        )
        XCTAssertNil(ProfileScheduleWindow.activeRule(in: [disabled], atMinute: 500))
    }

    func testLastMatchingEnabledRuleWins() {
        let first = ProfileScheduleRule(
            id: "r1",
            profileID: "p1",
            window: ProfileScheduleWindow(startMinute: 8 * 60, endMinute: 20 * 60),
            enabled: true
        )
        let second = ProfileScheduleRule(
            id: "r2",
            profileID: "p2",
            window: ProfileScheduleWindow(startMinute: 12 * 60, endMinute: 14 * 60),
            enabled: true
        )
        let thirdDisabled = ProfileScheduleRule(
            id: "r3",
            profileID: "p3",
            window: ProfileScheduleWindow(startMinute: 12 * 60, endMinute: 14 * 60),
            enabled: false
        )
        let rules = [first, second, thirdDisabled]
        XCTAssertEqual(ProfileScheduleWindow.activeRule(in: rules, atMinute: 10 * 60)?.id, "r1")
        XCTAssertEqual(ProfileScheduleWindow.activeRule(in: rules, atMinute: 13 * 60)?.id, "r2")
        XCTAssertNil(ProfileScheduleWindow.activeRule(in: rules, atMinute: 21 * 60))
    }

    func testParsingFormattingAndDateBridgePreserveMinutesAcrossTimeZones() {
        XCTAssertEqual(ProfileScheduleWindow.parse("08:05"), 485)
        XCTAssertEqual(ProfileScheduleWindow.format(minute: 485), "08:05")
        XCTAssertNil(ProfileScheduleWindow.parse("24:00"))
        XCTAssertNil(ProfileScheduleWindow.parse("12:60"))
        XCTAssertNil(ProfileScheduleWindow.parse("invalid"))

        for tzID in ["UTC", "Asia/Shanghai", "America/Los_Angeles"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: tzID)!
            let date = ProfileScheduleWindow.date(forMinute: 22 * 60 + 35, calendar: calendar)
            XCTAssertEqual(ProfileScheduleWindow.minute(from: date, calendar: calendar), 22 * 60 + 35)
        }
    }
}
