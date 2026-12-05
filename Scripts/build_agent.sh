#!/bin/bash
# 按构建配置准备 APK；正式分发产物只读，Debug 由源码构建。
set -euo pipefail
for extra_path in /opt/homebrew/bin /usr/local/bin; do
    case ":$PATH:" in *":$extra_path:"*) ;; *) PATH="$PATH:$extra_path" ;; esac
done
export PATH
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-debug}"
source "$ROOT/Scripts/android_sdk.sh"
fail() { printf 'build_agent: %s\n' "$*" >&2; exit 1; }
case "$MODE" in
    debug)
        SDK="$(detect_android_sdk)"
        export ANDROID_HOME="$SDK"
        INPUT="$ROOT/tools/device_agent/build/debug"
        APK="$INPUT/GProCopilotAgent.apk"
        if [ ! -s "$APK" ] || [ -n "$(find "$ROOT/tools/device_agent/src" \
            "$ROOT/tools/device_agent/AndroidManifest.xml" "$ROOT/tools/device_agent/build.sh" \
            "$ROOT/tools/device_agent/version.properties" -newer "$APK" -print -quit 2>/dev/null)" ]; then
            "$ROOT/tools/device_agent/build.sh" --variant debug
        fi
        OUT="$ROOT/.build/agent-runtime/debug"
        mkdir -p "$OUT"
        cp "$APK" "$OUT/GProCopilotAgent.apk"
        sed -n 's/^VERSION_CODE=//p' "$ROOT/tools/device_agent/version.properties" > "$OUT/agent_version.txt"
        "$ROOT/Scripts/verify_agent.sh" debug "$OUT"
        ;;
    release)
        # CI/Release may point at a freshly built runtime; otherwise use the
        # committed pre-signed fallback. Never fall back to the Debug runtime.
        RUNTIME="${GPRO_RELEASE_RUNTIME_DIR:-$ROOT/Resources/release_runtime}"
        "$ROOT/Scripts/verify_agent.sh" release "$RUNTIME"
        ;;
    *) fail 'usage: build_agent.sh debug|release' ;;
esac
