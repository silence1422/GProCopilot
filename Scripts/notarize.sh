#!/bin/bash
# notarytool 的退出码不代替业务状态；只有 Accepted 才允许后续装订。
set -euo pipefail
ARTIFACT="${1:?artifact required}"
RESULT="$(mktemp "${TMPDIR:-/tmp}/gpro-notary.XXXXXX")"
trap 'rm -f "$RESULT"' EXIT
xcrun notarytool submit "$ARTIFACT" --apple-id "${APPLE_ID:?}" --team-id "${APPLE_TEAM_ID:?}" \
    --password "${APPLE_APP_SPECIFIC_PASSWORD:?}" --wait --output-format json > "$RESULT"
python3 -I - "$RESULT" <<'PY'
import json, sys
with open(sys.argv[1]) as stream:
    result = json.load(stream)
if result.get('status') != 'Accepted':
    sys.exit('notarize: not accepted; inspect the submission in Apple Developer tools.')
print('notarize: Accepted')
PY
