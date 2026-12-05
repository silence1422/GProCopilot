#!/bin/bash
# 创建带自定义背景和图标布局的 UDZO DMG，并输出可移植 SHA256。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] || {
    printf '%s\n' 'package_dmg: invalid version (expected X.Y.Z or X.Y.Z-prerelease)' >&2; exit 1;
}
APP="${2:?app bundle required}"
OUT="${3:?output directory required}"
[ -d "$APP" ] || { printf '%s\n' 'package_dmg: app bundle missing' >&2; exit 1; }

SETTINGS="$ROOT/Resources/dmg/dmgbuild-settings.py"
BACKGROUND="$ROOT/Resources/dmg/background.tiff"
[ -s "$SETTINGS" ] || { printf '%s\n' 'package_dmg: DMG layout settings missing' >&2; exit 1; }
[ -s "$BACKGROUND" ] || { printf '%s\n' 'package_dmg: DMG background missing' >&2; exit 1; }
if [ -d "/Volumes/GPro Copilot" ]; then
    printf '%s\n' 'package_dmg: eject the existing "GPro Copilot" volume before packaging' >&2
    exit 1
fi

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
DMG="GProCopilot-${VERSION}-arm64.dmg"
rm -f "$OUT/$DMG"

export GPRO_DMG_APP="$APP"
export GPRO_DMG_BACKGROUND="$BACKGROUND"

if command -v dmgbuild >/dev/null 2>&1; then
    DMGBUILD_KIND=cli
elif python3 -m dmgbuild --help >/dev/null 2>&1; then
    DMGBUILD_KIND=module
else
    printf '%s\n' 'package_dmg: dmgbuild is required (python3 -m pip install --user dmgbuild)' >&2
    exit 1
fi

if [ "$DMGBUILD_KIND" = cli ]; then
    dmgbuild -s "$SETTINGS" "GPro Copilot" "$OUT/$DMG"
else
    python3 -m dmgbuild -s "$SETTINGS" "GPro Copilot" "$OUT/$DMG"
fi
[ -s "$OUT/$DMG" ] || {
    printf '%s\n' 'package_dmg: dmgbuild did not produce an image' >&2; exit 1;
}
(cd "$OUT" && shasum -a 256 "$DMG" > "$DMG.sha256")
printf 'package_dmg: %s\n' "$OUT/$DMG"
