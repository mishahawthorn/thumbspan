import Foundation

/// Off, on for the next key, or locked. Shift's states; the sticky modifiers use the same ones.
public enum ShiftState: Equatable, Sendable {
    case off, once, locked
}

/// Modifier flags for one keystroke.
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let shift = KeyModifiers(rawValue: 1 << 0)
    public static let control = KeyModifiers(rawValue: 1 << 1)
    public static let option = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)

    public init(_ modifier: Modifier) {
        switch modifier {
        case .control: self = .control
        case .option: self = .option
        case .command: self = .command
        }
    }
}

/// A key to post as a key code rather than as text.
public enum StrokeKey: Equatable, Sendable {
    /// The key that types this character on the current layout (letters in lowercase).
    case character(String)
    case space
    case delete
    case enter
    case navigation(NavigationKey)
}

public struct Keystroke: Equatable, Sendable {
    public var key: StrokeKey
    public var modifiers: KeyModifiers

    public init(_ key: StrokeKey, _ modifiers: KeyModifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }
}

/// What the app should do in response to a key.
public enum Output: Equatable, Sendable {
    case insert(String)
    case delete
    case enter
    case hide
    /// Tab, Escape, an arrow, or any key while ⌃ ⌥ ⌘ are latched: a key code with flags.
    case keystroke(Keystroke)
}

/// One sticky key (shift, ⌃, ⌥, ⌘): a tap turns it on for the next key, a second tap within
/// the double-tap interval locks it, a tap while locked turns it off. Holding the tap that
/// turned it on, with nothing else pressed meanwhile, also locks it.
struct StickyKey: Sendable {
    var state: ShiftState = .off
    var lastTap: TimeInterval = -.infinity
    /// When a tap turned this key on, until anything else happens: a hold from then locks it.
    var heldFrom: TimeInterval?

    mutating func tap(at time: TimeInterval, doubleTap: TimeInterval) {
        switch state {
        case .off:
            state = .once
            heldFrom = time
        case .once:
            state = time - lastTap <= doubleTap ? .locked : .off
            heldFrom = nil
        case .locked:
            state = .off
            heldFrom = nil
        }
        lastTap = time
    }

    /// A key used it: a one-shot turns off, a lock stays.
    mutating func use() {
        if state == .once { state = .off }
        heldFrom = nil
    }

    mutating func held(at time: TimeInterval, interval: TimeInterval) -> Bool {
        guard state == .once, let from = heldFrom, time - from >= interval else { return false }
        state = .locked
        heldFrom = nil
        return true
    }
}

/// Shift, the sticky modifiers and the layer, shared by both halves.
///
/// Modifiers work like macOS Sticky Keys: tap ⌘ and then C to post ⌘C. While any of ⌃ ⌥ ⌘ is
/// latched, the next key that isn't a modifier, shift or layer key is posted as a key code with
/// those flags, and the one-shot latches are used up.
///
/// A locked shift is caps lock only: it adds no ⇧ to shortcuts, Tab or the arrows, or ⌘Q with
/// caps on would post ⌘⇧Q (log out). A one-shot shift does apply to them: ⇧→ selects, and ⌘
/// then ⇧ then Z posts ⌘⇧Z.
public struct KeyboardState: Sendable {
    public private(set) var layer: Layer = .letters
    public var doubleTapInterval: TimeInterval = 0.35
    /// Holding shift or a modifier this long, from the tap that turned it on, locks it: an
    /// alternative to the double tap for anyone who finds that timing hard.
    public var holdToLockInterval: TimeInterval = 0.5
    private var shiftKey = StickyKey()
    private var modifierKeys: [Modifier: StickyKey] = [:]
    /// The keystroke a repeating key (arrow, backspace) posted on its first press, if it
    /// posted one: repeats replay it with the same flags.
    private var repeatStroke: (action: KeyAction, stroke: Keystroke)?

    public init() {}

    public var shift: ShiftState { shiftKey.state }

    public func latch(_ modifier: Modifier) -> ShiftState { modifierKeys[modifier]?.state ?? .off }

    /// ⌃ ⌥ ⌘ currently latched (once or locked); shift not included.
    public var latchedModifiers: KeyModifiers {
        Modifier.allCases.reduce(into: KeyModifiers()) { set, m in
            if latch(m) != .off { set.insert(KeyModifiers(m)) }
        }
    }

    /// Flags the next keystroke would carry: the latched modifiers, and shift if it is on for
    /// the next key. A locked shift (caps lock) never joins a keystroke.
    public var strokeModifiers: KeyModifiers {
        latchedModifiers.union(shift == .once ? .shift : [])
    }

    public mutating func apply(_ action: KeyAction, at time: TimeInterval) -> [Output] {
        pressAccepted(action)

        repeatStroke = nil
        let latched = latchedModifiers
        switch action {
        case .text(let s):
            if !latched.isEmpty { return [stroke(.character(s.lowercased()), for: action)] }
            let out = (shift != .off && layer == .letters) ? s.uppercased() : s
            shiftKey.use()
            return [.insert(out)]
        case .space:
            return latched.isEmpty ? [.insert(" ")] : [stroke(.space, for: action)]
        case .backspace:
            return latched.isEmpty ? [.delete] : [stroke(.delete, for: action)]
        case .enter:
            return latched.isEmpty ? [.enter] : [stroke(.enter, for: action)]
        case .navigation(let key):
            // Shift on for the next key applies here even alone: ⇧→ extends a selection, ⇧Tab
            // goes backwards. Caps lock doesn't (see the type's comment).
            return [stroke(.navigation(key), for: action)]
        case .shift:
            shiftKey.tap(at: time, doubleTap: doubleTapInterval)
            return []
        case .modifier(let m):
            modifierKeys[m, default: StickyKey()].tap(at: time, doubleTap: doubleTapInterval)
            return []
        case .layer(let l):
            layer = l
            // Shift is cleared so it can't capitalize a letter typed much later, unless it is
            // part of a shortcut being built (⌘ latched, then ⇧, then over to the letters).
            if latched.isEmpty { shiftKey = StickyKey() }
            return []
        case .hide:
            reset()
            return [.hide]
        }
    }

    /// Builds a keystroke with the current flags and uses up the one-shot latches.
    private mutating func stroke(_ key: StrokeKey, for action: KeyAction) -> Output {
        let stroke = Keystroke(key, strokeModifiers)
        shiftKey.use()
        for m in Modifier.allCases { modifierKeys[m]?.use() }
        if action.repeats { repeatStroke = (action, stroke) }
        return .keystroke(stroke)
    }

    /// A key-repeat tick for a held key. Replays the keystroke its first press posted, so the
    /// flags latched for that press stay in effect while it repeats (⇧→ keeps extending the
    /// selection) even though they were used up. Otherwise it's an ordinary press.
    public mutating func applyRepeat(_ action: KeyAction, at time: TimeInterval) -> [Output] {
        if let r = repeatStroke, r.action == action { return [.keystroke(r.stroke)] }
        return apply(action, at: time)
    }

    /// Another press now counts, possibly well before it types anything (letters commit on lift).
    /// Unless it is the same key, it ends a hold-to-lock in progress, so holding shift while the
    /// other thumb types can't lock it.
    public mutating func pressAccepted(_ action: KeyAction) {
        if action != .shift { shiftKey.heldFrom = nil }
        for m in Modifier.allCases where action != .modifier(m) { modifierKeys[m]?.heldFrom = nil }
    }

    /// Ends any hold-to-lock in progress (a swipe started, a suggestion was picked): the hold
    /// was not "nothing else pressed".
    public mutating func cancelHold() {
        shiftKey.heldFrom = nil
        for m in Modifier.allCases { modifierKeys[m]?.heldFrom = nil }
    }

    /// Whether any sticky key could still be locked by holding it.
    public var awaitsAnyHold: Bool {
        awaitsHold(.shift) || Modifier.allCases.contains { awaitsHold(.modifier($0)) }
    }

    /// Whether `action` (shift or a modifier) was just turned on and a hold could still lock it.
    public func awaitsHold(_ action: KeyAction) -> Bool {
        switch action {
        case .shift: return shiftKey.heldFrom != nil
        case .modifier(let m): return modifierKeys[m]?.heldFrom != nil
        default: return false
        }
    }

    /// The key for `action` is still held down at `time`. Locks it if it has been held for
    /// `holdToLockInterval` since the tap that turned it on and nothing else was pressed.
    /// Returns whether it locked.
    public mutating func held(_ action: KeyAction, at time: TimeInterval) -> Bool {
        switch action {
        case .shift:
            return shiftKey.held(at: time, interval: holdToLockInterval)
        case .modifier(let m):
            return modifierKeys[m]?.held(at: time, interval: holdToLockInterval) ?? false
        default:
            return false
        }
    }

    /// A whole word was typed some other way (swipe): a one-shot shift is used up.
    public mutating func consumeShiftOnce() {
        shiftKey.use()
    }

    public mutating func reset() {
        layer = .letters
        releaseLatches()
    }

    /// Shift, caps lock and ⌃ ⌥ ⌘ off, layer kept. For sleep, screen lock and a user switch:
    /// a locked ⌘ left on would turn the first letters typed afterward into shortcuts.
    public mutating func releaseLatches() {
        shiftKey = StickyKey()
        modifierKeys = [:]
        repeatStroke = nil
    }
}
