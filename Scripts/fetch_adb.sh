#!/bin/bash
# 从已安装的 platform-tools 复制 adb 与配套许可证，不在构建中隐式下载二进制。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Resources/runtime"
source "$ROOT/Scripts/android_sdk.sh"
SDK="$(detect_android_sdk)"
for DIRECTORY in "$SDK/platform-tools" \
    /opt/homebrew/Caskroom/android-platform-tools/*/platform-tools \
    /usr/local/Caskroom/android-platform-tools/*/platform-tools; do
    if [ -x "$DIRECTORY/adb" ] && [ -s "$DIRECTORY/NOTICE.txt" ]; then
        mkdir -p "$DEST"
        cp "$DIRECTORY/adb" "$DEST/adb"
        cp "$DIRECTORY/NOTICE.txt" "$DEST/adb-NOTICE.txt"
        chmod +x "$DEST/adb"
        exit 0
    fi
done
printf '%s\n' 'fetch_adb: install platform-tools (including NOTICE.txt) with sdkmanager before building.' >&2
exit 1
