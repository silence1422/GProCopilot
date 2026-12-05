package com.silencelee.agent;

import java.io.IOException;

/**
 * AgentSession 使用的 JSON Lines 传输接口。
 */
public interface LineTransport {

    /** 读取一行（不含换行）；对端关闭返回 null；超时抛 IOException。 */
    String readLine() throws IOException;

    void writeLine(String line) throws IOException;

    /** 0 表示不超时；握手阶段由 AgentSession 设为 5 秒。 */
    void setReadTimeout(int millis) throws IOException;

    void close();

    /** 对端 IP；取不到时返回 null（限流按 fail-closed 处理）。 */
    String remoteAddress();
}
