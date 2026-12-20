import AppKit

extension DefaultsKey {
    /// Key labels and symbols about 1.3× larger. Off by default.
    static let largerLabels = "largerLabels"
}

extension Notification.Name {
    /// One of Thumbspan's own display settings changed (the system's have their own notification).
    static let thumbspanDisplayOptionsChanged = Notification.Name("io.github.mishahawthorn.thumbspan.displayOptionsChanged")
}

/// Everything that changes how the keyboard is drawn for accessibility: the system's display
/// settings (System Settings → Accessibility → Display) plus Larger Labels. A plain value, so the
/// preview renderer can draw each variant without touching the system settings.
struct DisplayOptions: Equatable {
    var increaseContrast = false
    var reduceTransparency = false
    var differentiateWithoutColor = false
    var reduceMotion = false
    var largerLabels = false

    /// The standard look, also used for the README's images.
    static let standard = DisplayOptions()

    /// The system settings as they are now, plus our own Larger Labels.
    static var current: DisplayOptions {
        let ws = NSWorkspace.shared
        return DisplayOptions(
            increaseContrast: ws.accessibilityDisplayShouldIncreaseContrast,
            reduceTransparency: ws.accessibilityDisplayShouldReduceTransparency,
            differentiateWithoutColor: ws.accessibilityDisplayShouldDifferentiateWithoutColor,
            reduceMotion: ws.accessibilityDisplayShouldReduceMotion,
            largerLabels: UserDefaults.app.bool(forKey: DefaultsKey.largerLabels))
    }

    static var largerLabelsSetting: Bool {
        get { UserDefaults.app.bool(forKey: DefaultsKey.largerLabels) }
        set {
            UserDefaults.app.set(newValue, forKey: DefaultsKey.largerLabels)
            NotificationCenter.default.post(name: .thumbspanDisplayOptionsChanged, object: nil)
        }
    }

    /// Big enough to notice, small enough that one-character labels still sit well inside the
    /// smallest one-handed key (labels that would overflow are shrunk to fit anyway).
    var labelScale: CGFloat { largerLabels ? 1.3 : 1 }

    /// Pressed keys and latched shift are shown by an inverted fill (dark label on a light key)
    /// rather than a lighter gray, which keeps the label readable and doesn't depend on color.
    var invertsActiveKeys: Bool { increaseContrast || differentiateWithoutColor }
    /// Panels are drawn opaque, whatever the Opacity menu says.
    var overridesOpacity: Bool { reduceTransparency || increaseContrast }

    /// For the log: which options are on, by name only.
    var summary: String {
        let on = [(increaseContrast, "increase contrast"), (reduceTransparency, "reduce transparency"),
                  (differentiateWithoutColor, "differentiate without color"), (reduceMotion, "reduce motion"),
                  (largerLabels, "larger labels")].filter(\.0).map(\.1)
        return on.isEmpty ? "none" : on.joined(separator: ", ")
    }
}
