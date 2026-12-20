import Foundation

/// The document a replayed scene types into: enough of a Mac text field to tell whether the
/// right keys arrived. Keystrokes it doesn't know are recorded rather than ignored, so a scene
/// that sends one fails instead of passing by accident.
public struct ReplayDocument: Equatable, Sendable {
    public private(set) var characters: [Character]
    public private(set) var caret: Int
    /// The other end of the selection; equal to `caret` when nothing is selected.
    public private(set) var anchor: Int
    public private(set) var unknown: [Keystroke] = []

    public var text: String { String(characters) }
    public var selection: Range<Int> { min(caret, anchor)..<max(caret, anchor) }

    public init(_ text: String = "") {
        characters = Array(text)
        caret = characters.count
        anchor = caret
    }

    public mutating func insert(_ text: String) {
        let s = selection, new = Array(text)
        characters.replaceSubrange(s, with: new)
        caret = s.lowerBound + new.count
        anchor = caret
    }

    public mutating func deleteBackward() {
        if selection.isEmpty { anchor = max(0, caret - 1) }
        insert("")
    }

    public mutating func press(_ stroke: Keystroke) {
        let m = stroke.modifiers
        switch stroke.key {
        case .character("a") where m == .command:
            anchor = 0
            caret = characters.count
        case .navigation(.left) where m.subtracting([.shift, .option]).isEmpty:
            move(-1, word: m.contains(.option), extend: m.contains(.shift))
        case .navigation(.right) where m.subtracting([.shift, .option]).isEmpty:
            move(1, word: m.contains(.option), extend: m.contains(.shift))
        case .delete where m == .option:
            if selection.isEmpty { move(-1, word: true, extend: true) }
            insert("")
        default:
            unknown.append(stroke)
        }
    }

    private mutating func move(_ direction: Int, word: Bool, extend: Bool) {
        if !extend, !selection.isEmpty, !word {
            // An arrow with a selection goes to that end of it.
            caret = direction < 0 ? selection.lowerBound : selection.upperBound
            anchor = caret
            return
        }
        func step() -> Bool {
            let to = caret + direction
            guard (0...characters.count).contains(to) else { return false }
            caret = to
            return true
        }
        /// The character the caret would pass over next.
        func ahead() -> Character? {
            let i = direction < 0 ? caret - 1 : caret
            return characters.indices.contains(i) ? characters[i] : nil
        }
        if word {
            while let c = ahead(), !c.isLetter, !c.isNumber { _ = step() }
            while let c = ahead(), c.isLetter || c.isNumber { _ = step() }
        } else {
            _ = step()
        }
        if !extend { anchor = caret }
    }
}
