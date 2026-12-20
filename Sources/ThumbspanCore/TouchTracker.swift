import Foundation

/// Turns touch begin/move/end into key presses, handling two-thumb rollover.
///
/// Rules (modeled on the iPad keyboard):
/// - Ordinary keys commit on release, using the key under the finger at that moment.
/// - A new touch first commits every earlier pending touch, oldest first. Fast thumbs overlap;
///   this keeps the typed order equal to the touch-down order.
/// - Keys that fire on touch-down (backspace, shift, layer switches) act immediately and are
///   never reached by sliding onto them.
///
/// `rules` (all off by default) change this for less precise touches:
/// - `typeWhereLanded`: a press commits the key it landed on; moves don't change it.
/// - `ignoreBriefTouches`: a press is *accepted* only once held that long. Lifted earlier, it
///   types nothing. Everything above that happens at touch-down happens at acceptance instead.
///   Every press waits the same time, so the ordering rule still holds.
/// - `ignoreRepeatedTaps`: a press that begins within that time after a press that typed the
///   same key lifted is ignored. Measured from the lift, so that a bounce at the end of a long
///   hold (backspace) is caught too.
///
/// Times are passed in (seconds on any monotonic clock). When a press is waiting for acceptance,
/// `nextDeadline` says when to call `advance(to:)`. Every call that takes a time first accepts
/// whatever became due, so a late timer can't reorder presses.
public final class TouchTracker<ID: Hashable, Key: Equatable> {
    public enum Event: Equatable {
        case down(Key)
        case commit(Key)
    }

    /// What happened, and to which press.
    public struct Step: Equatable {
        public enum Kind: Equatable {
            /// The press counts from now on (right at touch-down with `ignoreBriefTouches` off):
            /// the moment for its haptic click.
            case accepted(Key)
            case down(Key)
            case commit(Key)
            /// Lifted before `ignoreBriefTouches`: nothing typed.
            case ignoredBrief
            /// Began within `ignoreRepeatedTaps` of the same key: ignored until it lifts.
            case ignoredRepeat
        }

        public let id: ID
        public let kind: Kind

        public init(_ id: ID, _ kind: Kind) {
            self.id = id
            self.kind = kind
        }

        /// The key action in this step, if any.
        public var event: Event? {
            switch kind {
            case .down(let k): return .down(k)
            case .commit(let k): return .commit(k)
            case .accepted, .ignoredBrief, .ignoredRepeat: return nil
            }
        }
    }

    private struct Active {
        var key: Key?
        let order: Int
        /// When the finger touched down (earlier than the begin for a resolved near miss).
        let landed: TimeInterval
        /// When the press is accepted: `ignoreBriefTouches` after it landed, but never before
        /// an earlier press.
        let deadline: TimeInterval
        var accepted = false
        var committed = false
        /// A repeated tap: never accepted, never types.
        var ignored = false
    }

    public var rules = TouchRules()

    private var active: [ID: Active] = [:]
    private var counter = 0
    /// Keys typed by presses that have since lifted, with the lift time (for repeated taps).
    private var recent: [(key: Key, at: TimeInterval)] = []
    private let firesOnDown: (Key) -> Bool

    public init(firesOnDown: @escaping (Key) -> Bool) {
        self.firesOnDown = firesOnDown
    }

    /// Keys under accepted touches currently down (for highlighting), oldest first.
    public var heldKeys: [Key] {
        active.values.filter { $0.accepted && !$0.ignored }.sorted { $0.order < $1.order }.compactMap(\.key)
    }

    /// The touches currently holding a key that matches, oldest first.
    public func holders(of matches: (Key) -> Bool) -> [ID] {
        active.filter { $0.value.accepted && !$0.value.ignored && $0.value.key.map(matches) == true }
            .sorted { $0.value.order < $1.value.order }.map(\.key)
    }

    public var isEmpty: Bool { active.isEmpty }

    /// When the oldest press waiting for acceptance is due, if any.
    public var nextDeadline: TimeInterval? {
        active.values.filter { !$0.accepted && !$0.ignored }.map(\.deadline).min()
    }

    public func contains(_ id: ID) -> Bool { active[id] != nil }

    /// Down and not yet acted on: canceling it now guarantees its key is never typed.
    /// False once a rollover (or touch-down firing) has committed it.
    public func isPending(_ id: ID) -> Bool { active[id].map { !$0.committed } ?? false }

    // MARK: Timed API

    /// A press began on `key` at `time`. `landedAt`: when the finger actually touched down, if
    /// earlier (a near miss that was only resolved to a key later); the hold time and repeated
    /// taps are measured from it, the ordering from now.
    public func began(_ id: ID, on key: Key?, at time: TimeInterval, landedAt: TimeInterval? = nil) -> [Step] {
        var out = advance(to: time)
        // A repeated begin for an ID we already track: treat the old one as canceled.
        if let old = active.removeValue(forKey: id) { noteLift(old, at: time) }
        let landed = min(landedAt ?? time, time)
        counter += 1

        if let key, isRepeatedTap(key, landedAt: landed, now: time) {
            active[id] = Active(key: key, order: counter, landed: landed, deadline: .infinity, ignored: true)
            out.append(Step(id, .ignoredRepeat))
            return out
        }
        // Never before a press that began earlier: acceptance must follow touch-down order.
        let earliest = active.values.filter { !$0.ignored }.map(\.deadline).max() ?? -.infinity
        let deadline = max(landed + rules.ignoreBriefTouches, earliest)
        active[id] = Active(key: key, order: counter, landed: landed, deadline: deadline)
        if deadline <= time { out += accept(id) }
        return out
    }

    public func moved(_ id: ID, to key: Key?, at time: TimeInterval) -> [Step] {
        let out = advance(to: time)
        guard !rules.typeWhereLanded, let a = active[id], !a.committed, !a.ignored,
              let key, !firesOnDown(key) else { return out }
        // Landed on a touch-down key that is still waiting for its hold time: it keeps that key,
        // as it would have if it had fired on touch-down.
        if let current = a.key, firesOnDown(current) { return out }
        active[id]?.key = key
        return out
    }

    public func ended(_ id: ID, on key: Key?, at time: TimeInterval) -> [Step] {
        var out = advance(to: time)
        // Held long enough, but its acceptance was put back behind a press that began earlier
        // and landed later (a near miss or hidden key, resolved only now). It counts; typing it
        // now, before that press, keeps the order the fingers actually landed in.
        if let a = active[id], !a.accepted, !a.ignored, a.landed + rules.ignoreBriefTouches <= time {
            out += accept(id)
        }
        guard let a = active.removeValue(forKey: id), !a.ignored else { return out }
        guard a.accepted else {
            if a.key != nil { out.append(Step(id, .ignoredBrief)) }
            return out
        }
        if !a.committed {
            var final = a.key
            if !rules.typeWhereLanded, let key, !firesOnDown(key) { final = key }
            if let final { out.append(Step(id, .commit(final))) }
            noteLift(Active(key: final, order: a.order, landed: a.landed, deadline: a.deadline, accepted: true, committed: true), at: time)
        } else {
            noteLift(a, at: time)
        }
        return out
    }

    /// The press is gone without a normal release (system cancel, became a swipe).
    public func cancelled(_ id: ID, at time: TimeInterval) -> [Step] {
        let out = advance(to: time)
        if let a = active.removeValue(forKey: id) { noteLift(a, at: time) }
        return out
    }

    /// Accepts every press whose hold time has been reached by `time`, in touch-down order.
    public func advance(to time: TimeInterval) -> [Step] {
        var out: [Step] = []
        while let next = active
            .filter({ !$0.value.accepted && !$0.value.ignored && $0.value.deadline <= time })
            .min(by: { ($0.value.deadline, $0.value.order) < ($1.value.deadline, $1.value.order) }) {
            out += accept(next.key)
        }
        return out
    }

    /// Drops every press still waiting for `ignoreBriefTouches` (after accepting any that are
    /// due by `time`). For a swipe starting: a pending backspace, shift or layer key mustn't fire
    /// in the middle of the word. Accepted presses carry on.
    public func cancelWaiting(at time: TimeInterval) -> [Step] {
        let out = advance(to: time)
        for (id, a) in active where !a.accepted && !a.ignored { active[id] = nil }
        return out
    }

    public func cancelAll() {
        active.removeAll()
        recent.removeAll()
    }

    // MARK: Untimed API (the rules above that need time are inert here)

    public func began(_ id: ID, on key: Key?) -> [Event] { began(id, on: key, at: 0).compactMap(\.event) }
    public func moved(_ id: ID, to key: Key?) { _ = moved(id, to: key, at: 0) }
    public func ended(_ id: ID, on key: Key?) -> [Event] { ended(id, on: key, at: 0).compactMap(\.event) }
    public func cancelled(_ id: ID) { _ = cancelled(id, at: 0) }

    // MARK: Internals

    /// The press counts: commit every earlier pending press, oldest first, then fire it if it
    /// is a touch-down key.
    private func accept(_ id: ID) -> [Step] {
        guard let a = active[id], !a.accepted, !a.ignored else { return [] }
        active[id]?.accepted = true
        var out: [Step] = []
        if let k = a.key { out.append(Step(id, .accepted(k))) }
        let earlier = active.filter { $0.value.order < a.order && $0.value.accepted && !$0.value.committed && !$0.value.ignored }
        for (tid, e) in earlier.sorted(by: { $0.value.order < $1.value.order }) {
            if let k = e.key { out.append(Step(tid, .commit(k))) }
            active[tid]?.committed = true
        }
        if let k = a.key, firesOnDown(k) {
            out.append(Step(id, .down(k)))
            active[id]?.committed = true
        }
        return out
    }

    private func isRepeatedTap(_ key: Key, landedAt: TimeInterval, now: TimeInterval) -> Bool {
        let window = rules.ignoreRepeatedTaps
        recent.removeAll { now - $0.at >= max(window, 0) }
        guard window > 0 else { return false }
        // Landing before that lift means two fingers overlapping, not a bounce.
        return recent.contains { $0.key == key && landedAt >= $0.at && landedAt - $0.at < window }
    }

    /// A press that typed its key lifted: remember when, for repeated taps.
    private func noteLift(_ a: Active, at time: TimeInterval) {
        guard rules.ignoreRepeatedTaps > 0, a.committed, !a.ignored, let k = a.key else { return }
        recent.removeAll { $0.key == k }
        recent.append((k, time))
    }
}
