import AppKit
import ThumbspanCore

extension DefaultsKey {
    /// Bool: commit the key the finger landed on; sliding doesn't change it.
    static let typeWhereLanded = "typeKeyWhereFingerLands"
    /// Seconds a press must be held before it counts; 0 or missing is off (like Slow Keys).
    static let ignoreBriefTouches = "ignoreBriefTouches"
    /// Seconds after a key's press lifts during which a new press on that key is ignored;
    /// 0 or missing is off (like Bounce Keys).
    static let ignoreRepeatedTaps = "ignoreRepeatedTaps"
}

/// Touch routing from both halves, the opt-in touch rules and key repeat. The timing decisions
/// are made by `TouchTracker` (ThumbspanCore); this side supplies the clock, a timer for the
/// moment a held press is accepted, and the effects (typing, haptics, highlights).
extension KeyboardController {
    private var uptime: TimeInterval { clock.now }

    // MARK: Touch rules (Accessibility menu)

    static var storedTouchRules: TouchRules {
        let d = UserDefaults.app
        return TouchRules(typeWhereLanded: d.bool(forKey: DefaultsKey.typeWhereLanded),
                          ignoreBriefTouches: d.double(forKey: DefaultsKey.ignoreBriefTouches),
                          ignoreRepeatedTaps: d.double(forKey: DefaultsKey.ignoreRepeatedTaps))
    }

    var touchRules: TouchRules {
        get { tracker.rules }
        set {
            let d = UserDefaults.app
            d.set(newValue.typeWhereLanded, forKey: DefaultsKey.typeWhereLanded)
            d.set(newValue.ignoreBriefTouches, forKey: DefaultsKey.ignoreBriefTouches)
            d.set(newValue.ignoreRepeatedTaps, forKey: DefaultsKey.ignoreRepeatedTaps)
            // Presses in flight were begun under the old rules (their hold deadlines, the key
            // they'll commit): drop them rather than finish them under a mix of both. A finger
            // still down then types nothing when it lifts.
            stopRepeat()
            acceptTimer?.invalidate()
            acceptTimer = nil
            // The held shift belonged to a press that is being dropped.
            holdTimer?.invalidate()
            holdTimer = nil
            tracker.cancelAll()
            tracker.rules = newValue
            updateHighlights()
            Log.info("touch rules: landed \(newValue.typeWhereLanded), brief \(newValue.ignoreBriefTouches) s, repeated \(newValue.ignoreRepeatedTaps) s")
        }
    }

    // MARK: Touch routing

    /// `landedAt`: when the finger touched down, if earlier than now (a near miss resolved to a
    /// key only later); Ignore Brief Touches and Ignore Repeated Taps count from it.
    func touchBegan(side: Side, id: PressID, key: KeyRef?, landedAt: TimeInterval? = nil) {
        guard isVisible else { return }
        let token = TouchToken(side: side, id: id)
        handle(tracker.began(token, on: key, at: uptime, landedAt: landedAt))
        updateHighlights()
    }

    func touchMoved(side: Side, id: PressID, key: KeyRef?) {
        guard isVisible else { return }
        let token = TouchToken(side: side, id: id)
        handle(tracker.moved(token, to: key, at: uptime))
        if token == repeatToken, let held = repeatKey,
           !KeyRepeat.keepsRepeating(held, over: key, typeWhereLanded: tracker.rules.typeWhereLanded) { stopRepeat() }
        updateHighlights()
    }

    func touchEnded(side: Side, id: PressID, key: KeyRef?) {
        let token = TouchToken(side: side, id: id)
        if token == repeatToken { stopRepeat() }
        handle(tracker.ended(token, on: key, at: uptime))
        updateHighlights()
    }

    func touchCancelled(side: Side, id: PressID) {
        let token = TouchToken(side: side, id: id)
        if token == repeatToken { stopRepeat() }
        handle(tracker.cancelled(token, at: uptime))
        updateHighlights()
    }

    private func handle(_ steps: [TouchTracker<TouchToken, KeyRef>.Step]) {
        let gen = inputGeneration
        for step in steps {
            // An earlier step in this batch may have hidden the keyboard.
            guard inputGeneration == gen else { break }
            switch step.kind {
            case .accepted(let key):
                // A press that counts ends any key repeat; a brush too brief to count doesn't.
                stopRepeat()
                // It also ends a hold-to-lock on another key, even though a letter types only when it lifts.
                state.pressAccepted(key.spec.action)
                if !state.awaitsAnyHold {
                    holdTimer?.invalidate()
                    holdTimer = nil
                }
                // The click marks the moment the press counts. Only for fingers on the screen: a trackpad
                // click already clicks.
                if step.id.id.isTouch { haptics.tap() }
            case .down(let key):
                Log.input("fire-down \(key.spec.action.logName)")
                performKey(key.spec.action)
                // Not if the press already lifted (a near miss accepted as it ended): it acts once.
                if key.spec.action.repeats && inputGeneration == gen && tracker.contains(step.id) { startRepeat(key, token: step.id) }
            case .commit(let key):
                Log.input("commit \(key.spec.action.logName)")
                performKey(key.spec.action)
            case .ignoredBrief, .ignoredRepeat:
                // One line for both: saying "repeated tap" would reveal double letters.
                Log.input("press ignored")
            }
        }
        scheduleAcceptance()
    }

    /// A swipe started: presses still waiting for Ignore Brief Touches are dropped.
    func cancelWaitingPresses() {
        handle(tracker.cancelWaiting(at: uptime))
        updateHighlights()
    }

    /// With Ignore Brief Touches on, a press still down at its hold time must be accepted then,
    /// even if no other touch event arrives.
    private func scheduleAcceptance() {
        acceptTimer?.invalidate()
        acceptTimer = nil
        guard let deadline = tracker.nextDeadline else { return }
        acceptTimer = clock.schedule(after: max(0, deadline - uptime), repeats: false) { [weak self] in
            guard let self else { return }
            self.acceptTimer = nil
            guard self.isVisible else { return }
            self.handle(self.tracker.advance(to: self.uptime))
            self.updateHighlights()
        }
    }

    // MARK: Key repeat

    /// Uses the delay and rate from System Settings → Keyboard, read now so changes apply
    /// without a relaunch. No repeat if the system has key repeat turned off.
    func startRepeat(_ key: KeyRef, token: TouchToken) {
        stopRepeat()
        let action = key.spec.action
        guard let timing = environment.keyRepeat() else {
            Log.input("key repeat is off in System Settings")
            return
        }
        repeatToken = token
        repeatKey = key
        let started = uptime
        repeatTimer = clock.schedule(after: timing.delay, repeats: false) { [weak self] in
            guard let self, self.repeatTick(action, token: token, timing: timing, started: started) else { return }
            self.repeatTimer = self.clock.schedule(after: timing.interval, repeats: true) { [weak self] in
                _ = self?.repeatTick(action, token: token, timing: timing, started: started)
            }
        }
    }

    /// One repeat. False (and repeat stopped) if it shouldn't continue.
    private func repeatTick(_ action: KeyAction, token: TouchToken, timing: KeyRepeat, started: TimeInterval) -> Bool {
        // Safety net if the system swallows a touch without ending or canceling it.
        guard repeatToken == token, isVisible, tracker.contains(token), timing.continues(at: uptime, since: started) else {
            Log.input("key repeat stopped (touch gone or time cap reached)")
            stopRepeat()
            return false
        }
        // Repeats keep the modifiers of the first press (a held ⇧→ keeps selecting).
        performKey(action, repeating: true)
        // A click per repeat, so you can feel how many characters went.
        if token.id.isTouch { haptics.tap(isRepeat: true) }
        return repeatToken == token
    }

    func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        repeatToken = nil
        repeatKey = nil
    }
}
