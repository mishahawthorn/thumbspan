import Testing
@testable import ThumbspanCore

/// The opt-in touch rules on `TouchTracker` (Type Key Where Finger Lands, Ignore Brief
/// Touches, Ignore Repeated Taps), with times passed in.
@Suite struct TouchRulesTests {
    typealias Tracker = TouchTracker<Int, String>
    typealias S = Tracker.Step
    // Upper-case names stand in for keys that fire on touch-down (backspace, shift, ...).
    func make(_ rules: TouchRules = TouchRules()) -> Tracker {
        let t = Tracker(firesOnDown: { $0.uppercased() == $0 })
        t.rules = rules
        return t
    }

    func events(_ steps: [S]) -> [Tracker.Event] { steps.compactMap(\.event) }

    // MARK: Defaults

    @Test func defaultsAcceptAtTouchDown() {
        let t = make()
        #expect(t.began(1, on: "a", at: 5) == [S(1, .accepted("a"))])
        #expect(t.nextDeadline == nil)
        #expect(t.heldKeys == ["a"])
        #expect(t.ended(1, on: "a", at: 5.01) == [S(1, .commit("a"))])
    }

    @Test func defaultRolloverStillCommitsAtTouchDown() {
        let t = make()
        _ = t.began(1, on: "t", at: 0)
        #expect(t.began(2, on: "h", at: 0.05) == [S(2, .accepted("h")), S(1, .commit("t"))])
    }

    // MARK: Type key where finger lands

    @Test func landedKeyIsTypedDespiteSliding() {
        let t = make(TouchRules(typeWhereLanded: true))
        _ = t.began(1, on: "a", at: 0)
        _ = t.moved(1, to: "s", at: 0.05)
        #expect(t.heldKeys == ["a"])  // highlight stays on the landing key
        #expect(events(t.ended(1, on: "s", at: 0.1)) == [.commit("a")])
    }

    @Test func landedKeyIsTypedWhenReleasedOutside() {
        let t = make(TouchRules(typeWhereLanded: true))
        _ = t.began(1, on: "a", at: 0)
        #expect(events(t.ended(1, on: nil, at: 0.1)) == [.commit("a")])
    }

    @Test func landedKeyStillCommitsOnRollover() {
        let t = make(TouchRules(typeWhereLanded: true))
        _ = t.began(1, on: "a", at: 0)
        _ = t.moved(1, to: "s", at: 0.02)
        #expect(events(t.began(2, on: "d", at: 0.05)) == [.commit("a")])
    }

    // MARK: Ignore brief touches

    @Test func briefPressTypesNothing() {
        let t = make(TouchRules(ignoreBriefTouches: 0.2))
        #expect(t.began(1, on: "a", at: 0) == [])
        #expect(t.heldKeys == [])  // no highlight before it counts
        #expect(t.nextDeadline == 0.2)
        #expect(t.ended(1, on: "a", at: 0.1) == [S(1, .ignoredBrief)])
        #expect(t.isEmpty)
    }

    @Test func heldPressIsAcceptedAtItsHoldTimeAndCommitsOnRelease() {
        let t = make(TouchRules(ignoreBriefTouches: 0.2))
        _ = t.began(1, on: "a", at: 0)
        #expect(t.advance(to: 0.19) == [])
        #expect(t.advance(to: 0.2) == [S(1, .accepted("a"))])
        #expect(t.heldKeys == ["a"])
        #expect(t.nextDeadline == nil)
        #expect(t.ended(1, on: "a", at: 0.4) == [S(1, .commit("a"))])
    }

    @Test func releaseAfterTheHoldTimeCountsEvenIfTheTimerIsLate() {
        let t = make(TouchRules(ignoreBriefTouches: 0.2))
        _ = t.began(1, on: "a", at: 0)
        #expect(t.ended(1, on: "a", at: 0.25) == [S(1, .accepted("a")), S(1, .commit("a"))])
    }

    @Test func downKeyFiresAtHoldTimeNotOnTouchDown() {
        let t = make(TouchRules(ignoreBriefTouches: 0.3))
        #expect(t.began(1, on: "DEL", at: 0) == [])
        #expect(t.advance(to: 0.3) == [S(1, .accepted("DEL")), S(1, .down("DEL"))])
        #expect(t.ended(1, on: "DEL", at: 1) == [])
    }

    @Test func briefTapOnDownKeyDoesNothing() {
        let t = make(TouchRules(ignoreBriefTouches: 0.3))
        _ = t.began(1, on: "DEL", at: 0)
        #expect(t.ended(1, on: "DEL", at: 0.1) == [S(1, .ignoredBrief)])
    }

    @Test func downKeyWaitingForItsHoldTimeKeepsItsKey() {
        // As if it had fired on touch-down: sliding off before the hold time doesn't change it.
        let t = make(TouchRules(ignoreBriefTouches: 0.3))
        _ = t.began(1, on: "DEL", at: 0)
        _ = t.moved(1, to: "a", at: 0.1)
        #expect(events(t.advance(to: 0.3)) == [.down("DEL")])
    }

    @Test func slidingStillCorrectsBeforeAcceptance() {
        let t = make(TouchRules(ignoreBriefTouches: 0.2))
        _ = t.began(1, on: "a", at: 0)
        _ = t.moved(1, to: "s", at: 0.1)
        _ = t.advance(to: 0.2)
        #expect(t.heldKeys == ["s"])
        #expect(events(t.ended(1, on: "s", at: 0.3)) == [.commit("s")])
    }

    @Test func pendingUntilAcceptedSoASwipeCanStillTakeIt() {
        let t = make(TouchRules(ignoreBriefTouches: 0.2))
        _ = t.began(1, on: "a", at: 0)
        #expect(t.isPending(1))
        #expect(t.cancelled(1, at: 0.1) == [])
        #expect(t.isEmpty && t.nextDeadline == nil)
    }

    @Test func nearMissTimedFromLanding() {
        // A near miss resolved to a key only at release: the hold counts from when it landed.
        let t = make(TouchRules(ignoreBriefTouches: 0.2))
        #expect(t.began(1, on: "a", at: 0.5, landedAt: 0.2) == [S(1, .accepted("a"))])
        #expect(events(t.ended(1, on: "a", at: 0.5)) == [.commit("a")])
        let u = make(TouchRules(ignoreBriefTouches: 0.2))
        #expect(u.began(1, on: "a", at: 0.5, landedAt: 0.4) == [])
        #expect(u.ended(1, on: "a", at: 0.5) == [S(1, .ignoredBrief)])
    }

    // MARK: Ordering under Ignore Brief Touches

    @Test func brushDoesNotCommitAHeldPress() {
        // Thumb 1 holds "a" (accepted); thumb 2 brushes "s". The brush neither types nor
        // commits "a" early, so "a" can still be corrected by sliding.
        let t = make(TouchRules(ignoreBriefTouches: 0.2))
        _ = t.began(1, on: "a", at: 0)
        _ = t.advance(to: 0.2)
        #expect(t.began(2, on: "s", at: 0.3) == [])
        #expect(t.ended(2, on: "s", at: 0.35) == [S(2, .ignoredBrief)])
        #expect(t.isPending(1))
        _ = t.moved(1, to: "d", at: 0.4)
        #expect(events(t.ended(1, on: "d", at: 0.5)) == [.commit("d")])
    }

    // Times in these tests are multiples of 1/8 s so the sums are exact.

    @Test func rolloverCommitsWhenTheLaterPressIsAccepted() {
        let t = make(TouchRules(ignoreBriefTouches: 0.25))
        _ = t.began(1, on: "t", at: 0)
        _ = t.began(2, on: "h", at: 0.125)
        // At 0.25 "t" counts; "h" not yet, so nothing commits.
        #expect(t.advance(to: 0.25) == [S(1, .accepted("t"))])
        // At 0.375 "h" counts and commits "t" first.
        #expect(t.advance(to: 0.375) == [S(2, .accepted("h")), S(1, .commit("t"))])
        #expect(events(t.ended(2, on: "h", at: 0.5)) == [.commit("h")])
        #expect(t.ended(1, on: "t", at: 0.625) == [])
    }

    @Test func laterPressCannotOvertakeAnEarlierOneWaitingForAcceptance() {
        // "t" lands first; "h" lands and both lift after their hold times, "h" first, before
        // any timer ran. "t" must still be typed first.
        let t = make(TouchRules(ignoreBriefTouches: 0.25))
        _ = t.began(1, on: "t", at: 0)
        _ = t.began(2, on: "h", at: 0.125)
        #expect(events(t.ended(2, on: "h", at: 0.5)) == [.commit("t"), .commit("h")])
        #expect(t.ended(1, on: "t", at: 0.625) == [])
    }

    @Test func earlierBriefPressDropsOutOfTheOrder() {
        let t = make(TouchRules(ignoreBriefTouches: 0.2))
        _ = t.began(1, on: "t", at: 0)
        _ = t.began(2, on: "h", at: 0.05)
        #expect(t.ended(1, on: "t", at: 0.1) == [S(1, .ignoredBrief)])
        #expect(events(t.ended(2, on: "h", at: 0.4)) == [.commit("h")])
    }

    @Test func downKeyDuringPendingTapCommitsTapFirstAtAcceptance() {
        let t = make(TouchRules(ignoreBriefTouches: 0.25))
        _ = t.began(1, on: "a", at: 0)
        _ = t.began(2, on: "DEL", at: 0.125)
        #expect(events(t.advance(to: 0.375)) == [.commit("a"), .down("DEL")])
    }

    @Test func nearMissLandedEarlierStillWaitsBehindAnEarlierPress() {
        // Press 1 began on a key at 0.125; a near miss that landed at 0.0625 resolves to a key
        // at 0.25. It comes later in the order, so it isn't accepted before press 1.
        let t = make(TouchRules(ignoreBriefTouches: 0.25))
        _ = t.began(1, on: "a", at: 0.125)
        #expect(t.began(2, on: "s", at: 0.25, landedAt: 0.0625) == [])
        #expect(t.nextDeadline == 0.375)
        #expect(t.advance(to: 0.375) == [S(1, .accepted("a")), S(2, .accepted("s")), S(1, .commit("a"))])
    }

    @Test func hiddenKeyHeldLongEnoughCountsDespiteALaterLandingPendingPress() {
        // A hidden key lands at 0 (resolved only when it lifts); another key lands at 0.25 and
        // is still down; the hidden key lifts at 0.375. It was held 0.375 s: typed, and first.
        let t = make(TouchRules(ignoreBriefTouches: 0.25))
        _ = t.began(1, on: "s", at: 0.25)
        _ = t.began(2, on: "h", at: 0.375, landedAt: 0)
        #expect(t.ended(2, on: "h", at: 0.375) == [S(2, .accepted("h")), S(2, .commit("h"))])
        #expect(events(t.ended(1, on: "s", at: 0.625)) == [.commit("s")])
    }

    @Test func hiddenKeyLiftedTooSoonIsStillBrief() {
        let t = make(TouchRules(ignoreBriefTouches: 0.25))
        _ = t.began(1, on: "s", at: 0.125)
        _ = t.began(2, on: "h", at: 0.25, landedAt: 0.125)
        #expect(t.ended(2, on: "h", at: 0.25) == [S(2, .ignoredBrief)])
    }

    @Test func swipeStartDropsPressesStillWaiting() {
        // A pending backspace and layer key must not fire in the middle of a swiped word.
        let t = make(TouchRules(ignoreBriefTouches: 0.25))
        _ = t.began(1, on: "a", at: 0)
        _ = t.advance(to: 0.25)  // "a" counts and carries on
        _ = t.began(2, on: "DEL", at: 0.375)
        _ = t.began(3, on: "LAYER", at: 0.5)
        #expect(t.cancelWaiting(at: 0.5) == [])
        #expect(t.nextDeadline == nil)
        #expect(t.advance(to: 1) == [])
        #expect(!t.contains(2) && !t.contains(3))
        #expect(t.contains(1))
        #expect(events(t.ended(1, on: "a", at: 1)) == [.commit("a")])
    }

    @Test func swipeStartStillAcceptsWhatWasAlreadyDue() {
        let t = make(TouchRules(ignoreBriefTouches: 0.25))
        _ = t.began(1, on: "DEL", at: 0)
        #expect(events(t.cancelWaiting(at: 0.25)) == [.down("DEL")])
    }

    // MARK: Ignore repeated taps

    @Test func bounceOnTheSameKeyIsIgnored() {
        let t = make(TouchRules(ignoreRepeatedTaps: 0.35))
        _ = t.began(1, on: "a", at: 0)
        #expect(events(t.ended(1, on: "a", at: 0.1)) == [.commit("a")])
        #expect(t.began(2, on: "a", at: 0.3) == [S(2, .ignoredRepeat)])
        #expect(t.heldKeys == [])
        #expect(t.ended(2, on: "a", at: 0.4) == [])
        // Measured from the lift of the press that typed it, not from the ignored one.
        _ = t.began(3, on: "a", at: 0.46)
        #expect(events(t.ended(3, on: "a", at: 0.5)) == [.commit("a")])
    }

    @Test func differentKeysAreNeverBlocked() {
        let t = make(TouchRules(ignoreRepeatedTaps: 0.5))
        _ = t.began(1, on: "a", at: 0)
        _ = t.ended(1, on: "a", at: 0.05)
        #expect(events(t.began(2, on: "s", at: 0.1)) == [])
        #expect(events(t.ended(2, on: "s", at: 0.15)) == [.commit("s")])
    }

    @Test func windowRunsFromTheLiftOfAHeldDownKey() {
        // Backspace held for a while (key repeat runs elsewhere), then a bounce as it lifts.
        let t = make(TouchRules(ignoreRepeatedTaps: 0.2))
        #expect(events(t.began(1, on: "DEL", at: 0)) == [.down("DEL")])
        _ = t.ended(1, on: "DEL", at: 2)
        #expect(t.began(2, on: "DEL", at: 2.1) == [S(2, .ignoredRepeat)])
    }

    @Test func twoFingersOverlappingOnOneKeyIsNotABounce() {
        let t = make(TouchRules(ignoreRepeatedTaps: 0.35))
        _ = t.began(1, on: "l", at: 0)
        #expect(events(t.began(2, on: "l", at: 0.1)) == [.commit("l")])
        _ = t.ended(1, on: "l", at: 0.15)
        #expect(events(t.ended(2, on: "l", at: 0.2)) == [.commit("l")])
    }

    @Test func briefPressDoesNotOpenARepeatWindow() {
        let t = make(TouchRules(ignoreBriefTouches: 0.2, ignoreRepeatedTaps: 0.35))
        _ = t.began(1, on: "a", at: 0)
        _ = t.ended(1, on: "a", at: 0.1)  // too brief: typed nothing
        _ = t.began(2, on: "a", at: 0.2)
        #expect(events(t.ended(2, on: "a", at: 0.5)) == [.commit("a")])
    }

    @Test func ignoredRepeatStaysPendingSoItCanStartASwipe() {
        let t = make(TouchRules(ignoreRepeatedTaps: 0.35))
        _ = t.began(1, on: "a", at: 0)
        _ = t.ended(1, on: "a", at: 0.1)
        _ = t.began(2, on: "a", at: 0.2)
        #expect(t.isPending(2))
    }

    @Test func ignoredRepeatNeitherTriggersNorTakesPartInRollover() {
        let t = make(TouchRules(ignoreRepeatedTaps: 0.35))
        _ = t.began(1, on: "a", at: 0)
        _ = t.ended(1, on: "a", at: 0.1)
        _ = t.began(2, on: "s", at: 0.15)
        // The bounce on "a" doesn't commit the pending "s".
        #expect(t.began(3, on: "a", at: 0.2) == [S(3, .ignoredRepeat)])
        #expect(t.isPending(2))
        // A later real press commits "s" but not the ignored "a".
        #expect(events(t.began(4, on: "d", at: 0.3)) == [.commit("s")])
    }

    @Test func cancelAllForgetsRecentKeys() {
        let t = make(TouchRules(ignoreRepeatedTaps: 0.35))
        _ = t.began(1, on: "a", at: 0)
        _ = t.ended(1, on: "a", at: 0.1)
        t.cancelAll()
        #expect(events(t.began(2, on: "a", at: 0.2)) == [])
        #expect(t.heldKeys == ["a"])
    }

    // MARK: Values from user defaults

    @Test func rulesRangeCheckHandEditedValues() {
        #expect(TouchRules(ignoreBriefTouches: -1).ignoreBriefTouches == 0)
        #expect(TouchRules(ignoreBriefTouches: .nan).ignoreBriefTouches == 0)
        #expect(TouchRules(ignoreRepeatedTaps: .infinity).ignoreRepeatedTaps == 0)
        #expect(TouchRules(ignoreRepeatedTaps: 60).ignoreRepeatedTaps == TouchRules.longest)
        #expect(TouchRules() == TouchRules(typeWhereLanded: false, ignoreBriefTouches: 0, ignoreRepeatedTaps: 0))
    }
}

@Suite struct KeyRepeatTests {
    @Test func usesTheSystemTiming() {
        let r = KeyRepeat(systemDelay: 0.25, systemInterval: 1.0 / 30)
        #expect(r?.delay == 0.25)
        #expect(r?.interval == 1.0 / 30)
    }

    @Test func offInSystemSettingsMeansNoRepeat() {
        // The Off position stores a key-repeat delay (threshold) of 0.
        #expect(KeyRepeat(systemDelay: 0, systemInterval: 0.033) == nil)
        // Older macOS and setup scripts use a huge delay (300000 ticks of 1/60 s).
        #expect(KeyRepeat(systemDelay: 300_000.0 / 60, systemInterval: 0.033) == nil)
        #expect(KeyRepeat(systemDelay: 0.25, systemInterval: 300_000.0 / 60) == nil)
        #expect(KeyRepeat(systemDelay: .nan, systemInterval: 0.033) == nil)
        #expect(KeyRepeat(systemDelay: 0.25, systemInterval: 0) == nil)
    }

    @Test func slowestSliderSettingsStillRepeat() {
        #expect(KeyRepeat(systemDelay: 2, systemInterval: 2) != nil)
    }

    @Test func tinyValuesAreClampedToOneTick() {
        #expect(KeyRepeat(systemDelay: 0.001, systemInterval: 0.001)?.interval == KeyRepeat.shortest)
    }

    @Test func slidingOntoAnotherRepeatingKeyStopsTheRepeat() {
        // ↑ sits beside delete, and the arrows beside each other.
        #expect(KeyRepeat.keepsRepeating("UP", over: "UP", typeWhereLanded: false))
        #expect(!KeyRepeat.keepsRepeating("UP", over: "DEL", typeWhereLanded: false))
        #expect(!KeyRepeat.keepsRepeating("UP", over: "a", typeWhereLanded: false))
        #expect(!KeyRepeat.keepsRepeating("UP", over: nil, typeWhereLanded: false))
    }

    @Test func withTypeWhereLandedTheLandingKeyKeepsRepeating() {
        #expect(KeyRepeat.keepsRepeating("DEL", over: "UP", typeWhereLanded: true))
        #expect(KeyRepeat.keepsRepeating("DEL", over: nil, typeWhereLanded: true))
    }

    @Test func stopsAfterTheSafetyCap() {
        let r = KeyRepeat(systemDelay: 0.25, systemInterval: 0.03)!
        #expect(r.continues(at: 109.9, since: 100))
        #expect(!r.continues(at: 110.1, since: 100))
    }
}
