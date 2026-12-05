package com.silencelee.agent;

/**
 * UsbCSpec 的纯 Java 测试。
 */
public final class UsbCSpecTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        check(UsbCSpec.isValidType(3), "type 3 (视频画质优先)");
        check(UsbCSpec.isValidType(4), "type 4 (外设数据优先)");
        check(!UsbCSpec.isValidType(0), "type 0 invalid");
        check(!UsbCSpec.isValidType(5), "type 5 invalid");
        check(!UsbCSpec.isValidType(-1), "type -1 invalid");

        check(UsbCSpec.isValidPower(5), "power 5 (90W)");
        check(UsbCSpec.isValidPower(6), "power 6 (65W)");
        check(UsbCSpec.isValidPower(7), "power 7 (仅数据传输)");
        check(!UsbCSpec.isValidPower(3), "power 3 invalid");
        check(!UsbCSpec.isValidPower(8), "power 8 invalid");

        check("current_usb_c_type".equals(UsbCSpec.keyForType()), "type settings key");
        check("current_usb_power_supply".equals(UsbCSpec.keyForPower()), "power settings key");
        check(UsbCSpec.HAL_SUCCESS == 1, "HAL success code");

        if (failed > 0) {
            throw new AssertionError(failed + " test(s) failed, " + passed + " passed");
        }
        System.out.println("OK: " + passed + " USB-C spec tests passed");
    }

    private static void check(boolean condition, String message) {
        if (condition) {
            passed++;
        } else {
            failed++;
            System.err.println("FAIL: " + message);
        }
    }
}
