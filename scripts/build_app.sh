#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MacSnip"
EXECUTABLE_NAME="MacSnip"
BUNDLE_ID="com.macsnip.app"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

# Determine version from VERSION env var, latest git tag (stripping leading 'v'), or fallback.
if [[ -z "${VERSION:-}" ]]; then
    if GIT_TAG="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 2>/dev/null)"; then
        VERSION="${GIT_TAG#v}"
    else
        VERSION="1.1.0"
    fi
fi
BUILD_NUMBER="${BUILD_NUMBER:-1}"
UNIVERSAL="${UNIVERSAL:-0}"

cd "$ROOT_DIR"
mkdir -p /tmp/swift-mc /tmp/swiftpm-cache /tmp/swiftpm-config /tmp/swiftpm-sec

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
    echo "Building $EXECUTABLE_NAME v$VERSION (release, universal arm64 + x86_64)..."
    ARM_SCRATCH="$ROOT_DIR/.build/universal-arm64"
    X86_SCRATCH="$ROOT_DIR/.build/universal-x86_64"

    CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
    SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
    TMPDIR=/tmp \
    swift build "${SWIFT_BUILD_ARGS[@]}" --scratch-path "$ARM_SCRATCH" --arch arm64

    CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
    SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
    TMPDIR=/tmp \
    swift build "${SWIFT_BUILD_ARGS[@]}" --scratch-path "$X86_SCRATCH" --arch x86_64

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
        echo "Error: Release binaries not found at $ARM_BIN or $X86_BIN"
        exit 1
    fi
else
    echo "Building $EXECUTABLE_NAME v$VERSION (release)..."
    CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
    SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
    TMPDIR=/tmp \
    swift build "${SWIFT_BUILD_ARGS[@]}"

    BIN_DIR="$(
        CLANG_MODULE_CACHE_PATH=/tmp/swift-mc \
        SWIFT_MODULECACHE_PATH=/tmp/swift-mc \
        TMPDIR=/tmp \
        swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path
    )"
    BIN_PATH="$BIN_DIR/$EXECUTABLE_NAME"
    if [[ ! -f "$BIN_PATH" ]]; then
        echo "Error: Release binary not found at $BIN_PATH"
        exit 1
    fi
fi

echo "Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
if [[ "$UNIVERSAL" == "1" ]]; then
    lipo -create "$ARM_BIN" "$X86_BIN" -output "$MACOS_DIR/$EXECUTABLE_NAME"
else
    cp "$BIN_PATH" "$MACOS_DIR/$EXECUTABLE_NAME"
fi
chmod +x "$MACOS_DIR/$EXECUTABLE_NAME"
strip -S "$MACOS_DIR/$EXECUTABLE_NAME"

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

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$EXECUTABLE_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppSleepDisabled</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>MacSnip needs Screen Recording access to capture regions, windows, and displays.</string>
</dict>
</plist>
EOF

echo "Ad-hoc signing $APP_BUNDLE..."
codesign --force --sign - "$APP_BUNDLE"

echo "Done! Built: $APP_BUNDLE (v$VERSION)"
