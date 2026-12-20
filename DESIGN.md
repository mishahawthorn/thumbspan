# Design notes

How Thumbspan works and why. Statements about macOS are observations from one 14-inch MacBook Pro
with the touchscreen display on macOS 27.2.1, unless another version is given; Apple documents
little of this.

## Structure

`ThumbspanCore` holds the logic with no AppKit: layouts, geometry and hit-testing, press ordering,
shift and modifier state, the swipe decoder. Most tests are there. `thumbspan` is the menu-bar app
around it: windows, drawing, input and key posting.

The iPad keyboard can't be reused. Its classes exist in the Mac Catalyst copy of UIKit, but the
key layouts and swipe decoder aren't shipped, and it would only appear inside a single Catalyst app.

## Windows

Each keyboard panel is a non-activating `NSPanel` that can't become key or main, so touching it
never takes focus from the app being typed into. Panels sit at the assistive-technology window
level, on all Spaces and over full-screen apps (and, as a side effect, the screen saver).

While the keyboard is hidden, a small draggable tab at the screen edge brings it back. A gesture
such as a two-thumb double tap doesn't work for this: the touches also click whatever is underneath.

## Touch input

How macOS 27 delivers a finger on the screen depends on the view:

- **Without a gesture recognizer**, the view gets ordinary mouse events: one pointer for the whole
  screen, indistinguishable from a click. Its own `touchesBegan(with:)` is never called.
- **With an `NSGestureRecognizer` that allows direct touches**, the recognizer gets every finger as
  its own `NSTouch`, even after it slides off the view. The view gets no mouse events for them.
- A second finger on *another* panel is only delivered if `exclusiveGestureBehavior` (new in
  macOS 27) is `.notExclusive` on the views.
- While a finger is down, only timers in the common run-loop modes fire.
- Trackpad and mouse clicks always arrive as mouse events.
- MultitouchSupport and `IOHIDEventSystem` clients get nothing from the touchscreen.

So each panel has a `TouchRecognizer` that recognizes nothing and passes every finger to
`TouchRouter`, which assigns it to the panel it landed on and drops duplicates. Fingers and the
mouse pointer then share the same press handling, each press with its own state. That is what lets
two thumbs type, or drag both halves, at once.

Hiding the keyboard, sleep, screen lock and a user switch cancel all presses in flight. Key repeat
also stops after about 10 s, in case a release is never delivered.

## Typing rules

These follow the iPad:

- Letters are typed on release, using the key under the finger at that moment, so you can slide to
  correct.
- A new touch first commits every earlier pending one, oldest first. Overlapping thumbs therefore
  type in the order they landed. One tracker covers both halves.
- Backspace, shift, modifiers, arrows and layer keys act on touch-down. Backspace and arrows repeat
  at the rate set in System Settings → Keyboard.

There are no dead gaps between keys. Each split half also has a hidden column past its inner edge
that types the other half's nearest letters. Presses on hidden keys, or just outside a key, are
ambiguous: lifting in place types the key, sliding onto a key presses that one, and moving further
drags the panel. Background further out drags at once. One known gap: a near miss on backspace
deletes once and doesn't repeat.

## Sizes

Key sizes and panel positions are stored in millimeters and converted using the display's physical
size, so display scaling doesn't change them. A panel keeps its size on every layer, so switching
layers never moves a key under a held thumb. One-handed keys are 0.72 times the split size, which
makes that keyboard about 72 mm wide by default.

Stored values are range-checked and panels are kept on screen, so an edited default can't lose the
keyboard.

## Posting keys

- Characters the current layout produces plain or with Shift are posted as real key codes, which
  also work in terminals. Anything else is posted as a Unicode string.
- Shortcuts, Tab, Escape and arrows are always key codes. ⌘C uses wherever the layout puts C; on
  layouts without Latin letters it uses the US position, as physical shortcuts do.
- Modifier flags ride on the key's own events, so no modifier can be left held. The cost is that
  ⌘Tab can't hold the app switcher open, and apps that read live modifier state (virtual machines,
  remote desktops, some games) may miss the modifiers.
- Dead keys are left out of the map, so accented characters are typed directly.

Known limits: Unicode strings carry key code 0, so apps that read key codes may see an "a".
Input methods (Japanese, Pinyin) receive the key codes as typed letters.

## Privacy

The log never contains characters, words, swipe paths or which modifier or arrow was used. By
default it records only what the app did: launched, shown, hidden, permission changes, errors. Two
debugging switches, both off by default, add more:

- `logInput`: one line per press, with how it arrived and what kind of key it was. Space counts as
  text, so word lengths don't show. Swipes log point and candidate counts and decode time.
- `logTouchPositions`: also where presses landed, which does reveal the keys.

The physical-keyboard monitor, used to hide the keyboard and reset the swipe context, ignores
events Thumbspan posted (they carry a marker) and compares the key code only with the ⌃⌥K shortcut.

## Haptics

The touchscreen has no actuator, so clicks come from the trackpad's. The public API generally
plays only while a finger is on the trackpad, so Thumbspan drives the actuator through the private
MultitouchSupport framework, as [HapticKey](https://github.com/niw/HapticKey) does. This is the
app's only private API. Its symbols are looked up at run time, with the public API as the fallback.

Only fingers on the screen get a click, since the trackpad already clicks by itself. Each key
repeat clicks too, so you can count deletions by feel. Waveform 6 is the strongest available;
"Extra strong" plays it twice, 25 ms apart.

## Swipe typing

A press on a letter that moves more than 0.7 key widths becomes a swipe; shorter slides are still
taps. While a word is being swiped, new presses are ignored.

**Decoder.** `SwipeDecoder` compares the path with each word's ideal path through its key centers
(the SHARK2 approach) and weighs in word frequency. Words that trace the same line (*or*/*our*,
*to*/*too*) can't be told apart, so when one wins the other is always the first alternative. The
weights were tuned on simulated swipes.

**Word list.** 50,000 words from FrequencyWords, filtered with the system spell checker, plus
contractions. Slurs are excluded by a list of hashes, which keeps the words themselves out of plain
sight in the repository.

**Spacing.** Thumbspan can't read the text field, so it relies only on what it typed itself since
the caret last could have moved: a click elsewhere, a physical key press, an app or Space switch,
an arrow or a shortcut all clear that context. With context, a swiped word gets a leading space
where needed, never a trailing one, and a capital at the start of a sentence. Without it, neither.

**Undo and alternatives.** Backspace after a swipe deletes the word, and tapping an alternative
replaces it. Both delete a known number of characters, which is only safe if every caret move is
seen. They are therefore off without Input Monitoring, and while Secure Event Input is on (password
fields, for example). Secure Event Input has no notification, so it is polled twice a second while the
keyboard is visible.

## Modifiers and navigation

Tab, Escape, the arrows and ⌘ ⌃ ⌥ are on a layer of their own, reached from `123`.

- Modifiers are sticky, as in macOS Sticky Keys. A tap applies to the next key; a double tap or a
  half-second hold locks. The hold only counts if nothing else is pressed, so holding shift while
  typing with the other thumb doesn't turn on caps lock.
- They stay on across layers, so a latched ⌘ can reach the letters. The strip above the keys shows
  what is on: outlined for the next key, filled for locked.
- Tapping a modifier doesn't return to the letters. The second tap of a double tap would land on a
  letter and run a shortcut.
- Caps lock adds no ⇧ to shortcuts, unlike Sticky Keys. Otherwise ⌘Q with caps lock on would be
  ⌘⇧Q, which logs out.
- Sleep, screen lock and a user switch turn every modifier off.

## Accessibility

**Display settings.** Increase Contrast, Reduce Transparency and Differentiate Without Color are
followed live from System Settings. Every drawing choice is in one value, `DisplayOptions`, so the
preview renderer can draw each variant. Labels have a contrast of at least 4.5:1 in the standard
look and 8:1 with Increase Contrast.

**Touch rules.** Three options for tremor or imprecise touches, off by default:

- *Type Key Where Finger Lands*: sliding no longer changes the key.
- *Ignore Brief Touches* (like Slow Keys): a press counts only after a set time. The click, the
  highlight and any touch-down action wait until then. All presses wait equally, so the order they
  are typed in doesn't change.
- *Ignore Repeated Taps* (like Bounce Keys): a second press on the same key is ignored for a set
  time after the first lifts.

With longer settings a double tap on shift may not register; holding shift still locks it.

## Permissions

Accessibility is needed to post keys and Input Monitoring to notice the physical keyboard. macOS
ties both to the code signature, so `scripts/make-signing-cert.sh` creates a self-signed identity
that stays the same across rebuilds.

**macOS 27.3** can limit typing to chosen apps. Checked in a virtual machine, not on a touchscreen Mac:

- Nothing prompts at launch. The permission is granted in System Settings.
- With Choose Apps, events posted at `.cghidEventTap` are dropped even for a chosen app, while those
  posted at `.cgSessionEventTap` arrive. `KeyInjector` uses the latter only while typing is limited.
- No single call identifies limited access. `AXIsProcessTrusted` is also true for a partial grant.
  `CGPreflightPostEventAccess` is false for one, but keeps its first answer for the life of the
  process. `TypingPermission` therefore starts a short-lived copy of the app to ask again when
  something suggests the answer has changed.

## Scenes and the stage

A scene scripts what the fingers do and the text that must come out. The same scenes run in two ways:

- **Offscreen** (`make test`, `make gifs`): the real router, views and controller on a virtual clock,
  typing into a small text model. Frames are identical between runs on the same macOS version.
- **Live** (`make demo`, `make check-live`): on the stage, a separate full-screen app with a real text
  view. It runs its own copy of Thumbspan with temporary settings, and the keystrokes go only to
  the stage.

The stage also records by hand (`make stage`). It captures only its own and Thumbspan's windows, and
while recording it sits above notifications so none can take a touch. It is a separate app so that
the keyboard contains no screen recording code.

Scripted fingers enter at `TouchRouter`, after AppKit's hand-off, so scenes can't show whether macOS
delivers touches. XCUITest doesn't help: with Xcode 27.3, `click()` arrives as mouse events, but
`tap()` delivers nothing. [CONTRIBUTING.md](CONTRIBUTING.md) has a manual checklist instead.

## Ideas

- Tune the decoder on real swipes, with a local, opt-in recorder.
- Use the previous word to rank candidates, and learn new words locally.
- Swipe across both split halves.
- Curve the rows along the thumb's arc.
