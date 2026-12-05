import XCTest
@testable import GProCopilot

final class MonitorInputPlanTests: XCTestCase {
    func testDisplayPortAndUsbCUseDPKeys() {
        for source in ["29", "30", " 29 "] {
            XCTAssertEqual(MonitorInputPlan.kind(source: source), .displayPort, source)
            XCTAssertEqual(MonitorInputPlan.freesyncKey(source: source),
                           "g_video__dp_adaptive_sync")
            XCTAssertEqual(MonitorInputPlan.freesyncOnValue(source: source), 1)
            XCTAssertEqual(MonitorInputPlan.mode320Key(source: source),
                           "g_fusion_picture__dp_edid_version")
            XCTAssertEqual(MonitorInputPlan.mode320Value(on: true, source: source), 3)
            XCTAssertEqual(MonitorInputPlan.mode320Value(on: false, source: source), 2)
        }
    }

    func testHdmiUsesHDMIKeys() {
        for source in ["23", "24"] {
            XCTAssertEqual(MonitorInputPlan.kind(source: source), .hdmi, source)
            XCTAssertEqual(MonitorInputPlan.freesyncKey(source: source),
                           "g_video__freesync_switch")
            XCTAssertEqual(MonitorInputPlan.freesyncOnValue(source: source), 3)
            XCTAssertEqual(MonitorInputPlan.mode320Key(source: source),
                           "g_fusion_picture__hdmi_edid_version")
            XCTAssertEqual(MonitorInputPlan.mode320Value(on: true, source: source), 6)
            XCTAssertEqual(MonitorInputPlan.mode320Value(on: false, source: source), 1)
        }
    }

    /// 未知输入源不生成 HDMI 或 DP 的硬件写入计划。
    func testUnknownSourceNeverFallsBackToHDMI() {
        for source in [nil, "", "  ", "0", "25", "abc"] as [String?] {
            XCTAssertEqual(MonitorInputPlan.kind(source: source), .unknown, source ?? "nil")
            XCTAssertNil(MonitorInputPlan.freesyncKey(source: source))
            XCTAssertNil(MonitorInputPlan.freesyncOnValue(source: source))
            XCTAssertNil(MonitorInputPlan.freesyncOffValue(source: source))
            XCTAssertNil(MonitorInputPlan.mode320Key(source: source))
            XCTAssertNil(MonitorInputPlan.mode320Value(on: true, source: source))
            XCTAssertNil(MonitorInputPlan.mode320Value(on: false, source: source))
        }
    }

    func testFreesyncIsOnOnlyMatchesChannelSpecificOnValue() {
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 1, source: "29"), true)
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 3, source: "29"), false)
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 3, source: "23"), true)
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 1, source: "23"), false)
        XCTAssertNil(MonitorInputPlan.freesyncIsOn(raw: 1, source: nil))
        XCTAssertNil(MonitorInputPlan.freesyncIsOn(raw: nil, source: "29"))
    }
}
