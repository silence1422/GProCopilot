#!/bin/bash
# 构建设备端 Agent APK（不依赖 Gradle）。
#
# 用法:
#   ./build.sh [--variant debug|release] [--install-runtime] [--output <dir>]
#
#   --variant debug    applicationId com.silencelee.agent.debug，端口 39877，
#                      使用 ~/.android/debug.keystore
#   --variant release  applicationId com.silencelee.agent，端口 39876，
#                      必须提供正式 keystore（缺失即失败，绝不自动生成）
#
# Release 签名材料（全部通过环境变量，口令不进 argv）:
#   GPRO_RELEASE_KEYSTORE           默认 ~/Library/Application Support/GProCopilot/signing/gprocopilot-release.p12
#   GPRO_RELEASE_KEY_ALIAS          默认 gprocopilot-release
#   GPRO_RELEASE_KEYSTORE_PASS_FILE 口令文件（默认要求权限 600 或 400；
#                                   仅当显式设置 GPRO_ALLOW_INSECURE_PASS_FILE=1 时放行其他权限）
#
# 依赖:
#   brew install --cask android-commandlinetools
#   sdkmanager "platforms;android-34" "build-tools;34.0.0"
set -euo pipefail

# Xcode GUI 不加载 shell 配置，PATH 中通常没有 Homebrew；追加到末尾，
# 不改变用户已有工具的优先级。
for extra_path in /opt/homebrew/bin /usr/local/bin; do
    case ":$PATH:" in
        *":$extra_path:"*) ;;
        *) PATH="$PATH:$extra_path" ;;
    esac
done
export PATH

# Homebrew 的 OpenJDK 不在 /usr/bin 下；javac 不可用时补上它的 bin。
if ! javac -version >/dev/null 2>&1; then
    for jdk_bin in /opt/homebrew/opt/openjdk*/bin /usr/local/opt/openjdk*/bin; do
        if [ -x "$jdk_bin/javac" ]; then
            PATH="$jdk_bin:$PATH"
            export PATH
            break
        fi
    done
fi
if ! command -v javac >/dev/null 2>&1; then
    echo "找不到 javac：请安装 JDK 11 或更高版本（例如 brew install openjdk）。" >&2
    exit 1
fi

ROOT="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$ROOT/../.." && pwd)"

# 按主流安装位置探测 Android SDK；环境变量优先，其次 Android Studio 默认与 Homebrew。
detect_android_sdk() {
    for candidate in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" \
        "$HOME/Library/Android/sdk" \
        "/opt/homebrew/share/android-commandlinetools" \
        "/usr/local/share/android-commandlinetools"; do
        if [ -n "$candidate" ] && [ -f "$candidate/platforms/android-34/android.jar" ]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

if ! SDK="$(detect_android_sdk)"; then
    echo "找不到 Android SDK（需要 platforms;android-34）。已查找：" >&2
    echo "  \$ANDROID_HOME、\$ANDROID_SDK_ROOT、$HOME/Library/Android/sdk" >&2
    echo "  /opt/homebrew/share/android-commandlinetools、/usr/local/share/android-commandlinetools" >&2
    echo "请先安装 SDK 与工具：" >&2
    echo "  sdkmanager \"platforms;android-34\" \"build-tools;34.0.0\" \"cmdline-tools;latest\"" >&2
    exit 1
fi
PLATFORM="$SDK/platforms/android-34/android.jar"
BUILD_TOOLS="$SDK/build-tools/34.0.0"
VERSION_FILE="$ROOT/version.properties"
BASE_PACKAGE="com.silencelee.agent"

VARIANT="debug"
INSTALL_RUNTIME=0
OUT=""

usage() { sed -n '2,20p' "$0"; }

while [ $# -gt 0 ]; do
    case "$1" in
        --variant) VARIANT="${2:-}"; shift 2 ;;
        --variant=*) VARIANT="${1#*=}"; shift ;;
        --install-runtime) INSTALL_RUNTIME=1; shift ;;
        --output) OUT="${2:-}"; shift 2 ;;
        --output=*) OUT="${1#*=}"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

case "$VARIANT" in
    debug)
        PACKAGE="$BASE_PACKAGE.debug"
        AGENT_PORT=39877
        ;;
    release)
        PACKAGE="$BASE_PACKAGE"
        AGENT_PORT=39876
        ;;
    *)
        echo "无效 variant: ${VARIANT}（只允许 debug / release）" >&2
        exit 2
        ;;
esac

[ -n "$OUT" ] || OUT="$ROOT/build/$VARIANT"

VERSION_CODE="$(sed -n 's/^VERSION_CODE=//p' "$VERSION_FILE" | tr -d '[:space:]')"
VERSION_NAME="$(sed -n 's/^VERSION_NAME=//p' "$VERSION_FILE" | tr -d '[:space:]')"
if ! [[ "$VERSION_CODE" =~ ^[0-9]+$ ]]; then
    echo "version.properties 里的 VERSION_CODE 无效: $VERSION_CODE" >&2
    exit 1
fi
[ -n "$VERSION_NAME" ] || VERSION_NAME="1.0"

for tool in aapt2 zipalign apksigner; do
    if [ ! -x "$BUILD_TOOLS/$tool" ]; then
        echo "缺少 Android build-tools 34.0.0 的 $tool：$BUILD_TOOLS" >&2
        echo "请先运行: sdkmanager \"build-tools;34.0.0\"" >&2
        exit 1
    fi
done
if [ ! -f "$ROOT/AndroidManifest.xml" ]; then
    echo "缺少 $ROOT/AndroidManifest.xml" >&2
    exit 1
fi

# ---- 签名材料：先校验，再编译，避免做完无用功 ----
KS=""
ALIAS=""
PASS_FILE=""
TMP_PASS=""

cleanup() {
    if [ -n "$TMP_PASS" ] && [ -f "$TMP_PASS" ]; then rm -f "$TMP_PASS"; fi
}
trap cleanup EXIT

if [ "$VARIANT" = "debug" ]; then
    KS="$HOME/.android/debug.keystore"
    ALIAS="androiddebugkey"
    # 标准 Android Debug 口令是公开的，不属于秘密；仍然只通过文件传递，不进入 argv。
    TMP_PASS="$(mktemp "${TMPDIR:-/tmp}/gpro-debug-pass.XXXXXX")"
    chmod 600 "$TMP_PASS"
    printf '%s\n' "android" > "$TMP_PASS"
    PASS_FILE="$TMP_PASS"
else
    KS="${GPRO_RELEASE_KEYSTORE:-$HOME/Library/Application Support/GProCopilot/signing/gprocopilot-release.p12}"
    ALIAS="${GPRO_RELEASE_KEY_ALIAS:-gprocopilot-release}"
    PASS_FILE="${GPRO_RELEASE_KEYSTORE_PASS_FILE:-}"
    if [ -z "$PASS_FILE" ]; then
        echo "Release 构建失败：未设置 GPRO_RELEASE_KEYSTORE_PASS_FILE。" >&2
        echo "口令必须来自权限 600 的文件，不能出现在命令行参数中。" >&2
        exit 1
    fi
    if [ ! -f "$KS" ]; then
        echo "Release 构建失败：找不到正式 keystore：" >&2
        echo "  $KS" >&2
        echo "本脚本不会自动生成 Release 密钥。请由用户自行生成并备份。" >&2
        exit 1
    fi
    if [ ! -f "$PASS_FILE" ]; then
        echo "Release 构建失败：找不到口令文件：$PASS_FILE" >&2
        exit 1
    fi
    PASS_PERM="$(stat -f '%Lp' "$PASS_FILE" 2>/dev/null || echo unknown)"
    case "$PASS_PERM" in
        600|400) ;;
        *)
            if [ "${GPRO_ALLOW_INSECURE_PASS_FILE:-0}" = "1" ]; then
                echo "警告：口令文件权限为 ${PASS_PERM}，已由 GPRO_ALLOW_INSECURE_PASS_FILE=1 放行。" >&2
            else
                echo "Release 构建失败：口令文件权限必须为 600 或 400（当前 ${PASS_PERM}）" >&2
                exit 1
            fi
            ;;
    esac
fi

# 只有 Debug 允许自动生成签名材料；Release 缺失时在上面已经退出。
if [ "$VARIANT" = "debug" ] && [ ! -f "$KS" ]; then
    mkdir -p "$(dirname "$KS")"
    keytool -genkeypair \
        -keystore "$KS" \
        -storetype PKCS12 \
        -alias "$ALIAS" \
        -keyalg RSA \
        -keysize 2048 \
        -validity 10000 \
        -dname "CN=Android Debug,O=Android,C=US" \
        -storepass:file "$PASS_FILE" \
        -keypass:file "$PASS_FILE" >/dev/null
    chmod 600 "$KS"
    echo "已生成标准 Debug keystore: $KS"
fi

# ---- 清理并准备输出 ----
rm -rf "$OUT"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
mkdir -p "$OUT/classes" "$OUT/dex" "$OUT/apk"

# Debug 变体在构建目录的副本上注入端口，生产源码保持不变。
SRC_DIR="$ROOT/src"
if [ "$VARIANT" = "debug" ]; then
    SRC_DIR="$OUT/src"
    mkdir -p "$SRC_DIR"
    cp -R "$ROOT/src/." "$SRC_DIR/"
    AGENT_JAVA="$SRC_DIR/com/silencelee/agent/AgentService.java"
    PORT_MATCHES="$(grep -c 'public static final int PORT = 39876;' "$AGENT_JAVA" || true)"
    if [ "$PORT_MATCHES" != "1" ]; then
        echo "Debug 构建失败：AgentService.java 中 PORT 常量匹配到 $PORT_MATCHES 处（预期 1 处）。" >&2
        echo "端口注入依赖精确的单行匹配；源码结构变化时必须同步更新 build.sh。" >&2
        exit 1
    fi
    sed 's/public static final int PORT = 39876;/public static final int PORT = 39877;/' \
        "$AGENT_JAVA" > "$AGENT_JAVA.tmp"
    mv "$AGENT_JAVA.tmp" "$AGENT_JAVA"
fi

echo "== javac ($VARIANT) =="
# Android 34 支持 Java 11 字节码；JDK 26 不支持 --release 8，用 11。
javac --release 11 -Xlint:-options \
    -classpath "$PLATFORM" \
    -d "$OUT/classes" \
    $(find "$SRC_DIR" -name '*.java')

echo "== d8 =="
# build-tools 34 自带的 d8 8.2 在 JDK 26 上会 NPE；command-line-tools 里的
# d8 9.x 可以正常工作。优先使用 SDK 内的 d8，其次才是 PATH 与 build-tools。
D8_BIN=""
for candidate in "$SDK/cmdline-tools/latest/bin/d8" "$SDK"/cmdline-tools/*/bin/d8; do
    if [ -x "$candidate" ]; then
        D8_BIN="$candidate"
        break
    fi
done
if [ -z "$D8_BIN" ] && command -v d8 >/dev/null 2>&1; then
    D8_BIN="$(command -v d8)"
fi
if [ -z "$D8_BIN" ] && [ -x "$BUILD_TOOLS/d8" ]; then
    D8_BIN="$BUILD_TOOLS/d8"
fi
if [ -z "$D8_BIN" ]; then
    echo "找不到 d8。请安装 Android SDK 的 cmdline-tools 与 build-tools;34.0.0：" >&2
    echo "  sdkmanager \"cmdline-tools;latest\" \"build-tools;34.0.0\"" >&2
    exit 1
fi
"$D8_BIN" --lib "$PLATFORM" --min-api 26 \
    --output "$OUT/dex" \
    $(find "$OUT/classes" -name '*.class')

echo "== aapt2 link =="
AAPT_ARGS=(
    link
    -o "$OUT/apk/base.apk"
    --manifest "$ROOT/AndroidManifest.xml"
    -I "$PLATFORM"
    --min-sdk-version 26
    --target-sdk-version 34
    --version-code "$VERSION_CODE"
    --version-name "$VERSION_NAME"
)
if [ "$VARIANT" = "debug" ]; then
    AAPT_ARGS+=(--rename-manifest-package "$PACKAGE")
fi
"$BUILD_TOOLS/aapt2" "${AAPT_ARGS[@]}"

echo "== package dex =="
(cd "$OUT/dex" && zip -q "$OUT/apk/base.apk" classes.dex)

echo "== zipalign =="
"$BUILD_TOOLS/zipalign" -f 4 "$OUT/apk/base.apk" "$OUT/apk/aligned.apk"

echo "== sign ($VARIANT) =="
APK_OUT="$OUT/GProCopilotAgent.apk"
# PKCS12 的 store/key 口令相同：不传 --key-pass，apksigner 会回退到 keystore 口令。
"$BUILD_TOOLS/apksigner" sign \
    --ks "$KS" \
    --ks-key-alias "$ALIAS" \
    --ks-pass "file:$PASS_FILE" \
    --out "$APK_OUT" \
    "$OUT/apk/aligned.apk"

echo "== verify =="
VERIFY_OUT="$("$BUILD_TOOLS/apksigner" verify --print-certs "$APK_OUT")"
CERT_DN="$(printf '%s\n' "$VERIFY_OUT" | sed -n 's/^Signer #1 certificate DN: //p' | head -1)"
CERT_SHA="$(printf '%s\n' "$VERIFY_OUT" | sed -n 's/^Signer #1 certificate SHA-256 digest: //p' | head -1 | tr -d ':' | tr 'A-F' 'a-f')"
if [ -z "$CERT_SHA" ]; then
    echo "签名验证失败：无法读取证书 SHA-256" >&2
    exit 1
fi

if [ "$VARIANT" = "release" ]; then
    FP_FILE="$REPO/Scripts/release-cert-sha256.txt"
    EXPECTED=""
    if [ -f "$FP_FILE" ]; then
        EXPECTED="$(grep -vE '^[[:space:]]*(#|$)' "$FP_FILE" | head -1 | tr -d '[:space:]' | tr 'A-F' 'a-f' || true)"
    fi
    if [ -z "$EXPECTED" ]; then
        echo "Release 构建失败：$FP_FILE 尚未填写正式证书指纹。" >&2
        echo "请用户确认正式签名身份后写入证书 SHA-256（公开信息）。" >&2
        exit 1
    fi
    if [ "$CERT_SHA" != "$EXPECTED" ]; then
        echo "Release 构建失败：证书指纹与 Scripts/release-cert-sha256.txt 不一致。" >&2
        echo "  实际: $CERT_SHA" >&2
        echo "  期望: $EXPECTED" >&2
        exit 1
    fi
    case "$CERT_DN" in
        *"CN=GProCopilot Agent"*) ;;
        *) echo "Release 构建失败：证书 DN 不是正式身份：$CERT_DN" >&2; exit 1 ;;
    esac
fi

if [ "$INSTALL_RUNTIME" = "1" ]; then
    echo "== install runtime =="
    mkdir -p "$REPO/Resources/runtime"
    cp "$APK_OUT" "$REPO/Resources/runtime/GProCopilotAgent.apk"
    printf '%s\n' "$VERSION_CODE" > "$REPO/Resources/runtime/agent_version.txt"
fi

echo "OK: $APK_OUT"
echo "    variant=$VARIANT package=$PACKAGE port=$AGENT_PORT"
echo "    versionCode=$VERSION_CODE versionName=$VERSION_NAME"
echo "    certDN=$CERT_DN"
echo "    certSHA256=$CERT_SHA"
