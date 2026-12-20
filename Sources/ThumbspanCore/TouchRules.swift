import Foundation

/// Opt-in touch rules for people whose touches are less precise (tremor and the like). All off
/// by default, which gives the iPad rules described on `TouchTracker`.
public struct TouchRules: Equatable, Sendable {
    /// Type the key the finger landed on: sliding no longer changes it, so a shaky lift
    /// can't type a neighbor. Swipes (one-handed) still start when a letter press moves
    /// more than `PressRules.swipeThreshold`.
    public var typeWhereLanded: Bool
    /// Seconds a press must be held before it counts (0: off). Like macOS Slow Keys: a shorter
    /// press types nothing, and keys that act on touch-down act when this time is reached.
    public var ignoreBriefTouches: TimeInterval
    /// Seconds after a press that typed a key lifts during which a new press on the same key is
    /// ignored (0: off). Like macOS Bounce Keys. Other keys, and key repeat, are unaffected.
    public var ignoreRepeatedTaps: TimeInterval

    public init(typeWhereLanded: Bool = false, ignoreBriefTouches: TimeInterval = 0, ignoreRepeatedTaps: TimeInterval = 0) {
        self.typeWhereLanded = typeWhereLanded
        self.ignoreBriefTouches = Self.checked(ignoreBriefTouches)
        self.ignoreRepeatedTaps = Self.checked(ignoreRepeatedTaps)
    }

    /// Menu choices, in seconds (0 is Off).
    public static let briefTouchChoices: [TimeInterval] = [0, 0.1, 0.2, 0.3, 0.5]
    public static let repeatedTapChoices: [TimeInterval] = [0, 0.2, 0.35, 0.5]

    /// Longest delay accepted from a hand-edited default.
    public static let longest: TimeInterval = 2

    /// Values come from user defaults, which people edit by hand: anything that isn't a sane
    /// number of seconds becomes 0 (off), and long values are capped.
    public static func checked(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return min(seconds, longest)
    }
}

/// Key repeat timing taken from System Settings → Keyboard (NSEvent.keyRepeatDelay and
/// keyRepeatInterval), read each time a repeat starts so changes apply without a relaunch.
public struct KeyRepeat: Equatable, Sendable {
    /// Repeats stop this long after they started, in case the system swallows the release.
    public static let safetyCap: TimeInterval = 10
    /// The settings sliders top out at 2 s for both values. Anything far beyond that means
    /// repeat is effectively off (older macOS and some setup scripts store a huge delay).
    public static let offBeyond: TimeInterval = 5
    /// One tick of the system's 1/60 s unit: a hand-edited zero mustn't spin a timer.
    public static let shortest: TimeInterval = 1.0 / 60

    public let delay: TimeInterval
    public let interval: TimeInterval

    /// Nil when the system has key repeat turned off. With the Key Repeat Rate slider at Off,
    /// System Settings on macOS 27.2.1 sets the HID key-repeat threshold (the delay) to 0, so
    /// a delay of 0 means off; so does a delay or interval beyond `offBeyond`.
    public init?(systemDelay: TimeInterval, systemInterval: TimeInterval) {
        guard systemDelay.isFinite, systemInterval.isFinite,
              systemDelay > 0, systemInterval > 0,
              systemDelay <= Self.offBeyond, systemInterval <= Self.offBeyond else { return nil }
        delay = max(systemDelay, Self.shortest)
        interval = max(systemInterval, Self.shortest)
    }

    /// Whether a repeating key keeps repeating when the finger holding it is now over
    /// `current`. Sliding onto anything else stops it, including another repeating key (the
    /// arrows sit together, ↑ beside delete). With Type Key Where Finger Lands the landing key
    /// stays the key, so drifting off it doesn't stop it.
    public static func keepsRepeating<Key: Equatable>(_ repeating: Key, over current: Key?, typeWhereLanded: Bool) -> Bool {
        typeWhereLanded || current == repeating
    }

    /// Whether a repeat due at `time` may still fire, for a repeat that began at `start`.
    public func continues(at time: TimeInterval, since start: TimeInterval) -> Bool {
        time - start <= Self.safetyCap
    }
}
