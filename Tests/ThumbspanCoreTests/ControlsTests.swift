import CoreGraphics
import Testing
@testable import ThumbspanCore

/// Every panel the app can show: split halves and the one-handed keyboard, per layer.
private func allGeometries(pitch: CGFloat = 50) -> [(name: String, g: PanelGeometry)] {
    var out: [(String, PanelGeometry)] = []
    for layer in Layer.allCases {
        for side in Side.allCases {
            out.append(("split \(layer) \(side)", PanelGeometry.split(layer, side, pitch: pitch)))
            out.append(("one-handed \(layer) \(side)", PanelGeometry.oneHanded(layer, side, pitch: (pitch * 0.72).rounded())))
        }
    }
    return out
}

private func actions(_ layout: PanelLayout) -> [KeyAction] { layout.rows.flatMap { $0 }.map(\.action) }

@Suite struct ControlsLayoutTests {
    static let newKeys: [KeyAction] = NavigationKey.allCases.map { .navigation($0) } + Modifier.allCases.map { .modifier($0) } + [.shift]

    @Test func controlsLayerHasEveryNewKeyInEveryMode() {
        for key in Self.newKeys {
            #expect(actions(Layouts.oneHanded(.controls)).contains(key), "one-handed \(key)")
            let split = actions(Layouts.split(.controls, .left)) + actions(Layouts.split(.controls, .right))
            #expect(split.contains(key), "split \(key)")
        }
    }

    @Test func controlsLayerShapeMatchesTheOthers() {
        #expect(Layouts.oneHanded(.controls).rows.count == 4)
        #expect(Layouts.oneHanded(.controls).maxRowUnits <= Layouts.oneHandedUnits)
        for side in Side.allCases {
            let l = Layouts.split(.controls, side)
            #expect(l.rows.count == 4)
            #expect(l.ghosts.allSatisfy { $0 == nil })
            // No wider than the widest existing layer, so the panel keeps its size.
            let widest = [Layer.letters, .numbers, .symbols].map { Layouts.split($0, side).maxRowUnits }.max()!
            #expect(l.maxRowUnits <= widest + 1e-9, "\(side)")
        }
    }

    @Test func newKeysAreAtLeastNormalSize() {
        let layouts = [Layouts.oneHanded(.controls), Layouts.split(.controls, .left), Layouts.split(.controls, .right)]
        for spec in layouts.flatMap({ $0.rows.flatMap { $0 } }) {
            #expect(spec.width >= 1, "\(spec.label)")
        }
    }

    /// The letters layer is the swipe decoder's reference and everyone's muscle memory.
    @Test func lettersLayerIsUnchanged() {
        func shape(_ l: PanelLayout) -> [[String]] { l.rows.map { $0.map { "\($0.label):\($0.width)" } } }
        #expect(shape(Layouts.oneHanded(.letters)) == [
            "q w e r t y u i o p".split(separator: " ").map { "\($0):1.0" },
            "a s d f g h j k l".split(separator: " ").map { "\($0):1.0" },
            ["shift:1.5"] + "z x c v b n m".split(separator: " ").map { "\($0):1.0" } + ["delete:1.5"],
            ["123:1.5", ",:1.0", "space:3.5", ".:1.0", "return:1.5", "hide:1.5"],
        ])
        #expect(shape(Layouts.split(.letters, .left)) == [
            "q w e r t".split(separator: " ").map { "\($0):1.0" },
            "a s d f g".split(separator: " ").map { "\($0):1.0" },
            ["shift:1.3"] + "z x c v".split(separator: " ").map { "\($0):1.0" },
            ["123:1.3", "space:4.0"],
        ])
        #expect(shape(Layouts.split(.letters, .right)) == [
            "y u i o p".split(separator: " ").map { "\($0):1.0" } + ["delete:1.3"],
            "h j k l '".split(separator: " ").map { "\($0):1.0" } + ["return:1.3"],
            "b n m , .".split(separator: " ").map { "\($0):1.0" } + ["shift:1.3"],
            ["space:3.3", "123:1.5", "hide:1.5"],
        ])
    }

    @Test func everyKeyIsInsideItsPanelAndNoneOverlap() {
        for (name, g) in allGeometries() {
            let bounds = CGRect(origin: .zero, size: g.size)
            let visible = g.keys.filter { !$0.isGhost }
            for k in visible {
                #expect(bounds.contains(k.cell), "\(name) \(k.spec.label)")
            }
            for (i, a) in visible.enumerated() {
                for b in visible[(i + 1)...] {
                    #expect(!a.cell.insetBy(dx: 0.5, dy: 0.5).intersects(b.cell), "\(name): \(a.spec.label) overlaps \(b.spec.label)")
                }
            }
        }
    }

    @Test func everyKeyIsReachableAtItsCenter() {
        for (name, g) in allGeometries() {
            for (i, k) in g.keys.enumerated() where !k.isGhost {
                #expect(g.hit(CGPoint(x: k.cell.midX, y: k.cell.midY)) == .key(i), "\(name) \(k.spec.label)")
            }
        }
    }

    @Test func controlsAreReachableFromLettersAndBack() {
        // Follow layer keys from the letters layer, per mode.
        let modes: [(String, (Layer) -> [KeyAction])] = [
            ("split", { l in Side.allCases.flatMap { actions(Layouts.split(l, $0)) } }),
            ("one-handed", { actions(Layouts.oneHanded($0)) }),
        ]
        for (name, keysOn) in modes {
            func reachable(from start: Layer) -> Set<Layer> {
                var seen: Set<Layer> = [start], queue = [start]
                while let l = queue.popLast() {
                    for case .layer(let next) in keysOn(l) where seen.insert(next).inserted { queue.append(next) }
                }
                return seen
            }
            #expect(reachable(from: .letters) == Set(Layer.allCases), "\(name)")
            #expect(keysOn(.controls).contains(.layer(.letters)), "\(name): one tap back to the letters")
            // Two taps from the letters: 123, then the controls key.
            #expect(keysOn(.numbers).contains(.layer(.controls)), "\(name)")
        }
    }

    @Test func tappingTheControlsKeyTwiceNeverTypes() {
        // Where the controls key sits on 123 and #+=, the controls layer has a layer key too,
        // so a double tap toggles back instead of typing whatever is underneath.
        let pitch: CGFloat = 50
        var cases: [(PanelGeometry, PanelGeometry)] = []
        for from in [Layer.numbers, .symbols] {
            cases.append((.oneHanded(from, .right, pitch: pitch), .oneHanded(.controls, .right, pitch: pitch)))
            cases.append((.split(from, .left, pitch: pitch), .split(.controls, .left, pitch: pitch)))
        }
        for (g, controls) in cases {
            let key = g.keys.first { $0.spec.action == .layer(.controls) }!
            guard case .key(let i) = controls.hit(CGPoint(x: key.cell.midX, y: key.cell.midY)) else {
                Issue.record("nothing under the controls key"); continue
            }
            guard case .layer = controls.keys[i].spec.action else {
                Issue.record("controls layer types \(controls.keys[i].spec.label) there"); continue
            }
        }
    }

    @Test func arrowsFormAnInvertedT() {
        for (name, g) in allGeometries() where name.contains("controls") {
            func frame(_ k: NavigationKey) -> KeyFrame? { g.keys.first { $0.spec.action == .navigation(k) } }
            guard let up = frame(.up), let down = frame(.down), let left = frame(.left), let right = frame(.right) else { continue }
            #expect(abs(up.cell.midX - down.cell.midX) < 0.5, "\(name)")
            #expect(up.row + 1 == down.row, "\(name)")
            #expect(left.row == down.row && right.row == down.row, "\(name)")
            #expect(left.cell.maxX <= down.cell.minX + 0.5 && right.cell.minX >= down.cell.maxX - 0.5, "\(name)")
        }
    }

    @Test func newKeysFireAndRepeatLikeTheirKind() {
        for key in NavigationKey.allCases {
            let a = KeyAction.navigation(key)
            // Arrows repeat (so they act on touch-down, as backspace does); Tab and Escape act on
            // release so a mis-aimed tap can slide off.
            #expect(a.repeats == key.isArrow)
            #expect(a.firesOnTouchDown == key.isArrow)
        }
        for m in Modifier.allCases {
            #expect(KeyAction.modifier(m).firesOnTouchDown)
            #expect(!KeyAction.modifier(m).repeats)
        }
    }

    @Test func logNamesNeverSayWhichKey() {
        #expect(Set(NavigationKey.allCases.map { KeyAction.navigation($0).logName }) == ["navigation"])
        #expect(Set(Modifier.allCases.map { KeyAction.modifier($0).logName }) == ["modifier"])
    }
}

@Suite struct StickyModifierTests {
    func stroke(_ key: StrokeKey, _ m: KeyModifiers) -> [Output] { [.keystroke(Keystroke(key, m))] }

    @Test func tapThenLetterPostsTheShortcutOnce() {
        var s = KeyboardState()
        #expect(s.apply(.modifier(.command), at: 0) == [])
        #expect(s.latch(.command) == .once)
        #expect(s.apply(.text("c"), at: 1) == stroke(.character("c"), .command))
        #expect(s.latch(.command) == .off)
        #expect(s.apply(.text("c"), at: 2) == [.insert("c")])
    }

    @Test func doubleTapLocksUntilTappedAgain() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.command), at: 0)
        _ = s.apply(.modifier(.command), at: 0.2)
        #expect(s.latch(.command) == .locked)
        #expect(s.apply(.text("c"), at: 1) == stroke(.character("c"), .command))
        #expect(s.apply(.text("v"), at: 2) == stroke(.character("v"), .command))
        _ = s.apply(.modifier(.command), at: 3)
        #expect(s.latch(.command) == .off)
        #expect(s.apply(.text("v"), at: 4) == [.insert("v")])
    }

    @Test func slowSecondTapUnlatches() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.option), at: 0)
        _ = s.apply(.modifier(.option), at: 1)
        #expect(s.latch(.option) == .off)
    }

    @Test func severalModifiersCombine() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.control), at: 0)
        _ = s.apply(.modifier(.option), at: 1)
        #expect(s.apply(.navigation(.right), at: 2) == stroke(.navigation(.right), [.control, .option]))
        #expect(s.latchedModifiers.isEmpty)
    }

    @Test func shiftJoinsAShortcutAndSurvivesTheTripToTheLetters() {
        var s = KeyboardState()
        _ = s.apply(.layer(.numbers), at: 0)
        _ = s.apply(.layer(.controls), at: 1)
        _ = s.apply(.modifier(.command), at: 2)
        _ = s.apply(.shift, at: 3)
        _ = s.apply(.layer(.letters), at: 4)
        #expect(s.shift == .once)
        // ⌘⇧Z, sent as the z key with both flags, not as "Z" text.
        #expect(s.apply(.text("z"), at: 5) == stroke(.character("z"), [.command, .shift]))
        #expect(s.shift == .off)
    }

    @Test func shiftOnTheLettersAfterLatchingCountsToo() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.command), at: 0)
        _ = s.apply(.layer(.letters), at: 1)
        _ = s.apply(.shift, at: 2)
        #expect(s.apply(.text("z"), at: 3) == stroke(.character("z"), [.command, .shift]))
    }

    @Test func modifiersSurviveLayerChanges() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.command), at: 0)
        _ = s.apply(.layer(.letters), at: 1)
        _ = s.apply(.layer(.numbers), at: 2)
        #expect(s.apply(.text("1"), at: 3) == stroke(.character("1"), .command))
    }

    @Test func layerChangeStillClearsAPlainShift() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.layer(.numbers), at: 1)
        #expect(s.shift == .off)
    }

    @Test func spaceReturnAndBackspaceTakeModifiers() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.command), at: 0)
        #expect(s.apply(.space, at: 1) == stroke(.space, .command))
        _ = s.apply(.modifier(.option), at: 2)
        #expect(s.apply(.backspace, at: 3) == stroke(.delete, .option))
        _ = s.apply(.modifier(.command), at: 4)
        #expect(s.apply(.enter, at: 5) == stroke(.enter, .command))
        // And without modifiers they behave as before.
        #expect(s.apply(.space, at: 6) == [.insert(" ")])
        #expect(s.apply(.backspace, at: 7) == [.delete])
        #expect(s.apply(.enter, at: 8) == [.enter])
    }

    @Test func navigationKeysPostKeyCodesAndTakeShift() {
        var s = KeyboardState()
        #expect(s.apply(.navigation(.tab), at: 0) == stroke(.navigation(.tab), []))
        #expect(s.apply(.navigation(.escape), at: 1) == stroke(.navigation(.escape), []))
        _ = s.apply(.shift, at: 2)
        #expect(s.apply(.navigation(.left), at: 3) == stroke(.navigation(.left), .shift))
        #expect(s.shift == .off)
        // Caps lock is for letters only: arrows and Tab stay plain.
        _ = s.apply(.shift, at: 4)
        _ = s.apply(.shift, at: 4.1)
        #expect(s.shift == .locked)
        #expect(s.apply(.navigation(.left), at: 5) == stroke(.navigation(.left), []))
        #expect(s.apply(.navigation(.tab), at: 6) == stroke(.navigation(.tab), []))
        #expect(s.shift == .locked)
    }

    @Test func capsLockAddsNoShiftToShortcuts() {
        // ⌘Q with caps lock on must stay ⌘Q, not ⌘⇧Q (log out).
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.shift, at: 0.1)
        _ = s.apply(.modifier(.command), at: 1)
        #expect(s.strokeModifiers == .command)
        #expect(s.apply(.text("q"), at: 2) == stroke(.character("q"), .command))
        #expect(s.shift == .locked)
        // Letters are still capitalized.
        #expect(s.apply(.text("a"), at: 3) == [.insert("A")])
    }

    @Test func capsLockArrowRepeatsPlain() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.shift, at: 0.1)
        #expect(s.apply(.navigation(.right), at: 1) == stroke(.navigation(.right), []))
        #expect(s.applyRepeat(.navigation(.right), at: 1.5) == stroke(.navigation(.right), []))
    }

    @Test func shiftOnceStillJoinsTabArrowsAndShortcuts() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        #expect(s.apply(.navigation(.tab), at: 1) == stroke(.navigation(.tab), .shift))
        _ = s.apply(.modifier(.command), at: 2)
        _ = s.apply(.shift, at: 3)
        #expect(s.apply(.text("z"), at: 4) == stroke(.character("z"), [.command, .shift]))
    }

    @Test func releaseLatchesTurnsOffModifiersAndCapsLockButKeepsTheLayer() {
        var s = KeyboardState()
        _ = s.apply(.layer(.numbers), at: 0)
        _ = s.apply(.modifier(.command), at: 1)
        _ = s.apply(.modifier(.command), at: 1.1)
        _ = s.apply(.modifier(.option), at: 2)
        _ = s.apply(.shift, at: 3)
        _ = s.apply(.shift, at: 3.1)
        s.releaseLatches()
        #expect(s.latchedModifiers.isEmpty)
        #expect(s.shift == .off)
        #expect(s.layer == .numbers)
        #expect(s.apply(.text("1"), at: 4) == [.insert("1")])
    }

    @Test func plainTypingIsUnchanged() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        #expect(s.apply(.text("h"), at: 1) == [.insert("H")])
        #expect(s.apply(.text("i"), at: 2) == [.insert("i")])
    }

    @Test func repeatsReplayTheFirstKeystroke() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        #expect(s.apply(.navigation(.right), at: 1) == stroke(.navigation(.right), .shift))
        // Shift was used up, but holding the arrow keeps extending the selection.
        #expect(s.applyRepeat(.navigation(.right), at: 1.5) == stroke(.navigation(.right), .shift))
        #expect(s.applyRepeat(.navigation(.right), at: 1.6) == stroke(.navigation(.right), .shift))
        // A fresh press doesn't inherit it.
        #expect(s.apply(.navigation(.right), at: 2) == stroke(.navigation(.right), []))
    }

    @Test func modifiedBackspaceRepeatsModifiedAndPlainRepeatsPlain() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.option), at: 0)
        #expect(s.apply(.backspace, at: 1) == stroke(.delete, .option))
        #expect(s.applyRepeat(.backspace, at: 1.5) == stroke(.delete, .option))
        #expect(s.apply(.backspace, at: 2) == [.delete])
        #expect(s.applyRepeat(.backspace, at: 2.5) == [.delete])
    }

    @Test func hideReleasesEverything() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.command), at: 0)
        _ = s.apply(.modifier(.command), at: 0.1)
        _ = s.apply(.modifier(.option), at: 1)
        _ = s.apply(.hide, at: 2)
        #expect(s.latchedModifiers.isEmpty)
        #expect(s.layer == .letters)
    }

    @Test func strokeModifiersReportWhatTheNextKeyWouldCarry() {
        var s = KeyboardState()
        #expect(s.strokeModifiers.isEmpty)
        _ = s.apply(.modifier(.control), at: 0)
        _ = s.apply(.shift, at: 1)
        #expect(s.strokeModifiers == [.control, .shift])
        #expect(s.latchedModifiers == .control)
    }
}

@Suite struct HoldToLockTests {
    @Test func holdingShiftLocksCaps() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 10)
        #expect(s.awaitsHold(.shift))
        do { let locked = s.held(.shift, at: 10.3); #expect(!locked) }
        #expect(s.shift == .once)
        do { let locked = s.held(.shift, at: 10.5); #expect(locked) }
        #expect(s.shift == .locked)
        #expect(s.apply(.text("a"), at: 11) == [.insert("A")])
        #expect(s.apply(.text("b"), at: 12) == [.insert("B")])
    }

    @Test func typingWhileHoldingShiftDoesNotLock() {
        // Holding shift with one thumb and typing with the other, like a physical shift key.
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.text("h"), at: 0.2)
        #expect(!s.awaitsHold(.shift))
        do { let locked = s.held(.shift, at: 0.6); #expect(!locked) }
        #expect(s.shift == .off)
    }

    @Test func pressingAnotherKeyWhileHoldingCancelsTheHold() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.space, at: 0.2)  // doesn't use shift up, but still counts as something else
        do { let locked = s.held(.shift, at: 0.6); #expect(!locked) }
        #expect(s.shift == .once)
    }

    @Test func holdingTheTapThatTurnsShiftOffDoesNotRelock() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.shift, at: 0.1)
        #expect(s.shift == .locked)
        _ = s.apply(.shift, at: 2)
        #expect(s.shift == .off)
        #expect(!s.awaitsHold(.shift))
        do { let locked = s.held(.shift, at: 3); #expect(!locked) }
        #expect(s.shift == .off)
    }

    @Test func secondTapOfADoubleTapLocksWithoutWaiting() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.shift, at: 0.2)
        #expect(s.shift == .locked)
        #expect(!s.awaitsHold(.shift))
    }

    @Test func holdingAModifierLocksIt() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.command), at: 0)
        do { let locked = s.held(.modifier(.command), at: 0.5); #expect(locked) }
        #expect(s.latch(.command) == .locked)
        #expect(s.apply(.text("a"), at: 1) == [.keystroke(Keystroke(.character("a"), .command))])
        #expect(s.latch(.command) == .locked)
    }

    @Test func tappingAnotherModifierWhileHoldingCancelsTheHold() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.command), at: 0)
        _ = s.apply(.modifier(.option), at: 0.2)
        do { let locked = s.held(.modifier(.command), at: 0.6); #expect(!locked) }
        #expect(s.latch(.command) == .once)
    }

    @Test func anotherAcceptedPressCancelsTheHoldBeforeItTypes() {
        // Hold shift; the other thumb lands on "h" at 0.3 (accepted, not yet committed: letters
        // type on release) and lifts at 0.6. Caps must not lock at 0.5.
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        s.pressAccepted(.text("h"))
        #expect(!s.awaitsAnyHold)
        do { let locked = s.held(.shift, at: 0.5); #expect(!locked) }
        #expect(s.shift == .once)
        #expect(s.apply(.text("h"), at: 0.6) == [.insert("H")])
        #expect(s.shift == .off)
    }

    @Test func acceptingAnotherTapOfTheSameKeyKeepsTheHold() {
        var s = KeyboardState()
        _ = s.apply(.modifier(.command), at: 0)
        s.pressAccepted(.modifier(.command))
        #expect(s.awaitsHold(.modifier(.command)))
        s.pressAccepted(.shift)
        #expect(!s.awaitsHold(.modifier(.command)))
    }

    @Test func cancelHoldStopsEveryHold() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        #expect(s.awaitsAnyHold)
        s.cancelHold()
        #expect(!s.awaitsAnyHold)
        do { let locked = s.held(.shift, at: 1); #expect(!locked) }
        #expect(s.shift == .once)
    }

    @Test func intervalIsAdjustable() {
        var s = KeyboardState()
        s.holdToLockInterval = 1
        _ = s.apply(.shift, at: 0)
        do { let locked = s.held(.shift, at: 0.6); #expect(!locked) }
        do { let locked = s.held(.shift, at: 1); #expect(locked) }
    }

    @Test func onlyStickyKeysCanBeHeldToLock() {
        var s = KeyboardState()
        _ = s.apply(.backspace, at: 0)
        #expect(!s.awaitsHold(.backspace))
        do { let locked = s.held(.backspace, at: 1); #expect(!locked) }
    }
}
