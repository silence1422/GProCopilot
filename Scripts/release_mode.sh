#!/bin/bash
# Apple 凭据全空才允许 Ad-hoc；部分配置不允许静默降级。
set -euo pipefail
COUNT=0
for NAME in DEVID_CERT_P12_BASE64 DEVID_CERT_PASSWORD DEVID_SIGNING_IDENTITY \
    APPLE_TEAM_ID APPLE_ID APPLE_APP_SPECIFIC_PASSWORD; do
    if [ -n "${!NAME:-}" ]; then COUNT=$((COUNT + 1)); fi
done
case "$COUNT" in
    0) printf '%s\n' adhoc ;;
    6) printf '%s\n' developer-id ;;
    *) printf '%s\n' 'release: incomplete Apple credentials; configure all six Secrets or none.' >&2; exit 1 ;;
esac
