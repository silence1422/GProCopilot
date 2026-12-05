package com.silencelee.agent;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

/**
 * 应用私有目录里的小文件读写：有界读取 + 0600 权限的原子替换。
 *
 * 只用于 Token 与设备身份这类极小文本，调用方都在同一把锁内串行使用，
 * 因此固定使用 `<name>.tmp` 作为过渡文件。
 */
final class PrivateFile {

    private PrivateFile() {}

    /** 读取不超过 maxBytes 的 UTF-8 文本；文件不存在返回 null。 */
    static String readText(File file, int maxBytes) throws IOException {
        if (!file.isFile()) return null;
        try (FileInputStream in = new FileInputStream(file)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[256];
            int read;
            while ((read = in.read(buffer)) != -1) {
                out.write(buffer, 0, read);
                if (out.size() > maxBytes) throw new IOException("file_too_large");
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    /** 写入并同步临时文件，收紧权限后重命名为目标文件。 */
    static void writeAtomically(File file, String text) throws IOException {
        File directory = file.getParentFile();
        if (directory != null && !directory.isDirectory() && !directory.mkdirs()) {
            throw new IOException("mkdir_failed");
        }
        File temporary = new File(file.getPath() + ".tmp");
        if (temporary.exists() && !temporary.delete()) {
            throw new IOException("stale_tmp_delete_failed");
        }
        try (FileOutputStream out = new FileOutputStream(temporary)) {
            out.write(text.getBytes(StandardCharsets.UTF_8));
            out.flush();
            out.getFD().sync();
        }
        restrictToOwner(temporary);
        if (!temporary.renameTo(file)) {
            // rename 失败时目标可能已存在（部分文件系统不允许覆盖）；删掉重试一次。
            if (file.exists() && file.delete() && temporary.renameTo(file)) {
                return;
            }
            temporary.delete();
            throw new IOException("rename_failed");
        }
    }

    /** chmod 0600：先全部收回，再只给 owner 读写。 */
    static void restrictToOwner(File file) throws IOException {
        boolean ok = file.setReadable(false, false)
                && file.setWritable(false, false)
                && file.setExecutable(false, false)
                && file.setReadable(true, true)
                && file.setWritable(true, true);
        if (!ok) throw new IOException("permission_failed");
    }
}
