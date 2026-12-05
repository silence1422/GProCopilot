package com.silencelee.agent;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/** DeviceIdentity：首次生成 16 字节 hex，之后永远不变。 */
public final class DeviceIdentityTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) throws Exception {
        generatedAndPersistent();
        corruptFileRegenerates();
        stableAcrossInstances();

        System.out.println("DeviceIdentityTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void generatedAndPersistent() throws Exception {
        File dir = Files.createTempDirectory("gpro-identity-test").toFile();
        DeviceIdentity identity = new DeviceIdentity(dir);
        String id = identity.getOrCreate();
        check("32 hex", AgentAuth.isLowerHex(id, 16));
        File file = new File(dir, DeviceIdentity.FILE_NAME);
        check("file written", file.isFile());
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8).trim();
        check("file content", text.equals(id));
        check("stable in instance", id.equals(identity.getOrCreate()));
    }

    private static void corruptFileRegenerates() throws Exception {
        File dir = Files.createTempDirectory("gpro-identity-test").toFile();
        File file = new File(dir, DeviceIdentity.FILE_NAME);
        Files.write(file.toPath(), "garbage".getBytes(StandardCharsets.UTF_8));
        String id = new DeviceIdentity(dir).getOrCreate();
        check("regenerated", AgentAuth.isLowerHex(id, 16));
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8).trim();
        check("rewritten", text.equals(id));
    }

    private static void stableAcrossInstances() throws Exception {
        File dir = Files.createTempDirectory("gpro-identity-test").toFile();
        String first = new DeviceIdentity(dir).getOrCreate();
        String second = new DeviceIdentity(dir).getOrCreate();
        check("persisted across instances", first.equals(second));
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
