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
            XCTAssertEqual(MonitorInputPlan.mode320Value(on: true, source: source), 5)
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
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 0, source: "29"), false)
        XCTAssertNil(MonitorInputPlan.freesyncIsOn(raw: 3, source: "29"))
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 3, source: "23"), true)
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 1, source: "23"), true)
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 2, source: "23"), false)
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 0, source: "23"), false)
        XCTAssertNil(MonitorInputPlan.freesyncIsOn(raw: 1, source: nil))
        XCTAssertNil(MonitorInputPlan.freesyncIsOn(raw: nil, source: "29"))
    }

    /// 采样实测：HDMI raw 5/6 都表示 320Hz 开，1/3 表示关。
    func testHdmiMode320DecodesBothEnabledRawValues() {
        XCTAssertEqual(MonitorInputPlan.mode320IsOn(raw: 6, source: "23"), true)
        XCTAssertEqual(MonitorInputPlan.mode320IsOn(raw: 5, source: "23"), true)
        XCTAssertEqual(MonitorInputPlan.mode320IsOn(raw: 3, source: "24"), false)
        XCTAssertEqual(MonitorInputPlan.mode320IsOn(raw: 1, source: "23"), false)
        XCTAssertNil(MonitorInputPlan.mode320IsOn(raw: 2, source: "23"))
        XCTAssertNil(MonitorInputPlan.mode320IsOn(raw: nil, source: "23"))
    }

    func testDisplayPortMode320UsesStrictTwoValueDomain() {
        XCTAssertEqual(MonitorInputPlan.mode320IsOn(raw: 3, source: "29"), true)
        XCTAssertEqual(MonitorInputPlan.mode320IsOn(raw: 2, source: "29"), false)
        XCTAssertNil(MonitorInputPlan.mode320IsOn(raw: 5, source: "29"))
        XCTAssertNil(MonitorInputPlan.mode320IsOn(raw: 1, source: "30"))
    }

    /// 物理 OSD 切出的历史态 (6,2) 必须仍能正常解码：320Hz 开、FreeSync 关。
    func testLegacyEDID6TupleStillDecodes() {
        XCTAssertEqual(MonitorInputPlan.mode320IsOn(raw: 6, source: "23"), true)
        XCTAssertEqual(MonitorInputPlan.freesyncIsOn(raw: 2, source: "23"), false)
        XCTAssertFalse(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: false, edidRaw: 6, freesyncRaw: 2, source: "23"),
            "语义达标但 EDID 6 会让源端转 SDR，必须由事务修复")
    }

    /// HDMI 的“仅 320Hz”必须落 (5,0)：FS 2 会让固件把 EDID 规范化为 6（HDR 关闭）。
    func testHdmiVRRTargetsCoverAllFourCombinations() {
        XCTAssertEqual(MonitorInputPlan.vrrTarget(mode320: false, freesync: false, source: "23"),
                       MonitorInputPlan.VRRTarget(mode320: 1, freesync: 0))
        XCTAssertEqual(MonitorInputPlan.vrrTarget(mode320: false, freesync: true, source: "23"),
                       MonitorInputPlan.VRRTarget(mode320: 3, freesync: 1))
        XCTAssertEqual(MonitorInputPlan.vrrTarget(mode320: true, freesync: false, source: "23"),
                       MonitorInputPlan.VRRTarget(mode320: 5, freesync: 0))
        XCTAssertEqual(MonitorInputPlan.vrrTarget(mode320: true, freesync: true, source: "23"),
                       MonitorInputPlan.VRRTarget(mode320: 5, freesync: 3))
        XCTAssertNil(MonitorInputPlan.vrrTarget(mode320: true, freesync: true, source: nil))
    }

    /// raw 6 会让源端关闭 HDR，写入目标绝不能使用它。
    func testHdmiTargetsNeverUseHDRBreakingEDID6() {
        for mode320 in [false, true] {
            for freesync in [false, true] {
                let target = MonitorInputPlan.vrrTarget(
                    mode320: mode320, freesync: freesync, source: "23")
                XCTAssertNotEqual(target?.mode320, 6, "320=\(mode320) fs=\(freesync)")
            }
        }
    }

    /// HDMI FreeSync raw 2 会把 EDID 推向 6，任何目标都不应使用。
    func testHdmiTargetsNeverUseFreesyncRaw2() {
        for mode320 in [false, true] {
            for freesync in [false, true] {
                let target = MonitorInputPlan.vrrTarget(
                    mode320: mode320, freesync: freesync, source: "23")
                XCTAssertNotEqual(target?.freesync, 2, "320=\(mode320) fs=\(freesync)")
            }
        }
    }

    /// EDID 6 语义上仍是 320Hz，但会让源端关闭 HDR，永远不算达标。
    func testHdmiEDID6NeverSatisfiesAnyTarget() {
        for freesync in [false, true] {
            XCTAssertFalse(MonitorInputPlan.isVRRTargetSatisfied(
                mode320: true, freesync: freesync,
                edidRaw: 6, freesyncRaw: freesync ? 3 : 2, source: "23"),
                "fs=\(freesync)")
        }
        XCTAssertTrue(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: false,
            edidRaw: 5, freesyncRaw: 0, source: "23"))
    }

    func testDisplayPortVRRTargetsAreStrict() {
        XCTAssertEqual(MonitorInputPlan.vrrTarget(mode320: false, freesync: false, source: "29"),
                       MonitorInputPlan.VRRTarget(mode320: 2, freesync: 0))
        XCTAssertEqual(MonitorInputPlan.vrrTarget(mode320: false, freesync: true, source: "29"),
                       MonitorInputPlan.VRRTarget(mode320: 2, freesync: 1))
        XCTAssertEqual(MonitorInputPlan.vrrTarget(mode320: true, freesync: false, source: "30"),
                       MonitorInputPlan.VRRTarget(mode320: 3, freesync: 0))
        XCTAssertEqual(MonitorInputPlan.vrrTarget(mode320: true, freesync: true, source: "30"),
                       MonitorInputPlan.VRRTarget(mode320: 3, freesync: 1))
    }

    func testHdmiDoubleOnReadbackAcceptsEitherFreesyncRaw() {
        XCTAssertTrue(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: true, edidRaw: 5, freesyncRaw: 3, source: "23"))
        XCTAssertTrue(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: true, edidRaw: 5, freesyncRaw: 1, source: "23"))
        XCTAssertFalse(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: true, edidRaw: 6, freesyncRaw: 2, source: "23"))
        XCTAssertFalse(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: true, edidRaw: 5, freesyncRaw: 0, source: "23"))
    }

    func testDisplayPortReadbackIsStrict() {
        XCTAssertTrue(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: true, edidRaw: 3, freesyncRaw: 1, source: "29"))
        XCTAssertFalse(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: true, edidRaw: 3, freesyncRaw: 0, source: "29"))
        XCTAssertFalse(MonitorInputPlan.isVRRTargetSatisfied(
            mode320: true, freesync: false, edidRaw: 2, freesyncRaw: 0, source: "29"))
    }
}
