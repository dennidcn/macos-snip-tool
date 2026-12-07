#!/usr/bin/env bash
set -euo pipefail

# Builds a universal MacSnip.app + DMG, generates an EdDSA-signed Sparkle 2 appcast.xml,
# and optionally publishes a GitHub Release with both the DMG and appcast.xml.
#
# Usage:
#   scripts/release.sh --version 1.2.0 [--build <n>] [--sparkle-key <pub-ed-key>] [--account macsnip] [--ed-key-file <path>] [--notes-file <md>] [--publish] [--allow-unsigned]

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION=""
BUILD_NUMBER=""
SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-}"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-macsnip}"
ED_KEY_FILE=""
PUBLISH=false
ALLOW_UNSIGNED=false
NOTES_FILE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --build) BUILD_NUMBER="$2"; shift 2 ;;
        --sparkle-key) SPARKLE_PUBLIC_KEY="$2"; shift 2 ;;
        --account) SPARKLE_ACCOUNT="$2"; shift 2 ;;
        --ed-key-file) ED_KEY_FILE="$2"; shift 2 ;;
        --notes-file) NOTES_FILE="$2"; shift 2 ;;
        --publish) PUBLISH=true; shift ;;
        --allow-unsigned) ALLOW_UNSIGNED=true; shift ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

if [[ -z "$VERSION" ]]; then
    echo "Usage: scripts/release.sh --version <x.y.z> [--build <n>] [--sparkle-key <base64>] [--account <keychain-account>] [--ed-key-file <path>] [--notes-file <md>] [--publish] [--allow-unsigned]" >&2
    exit 1
fi
if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}(-[A-Za-z0-9.-]+)?$ ]]; then
    echo "Error: invalid VERSION '$VERSION' (expected semver like 1.2.0)" >&2
    exit 1
fi

if [[ -z "$BUILD_NUMBER" ]]; then
    if COMMIT_COUNT="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null)" && [[ "$COMMIT_COUNT" =~ ^[0-9]+$ ]] && [[ "$COMMIT_COUNT" -gt 0 ]]; then
        BUILD_NUMBER="$COMMIT_COUNT"
    else
        BUILD_NUMBER="1"
    fi
fi
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "Error: invalid BUILD '$BUILD_NUMBER' (expected positive integer)" >&2
    exit 1
fi
if [[ "$PUBLISH" == true && "$ALLOW_UNSIGNED" == true ]]; then
    echo "Error: refusing to publish an unsigned Sparkle appcast (--publish cannot be combined with --allow-unsigned)." >&2
    exit 1
fi

VERSION="$VERSION" BUILD_NUMBER="$BUILD_NUMBER" UNIVERSAL=1 SPARKLE_PUBLIC_KEY="$SPARKLE_PUBLIC_KEY" \
    "$ROOT_DIR/scripts/build_app.sh"

TAG="v${VERSION}"
DMG_NAME="MacSnip-${TAG}-universal.dmg"
DMG_PATH="$ROOT_DIR/build/$DMG_NAME"
"$ROOT_DIR/scripts/package_dmg.sh" "$ROOT_DIR/build/MacSnip.app" "$DMG_PATH"

shasum -a 256 "$DMG_PATH" > "$ROOT_DIR/build/SHA256SUMS.txt"
DMG_SIZE="$(stat -f%z "$DMG_PATH")"
DMG_URL="https://github.com/dennidcn/macos-snip-tool/releases/download/${TAG}/${DMG_NAME}"
PUB_DATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"

# Locate Sparkle's sign_update helper (bundled inside SwiftPM Sparkle artifacts or on PATH).
SIGN_UPDATE="$(command -v sign_update || true)"
if [[ -z "$SIGN_UPDATE" ]]; then
    SIGN_UPDATE="$(find "$ROOT_DIR/.build" -path "*/Sparkle/bin/sign_update" -type f -perm +111 2>/dev/null | head -n 1 || true)"
fi

ED_SIG_ATTR=""
if [[ -n "$SIGN_UPDATE" ]]; then
    echo "==> Signing DMG for Sparkle appcast..."
    if [[ -n "$ED_KEY_FILE" ]]; then
        SIG_OUT="$("$SIGN_UPDATE" --ed-key-file "$ED_KEY_FILE" "$DMG_PATH")"
    else
        SIG_OUT="$("$SIGN_UPDATE" --account "$SPARKLE_ACCOUNT" "$DMG_PATH")"
    fi
    # sign_update prints: sparkle:edSignature="..." length="..."
    ED_SIG_ATTR="$(echo "$SIG_OUT" | sed -n 's/.*\(sparkle:edSignature="[^"]*"\).*/\1/p')"
fi

if [[ -z "$ED_SIG_ATTR" ]]; then
    if [[ "$ALLOW_UNSIGNED" == true ]]; then
        echo "Warning: writing unsigned appcast.xml (--allow-unsigned was set)." >&2
    else
        echo "Error: Sparkle EdDSA signature was not generated (sign_update missing or Keychain account '$SPARKLE_ACCOUNT' unavailable). Pass --allow-unsigned only for local dry-runs." >&2
        exit 1
    fi
fi

APPCAST_PATH="$ROOT_DIR/build/appcast.xml"
cat > "$APPCAST_PATH" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>MacSnip Changelog</title>
    <link>https://github.com/dennidcn/macos-snip-tool/releases</link>
    <description>Most recent updates to MacSnip for macOS.</description>
    <language>en</language>
    <item>
      <title>MacSnip ${VERSION}</title>
      <pubDate>${PUB_DATE}</pubDate>
      <sparkle:version>${BUILD_NUMBER}</sparkle:version>
      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="${DMG_URL}" length="${DMG_SIZE}" type="application/octet-stream" ${ED_SIG_ATTR}/>
    </item>
  </channel>
</rss>
EOF

echo "==> Wrote $APPCAST_PATH"

if [[ "$PUBLISH" == true ]]; then
    ARGS=("release" "create" "$TAG" "$DMG_PATH" "$APPCAST_PATH" "--title" "MacSnip $TAG")
    if [[ -n "$NOTES_FILE" ]]; then
        ARGS+=("--notes-file" "$NOTES_FILE")
    else
        ARGS+=("--generate-notes")
    fi
    gh "${ARGS[@]}"
fi
