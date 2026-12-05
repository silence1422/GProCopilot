package com.silencelee.agent;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * 将协议信封的顶层对象拆为 key → 值；业务载荷 p / b 保留原始 JSON 文本。
 *
 * 严格性：只接受单个对象、字符串键、不允许重复键、不允许尾随内容。
 * 任何不合法输入返回 null（调用方 fail-closed）。
 */
final class JsonFields {

    private JsonFields() {}

    /**
     * @return 顶层字段表；值语义：
     *         - 字符串 → 解码后的内容；
     *         - 对象/数组 → 原始 JSON 文本；
     *         - 数字/true/false/null → 原始字面量。
     *         解析失败返回 null。
     */
    static Map<String, String> parseObject(String text) {
        if (text == null) return null;
        Cursor cursor = new Cursor(text);
        cursor.skipWhitespace();
        if (!cursor.consume('{')) return null;

        Map<String, String> fields = new LinkedHashMap<>();
        cursor.skipWhitespace();
        if (cursor.consume('}')) {
            return cursor.atEnd() ? fields : null;
        }
        while (true) {
            cursor.skipWhitespace();
            String key = cursor.readString();
            if (key == null) return null;
            cursor.skipWhitespace();
            if (!cursor.consume(':')) return null;
            cursor.skipWhitespace();
            String value = cursor.readValue();
            if (value == null) return null;
            if (fields.put(key, value) != null) return null; // 重复键
            cursor.skipWhitespace();
            if (cursor.consume('}')) break;
            if (!cursor.consume(',')) return null;
        }
        return cursor.atEnd() ? fields : null;
    }

    /** JSON 字符串字面量（含引号）转义。 */
    static String quote(String value) {
        StringBuilder out = new StringBuilder(value.length() + 8);
        out.append('"');
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            switch (c) {
                case '"': out.append("\\\""); break;
                case '\\': out.append("\\\\"); break;
                case '\b': out.append("\\b"); break;
                case '\f': out.append("\\f"); break;
                case '\n': out.append("\\n"); break;
                case '\r': out.append("\\r"); break;
                case '\t': out.append("\\t"); break;
                default:
                    if (c < 0x20) {
                        out.append(String.format("\\u%04x", (int) c));
                    } else {
                        out.append(c);
                    }
            }
        }
        out.append('"');
        return out.toString();
    }

    private static final class Cursor {
        private final String text;
        private int index;

        Cursor(String text) {
            this.text = text;
        }

        boolean atEnd() {
            skipWhitespace();
            return index == text.length();
        }

        void skipWhitespace() {
            while (index < text.length()) {
                char c = text.charAt(index);
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n') index++;
                else break;
            }
        }

        boolean consume(char expected) {
            if (index < text.length() && text.charAt(index) == expected) {
                index++;
                return true;
            }
            return false;
        }

        /** 读取带引号的字符串并解码；失败返回 null。 */
        String readString() {
            if (!consume('"')) return null;
            StringBuilder out = new StringBuilder();
            while (index < text.length()) {
                char c = text.charAt(index++);
                if (c == '"') return out.toString();
                if (c < 0x20) return null;
                if (c != '\\') {
                    out.append(c);
                    continue;
                }
                if (index >= text.length()) return null;
                char escape = text.charAt(index++);
                switch (escape) {
                    case '"': out.append('"'); break;
                    case '\\': out.append('\\'); break;
                    case '/': out.append('/'); break;
                    case 'b': out.append('\b'); break;
                    case 'f': out.append('\f'); break;
                    case 'n': out.append('\n'); break;
                    case 'r': out.append('\r'); break;
                    case 't': out.append('\t'); break;
                    case 'u':
                        if (index + 4 > text.length()) return null;
                        try {
                            out.append((char) Integer.parseInt(text.substring(index, index + 4), 16));
                        } catch (NumberFormatException e) {
                            return null;
                        }
                        index += 4;
                        break;
                    default:
                        return null;
                }
            }
            return null;
        }

        /** 读取一个值：字符串解码，其余保留原始文本。 */
        String readValue() {
            if (index >= text.length()) return null;
            char c = text.charAt(index);
            if (c == '"') return readString();
            if (c == '{' || c == '[') return readNested(c);
            int start = index;
            while (index < text.length()) {
                char current = text.charAt(index);
                if (current == ',' || current == '}' || current == ' ' || current == '\t'
                        || current == '\r' || current == '\n') {
                    break;
                }
                index++;
            }
            String literal = text.substring(start, index).trim();
            return isValidLiteral(literal) ? literal : null;
        }

        /** 嵌套对象/数组按括号配平扫描，字符串内的括号不计数。 */
        private String readNested(char open) {
            char close = open == '{' ? '}' : ']';
            int start = index;
            int depth = 0;
            boolean inString = false;
            while (index < text.length()) {
                char c = text.charAt(index);
                if (inString) {
                    if (c == '\\') {
                        index += 2;
                        continue;
                    }
                    if (c == '"') inString = false;
                } else if (c == '"') {
                    inString = true;
                } else if (c == open) {
                    depth++;
                } else if (c == close) {
                    depth--;
                    if (depth == 0) {
                        index++;
                        return text.substring(start, index);
                    }
                }
                index++;
            }
            return null;
        }

        private static boolean isValidLiteral(String literal) {
            if (literal.isEmpty()) return false;
            if ("true".equals(literal) || "false".equals(literal) || "null".equals(literal)) {
                return true;
            }
            // 数字：JSON 语法（-?int(.frac)?([eE][+-]?digits)?），只做保守校验。
            return literal.matches("-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?");
        }
    }
}
