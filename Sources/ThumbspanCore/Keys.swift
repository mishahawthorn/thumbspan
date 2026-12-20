import Foundation

public enum Side: String, CaseIterable, Sendable {
    case left, right
}

public enum Layer: String, CaseIterable, Sendable {
    /// `controls`: Tab, Escape, the arrows and the sticky modifiers, reached from 123 and #+=.
    case letters, numbers, symbols, controls
}

/// Sticky modifiers besides shift (shift keeps its own key and its caps-lock meaning).
public enum Modifier: String, CaseIterable, Sendable {
    case control, option, command
}

/// Keys that type no text: posted as key codes, with whatever modifiers are latched.
public enum NavigationKey: String, CaseIterable, Sendable {
    case tab, escape, left, right, up, down

    public var isArrow: Bool {
        switch self {
        case .left, .right, .up, .down: return true
        case .tab, .escape: return false
        }
    }
}

/// Split halves, or one compact keyboard docked on one side for one thumb (with swipe typing).
public enum KeyboardMode: Equatable, Sendable {
    case split
    case oneHanded(Side)

    /// How it's stored in user defaults: "split", "left" or "right".
    public var storageValue: String {
        switch self {
        case .split: return "split"
        case .oneHanded(let side): return side.rawValue
        }
    }

    public init(storageValue: String?) {
        switch storageValue {
        case "left": self = .oneHanded(.left)
        case "right": self = .oneHanded(.right)
        default: self = .split
        }
    }

    /// The panels shown in this mode.
    public var sides: [Side] {
        switch self {
        case .split: return Side.allCases
        case .oneHanded(let side): return [side]
        }
    }
}

public enum KeyAction: Equatable, Sendable {
    case text(String)
    case space
    case backspace
    case enter
    case shift
    case layer(Layer)
    case hide
    /// ⌃ ⌥ ⌘, sticky like shift: tap once for the next key, twice (or hold) to lock.
    case modifier(Modifier)
    case navigation(NavigationKey)

    /// Keys that act the moment they are touched. Everything else acts on release (or when a
    /// later touch begins), which allows sliding to correct a mis-aimed tap.
    public var firesOnTouchDown: Bool {
        switch self {
        case .backspace, .shift, .layer, .modifier: return true
        // Arrows repeat, and repeating starts from touch-down like backspace. Tab and Escape
        // act on release like letters, so a mis-aimed tap can still slide off them.
        case .navigation(let key): return key.isArrow
        case .text, .space, .enter, .hide: return false
        }
    }

    /// Held keys that auto-repeat.
    public var repeats: Bool {
        switch self {
        case .backspace: return true
        case .navigation(let key): return key.isArrow
        default: return false
        }
    }

    /// Short description for logs. Deliberately never includes the typed text; space is
    /// reported as "text" so the log doesn't reveal word lengths.
    public var logName: String {
        switch self {
        case .text, .space: return "text"
        case .backspace: return "backspace"
        case .enter: return "enter"
        case .shift: return "shift"
        case .layer(let l): return "layer:\(l.rawValue)"
        case .hide: return "hide"
        // Kinds only: which modifier or which arrow would say what the shortcut was.
        case .modifier: return "modifier"
        case .navigation: return "navigation"
        }
    }
}

public struct KeySpec: Equatable, Sendable {
    public var label: String
    public var action: KeyAction
    /// Width in key units (1 unit = one key pitch).
    public var width: Double
    /// SF Symbol name drawn instead of the label, if any.
    public var symbol: String?

    public init(_ label: String, _ action: KeyAction, width: Double = 1, symbol: String? = nil) {
        self.label = label
        self.action = action
        self.width = width
        self.symbol = symbol
    }

    public static func char(_ c: String) -> KeySpec { KeySpec(c, .text(c)) }
}

/// One panel's keys for one layer: a half of the split keyboard, or the one-handed keyboard.
public struct PanelLayout: Equatable, Sendable {
    public var rows: [[KeySpec]]
    /// Per row, an invisible key that sits just past the inner edge (iPad-style hidden keys),
    /// so overshooting toward the middle still types the neighboring key from the other half.
    public var ghosts: [KeySpec?]
    /// Rows centered in the panel (QWERTY stagger) instead of flush against the inner edge.
    public var centered: Bool
    /// A suggestion strip across the top instead of the plain drag handle.
    public var hasSuggestions: Bool

    public init(rows: [[KeySpec]], ghosts: [KeySpec?], centered: Bool = false, hasSuggestions: Bool = false) {
        self.rows = rows
        self.ghosts = ghosts
        self.centered = centered
        self.hasSuggestions = hasSuggestions
    }

    public var rowUnits: [Double] { rows.map { $0.reduce(0) { $0 + $1.width } } }
    public var maxRowUnits: Double { rowUnits.max() ?? 0 }
}
