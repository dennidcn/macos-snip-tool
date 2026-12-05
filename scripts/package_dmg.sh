#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="${1:-$ROOT_DIR/build/MacSnip.app}"
OUTPUT_DMG="${2:-$ROOT_DIR/build/MacSnip.dmg}"
VOLUME_NAME="${VOLUME_NAME:-MacSnip}"

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "Error: App bundle not found at $APP_BUNDLE"
    exit 1
fi

STAGE_DIR="$(mktemp -d /tmp/macsnip-dmg.XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

echo "Staging $APP_BUNDLE..."
ditto --norsrc "$APP_BUNDLE" "$STAGE_DIR/$(basename "$APP_BUNDLE")"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$OUTPUT_DMG"
echo "Creating $OUTPUT_DMG..."
hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$OUTPUT_DMG"

echo "Verifying $OUTPUT_DMG..."
hdiutil verify "$OUTPUT_DMG"

echo "Done! Created: $OUTPUT_DMG"
