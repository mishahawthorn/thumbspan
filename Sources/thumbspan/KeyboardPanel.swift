import AppKit
import ThumbspanCore

/// A floating, non-activating panel holding one keyboard view (a split half, or the one-handed
/// keyboard). Touching it must never take focus away from the app being typed into, so it
/// can't become key or main.
final class KeyboardPanel: NSPanel {
    let keyboardView: KeyboardView
    /// Stands in for being on screen when a scene is replayed without windows.
    var shownOffscreen = false
    var isShown: Bool { isVisible || shownOffscreen }

    init(side: Side) {
        keyboardView = KeyboardView(side: side)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovable = false
        isReleasedWhenClosed = false
        contentView = keyboardView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
