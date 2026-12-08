#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
INSTALL_APP=1
for arg in "$@"; do
  if [ "$arg" = "--no-install" ]; then
    INSTALL_APP=0
  fi
done
APP_NAME="AcademyDesk"
APP_DIR="$ROOT/build/${APP_NAME}.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

echo "==> Building ${APP_NAME} (${CONFIG})..."
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"
BUNDLE_PATH="$BIN_DIR/${APP_NAME}_${APP_NAME}.bundle"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"

if [ -d "$BUNDLE_PATH" ]; then
  cp -R "$BUNDLE_PATH" "$RES_DIR/"
else
  echo "Warning: SwiftPM resource bundle not found at $BUNDLE_PATH (using direct Academy/ resources copy)"
fi
cp -R "$ROOT/Sources/AcademyDesk/Resources/Academy" "$RES_DIR/Academy"

# Generate minimalist macOS app icon if missing
ICON_ICNS="$ROOT/Resources/AppIcon.icns"
if [ ! -f "$ICON_ICNS" ]; then
  ICONSET_TMP="${ACADEMYDESK_TEMP_DIR:-${TMPDIR:-/tmp}}/academydesk-icon.iconset"
  rm -rf "$ICONSET_TMP"
  mkdir -p "$ICONSET_TMP"
  swift - "$ICONSET_TMP" <<'SWIFT'
import AppKit
let outDir = CommandLine.arguments[1]
let sizes: [(String, Int)] = [
  ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
  ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
  ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
  ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
  ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
]
for (name, px) in sizes {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
  )!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let s = CGFloat(px)
  let rect = NSRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88)
  let bg = NSBezierPath(roundedRect: rect, xRadius: s * 0.21, yRadius: s * 0.21)
  let grad = NSGradient(
    starting: NSColor(srgbRed: 0.13, green: 0.15, blue: 0.22, alpha: 1),
    ending: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.12, alpha: 1)
  )!
  grad.draw(in: bg, angle: -90)

  // Subtle vertical split line
  NSColor.white.withAlphaComponent(0.14).setStroke()
  let split = NSBezierPath()
  split.lineWidth = max(1, s * 0.012)
  split.move(to: NSPoint(x: s * 0.48, y: s * 0.16))
  split.line(to: NSPoint(x: s * 0.48, y: s * 0.84))
  split.stroke()

  // Left: sigma / math symbol
  let sigmaAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: s * 0.36, weight: .bold),
    .foregroundColor: NSColor(srgbRed: 0.35, green: 0.68, blue: 1.0, alpha: 1)
  ]
  let sigma = "∑" as NSString
  let sigSize = sigma.size(withAttributes: sigmaAttrs)
  sigma.draw(at: NSPoint(x: s * 0.27 - sigSize.width / 2, y: s * 0.50 - sigSize.height / 2), withAttributes: sigmaAttrs)

  // Right: smooth glowing ink curve
  let curve = NSBezierPath()
  curve.lineWidth = max(1.5, s * 0.045)
  curve.lineCapStyle = .round
  curve.move(to: NSPoint(x: s * 0.56, y: s * 0.30))
  curve.curve(
    to: NSPoint(x: s * 0.82, y: s * 0.72),
    controlPoint1: NSPoint(x: s * 0.62, y: s * 0.70),
    controlPoint2: NSPoint(x: s * 0.72, y: s * 0.28)
  )
  NSColor(srgbRed: 0.98, green: 0.67, blue: 0.24, alpha: 1).setStroke()
  curve.stroke()

  NSGraphicsContext.restoreGraphicsState()
  if let png = rep.representation(using: .png, properties: [:]) {
    try png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
  }
}
SWIFT
  iconutil -c icns "$ICONSET_TMP" -o "$ICON_ICNS"
  rm -rf "$ICONSET_TMP"
fi
cp "$ICON_ICNS" "$RES_DIR/AppIcon.icns"

# Sign with Apple Development cert if available, otherwise ad-hoc
SIGN_ID="$( (security find-identity -v -p codesigning 2>/dev/null || true) | awk -F'"' '/Apple Development:/ {print $2; exit}' )"
if [ -n "$SIGN_ID" ]; then
  echo "==> Signing with: $SIGN_ID"
  codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
else
  echo "==> Signing ad-hoc"
  codesign --force --deep --sign - "$APP_DIR"
fi

codesign --verify --deep --strict "$APP_DIR"

if [ "$INSTALL_APP" -eq 1 ]; then
  echo "==> Installing to /Applications/${APP_NAME}.app"
  STAGING="/Applications/.${APP_NAME}.app.staging.$$"
  rm -rf "$STAGING"
  cp -R "$APP_DIR" "$STAGING"
  rm -rf "/Applications/${APP_NAME}.app"
  mv "$STAGING" "/Applications/${APP_NAME}.app"
  codesign --verify --deep --strict "/Applications/${APP_NAME}.app"
  echo "==> Done: /Applications/${APP_NAME}.app"
else
  echo "==> Done: $APP_DIR (skipped /Applications install)"
fi
