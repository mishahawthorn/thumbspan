#!/bin/sh
# Builds a release binary and wraps it in an app bundle (build/Thumbspan.app, or the path given),
# signed by scripts/sign.sh. The bundle gives the Accessibility permission a stable name
# (io.github.mishahawthorn.thumbspan) instead of attaching it to whatever terminal launched the binary.
set -eu
APP=${1:-build/Thumbspan.app}
cd "$(dirname "$0")/.."

swift build -c release --product thumbspan
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/thumbspan" "$APP/Contents/MacOS/thumbspan"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Word list for swipe typing (one-handed mode).
mkdir -p "$APP/Contents/Resources"
cp Resources/words.txt "$APP/Contents/Resources/words.txt"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
scripts/sign.sh "$APP" io.github.mishahawthorn.thumbspan
