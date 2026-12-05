package com.silencelee.agent;

import java.io.File;
import java.io.IOException;

/**
 * 设备身份（16 字节随机数的 32 位小写 hex），存在 `getFilesDir()/device_id`。
 *
 * 重新配对只替换 Token，保留 deviceId 以供 Mac 索引凭据。
 */
public final class DeviceIdentity {

    static final String FILE_NAME = "device_id";
    private static final int ID_BYTES = 16;
    private static final int MAX_BYTES = 128;

    private final File file;
    private String cached;

    public DeviceIdentity(File filesDir) {
        this.file = new File(filesDir, FILE_NAME);
    }

    /** 读取或生成；只有成功落盘才返回。 */
    public synchronized String getOrCreate() throws IOException {
        if (cached != null) return cached;
        try {
            String existing = PrivateFile.readText(file, MAX_BYTES);
            if (existing != null) {
                String trimmed = existing.trim();
                if (AgentAuth.isLowerHex(trimmed, ID_BYTES)) {
                    cached = trimmed;
                    return cached;
                }
            }
        } catch (IOException ignored) {
            // 读失败按“缺失”处理，重写一次；写失败会在下面抛出。
        }
        String generated = AgentAuth.hex(AgentAuth.randomBytes(ID_BYTES));
        PrivateFile.writeAtomically(file, generated + "\n");
        cached = generated;
        return cached;
    }
}
