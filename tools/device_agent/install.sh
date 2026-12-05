#!/bin/bash
# 安装并启动设备端 Agent（Release）。
#
# 用法:
#   ./install.sh <设备IP>[:5555]
#   ./install.sh 192.0.2.100:5555
#
# Agent 不接受命令行/Intent token；配对由 Mac App 原生完成
# （生成 Token → am broadcast → 同步拿回 deviceId）。
# 手动安装后设备处于未配对状态，会拒绝所有业务命令。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$ROOT/../.." && pwd)"
ADB="${ADB:-$REPO/Resources/runtime/adb}"
if [ $# -lt 1 ] || [ -z "$1" ]; then
    echo "用法: $0 <设备IP>[:5555]" >&2
    exit 2
fi
SER="$1"
PKG="com.silencelee.agent"
APK="$ROOT/build/release/GProCopilotAgent.apk"

if [ ! -f "$APK" ]; then
    echo "缺少 $APK；请先运行 ./build.sh --variant release --install-runtime" >&2
    exit 1
fi

echo "== connect =="
ANDROID_ADB_SERVER_PORT="${ANDROID_ADB_SERVER_PORT:-5038}" "$ADB" connect "$SER" >/dev/null
sleep 1

echo "== install =="
ANDROID_ADB_SERVER_PORT="${ANDROID_ADB_SERVER_PORT:-5038}" "$ADB" -s "$SER" install -r -d "$APK"

echo "== grant =="
ANDROID_ADB_SERVER_PORT="${ANDROID_ADB_SERVER_PORT:-5038}" "$ADB" -s "$SER" shell pm grant "$PKG" android.permission.WRITE_SECURE_SETTINGS || true
ANDROID_ADB_SERVER_PORT="${ANDROID_ADB_SERVER_PORT:-5038}" "$ADB" -s "$SER" shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS || true

echo "== start =="
ANDROID_ADB_SERVER_PORT="${ANDROID_ADB_SERVER_PORT:-5038}" "$ADB" -s "$SER" shell am start-foreground-service -n "$PKG/.AgentService"
sleep 1
ANDROID_ADB_SERVER_PORT="${ANDROID_ADB_SERVER_PORT:-5038}" "$ADB" -s "$SER" shell dumpsys activity services "$PKG" | head -20

echo "== log =="
ANDROID_ADB_SERVER_PORT="${ANDROID_ADB_SERVER_PORT:-5038}" "$ADB" -s "$SER" logcat -d -s GProCopilotAgent:* | tail -10
