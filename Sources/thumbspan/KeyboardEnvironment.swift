import AppKit
import Carbon.HIToolbox
import ThumbspanCore

/// Receives what the keyboard types.
protocol Typist: AnyObject {
    func type(_ text: String)
    func press(_ key: KeyInjector.SpecialKey)
    /// False if the keystroke has no key on the current layout and so wasn't posted.
    @discardableResult
    func press(_ stroke: Keystroke) -> Bool
}

extension KeyInjector: Typist {}

/// Where the keyboard may be placed, and how big a millimeter is there.
struct KeyboardScreen {
    var usableFrame: CGRect
    var pointsPerMM: CGFloat
}

/// Everything the controller takes from the Mac around it. The defaults are the real thing;
/// a scene replayed offscreen supplies its own (SceneStudio), so it runs the same views and
/// controller without showing a window, typing anywhere or reading this Mac's settings.
struct KeyboardEnvironment {
    var clock: InputClock = SystemClock()
    var typist: Typist = KeyInjector()
    var canListen: () -> Bool = { Permissions.canListen }
    var secureInput: () -> Bool = { IsSecureEventInputEnabled() }
    var displayOptions: () -> DisplayOptions = { .current }
    /// Nil when key repeat is off.
    var keyRepeat: () -> KeyRepeat? = {
        KeyRepeat(systemDelay: NSEvent.keyRepeatDelay, systemInterval: NSEvent.keyRepeatInterval)
    }
    var screen: () -> KeyboardScreen? = {
        NSScreen.keyboardScreen.map { KeyboardScreen(usableFrame: $0.usableFrame, pointsPerMM: $0.pointsPerMM) }
    }
    /// Panels are laid out and drawn but never put on screen, nothing on the Mac is observed,
    /// and there are no haptics.
    var offscreen = false
}

/// The system's clock. Its timers run in the common run-loop modes: in the default mode they
/// don't fire while a finger is down (macOS 27.2.1), which would stop key repeat and
/// hold-to-lock.
final class SystemClock: InputClock {
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @discardableResult
    func schedule(after interval: TimeInterval, repeats: Bool, _ block: @escaping () -> Void) -> InputTimer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

extension Timer: InputTimer {}
