# Contributing to Thumbspan

Reports from other Macs and macOS versions are as useful as code.

## Reporting a problem

Please include:

- the Mac model and macOS version, and whether it has the touchscreen display;
- what you did, what you expected and what happened;
- the relevant part of `~/Library/Logs/thumbspan.log` (menu → Open Log).

The default log holds no typed text. With `logTouchPositions` on, it reveals which keys you pressed, so
read it before posting and turn the switch off afterward.

## Building and testing

```sh
make test         # unit tests and scripted scenes, offscreen
make app          # build/Thumbspan.app
make run          # build, quit any running copy, launch
make preview      # render every layout to build/preview/*.png, no windows
make screenshots  # regenerate docs/images/*.png for the README
make gifs         # regenerate docs/images/*.gif for the README (needs ffmpeg)
make stage        # record the keyboard on a clean desktop; takes over the screen
make demo         # play the README scenes there and record them
make check-live   # play every scene there with real keystrokes and check the text
```

Xcode isn't needed; the Command Line Tools are enough. With only those, use `make test` rather than
`swift test`, which doesn't find the swift-testing macro plugin.

Run `scripts/make-signing-cert.sh` once before your first `make run`, so that macOS keeps the app's
permissions across rebuilds (see Signing in the README).

## Layout of the code

| Path | What is in it |
| --- | --- |
| `Sources/ThumbspanCore` | Pure logic, no AppKit: key layouts (`Layouts`), panel geometry and hit-testing (`PanelGeometry`), press ordering and the accessibility touch rules (`TouchTracker`, `TouchRules`), shift, sticky modifier and layer state (`KeyboardState`), the swipe decoder (`SwipeDecoder`, `Lexicon`) and the spacing and capitalization rules around swiped words (`SwipeComposer`). |
| `Sources/thumbspan` | The menu-bar app: panels and views, drawing (`KeyboardRenderer`, `DisplayOptions`), the controller that ties it together, touch and mouse input (`TouchRecognizer` and `TouchRouter`, `KeyboardView`), key injection, haptics, settings keys (`Settings.swift`). |
| `Sources/Backdrop` | The stand-in desktop drawn behind the keyboard in images, scenes and on the stage. |
| `Sources/stage` | The stage: a separate app for recording Thumbspan and running scenes live. Not part of Thumbspan. |
| `Tests/ThumbspanCoreTests` | Tests for the core library; keep logic that can be tested in the core. |
| `Tests/ThumbspanAppTests` | Scenes: scripted fingers through the app's own touch routing, views and controller. |
| `Resources` | `Info.plist`, the app icon and the word list. |
| `scripts` | Bundling and signing, plus the generators for the word list and icon. |
| `docs/images` | Logo, README header and screenshots. |

[DESIGN.md](DESIGN.md) explains why things work the way they do. If a change makes part of it wrong,
update it in the same pull request.

## Scenes

A scene (`Sources/ThumbspanCore/Scenes.swift`) lists what the fingers do and the text that must come
out. Every scene runs as a test. Those in `Scene.films` are also recorded by `make demo`, and
become GIFs if listed in `scripts/make-gifs.sh`.

Scenes start just after macOS hands a finger to the app, so they can't tell whether touches arrive
at all. After changing touch input, check by hand on a touchscreen Mac:

1. Type with both thumbs overlapping, in the split layout.
2. Drag both halves at the same time.
3. Hold backspace: it repeats, with a click per character if haptics are on.
4. Hold shift: caps lock after half a second.
5. Click a key with the trackpad: one click felt, not two.

## Firm rules

**Nothing that identifies what was typed may reach the log or the disk.** No characters, words, swipe
paths, key labels, key indexes or sides. Kinds of key ("text", "backspace") and counts are fine, but
only through `Log.input`, which is off by default. Positions also need `logTouchPositions`.

**No network access.**

**No new private API.** The trackpad's haptic actuator (`Multitouch.swift`) is the only use. It is
looked up at run time and the app works without it.

## Regenerating the generated files

These are committed, so you only need this after changing their sources.

**Word list** (`Resources/words.txt`). Download `content/2018/en/en_full.txt` from
[FrequencyWords](https://github.com/hermitdave/FrequencyWords), then:

```sh
swift scripts/build-wordlist.swift path/to/en_full.txt Resources/words.txt
```

The result can differ slightly between macOS versions, because it depends on the system spell checker.
Keep the file's header: it carries the CC BY-SA 4.0 attribution. Run `make test` afterward, since the
decoder tests measure accuracy on this list. To exclude a word, see the header of
`scripts/wordlist-blocklist.sha256`.

**App icon** (`Resources/AppIcon.icns`), from `docs/images/logo.svg`:

```sh
scripts/make-icon.sh
```

**README images** (the `.png` and `.gif` files in `docs/images`): `make screenshots` and `make gifs`.

## Style

- Comments say why, or what isn't obvious from the code.
- Comments about undocumented macOS behavior say which version it was seen on.
- Sizes on screen are in millimeters or key pitches, never bare pixels.
- Settings keys live in `DefaultsKey`; thresholds live in a named constant (`PressRules`).
- Values read from user defaults are range-checked: people edit them by hand.

## License

By contributing you agree that your contribution is licensed under the MIT license, as in
[LICENSE](LICENSE).
