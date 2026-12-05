#!/bin/bash
# 定位 Android 34 SDK；仅输出工具目录，不接触签名材料。
detect_android_sdk() {
    local candidate
    for candidate in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" \
        "$HOME/Library/Android/sdk" \
        /opt/homebrew/share/android-commandlinetools \
        /usr/local/share/android-commandlinetools; do
        if [ -n "$candidate" ] && [ -f "$candidate/platforms/android-34/android.jar" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    printf '%s\n' 'Android SDK 34 unavailable; set ANDROID_HOME and install platforms;android-34 / build-tools;34.0.0.' >&2
    return 1
}
