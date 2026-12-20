import Testing
@testable import ThumbspanCore

@Suite struct TouchTrackerTests {
    typealias Tracker = TouchTracker<Int, String>
    typealias E = Tracker.Event
    // Upper-case names stand in for keys that fire on touch-down (backspace, shift, ...).
    func make() -> Tracker { Tracker(firesOnDown: { $0.uppercased() == $0 }) }

    @Test func pendingUntilRolloverCommits() {
        let t = make()
        _ = t.began(1, on: "h")
        #expect(t.isPending(1))
        _ = t.began(2, on: "e")
        #expect(t.contains(1) && !t.isPending(1))
        #expect(!t.isPending(3))
        _ = t.began(3, on: "X")  // fires on touch-down
        #expect(!t.isPending(3))
    }

    @Test func tapCommitsOnRelease() {
        let t = make()
        #expect(t.began(1, on: "a") == [])
        #expect(t.ended(1, on: "a") == [E.commit("a")])
        #expect(t.isEmpty)
    }

    @Test func slidingCorrectsTheKey() {
        let t = make()
        _ = t.began(1, on: "a")
        t.moved(1, to: "s")
        #expect(t.ended(1, on: "s") == [E.commit("s")])
    }

    @Test func rolloverKeepsTouchDownOrder() {
        // Thumb 1 on "t", thumb 2 lands on "h" before thumb 1 lifts, thumb 2 lifts first.
        let t = make()
        #expect(t.began(1, on: "t") == [])
        #expect(t.began(2, on: "h") == [E.commit("t")])
        #expect(t.ended(2, on: "h") == [E.commit("h")])
        #expect(t.ended(1, on: "t") == [])
    }

    @Test func downKeysFireImmediatelyAndOnlyOnce() {
        let t = make()
        #expect(t.began(1, on: "DEL") == [E.down("DEL")])
        #expect(t.ended(1, on: "DEL") == [])
    }

    @Test func slidingOntoADownKeyKeepsTheOriginalKey() {
        let t = make()
        _ = t.began(1, on: "p")
        t.moved(1, to: "DEL")
        #expect(t.ended(1, on: "DEL") == [E.commit("p")])
    }

    @Test func releasingOutsideCommitsLastKey() {
        let t = make()
        _ = t.began(1, on: "a")
        #expect(t.ended(1, on: nil) == [E.commit("a")])
    }

    @Test func cancelDropsTheTouch() {
        let t = make()
        _ = t.began(1, on: "a")
        t.cancelled(1)
        #expect(t.ended(1, on: "a") == [])
        #expect(t.isEmpty)
    }

    @Test func downKeyDuringPendingTapCommitsTapFirst() {
        let t = make()
        _ = t.began(1, on: "a")
        #expect(t.began(2, on: "DEL") == [E.commit("a"), E.down("DEL")])
    }

    @Test func heldKeysIncludesDownKeysForHighlighting() {
        let t = make()
        _ = t.began(1, on: "DEL")
        _ = t.began(2, on: "a")
        #expect(t.heldKeys == ["DEL", "a"])
    }
}

@Suite struct KeyboardStateTests {
    @Test func shiftOnceCapitalizesOneLetter() {
        var s = KeyboardState()
        #expect(s.apply(.shift, at: 0) == [])
        #expect(s.apply(.text("a"), at: 1) == [.insert("A")])
        #expect(s.apply(.text("a"), at: 2) == [.insert("a")])
        #expect(s.shift == .off)
    }

    @Test func doubleTapLocksShift() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.shift, at: 0.2)
        #expect(s.shift == .locked)
        #expect(s.apply(.text("a"), at: 1) == [.insert("A")])
        #expect(s.apply(.text("b"), at: 2) == [.insert("B")])
        _ = s.apply(.shift, at: 3)
        #expect(s.shift == .off)
    }

    @Test func slowSecondTapTurnsShiftOff() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.shift, at: 1)
        #expect(s.shift == .off)
    }

    @Test func layerSwitchResetsShiftAndSymbolsAreNotUppercased() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        _ = s.apply(.layer(.numbers), at: 1)
        #expect(s.shift == .off)
        #expect(s.layer == .numbers)
        #expect(s.apply(.text("é"), at: 2) == [.insert("é")])
    }

    @Test func specialKeys() {
        var s = KeyboardState()
        #expect(s.apply(.space, at: 0) == [.insert(" ")])
        #expect(s.apply(.backspace, at: 0) == [.delete])
        #expect(s.apply(.enter, at: 0) == [.enter])
    }

    @Test func hideResetsToLetters() {
        var s = KeyboardState()
        _ = s.apply(.layer(.symbols), at: 0)
        #expect(s.apply(.hide, at: 1) == [.hide])
        #expect(s.layer == .letters)
    }
}
