package com.silencelee.agent;

import java.util.Map;

/** 协议信封解析：标准 JSON、任意键序、嵌套载荷原样保留。 */
public final class JsonFieldsTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        simpleObject();
        nestedPayload();
        stringEscapes();
        literals();
        strictness();
        quoting();

        System.out.println("JsonFieldsTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void simpleObject() {
        Map<String, String> f = JsonFields.parseObject("{\"t\":\"req\",\"id\":1,\"cmd\":\"state\"}");
        check("parsed", f != null);
        check("t", f != null && "req".equals(f.get("t")));
        check("id raw", f != null && "1".equals(f.get("id")));
        check("cmd", f != null && "state".equals(f.get("cmd")));
    }

    private static void nestedPayload() {
        String line = "{\"p\":{\"key\":\"picture_contrast\",\"value\":\"50\"},\"cmd\":\"setting.set\","
                + "\"t\":\"req\",\"id\":42}";
        Map<String, String> f = JsonFields.parseObject(line);
        check("arbitrary order", f != null && "setting.set".equals(f.get("cmd")));
        check("payload raw",
                f != null && "{\"key\":\"picture_contrast\",\"value\":\"50\"}".equals(f.get("p")));

        Map<String, String> g = JsonFields.parseObject(
                "{\"p\":{\"keys\":[\"a\",\"b\"],\"n\":[1,{\"x\":\"}\"}]}}");
        check("nested array raw",
                g != null && "{\"keys\":[\"a\",\"b\"],\"n\":[1,{\"x\":\"}\"}]}".equals(g.get("p")));
    }

    private static void stringEscapes() {
        Map<String, String> f = JsonFields.parseObject(
                "{\"s\":\"a\\\"b\\\\c\\nd\\t\\u0041\"}");
        check("escaped string", f != null && "a\"b\\c\nd\tA".equals(f.get("s")));
    }

    private static void literals() {
        Map<String, String> f = JsonFields.parseObject(
                "{\"a\":true,\"b\":false,\"c\":null,\"d\":-1.5e3}");
        check("true", f != null && "true".equals(f.get("a")));
        check("false", f != null && "false".equals(f.get("b")));
        check("null", f != null && "null".equals(f.get("c")));
        check("number", f != null && "-1.5e3".equals(f.get("d")));
    }

    private static void strictness() {
        check("empty object", JsonFields.parseObject("{}") != null);
        check("whitespace around", JsonFields.parseObject(" \n{ \"a\" : 1 } \t") != null);
        check("duplicate key rejected", JsonFields.parseObject("{\"a\":1,\"a\":2}") == null);
        check("trailing content rejected", JsonFields.parseObject("{\"a\":1}x") == null);
        check("array rejected", JsonFields.parseObject("[1,2]") == null);
        check("missing colon rejected", JsonFields.parseObject("{\"a\" 1}") == null);
        check("unterminated rejected", JsonFields.parseObject("{\"a\":1") == null);
        check("bad literal rejected", JsonFields.parseObject("{\"a\":01}") == null);
        check("control char rejected", JsonFields.parseObject("{\"a\":\"x\ny\"}") == null);
        check("null input", JsonFields.parseObject(null) == null);
    }

    private static void quoting() {
        check("plain", "\"abc\"".equals(JsonFields.quote("abc")));
        check("quotes and newline",
                "\"a\\\"b\\nc\"".equals(JsonFields.quote("a\"b\nc")));
        check("control char escaped", "\"\\u0001\"".equals(JsonFields.quote("\u0001")));
    }

    private static void check(String name, boolean condition) {
        if (condition) {
            passed++;
        } else {
            failed++;
            System.out.println("FAIL: " + name);
        }
    }
}
