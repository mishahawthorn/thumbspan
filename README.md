<p align="center">
  <img src="docs/images/header.svg" alt="Thumbspan: an on-screen keyboard for touchscreen Macs" width="880">
</p>

Thumbspan is an on-screen keyboard for the touchscreen MacBook Pro. Hold the laptop like a
tablet and type with your thumbs: either two halves in the bottom corners of the screen, or one
compact keyboard on one side that you can also swipe words on. It lives in the menu bar, floats
over every app, and types into whichever one has focus.

macOS has its own on-screen keyboard, the Accessibility Keyboard, but it is built for a pointer
rather than for thumbs.

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/split.png">
  <img src="docs/images/tour.gif" alt="A quick tour: typing with two thumbs, swiping words with one, fixing a wrong guess with a tap, moving both halves at once, selecting a word with the arrow keys, changing size and opacity, and high contrast with larger labels">
</picture>

<sub>The animations are drawn by the app itself from scripted fingers (the blue dots), not recorded
from a screen.</sub>

> **Status: early.** Thumbspan has been used on one machine, a 14-inch MacBook Pro with the
> touchscreen display on macOS 27.2.1. Reports from other Macs are welcome.

## What it does

- **Type with two thumbs.** Half a keyboard in each bottom corner. Presses can overlap, as they do
  when you type fast on a tablet.
- **Swipe with one.** A full QWERTY keyboard about 72 mm wide, for either hand. Slide across the
  letters of a word and pick from two alternatives if the guess is wrong.
- **Feel every key.** The trackpad clicks for each tap, and for each repeated backspace, so you can
  feel how much you deleted.
- **Put it anywhere.** Drag either half by its background, or both at once.
- **Use shortcuts.** Tab, Escape, arrows and sticky ⌘ ⌃ ⌥, so no shortcut needs two fingers.
- **Correct as you type.** Letters are typed when you lift, so you can slide to the right key first.
- **Fit it to your hands.** Keys from 8.5 to 17 mm, and adjustable opacity.
- **Make it easier to see and press.** High contrast, larger labels and touch rules for tremor (see
  [Accessibility](#accessibility)).
- **Keep it out of the way.** It hides when you use the physical keyboard, and comes back with ⌃⌥K
  or a tap on a small floating tab.
- **Keep it private.** No network access, and nothing you type is stored (see [Privacy](#privacy)).

### A closer look

**Swiping.** Words get their own spaces, and the strip above the keys offers alternatives.

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/one-handed.png">
  <img src="docs/images/one-handed.gif" alt="One-handed layout: three words are swiped, with alternatives in a strip above the keys">
</picture>

**Fixing text.** Two taps keep ⌥ on, so the arrow keys go word by word; shift selects one.

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/editing.png">
  <img src="docs/images/editing.gif" alt="Changing a word in the middle of a sentence with the option, shift and arrow keys">
</picture>

**Adjusting it.** Bigger or smaller keys, opacity down to 40%, high contrast and larger labels.

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/looks.png">
  <img src="docs/images/looks.gif" alt="The keyboard getting larger, smaller, see-through, and then high contrast with larger labels">
</picture>

## Requirements

- A Mac with a touchscreen. On other Macs you can click the keys, which is enough to try it out.
- macOS 14 or later, though it has only been used on macOS 27.
- To build it, the macOS 27 SDK. The Command Line Tools for Xcode 27 are enough
  (`xcode-select --install`).

## Install

There are no prebuilt downloads yet. Build it from source:

```sh
git clone https://github.com/mishahawthorn/thumbspan.git
cd thumbspan
scripts/make-signing-cert.sh   # once; recommended, see Signing below
make run                       # builds build/Thumbspan.app and opens it
```

### Permissions

Thumbspan needs two permissions (System Settings → Privacy & Security):

| Permission | Used for | Without it |
| --- | --- | --- |
| **Accessibility** | Typing into other apps | The keyboard draws and responds, but nothing is typed |
| **Input Monitoring** | Noticing when the physical keyboard is used | No auto-hide, swipe alternatives or whole-word delete |

If typing isn't fully allowed, the menu bar icon shows a "!" and the menu has an item that opens the
right settings page.

#### On macOS 27.3 and later

macOS no longer asks for Accessibility at launch. Choose **Grant Typing Permission…** from the menu,
press **+** and pick Thumbspan. Then choose one:

- **Choose Apps** lets Thumbspan type only into the apps you add. Set each one to Always, or to Ask
  First to be asked when you first type there. Keystrokes meant for other apps are dropped, and the
  "!" stays as a reminder.
- **Override System Protections** lets it type everywhere. macOS shows five warnings and asks for
  your password.

Choose Apps is safer if you only need the keyboard in a few apps, since the override covers far more
than typing. To switch to the override later, remove Thumbspan with **−** first.

### Signing

macOS ties permissions to the app's code signature. Without a signing certificate, every rebuild
gets a new signature and the permissions stop working, even though System Settings still shows them
as on.

`scripts/make-signing-cert.sh` creates a self-signed certificate, "Thumbspan Dev", in your login
keychain, and later builds use it. It is used only to sign Thumbspan, and its private key can't be
exported.

If you skip the script, reset the permissions after each rebuild and grant them again. Do the same
once if you run the script after already granting them:

```sh
tccutil reset Accessibility io.github.mishahawthorn.thumbspan
tccutil reset ListenEvent io.github.mishahawthorn.thumbspan
```

## Using it

Settings are in the menu bar, under the keyboard icon.

| To | Do this |
| --- | --- |
| Show or hide the keyboard | ⌃⌥K, the menu, the hide key (bottom right) or the floating tab |
| Switch layout | Menu → Layout |
| Move the keyboard | Drag its background, such as the strip above the keys. Menu → Reset Positions undoes it |
| Type a capital | Tap shift; double-tap or hold it for caps lock |
| Type numbers and symbols | `123` and `#+=` |
| Correct a mis-aimed tap | Slide to the right key before lifting |
| Use Tab, Escape or the arrows | `123`, then `⌘ ←` |
| Use a shortcut | On the same layer, tap the modifiers, then the key. ABC goes to the letters and keeps them on |
| Keep a modifier on | Double-tap or hold it; tap again to release |
| Select text | Shift, then an arrow |
| Swipe a word (one-handed) | Start on the first letter, slide through the rest, lift on the last |
| Pick another word | Tap an alternative above the keys |
| Delete a swiped word | Backspace right after the swipe |
| Change size, opacity or haptics | Menu → Key Size, Opacity, Haptics |
| Change the repeat speed | System Settings → Keyboard |

Good to know:

- **Spaces are added before swiped words, not after.** Thumbspan can't read the text field, so after
  you click somewhere else or switch apps, type the first space yourself.
- **Some swipes will be guessed wrong.** The decoder doesn't look at context, so words with the same
  path (*to*/*too*, *of*/*off*) are decided by how common they are.
- **Haptics come through the palm rest**, not the screen. For stronger clicks, set System Settings →
  Trackpad → Click to Firm.

## Accessibility

Thumbspan can help if a physical keyboard is hard to use, for example with one hand, limited reach,
tremor or low vision.

- **Display settings.** It follows Increase Contrast, Reduce Transparency and Differentiate Without
  Color in System Settings → Accessibility → Display. It has no animations.
- **Big keys and labels.** Keys go up to 17 mm, and Menu → Accessibility → Larger Labels makes labels
  about a third bigger.
- **No two-finger shortcuts.** Modifiers are sticky: tap ⌘, then C. The strip above the keys shows
  which are on, outlined for the next key or filled for locked.
- **No double taps needed.** Holding shift or a modifier for half a second locks it.
- **Touch rules**, in Menu → Accessibility, all off by default:
  - *Type Key Where Finger Lands*: sliding as you lift doesn't change the key.
  - *Ignore Brief Touches*: a key counts only once held for the time you choose. You feel the click
    when it does.
  - *Ignore Repeated Taps*: a quick second tap on the same key is ignored.

VoiceOver can't read the keys yet. For switch control, head pointers or dwell typing, use macOS's own
Accessibility Keyboard. If you use Thumbspan because of a disability, please open an issue about what
works and what doesn't.

## Privacy

A keyboard with these permissions deserves scrutiny, so here is what it does:

- **No network access.** There is no networking code in the app.
- **Nothing you type is stored.** Only settings are saved.
- **The physical keyboard** is watched only to notice that a key was pressed, and to recognize ⌃⌥K.
  What you type on it is never recorded.
- **Clicks outside the keyboard** are noticed, but not where they were.
- **The log** (menu → Open Log) records what the app did, such as shown, hidden and errors. Two
  debugging switches, off by default, add detail. Neither logs characters or words, but the second
  records where you pressed, which reveals the keys. Use `-bool false` to turn them off again:

  ```sh
  defaults write io.github.mishahawthorn.thumbspan logInput -bool true           # kind of key
  defaults write io.github.mishahawthorn.thumbspan logTouchPositions -bool true  # and where
  ```

## How it works, and what can break

- **Windows.** The keyboard's windows never take focus from the app you're typing into.
- **Typing.** Keys are posted as ordinary key events.
- **Touch input.** A gesture recognizer that recognizes nothing passes on every finger. Without one,
  macOS turns touches into mouse clicks, with one pointer for the whole screen.
- **Swipe decoding.** Your path is compared with the ideal path through each word's letters, weighted
  by how common the word is. The 50,000-word list is local.
- **Haptics.** These use Apple's private MultitouchSupport framework, the only private API in the app,
  which any macOS update could break. Thumbspan then falls back to the weaker public API.

[DESIGN.md](DESIGN.md) has the details and the reasoning.

## Uninstall

Quit from the menu, then:

```sh
rm -r build/Thumbspan.app  # or wherever you copied the app
rm ~/Library/Logs/thumbspan.log
# Settings, then the permission grants.
defaults delete io.github.mishahawthorn.thumbspan
tccutil reset Accessibility io.github.mishahawthorn.thumbspan
tccutil reset ListenEvent io.github.mishahawthorn.thumbspan
# The signing certificate, if you made one.
security delete-identity -c "Thumbspan Dev"
```

On macOS 27.3, also remove Thumbspan from the Choose Apps list with **−**; `tccutil` leaves it there.

## Not there yet

- Ignoring a palm or the heel of a thumb resting on the keys.
- Appearing automatically when a text field gets focus.
- Swipe typing in the split layout, word choice from context, learning your own words.
- Autocorrect for tapped words.
- Languages and layouts other than English QWERTY.
- A full-width docked layout.

## Development

```sh
make test      # unit tests and scripted typing, offscreen
make preview   # draws every layout to build/preview/*.png
make app       # builds build/Thumbspan.app without opening it
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the layout of the code and the other commands.

## License and credits

The code is under the [MIT license](LICENSE); the word list is not (see [NOTICE](NOTICE)).

The word list, `Resources/words.txt`, is derived from
[FrequencyWords](https://github.com/hermitdave/FrequencyWords) by Hermit Dave, which is built
from the [OpenSubtitles](https://www.opensubtitles.org) 2018 corpus. It is licensed under
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); the file's header lists the
changes made.

Thumbspan also builds on:

- [HapticKey](https://github.com/niw/HapticKey), for driving the trackpad's actuator directly.
- SHARK2 (Kristensson and Zhai, 2004), for the approach behind the swipe decoder.
