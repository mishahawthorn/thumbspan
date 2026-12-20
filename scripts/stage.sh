#!/bin/sh
# The stage: a plain full-screen desktop for recording Thumbspan, and for running its scenes for
# real. It takes over the screen, quits a running Thumbspan first and reopens it afterward.
#
#   stage.sh                          use it by hand: buttons to record, clear, change layout
#   stage.sh --record films           play the README scenes and record each one
#   stage.sh all                      play every scene and check the text, without recording
#   stage.sh split,select-all         just these (names in Sources/ThumbspanCore/Scenes.swift)
#
# Scenes type only into the stage, and stop if it loses focus. Recordings hold the stage's and
# Thumbspan's windows and nothing else. Recording needs the Screen Recording permission for
# Thumbspan Stage, asked for the first time.
set -eu
cd "$(dirname "$0")/.."
DIR=build/stage
RECORD=
if [ "${1:-}" = --record ]; then RECORD=1; shift; fi
SCENES=${1:-}
if [ -n "$RECORD" ] && [ -z "$SCENES" ]; then echo "stage.sh --record needs scenes, such as films" >&2; exit 2; fi

# A copy of its own, so a Thumbspan running from build/ isn't replaced under its feet.
scripts/bundle.sh "$DIR/Thumbspan.app"
swift build -c release --product stage
APP="$DIR/Thumbspan Stage.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/stage" "$APP/Contents/MacOS/stage"
cp Resources/stage/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
scripts/sign.sh "$APP" io.github.mishahawthorn.thumbspan.stage

if [ "${BUILD_ONLY:-}" = 1 ]; then exit 0; fi
if [ -z "$SCENES" ]; then exec open -n "$APP"; fi

RESULTS=$PWD/$DIR/results.txt
rm -f "$RESULTS"
# `open`, not the binary: permissions then belong to the stage rather than to this terminal.
if [ -n "$RECORD" ]; then
    open -n -W "$APP" --args --scenes "$SCENES" --results "$RESULTS" --recordings "$PWD/$DIR/recordings"
    echo "recordings are in $DIR/recordings"
else
    open -n -W "$APP" --args --scenes "$SCENES" --results "$RESULTS"
fi
cat "$RESULTS"
# "done" is the last line of a run that wasn't cut short.
grep -qx done "$RESULTS" && grep -q '^PASS' "$RESULTS" && ! grep -q '^FAIL' "$RESULTS"
