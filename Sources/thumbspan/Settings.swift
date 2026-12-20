import Foundation
import ThumbspanCore

/// Every user-defaults key the app reads or writes, in one place.
enum DefaultsKey {
    /// "split", "left" or "right" (`KeyboardMode.storageValue`).
    static let mode = "mode"
    /// Key pitch of the split layout in millimeters.
    static let keyPitchMM = "keyPitchMM"
    static let opacity = "opacity"
    static let showTab = "showTab"
    static let hideOnPhysicalKeyboard = "hideOnPhysicalKeyboard"
    /// `Haptics.Strength` raw value.
    static let haptics = "haptics"
    /// Floating tab position: [mm from the right edge, mm from the bottom].
    static let tabOffset = "tabOffset"
    /// Bool: draw a dot under each finger, for screen recordings. Off by default; set by the
    /// stage (scripts/stage.sh), which runs with settings of its own.
    static let showTouches = "showTouches"
    /// Debugging: one log line per press (how it arrived, what kind of key). Off by default.
    static let logInput = "logInput"
    /// Debugging: also log where presses landed, which reveals the keys. Off by default.
    static let logTouchPositions = "logTouchPositions"

    /// Panel position: [mm from the outer screen edge, mm from the bottom]. The split halves
    /// and the one-handed keyboard remember theirs separately.
    static func offset(_ side: Side, oneHanded: Bool) -> String {
        oneHanded ? "offset.one.\(side.rawValue)" : "offset.\(side.rawValue)"
    }
}

extension UserDefaults {
    /// Where every setting is read and written. Replaced, before anything reads it, when a
    /// scene or a recording session runs with settings of its own.
    static var app: UserDefaults = .standard

    /// A stored [x, y] pair, or nil if it's missing or not two finite numbers (hand-edited
    /// defaults shouldn't be able to put a panel at infinity).
    func point(forKey key: String) -> CGPoint? {
        guard let a = array(forKey: key) as? [Double], a.count == 2, a[0].isFinite, a[1].isFinite else { return nil }
        return CGPoint(x: a[0], y: a[1])
    }
}
