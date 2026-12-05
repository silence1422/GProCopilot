package com.silencelee.agent.mtk;

/**
 * MtkDaemon 的启动参数，以及 Agent 侧拉起它用的命令串。
 *
 * 命令经 TvService 按空白切分、sh -c eval 和 ${IFS} 展开，多余空格会使启动失败。
 */
public final class MtkDaemonArgs {
    public static final int DEFAULT_PORT = 39878;
    public static final long DEFAULT_IDLE_MS = 15 * 60 * 1000L;
    public static final String JNI_DIR = "/data/data/mitv.service/cache";
    public static final String DAEMON_CLASS = "com.silencelee.agent.mtk.MtkDaemon";

    public final int port;
    public final long uid;
    public final int build;
    public final long idleMs;

    private MtkDaemonArgs(int port, long uid, int build, long idleMs) {
        this.port = port;
        this.uid = uid;
        this.build = build;
        this.idleMs = idleMs;
    }

    public static MtkDaemonArgs parse(String[] args) {
        int port = DEFAULT_PORT;
        long uid = -1;
        int build = 0;
        long idleMs = DEFAULT_IDLE_MS;
        if (args != null) {
            for (int i = 0; i < args.length; i++) {
                String arg = args[i];
                if (i + 1 >= args.length) break;
                if ("--port".equals(arg)) {
                    port = Integer.parseInt(args[++i]);
                } else if ("--uid".equals(arg)) {
                    uid = Long.parseLong(args[++i]);
                } else if ("--build".equals(arg)) {
                    build = Integer.parseInt(args[++i]);
                } else if ("--idle".equals(arg)) {
                    idleMs = Long.parseLong(args[++i]);
                }
            }
        }
        return new MtkDaemonArgs(port, uid, build, idleMs);
    }

    /**
     * 构造经 TvService 执行的拉起命令。
     *
     * 注意：整串里不能出现字面空格（TvService 会按空白切 argv），空格一律写成
     * ${IFS}；命令必须以 & 结尾，让 app_process 脱离启动它的 sh 继续存活。
     * 不能加 stdout/stderr 重定向——实测带重定向时后台进程根本不会启动。
     */
    public static String launchCommand(String apkPath, int port, long uid, int build) {
        return "sh -c eval${IFS}CLASSPATH=" + apkPath
                + "${IFS}/system/bin/app_process${IFS}" + JNI_DIR
                + "${IFS}" + DAEMON_CLASS
                + "${IFS}--port${IFS}" + port
                + "${IFS}--uid${IFS}" + uid
                + "${IFS}--build${IFS}" + build
                + "${IFS}&";
    }
}
