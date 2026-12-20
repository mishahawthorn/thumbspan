import Foundation

/// A timer handed out by an `InputClock`.
public protocol InputTimer: AnyObject {
    func invalidate()
}

/// Where the keyboard gets its time and its timers from: the system when it runs for real, a
/// `VirtualClock` when a scene is replayed offscreen, so that every run is identical.
public protocol InputClock: AnyObject {
    /// Seconds; only differences mean anything.
    var now: TimeInterval { get }
    /// Calls `block` after `interval` seconds, then (with `repeats`) every `interval` seconds
    /// until invalidated.
    @discardableResult
    func schedule(after interval: TimeInterval, repeats: Bool, _ block: @escaping () -> Void) -> InputTimer
}

/// Time that only passes when told to. Timers fire in the order they are due, and in the order
/// they were scheduled when due together.
public final class VirtualClock: InputClock {
    private final class Entry: InputTimer {
        var due: TimeInterval
        var order: Int
        let interval: TimeInterval?
        let block: () -> Void
        var valid = true

        init(due: TimeInterval, order: Int, interval: TimeInterval?, block: @escaping () -> Void) {
            self.due = due
            self.order = order
            self.interval = interval
            self.block = block
        }

        func invalidate() { valid = false }
    }

    public private(set) var now: TimeInterval
    private var entries: [Entry] = []
    private var order = 0

    public init(now: TimeInterval = 0) { self.now = now }

    @discardableResult
    public func schedule(after interval: TimeInterval, repeats: Bool, _ block: @escaping () -> Void) -> InputTimer {
        order += 1
        // A repeating timer with no interval would never let `advance` finish.
        let e = Entry(due: now + max(0, interval), order: order, interval: repeats ? max(interval, 0.001) : nil, block: block)
        entries.append(e)
        return e
    }

    /// Moves time forward to `time`, firing everything due on the way at the moment it is due
    /// (including timers scheduled by the ones that fire).
    public func advance(to time: TimeInterval) {
        while true {
            entries.removeAll { !$0.valid }
            guard let next = entries.min(by: { ($0.due, $0.order) < ($1.due, $1.order) }), next.due <= time else { break }
            now = max(now, next.due)
            if let interval = next.interval {
                order += 1
                next.due += interval
                next.order = order
            } else {
                next.valid = false
            }
            next.block()
        }
        now = max(now, time)
    }
}
