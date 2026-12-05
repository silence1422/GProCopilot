#!/bin/bash
# 复制当前配置的已验证运行时，供 Xcode 随后统一签名 App bundle。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "${1:-}" in
    Debug) MODE=debug; INPUT="$ROOT/.build/agent-runtime/debug" ;;
    Release) MODE=release; INPUT="$ROOT/Resources/release_runtime" ;;
    *) printf '%s\n' 'embed_runtime: expected Debug|Release and destination' >&2; exit 1 ;;
esac
DEST="${2:?bundle runtime destination required}"
"$ROOT/Scripts/verify_agent.sh" "$MODE" "$INPUT"
[ -s "$ROOT/Resources/runtime/adb" ] && [ -x "$ROOT/Resources/runtime/adb" ] || {
    printf '%s\n' 'embed_runtime: bundled adb missing or not executable' >&2; exit 1;
}
[ -s "$ROOT/Resources/runtime/adb-NOTICE.txt" ] || {
    printf '%s\n' 'embed_runtime: adb license notice missing' >&2; exit 1;
}
mkdir -p "$DEST"
cp "$ROOT/Resources/runtime/adb-NOTICE.txt" "$DEST/adb-NOTICE.txt"
cp "$INPUT/GProCopilotAgent.apk" "$DEST/GProCopilotAgent.apk"
cp "$INPUT/agent_version.txt" "$DEST/agent_version.txt"
cp "$ROOT/Resources/runtime/adb" "$DEST/adb"
chmod +x "$DEST/adb"
for FILE in LICENSE THIRD_PARTY_NOTICES.md; do
    [ -s "$ROOT/$FILE" ] || {
        printf 'embed_runtime: %s missing from distribution\n' "$FILE" >&2; exit 1;
    }
    cp "$ROOT/$FILE" "$(dirname "$DEST")/$FILE"
done
