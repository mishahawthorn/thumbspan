#!/bin/sh
# Rebuilds Resources/AppIcon.icns from docs/images/logo.svg. Only needed after changing the
# logo: the .icns is committed. Rasterizes the SVG with AppKit (transparent background), then
# sips and iconutil make the sizes.
set -eu
cd "$(dirname "$0")/.."

WORK=$(mktemp -d "${TMPDIR:-/private/var/tmp}/thumbspan-icon.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
SRC="$WORK/logo.png"

cat > "$WORK/render.swift" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
guard let image = NSImage(contentsOf: URL(fileURLWithPath: args[1])),
      let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
NSGraphicsContext.current = context
image.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
context.flushGraphics()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: args[2]))
SWIFT
swift "$WORK/render.swift" docs/images/logo.svg "$SRC"
[ -f "$SRC" ] || { echo "could not rasterize docs/images/logo.svg" >&2; exit 1; }

SET="$WORK/AppIcon.iconset"
mkdir "$SET"
for size in 16 32 128 256 512; do
    double=$((size * 2))
    sips -z "$size" "$size" "$SRC" --out "$SET/icon_${size}x${size}.png" >/dev/null
    sips -z "$double" "$double" "$SRC" --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
echo "wrote Resources/AppIcon.icns"
