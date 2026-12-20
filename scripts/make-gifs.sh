#!/bin/sh
# Films the scenes in Scenes.swift offscreen and turns each into docs/images/<scene>.gif.
# Nothing is shown or captured: the app draws every frame itself. Needs ffmpeg.
#
#   make-gifs.sh              the ones the README uses
#   make-gifs.sh tour looks   just these
set -eu
cd "$(dirname "$0")/.."
command -v ffmpeg >/dev/null || { echo "make-gifs.sh needs ffmpeg (brew install ffmpeg)" >&2; exit 1; }

[ $# -gt 0 ] || set -- tour one-handed editing looks
FRAMES=build/scenes
rm -rf "$FRAMES"
swift build --product thumbspan
BIN="$(swift build --show-bin-path)/thumbspan"

film() {
    "$BIN" --film-scenes "$FRAMES" "$1" >/dev/null
    # 25 frames a second: GIF delays are whole hundredths, so this plays at true speed.
    ffmpeg -v error -y -framerate 25 -i "$FRAMES/$1/%04d.png" \
        -vf "scale=1000:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
        -loop 0 "docs/images/$1.gif"
    # The still shown instead when motion is reduced: the last frame. (The other GIFs use the
    # images from `make screenshots`.)
    case $1 in editing|looks) cp "$(ls "$FRAMES/$1"/*.png | tail -1)" "docs/images/$1.png" ;; esac
    echo "docs/images/$1.gif ($(du -h "docs/images/$1.gif" | cut -f1 | tr -d ' '))"
}

# All at once: each film only uses one core.
pids=
for name in "$@"; do
    film "$name" &
    pids="$pids $!"
done
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
exit $failed
