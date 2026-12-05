#!/bin/bash
# Prepare the release Agent runtime for CI and Release.
#
# All three AGENT_* credentials set:
#   build a fresh release APK from the current source, sign it with the
#   supplied keystore, verify package/version/fingerprint, and print the
#   resulting runtime directory.
# All three unset:
#   verify the committed pre-signed fallback in Resources/release_runtime/.
# Partial configuration:
#   fail rather than silently choosing a path.
#
# Secrets are written to a 700 directory and 600 files, never passed in
# argv. The temporary signing directory is removed on every exit path.
#
# The verified runtime directory is printed on stdout; all build/verify
# output goes to stderr so callers can capture the path safely.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REQUIRE_CREDENTIALS=0
for argument in "$@"; do
    case "$argument" in
        --require-credentials) REQUIRE_CREDENTIALS=1 ;;
        *) printf 'prepare_agent_release: unknown argument: %s\n' "$argument" >&2; exit 2 ;;
    esac
done

FIELDS=(AGENT_KEYSTORE_P12_BASE64 AGENT_KEYSTORE_PASSWORD AGENT_KEY_ALIAS)
COUNT=0
for name in "${FIELDS[@]}"; do
    if [ -n "${!name:-}" ]; then COUNT=$((COUNT + 1)); fi
done

if [ "$REQUIRE_CREDENTIALS" = 1 ] && [ "$COUNT" -ne 3 ]; then
    printf '%s\n' 'prepare_agent_release: Android signing credentials are required but incomplete.' >&2
    printf '%s\n' 'Configure AGENT_KEYSTORE_P12_BASE64, AGENT_KEYSTORE_PASSWORD and AGENT_KEY_ALIAS.' >&2
    exit 1
fi

case "$COUNT" in
    0)
        RUNTIME="$ROOT/Resources/release_runtime"
        "$ROOT/Scripts/verify_agent.sh" release "$RUNTIME" >&2
        printf '%s\n' "$RUNTIME"
        ;;
    3)
        OUT="${GPRO_RELEASE_RUNTIME_DIR:-$ROOT/.build/agent-runtime/release}"
        case "$OUT" in /*) ;; *) OUT="$ROOT/$OUT" ;; esac
        SIGNING_DIR="${GPRO_AGENT_SIGNING_DIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/gpro-agent-signing}"
        case "$SIGNING_DIR" in /*) ;; *) SIGNING_DIR="$ROOT/$SIGNING_DIR" ;; esac
        case "$OUT/" in
            "$SIGNING_DIR"/*)
                printf '%s\n' 'prepare_agent_release: runtime output must not be inside the signing directory.' >&2
                exit 1
                ;;
        esac

        cleanup() { rm -rf "$SIGNING_DIR"; }
        trap cleanup EXIT
        trap 'exit 130' INT
        trap 'exit 143' TERM

        rm -rf "$SIGNING_DIR"
        umask 077
        mkdir -p "$SIGNING_DIR"
        chmod 700 "$SIGNING_DIR"
        printf '%s' "$AGENT_KEYSTORE_P12_BASE64" | base64 --decode > "$SIGNING_DIR/agent.p12"
        printf '%s\n' "$AGENT_KEYSTORE_PASSWORD" > "$SIGNING_DIR/pass"
        chmod 600 "$SIGNING_DIR/agent.p12" "$SIGNING_DIR/pass"
        [ -s "$SIGNING_DIR/agent.p12" ] || {
            printf '%s\n' 'prepare_agent_release: decoded keystore is empty.' >&2
            exit 1
        }

        ALIAS="$AGENT_KEY_ALIAS"
        # Do not leak the raw CI secrets into the build tool's environment;
        # the child only needs the temporary files and the alias.
        unset AGENT_KEYSTORE_P12_BASE64 AGENT_KEYSTORE_PASSWORD AGENT_KEY_ALIAS
        mkdir -p "$OUT"
        GPRO_RELEASE_KEYSTORE="$SIGNING_DIR/agent.p12" \
        GPRO_RELEASE_KEY_ALIAS="$ALIAS" \
        GPRO_RELEASE_KEYSTORE_PASS_FILE="$SIGNING_DIR/pass" \
            "$ROOT/tools/device_agent/build.sh" --variant release --output "$OUT" >&2
        unset ALIAS
        sed -n 's/^VERSION_CODE=//p' "$ROOT/tools/device_agent/version.properties" > "$OUT/agent_version.txt"
        "$ROOT/Scripts/verify_agent.sh" release "$OUT" >&2
        printf '%s\n' "$OUT"
        ;;
    *)
        printf '%s\n' 'prepare_agent_release: incomplete Android signing credentials; configure all three or none.' >&2
        exit 1
        ;;
esac
