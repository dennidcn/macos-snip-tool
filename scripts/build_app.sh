#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MacSnip"
EXECUTABLE_NAME="MacSnip"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"
RESOURCES_DIR="$CONTENTS/Resources"

# Determine version from VERSION env var, latest git tag (stripping leading 'v'), or fallback.
if [[ -z "${VERSION:-}" ]]; then
    if GIT_TAG="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 2>/dev/null)"; then
        VERSION="${GIT_TAG#v}"
    else
        VERSION="1.1.0"
    fi
fi

# Determine monotonic build number (used by Sparkle as sparkle:version / CFBundleVersion).
if [[ -z "${BUILD_NUMBER:-}" ]]; then
    if COMMIT_COUNT="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null)" && [[ "$COMMIT_COUNT" =~ ^[0-9]+$ ]] && [[ "$COMMIT_COUNT" -gt 0 ]]; then
        BUILD_NUMBER="$COMMIT_COUNT"
    else
        BUILD_NUMBER="1"
    fi
fi

UNIVERSAL="${UNIVERSAL:-0}"
SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}(-[A-Za-z0-9.-]+)?$ ]]; then
    echo "Error: invalid VERSION '$VERSION' (expected semver like 1.2.0)" >&2
    exit 1
fi
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "Error: invalid BUILD_NUMBER '$BUILD_NUMBER' (expected positive integer)" >&2
    exit 1
fi
if [[ -n "$SPARKLE_PUBLIC_KEY" && ! "$SPARKLE_PUBLIC_KEY" =~ ^[A-Za-z0-9+/=]+$ ]]; then
    echo "Error: invalid SPARKLE_PUBLIC_KEY (expected base64)" >&2
    exit 1
fi

cd "$ROOT_DIR"
mkdir -p /tmp/swift-mc /tmp/swiftpm-cache /tmp/swiftpm-config /tmp/swiftpm-sec

# On Command Line Tools with macOS 27 SDK, SwiftUI @State requires SwiftUIMacros (Xcode-only);
# fall back to MacOSX26.5.sdk automatically when present.
if [[ -z "${SDKROOT:-}" ]] && [[ ! -f "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ]]; then
    if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]] && [[ "$(xcode-select -p 2>/dev/null || true)" == "/Library/Developer/CommandLineTools" ]]; then
        export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
        echo "Using SDKROOT=$SDKROOT (Command Line Tools without SwiftUIMacros)"
    fi
fi

SWIFT_BUILD_ARGS=(
    -c release
    --disable-sandbox
    --cache-path /tmp/swiftpm-cache
    --config-path /tmp/swiftpm-config
    --security-path /tmp/swiftpm-sec
    -Xswiftc -module-cache-path -Xswiftc /tmp/swift-mc
    -Xcc -fmodules-cache-path=/tmp/swift-mc
)

if [[ "$UNIVERSAL" == "1" ]]; then
    echo "Building $EXECUTABLE_NAME v$VERSION+$BUILD_NUMBER (release, universal arm64 + x86_64)..."
    ARM_SCRATCH="$ROOT_DIR/.build/universal-arm64"
    X86_SCRATCH="$ROOT_DIR/.build/universal-x86_64"

    CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
    SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
    TMPDIR=/tmp \
    swift build "${SWIFT_BUILD_ARGS[@]}" --scratch-path "$ARM_SCRATCH" --arch arm64 --product "$EXECUTABLE_NAME"

    CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
    SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
    TMPDIR=/tmp \
    swift build "${SWIFT_BUILD_ARGS[@]}" --scratch-path "$X86_SCRATCH" --arch x86_64 --product "$EXECUTABLE_NAME"

    ARM_BIN_DIR="$(
        CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
        SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
        TMPDIR=/tmp \
        swift build "${SWIFT_BUILD_ARGS[@]}" --scratch-path "$ARM_SCRATCH" --arch arm64 --show-bin-path
    )"
    X86_BIN_DIR="$(
        CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
        SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
        TMPDIR=/tmp \
        swift build "${SWIFT_BUILD_ARGS[@]}" --scratch-path "$X86_SCRATCH" --arch x86_64 --show-bin-path
    )"
    ARM_BIN="$ARM_BIN_DIR/$EXECUTABLE_NAME"
    X86_BIN="$X86_BIN_DIR/$EXECUTABLE_NAME"
    if [[ ! -f "$ARM_BIN" || ! -f "$X86_BIN" ]]; then
        echo "Error: Release binaries not found at $ARM_BIN or $X86_BIN" >&2
        exit 1
    fi
else
    echo "Building $EXECUTABLE_NAME v$VERSION+$BUILD_NUMBER (release)..."
    CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
    SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
    TMPDIR=/tmp \
    swift build "${SWIFT_BUILD_ARGS[@]}" --product "$EXECUTABLE_NAME"

    BIN_DIR="$(
        CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
        SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
        TMPDIR=/tmp \
        swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path
    )"
    BIN_PATH="$BIN_DIR/$EXECUTABLE_NAME"
    if [[ ! -f "$BIN_PATH" ]]; then
        echo "Error: Release binary not found at $BIN_PATH" >&2
        exit 1
    fi
fi

echo "Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR"
if [[ "$UNIVERSAL" == "1" ]]; then
    lipo -create "$ARM_BIN" "$X86_BIN" -output "$MACOS_DIR/$EXECUTABLE_NAME"
else
    cp "$BIN_PATH" "$MACOS_DIR/$EXECUTABLE_NAME"
fi
chmod +x "$MACOS_DIR/$EXECUTABLE_NAME"
strip -S "$MACOS_DIR/$EXECUTABLE_NAME"

# Embed Sparkle.framework from SwiftPM artifacts.
SPARKLE_FW="$(find "$ROOT_DIR/.build/artifacts" -path "*/macos-*/Sparkle.framework" -type d 2>/dev/null | head -n 1 || true)"
if [[ -z "$SPARKLE_FW" ]]; then
    SPARKLE_FW="$(find "$ROOT_DIR/.build" -name "Sparkle.framework" -type d 2>/dev/null | head -n 1 || true)"
fi
if [[ -z "$SPARKLE_FW" ]]; then
    echo "Error: Sparkle.framework not found under .build" >&2
    exit 1
fi
ditto "$SPARKLE_FW" "$FRAMEWORKS_DIR/Sparkle.framework"

# Generate native .icns icon directly in Swift (PNG-backed Apple ICNS container)
CLANG_MODULE_CACHE_PATH=/tmp/swift-mc SWIFT_MODULECACHE_PATH=/tmp/swift-mc TMPDIR=/tmp swift -module-cache-path /tmp/swift-mc - "$RESOURCES_DIR/AppIcon.icns" <<'SWIFT_ICON'
import AppKit
import ImageIO
import UniformTypeIdentifiers

let outputPath = CommandLine.arguments[1]
let entries: [(Int, String)] = [
    (16, "icp4"),
    (32, "icp5"),
    (32, "ic11"),
    (64, "ic12"),
    (128, "ic07"),
    (256, "ic13"),
    (256, "ic08"),
    (512, "ic14"),
    (512, "ic09"),
    (1024, "ic10")
]

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
var pngCache: [Int: Data] = [:]

func renderPNG(px: Int) -> Data {
    if let cached = pngCache[px] { return cached }
    let s = CGFloat(px)
    let ctx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    let bounds = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.08
    let card = bounds.insetBy(dx: inset, dy: inset)
    let radius = s * 0.22
    let bgPath = NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(
        starting: NSColor(srgbRed: 0.06, green: 0.56, blue: 0.94, alpha: 1.0),
        ending: NSColor(srgbRed: 0.01, green: 0.34, blue: 0.72, alpha: 1.0)
    )!
    gradient.draw(in: bgPath, angle: -55)

    // Subtle dashed snip frame inside the icon
    let dashRect = card.insetBy(dx: s * 0.14, dy: s * 0.14)
    let dashPath = NSBezierPath(roundedRect: dashRect, xRadius: s * 0.08, yRadius: s * 0.08)
    let dashPattern: [CGFloat] = [s * 0.06, s * 0.045]
    dashPath.setLineDash(dashPattern, count: 2, phase: 0)
    dashPath.lineWidth = max(1.5, s * 0.032)
    NSColor.white.withAlphaComponent(0.76).setStroke()
    dashPath.stroke()

    // Crisp SF Symbol scissors centered
    if let sym = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil) {
        let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.36, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let configured = sym.withSymbolConfiguration(cfg) ?? sym
        let aspect = configured.size.width / max(1, configured.size.height)
        let targetH = s * 0.38
        let targetW = targetH * aspect
        let drawRect = NSRect(
            x: (s - targetW) / 2,
            y: (s - targetH) / 2,
            width: targetW,
            height: targetH
        )
        configured.draw(in: drawRect)
    }

    NSGraphicsContext.restoreGraphicsState()

    let cgImg = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cgImg, nil)
    CGImageDestinationFinalize(dest)
    let result = data as Data
    pngCache[px] = result
    return result
}

var body = Data()
for (px, fourCC) in entries {
    let png = renderPNG(px: px)
    var chunkLen = UInt32(8 + png.count).bigEndian
    body.append(fourCC.data(using: .ascii)!)
    body.append(Data(bytes: &chunkLen, count: 4))
    body.append(png)
}

var icns = Data()
var totalLen = UInt32(8 + body.count).bigEndian
icns.append("icns".data(using: .ascii)!)
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputPath))
SWIFT_ICON

rm -rf "$BUILD_DIR/AppIcon.iconset"

# Populate Info.plist safely via PlistBuddy from template.
cp "$ROOT_DIR/Resources/Info.plist.template" "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$CONTENTS/Info.plist"
if [[ -n "$SPARKLE_PUBLIC_KEY" ]]; then
    /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $SPARKLE_PUBLIC_KEY" "$CONTENTS/Info.plist"
fi

# Sign bundle inside-out (per Sparkle 2 signing requirements; avoids deprecated --deep).
# Ad-hoc (-) by default for open-source releases; enables Hardened Runtime automatically when a Developer ID is supplied.
echo "Signing $APP_BUNDLE (identity: $CODESIGN_IDENTITY)..."
CODESIGN_FLAGS=(--force --sign "$CODESIGN_IDENTITY")
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    CODESIGN_FLAGS+=(--options runtime --timestamp)
fi

SPARKLE_DEST="$FRAMEWORKS_DIR/Sparkle.framework"
SPARKLE_VER="$SPARKLE_DEST/Versions/B"
for component in \
    "$SPARKLE_VER/XPCServices/Installer.xpc" \
    "$SPARKLE_VER/XPCServices/Downloader.xpc" \
    "$SPARKLE_VER/Autoupdate" \
    "$SPARKLE_VER/Updater.app" \
    "$SPARKLE_DEST" \
    "$APP_BUNDLE"
do
    if [[ -e "$component" ]]; then
        codesign "${CODESIGN_FLAGS[@]}" "$component"
    fi
done
codesign --verify --strict "$APP_BUNDLE"

echo "Done! Built: $APP_BUNDLE (v$VERSION+$BUILD_NUMBER)"
file "$MACOS_DIR/$EXECUTABLE_NAME"
