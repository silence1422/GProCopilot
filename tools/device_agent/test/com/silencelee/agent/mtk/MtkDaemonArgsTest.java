package com.silencelee.agent.mtk;

/**
 * MtkDaemonArgs 的纯 Java 测试（不依赖 Android，也不依赖 JUnit）。
 *
 * 重点保护两件事：
 * 1. 启动参数解析的默认值与显式值；
 * 2. 拉起命令串的形态——它要穿过 TvService「按空白切 argv → sh -c eval →
 *    ${IFS} 展开」三层解析，出现字面空格或缺少结尾 & 都会让 daemon 静默不启动。
 *
 * 运行：tools/device_agent/test.sh
 */
public final class MtkDaemonArgsTest {
    private static int passed;
    private static int failed;

    public static void main(String[] args) {
        defaults();
        explicit();
        trailingUnknownArgIgnored();
        launchCommandShape();
        launchCommandKeepsTrickyApkPath();

        System.out.println("MtkDaemonArgsTest: " + passed + " passed, " + failed + " failed");
        if (failed > 0) System.exit(1);
    }

    private static void defaults() {
        MtkDaemonArgs options = MtkDaemonArgs.parse(new String[0]);
        check("default port", options.port == MtkDaemonArgs.DEFAULT_PORT);
        check("default uid", options.uid == -1);
        check("default build", options.build == 0);
        check("default idle", options.idleMs == MtkDaemonArgs.DEFAULT_IDLE_MS);
    }

    private static void explicit() {
        MtkDaemonArgs options = MtkDaemonArgs.parse(new String[] {
                "--port", "39879", "--uid", "10123", "--build", "5", "--idle", "60000"
        });
        check("explicit port", options.port == 39879);
        check("explicit uid", options.uid == 10123L);
        check("explicit build", options.build == 5);
        check("explicit idle", options.idleMs == 60000L);
    }

    private static void trailingUnknownArgIgnored() {
        MtkDaemonArgs options = MtkDaemonArgs.parse(new String[] {"--uid", "10123", "--bogus"});
        check("trailing arg ignored", options.uid == 10123L && options.port == MtkDaemonArgs.DEFAULT_PORT);
    }

    private static void launchCommandShape() {
        String command = MtkDaemonArgs.launchCommand("/data/app/x/base.apk", 39879, 10123L, 5);
        check("starts with sh -c eval", command.startsWith("sh -c eval${IFS}CLASSPATH=/data/app/x/base.apk"));
        // TvService 按空白切 argv："sh" "-c" "eval${IFS}..." 三段，所以 sh -c 之后
        // 不能再有字面空格；命令内部的空格一律是 ${IFS}。
        check("no literal space after sh -c", command.substring("sh -c ".length()).indexOf(' ') < 0);
        check("uses app_process", command.contains("${IFS}/system/bin/app_process${IFS}"));
        check("daemon dir", command.contains(MtkDaemonArgs.JNI_DIR));
        check("daemon class", command.contains(MtkDaemonArgs.DAEMON_CLASS));
        check("port arg", command.contains("${IFS}--port${IFS}39879"));
        check("uid arg", command.contains("${IFS}--uid${IFS}10123"));
        check("build arg", command.contains("${IFS}--build${IFS}5"));
        check("backgrounded", command.endsWith("${IFS}&"));
        check("no output redirection", !command.contains(">") && !command.contains("<"));
    }

    private static void launchCommandKeepsTrickyApkPath() {
        String path = "/data/app/~~Sbh5==/com.silencelee.agent.debug-x==/base.apk";
        String command = MtkDaemonArgs.launchCommand(path, 39879, 10123L, 5);
        check("apk path preserved", command.contains("CLASSPATH=" + path + "${IFS}"));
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
