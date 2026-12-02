#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="GeminiSpeak"
BUILD_DIR="$ROOT_DIR/.build-native"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"
SDK="$("$ROOT_DIR/Scripts/select_sdk.sh")"

echo "Using SDK: $SDK ($TARGET)"
echo "Compiling ${APP_NAME}Core + ${APP_NAME} (release)..."

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

cd "$ROOT_DIR"

swiftc -O -whole-module-optimization -swift-version 6 \
    -target "$TARGET" -sdk "$SDK" \
    -module-name GeminiSpeakCore \
    -emit-module -emit-module-path "$BUILD_DIR/GeminiSpeakCore.swiftmodule" \
    -emit-library -static -o "$BUILD_DIR/libGeminiSpeakCore.a" \
    -parse-as-library \
    Sources/GeminiSpeakCore/Models/*.swift \
    Sources/GeminiSpeakCore/Services/*.swift

swiftc -O -swift-version 6 \
    -target "$TARGET" -sdk "$SDK" \
    -I "$BUILD_DIR" -L "$BUILD_DIR" -lGeminiSpeakCore \
    -parse-as-library \
    -framework AppKit \
    -framework SwiftUI \
    -framework AVFoundation \
    -framework Carbon \
    -framework ApplicationServices \
    -framework ServiceManagement \
    Sources/GeminiSpeak/*.swift \
    Sources/GeminiSpeak/UI/*.swift \
    -o "$BUILD_DIR/${APP_NAME}"

echo "Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BUILD_DIR/${APP_NAME}" "$MACOS_DIR/${APP_NAME}"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

# Generate minimalist native macOS app icon (.icns)
ICON_TMP="$(mktemp -d)"
ICONSET_DIR="$ICON_TMP/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

cat > "$ICON_TMP/gen_icon.swift" <<'SWIFT'
import AppKit
import Foundation

let iconsetPath = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

func renderIcon(px: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(px)
    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.16, alpha: 1.0),
        NSColor(calibratedRed: 0.14, green: 0.17, blue: 0.28, alpha: 1.0)
    ])
    gradient?.draw(in: path, angle: 90)

    NSColor.white.withAlphaComponent(0.14).setStroke()
    path.lineWidth = max(1, s * 0.01)
    path.stroke()

    let heights: [CGFloat] = [0.22, 0.44, 0.62, 0.40, 0.24]
    let barWidth = rect.width * 0.075
    let gap = rect.width * 0.055
    let totalW = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    let startX = rect.midX - totalW / 2

    let barGradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.42, green: 0.72, blue: 1.0, alpha: 1.0),
        NSColor(calibratedRed: 0.65, green: 0.56, blue: 1.0, alpha: 1.0)
    ])

    for (idx, hRatio) in heights.enumerated() {
        let barH = rect.height * hRatio
        let x = startX + CGFloat(idx) * (barWidth + gap)
        let y = rect.midY - barH / 2
        let barRect = NSRect(x: x, y: y, width: barWidth, height: barH)
        let barPath = NSBezierPath(roundedRect: barRect, xRadius: barWidth / 2, yRadius: barWidth / 2)
        barGradient?.draw(in: barPath, angle: 45)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (px, filename) in sizes {
    if let data = renderIcon(px: px) {
        let url = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
        try? data.write(to: url)
    }
}
SWIFT

swiftc -sdk "$SDK" -target "$TARGET" -framework AppKit "$ICON_TMP/gen_icon.swift" -o "$ICON_TMP/gen_icon"
"$ICON_TMP/gen_icon" "$ICONSET_DIR"

if command -v iconutil >/dev/null 2>&1; then
    iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
fi
rm -rf "$ICON_TMP"

# Ad-hoc sign with stable bundle identifier for macOS Accessibility permissions
codesign --force --deep --sign - --identifier "com.geminispeak.app" "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Built native macOS app: $APP_BUNDLE"
