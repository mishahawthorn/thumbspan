import AppKit
import Carbon.HIToolbox
import ThumbspanCore

/// Types into whatever app has focus by posting synthetic key events.
///
/// Characters the current keyboard layout can produce with no modifier or Shift are sent as
/// real key codes, so they behave like physical typing everywhere (terminals, shortcuts,
/// games). Anything else (€, …, or characters needing Option) is sent as a Unicode string
/// attached to the event, which ordinary text fields accept.
///
/// Shortcuts and navigation keys (`press(_: Keystroke)`) are always key codes: the modifier
/// flags ride on the key's own down and up events, so nothing is left held afterward.
final class KeyInjector {
    enum SpecialKey: CGKeyCode {
        case delete = 51      // kVK_Delete
        case returnKey = 36   // kVK_Return
    }

    private struct Stroke {
        let keyCode: CGKeyCode
        let flags: CGEventFlags
    }

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == TypedEvent.marker
    }

    private var map: [String: Stroke] = [:]
    private var mapSourceID: String?
    private let source = CGEventSource(stateID: .privateState)
    private var warnedNoPermission = false

    /// Post to this process only, instead of to whatever has focus.
    private let only: pid_t?

    init(only: pid_t? = nil) {
        self.only = only
        rebuildMap()
    }

    /// Typing is allowed into chosen apps only. macOS 27.3 then drops whatever is posted where a
    /// keyboard's events come in, even if a chosen app has focus, but lets through what is posted
    /// to the login session.
    var isLimited = false

    private func send(_ event: CGEvent) {
        if let only { event.postToPid(only) } else { event.post(tap: isLimited ? .cgSessionEventTap : .cghidEventTap) }
    }

    /// The selected layout's ID. Checked before every keystroke: the input-source-changed
    /// distributed notification is suspended while an app is inactive, and this app never is.
    private static func currentSourceID() -> String? {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    func type(_ text: String) {
        checkPermission()
        if Self.currentSourceID() != mapSourceID { rebuildMap() }
        for ch in text {
            let s = String(ch)
            if let stroke = map[s] {
                post(stroke.keyCode, flags: stroke.flags)
            } else {
                postUnicode(s)
            }
        }
    }

    func press(_ key: SpecialKey) {
        checkPermission()
        post(key.rawValue, flags: [])
    }

    /// Posts a key code with modifier flags: ⌘C, ⇧→, Tab. A character is looked up in the current
    /// layout's map; a letter or digit the layout lacks (Cyrillic, Greek) falls back to the US key
    /// position, as a physical keyboard's shortcuts do. Returns false if the character has no key
    /// at all (€ on a US layout): sending it as text would type it rather than run the shortcut.
    @discardableResult
    func press(_ stroke: Keystroke) -> Bool {
        checkPermission()
        var flags = Self.flags(stroke.modifiers)
        let code: CGKeyCode
        switch stroke.key {
        case .character(let s):
            if Self.currentSourceID() != mapSourceID { rebuildMap() }
            if let mapped = map[s] {
                code = mapped.keyCode
                flags.formUnion(mapped.flags)
            } else if let ansi = Self.usKeyCodes[s] {
                code = ansi
            } else {
                return false
            }
        case .space: code = CGKeyCode(kVK_Space)
        case .delete: code = SpecialKey.delete.rawValue
        case .enter: code = SpecialKey.returnKey.rawValue
        case .navigation(let key):
            switch key {
            case .tab: code = CGKeyCode(kVK_Tab)
            case .escape: code = CGKeyCode(kVK_Escape)
            case .left: code = CGKeyCode(kVK_LeftArrow)
            case .right: code = CGKeyCode(kVK_RightArrow)
            case .up: code = CGKeyCode(kVK_UpArrow)
            case .down: code = CGKeyCode(kVK_DownArrow)
            }
            // A physical arrow key's events carry these two flags; match them so apps that
            // look at the flags see an ordinary arrow.
            if key.isArrow { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
        }
        post(code, flags: flags)
        return true
    }

    private static func flags(_ m: KeyModifiers) -> CGEventFlags {
        var f: CGEventFlags = []
        if m.contains(.shift) { f.insert(.maskShift) }
        if m.contains(.control) { f.insert(.maskControl) }
        if m.contains(.option) { f.insert(.maskAlternate) }
        if m.contains(.command) { f.insert(.maskCommand) }
        return f
    }

    /// US key positions of the letters and digits, for shortcuts on layouts that have no
    /// Latin letters: macOS matches those shortcuts by key position.
    private static let usKeyCodes: [String: CGKeyCode] = {
        let letters: [Int] = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
                              kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
                              kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
                              kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
        let digits: [Int] = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                             kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        var out: [String: CGKeyCode] = [:]
        for (c, code) in zip("abcdefghijklmnopqrstuvwxyz", letters) { out[String(c)] = CGKeyCode(code) }
        for (c, code) in zip("0123456789", digits) { out[String(c)] = CGKeyCode(code) }
        return out
    }()

    private func checkPermission() {
        guard !warnedNoPermission, !Permissions.canType else { return }
        warnedNoPermission = true
        Log.info("cannot type: Thumbspan lacks Accessibility permission (menu → Grant Typing Permission…). After a rebuild the old grant no longer applies: run `tccutil reset Accessibility io.github.mishahawthorn.thumbspan` and grant again.")
    }

    private func post(_ code: CGKeyCode, flags: CGEventFlags) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: TypedEvent.marker)
        up.setIntegerValueField(.eventSourceUserData, value: TypedEvent.marker)
        send(down)
        send(up)
    }

    private func postUnicode(_ s: String) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return }
        let utf16 = Array(s.utf16)
        utf16.withUnsafeBufferPointer { buf in
            down.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
            up.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
        }
        down.flags = []
        up.flags = []
        down.setIntegerValueField(.eventSourceUserData, value: TypedEvent.marker)
        up.setIntegerValueField(.eventSourceUserData, value: TypedEvent.marker)
        send(down)
        send(up)
    }

    /// Reverse-maps the current layout: which key code (plus Shift or not) produces each character.
    func rebuildMap() {
        var newMap: [String: Stroke] = [:]
        let sourceID = Self.currentSourceID()
        // Match the keyboard type the map is built with (ANSI/ISO/JIS differ for a few keys).
        source?.keyboardType = CGEventSourceKeyboardType(LMGetKbdType())
        defer {
            map = newMap
            mapSourceID = sourceID
            Log.info("keyboard layout map rebuilt for \(sourceID ?? "unknown layout"): \(newMap.count) characters")
        }
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return
        }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        // Keypad keys produce digits too; prefer the main block so apps don't see keypad events.
        let keypad: Set<Int> = [65, 67, 69, 71, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
        let combos: [(UInt32, CGEventFlags)] = [
            (0, []),
            (UInt32(shiftKey >> 8) & 0xFF, .maskShift),
        ]
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            for (modifiers, flags) in combos {
                for code in 0..<128 where !keypad.contains(code) {
                    var deadKeyState: UInt32 = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    var length = 0
                    // Translate with dead keys enabled: a dead key (accent keys on international
                    // layouts) yields no character and a non-zero dead-key state. Those are
                    // left out of the map so their characters go through the Unicode path
                    // instead of starting an accent sequence in the target app.
                    let status = UCKeyTranslate(
                        layout, UInt16(code), UInt16(kUCKeyActionDown), modifiers,
                        UInt32(LMGetKbdType()), 0,
                        &deadKeyState, chars.count, &length, &chars
                    )
                    guard status == noErr, deadKeyState == 0, length > 0 else { continue }
                    let s = String(utf16CodeUnits: chars, count: length)
                    guard let scalar = s.unicodeScalars.first, scalar.value >= 0x20, scalar.value != 0x7F else { continue }
                    if newMap[s] == nil {
                        newMap[s] = Stroke(keyCode: CGKeyCode(code), flags: flags)
                    }
                }
            }
        }
    }
}
