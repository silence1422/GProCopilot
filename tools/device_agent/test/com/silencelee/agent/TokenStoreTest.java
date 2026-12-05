package com.silencelee.agent;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermission;
import java.util.Set;

/** TokenStore：明文 JSON 的最小持久化，损坏即视为未配对。 */
public final class TokenStoreTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) throws Exception {
        unpaired();
        roundTrip();
        fileShapeAndPermissions();
        corruptFilesAreUnpaired();
        clearAndRejectBadToken();

        System.out.println("TokenStoreTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void unpaired() throws Exception {
        TokenStore store = new TokenStore(tempDir());
        check("no token", store.loadTokenBytes() == null);
        check("not paired", !store.isPaired());
    }

    private static void roundTrip() throws Exception {
        File dir = tempDir();
        TokenStore store = new TokenStore(dir);
        String hex = AgentAuth.hex(AgentAuth.randomBytes(32));
        store.saveToken(hex);
        check("paired", store.isPaired());
        check("bytes match", hex.equals(AgentAuth.hex(store.loadTokenBytes())));

        // 新实例必须从磁盘读到同一个 Token（Agent 重启场景）。
        TokenStore reopened = new TokenStore(dir);
        check("reopened matches", hex.equals(AgentAuth.hex(reopened.loadTokenBytes())));
        check("load returns copy", store.loadTokenBytes() != store.loadTokenBytes());
    }

    private static void fileShapeAndPermissions() throws Exception {
        File dir = tempDir();
        TokenStore store = new TokenStore(dir);
        String hex = AgentAuth.hex(AgentAuth.randomBytes(32));
        store.saveToken(hex);

        File file = new File(dir, TokenStore.FILE_NAME);
        check("file exists", file.isFile());
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
        check("json shape", text.equals("{\"token\":\"" + hex + "\"}\n"));
        check("no tmp left", !new File(dir, TokenStore.FILE_NAME + ".tmp").exists());
        check("owner-only mode", permissionsAreOwnerOnly(file.toPath()));
    }

    private static void corruptFilesAreUnpaired() throws Exception {
        String[] corrupt = {
                "",
                "not json",
                "{\"token\":\"short\"}",
                "{\"token\":\"" + AgentAuth.hex(AgentAuth.randomBytes(32)).toUpperCase() + "\"}",
                "{\"token\":\"" + AgentAuth.hex(AgentAuth.randomBytes(32)) + "\",\"extra\":1}",
                "{\"rootKey\":\"" + AgentAuth.hex(AgentAuth.randomBytes(32)) + "\"}",
        };
        for (String content : corrupt) {
            File dir = tempDir();
            Files.write(new File(dir, TokenStore.FILE_NAME).toPath(),
                    content.getBytes(StandardCharsets.UTF_8));
            TokenStore store = new TokenStore(dir);
            check("corrupt rejected: " + content, store.loadTokenBytes() == null);
        }
    }

    private static void clearAndRejectBadToken() throws Exception {
        File dir = tempDir();
        TokenStore store = new TokenStore(dir);
        store.saveToken(AgentAuth.hex(AgentAuth.randomBytes(32)));
        store.clear();
        check("cleared", store.loadTokenBytes() == null);
        check("file removed", !new File(dir, TokenStore.FILE_NAME).exists());

        boolean rejected = false;
        try {
            store.saveToken("abcd");
        } catch (IllegalArgumentException e) {
            rejected = true;
        }
        check("short token rejected", rejected);
        check("still unpaired", !store.isPaired());
    }

    private static boolean permissionsAreOwnerOnly(Path path) {
        try {
            Set<PosixFilePermission> mode = Files.getPosixFilePermissions(path);
            return mode.contains(PosixFilePermission.OWNER_READ)
                    && mode.contains(PosixFilePermission.OWNER_WRITE)
                    && !mode.contains(PosixFilePermission.GROUP_READ)
                    && !mode.contains(PosixFilePermission.GROUP_WRITE)
                    && !mode.contains(PosixFilePermission.OTHERS_READ)
                    && !mode.contains(PosixFilePermission.OTHERS_WRITE);
        } catch (UnsupportedOperationException e) {
            return true; // 非 POSIX 文件系统：不阻塞测试
        } catch (Exception e) {
            return false;
        }
    }

    private static File tempDir() throws Exception {
        return Files.createTempDirectory("gpro-token-test").toFile();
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
