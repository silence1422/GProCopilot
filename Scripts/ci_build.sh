#!/bin/bash
# 全量源码验证；Release 的正式 APK 必须已由维护者交付。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[ "$(uname -m)" = arm64 ] || {
    printf '%s\n' 'ci_build: native arm64 runner required for the arm64 XCTest destination.' >&2; exit 1;
}
source "$ROOT/Scripts/android_sdk.sh"
SDK="$(detect_android_sdk)"
export ANDROID_HOME="$SDK"
JAVA_VERSION="$(javac -version 2>&1)"
JAVA_MAJOR="$(printf '%s\n' "$JAVA_VERSION" | sed -E 's/^javac ([0-9]+).*/\1/')"
[[ "$JAVA_MAJOR" =~ ^[0-9]+$ ]] && [ "$JAVA_MAJOR" -ge 17 ] || {
    printf '%s\n' 'ci_build: JDK 17+ required' >&2; exit 1;
}
D8="$SDK/cmdline-tools/latest/bin/d8"
[ -x "$D8" ] || D8="$SDK/build-tools/34.0.0/d8"
[ -x "$D8" ] || { printf '%s\n' 'ci_build: d8 unavailable' >&2; exit 1; }
"$D8" --version
./tools/device_agent/test.sh
python3 -I Scripts/test_runtime.py
python3 -I Scripts/test_release.py
./Scripts/build_agent.sh debug
if [ "${GPRO_REQUIRE_AGENT_CREDENTIALS:-0}" = "1" ]; then
    RELEASE_RUNTIME="$(./Scripts/prepare_agent_release.sh --require-credentials)"
else
    RELEASE_RUNTIME="$(./Scripts/prepare_agent_release.sh)"
fi
[ -n "$RELEASE_RUNTIME" ] || {
    printf '%s\n' 'ci_build: release Agent runtime preparation returned no directory.' >&2; exit 1;
}
export GPRO_RELEASE_RUNTIME_DIR="$RELEASE_RUNTIME"
./Scripts/build_agent.sh release
./Scripts/fetch_adb.sh
xcodegen generate
DD="${GPRO_DERIVED_DATA:-$ROOT/.build/ci-derived-data}"
COMMON=(-project GProCopilot.xcodeproj -scheme GProCopilot
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DD")
xcodebuild clean build "${COMMON[@]}" -configuration Debug
xcodebuild clean build "${COMMON[@]}" -configuration Release CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
xcodebuild test "${COMMON[@]}" -configuration Debug
