#!/bin/bash
# 校验分发 APK 的签名、包名、源码版本和正式证书指纹，不访问私钥。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/Scripts/android_sdk.sh"
MODE="${1:-}"
DIR="${2:-}"
fail() { printf 'verify_agent: %s\n' "$*" >&2; exit 1; }
case "$MODE" in
    debug) EXPECTED_PACKAGE=com.silencelee.agent.debug ;;
    release) EXPECTED_PACKAGE=com.silencelee.agent ;;
    *) fail 'usage: verify_agent.sh debug|release <runtime-directory>' ;;
esac
APK="$DIR/GProCopilotAgent.apk"
VER="$DIR/agent_version.txt"
[ -s "$APK" ] || fail "missing or empty APK: $APK"
[ -s "$VER" ] || fail "missing or empty version: $VER"
SDK="$(detect_android_sdk)"
TOOLS="$SDK/build-tools/34.0.0"
[ -x "$TOOLS/aapt2" ] && [ -x "$TOOLS/apksigner" ] || fail 'Android build-tools 34.0.0 unavailable'
BADGING="$("$TOOLS/aapt2" dump badging "$APK")" || fail 'cannot read APK metadata'
PACKAGE="$(printf '%s\n' "$BADGING" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")"
CODE="$(printf '%s\n' "$BADGING" | sed -n "s/^package: .*versionCode='\([0-9][0-9]*\)'.*/\1/p")"
VERSION="$(tr -d '[:space:]' < "$VER")"
SOURCE_CODE="$(sed -n 's/^VERSION_CODE=//p' "$ROOT/tools/device_agent/version.properties" | tr -d '[:space:]')"
[ "$PACKAGE" = "$EXPECTED_PACKAGE" ] || fail "wrong package: $PACKAGE (expected $EXPECTED_PACKAGE)"
[[ "$VERSION" =~ ^[0-9]+$ ]] && [ "$VERSION" = "$CODE" ] || fail 'APK/version file mismatch'
[ "$VERSION" = "$SOURCE_CODE" ] || fail 'APK/source version mismatch'
CERTIFICATE="$("$TOOLS/apksigner" verify --print-certs "$APK")" || fail 'invalid APK signature'
if [ "$MODE" = release ]; then
    EXPECTED="$(grep -vE '^[[:space:]]*(#|$)' "$ROOT/Scripts/release-cert-sha256.txt" | tr -d '[:space:]' | tr 'A-F' 'a-f')"
    [[ "$EXPECTED" =~ ^[a-f0-9]{64}$ ]] || fail 'invalid pinned certificate fingerprint'
    ACTUAL="$(printf '%s\n' "$CERTIFICATE" | sed -n 's/^Signer #1 certificate SHA-256 digest: //p' | tr -d ':' | tr 'A-F' 'a-f')"
    [ "$ACTUAL" = "$EXPECTED" ] || fail 'certificate fingerprint mismatch'
    DN="$(printf '%s\n' "$CERTIFICATE" | sed -n 's/^Signer #1 certificate DN: //p')"
    case "$DN" in
        *'CN=GProCopilot Agent'*) ;;
        *) fail 'wrong release certificate identity' ;;
    esac
fi
printf 'verify_agent: %s OK (package=%s, versionCode=%s)\n' "$MODE" "$PACKAGE" "$VERSION"
