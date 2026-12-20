import Foundation

/// Spacing, capitalization, whole-word delete and alternative picking around swiped words.
///
/// Thumbspan can't read the text field, so this only knows what Thumbspan itself typed since
/// the context was last reset (keyboard shown or hidden, a click anywhere else). With no known
/// context it adds no automatic space and no automatic capital: it never guesses.
///
/// Rules (as on iPad):
/// - A swiped word gets a space in front of it when the last thing typed was a word character
///   or punctuation, never a trailing space.
/// - A tapped letter or digit right after a swiped word gets a space first; tapped punctuation
///   attaches to the word.
/// - Backspace right after a swiped word deletes the whole word and the space added for it.
/// - Until something else is typed, the word can be swapped for one of its alternatives.
/// - Shift capitalizes the word (caps lock: all capitals); so does a known sentence start.
public struct SwipeComposer: Sendable {
    public struct Swipe: Equatable, Sendable {
        /// As typed (with any capitalization applied).
        public var word: String
        public var alternatives: [String]
        let addedSpace: Bool
        let contextBefore: String?
    }

    /// The last few characters Thumbspan typed, or nil if unknown.
    public private(set) var recent: String?
    /// The swiped word that can still be deleted whole or swapped.
    public private(set) var lastSwipe: Swipe?

    private static let keep = 4
    /// After these, a word follows without a space.
    private static let opening: Set<Character> = ["(", "[", "{", "“", "‘", "/", "-", "@", "#"]
    /// Straight quotes open or close depending on what comes before them.
    private static let straightQuotes: Set<Character> = ["\"", "'"]
    private static let closing: Set<Character> = [")", "]", "}", "”", "’", "\"", "'"]

    public init() {}

    /// The caret may have moved or the text changed without us: forget everything.
    public mutating func resetContext() {
        recent = nil
        lastSwipe = nil
    }

    /// A word was swiped. Returns the text to type (the word, perhaps with a space in front).
    /// `candidates` is best first, as the decoder returns them, in lexicon spelling.
    public mutating func swiped(_ candidates: [String], shift: ShiftState) -> String? {
        guard let best = candidates.first, !best.isEmpty else { return nil }
        let space = needsSpace
        let context = (recent ?? "") + (space ? " " : "")
        let capitalize = shift == .once || (recent != nil && Self.isSentenceStart(context))
        func shaped(_ w: String) -> String {
            if shift == .locked { return w.uppercased() }
            return capitalize ? w.prefix(1).uppercased() + w.dropFirst() : w
        }
        let word = shaped(best)
        var seen: Set<String> = [word]
        let alternatives = candidates.dropFirst().map(shaped).filter { seen.insert($0).inserted }
        lastSwipe = Swipe(word: word, alternatives: alternatives, addedSpace: space, contextBefore: recent)
        let text = (space ? " " : "") + word
        append(text)
        return text
    }

    /// A tapped key is about to type `s`. Returns text to type before it (an automatic space
    /// after a swiped word), already accounted for; call `typed(_:)` for `s` itself after.
    public mutating func willType(_ s: String) -> String {
        defer { lastSwipe = nil }
        // Letters, digits and opening marks start something new; closing marks and other
        // punctuation attach to the word. A straight quote right after a word closes.
        guard lastSwipe != nil, let c = s.first, c.isLetter || c.isNumber || Self.opening.contains(c) else { return "" }
        append(" ")
        return " "
    }

    public mutating func typed(_ s: String) {
        lastSwipe = nil
        append(s)
    }

    public mutating func enter() {
        lastSwipe = nil
        append("\n")
    }

    /// Backspace. Returns how many characters to delete: the whole swiped word (and its
    /// automatic space) right after a swipe, otherwise 1. `wholeWord: false` when caret moves
    /// can't be noticed (no Input Monitoring): then it's always a single character.
    public mutating func backspace(wholeWord: Bool = true) -> Int {
        if !wholeWord { lastSwipe = nil }
        if let s = lastSwipe {
            lastSwipe = nil
            recent = s.contextBefore
            return s.word.count + (s.addedSpace ? 1 : 0)
        }
        // Once we've deleted back past what we know, the context is unknown again.
        if let r = recent { recent = r.count > 1 ? String(r.dropLast()) : nil }
        return 1
    }

    /// Swap the last swiped word for `alternative`. Returns how many characters to delete and
    /// what to type, or nil if that's no longer possible.
    public mutating func choose(_ alternative: String) -> (delete: Int, insert: String)? {
        guard var s = lastSwipe, let i = s.alternatives.firstIndex(of: alternative) else { return nil }
        let old = s.word
        s.alternatives[i] = old
        s.word = alternative
        // Rebuild what we typed: the context before, the optional space, the new word.
        recent = s.contextBefore
        if s.addedSpace { append(" ") }
        append(alternative)
        lastSwipe = s
        return (old.count, alternative)
    }

    private var needsSpace: Bool {
        guard let r = recent, let last = r.last else { return false }
        if last.isWhitespace || Self.opening.contains(last) { return false }
        if Self.straightQuotes.contains(last) {
            // An opening quote follows whitespace or another opening mark (or starts what we
            // know); anywhere else it closed something, and the next word needs its space.
            guard let before = r.dropLast().last else { return false }
            return !(before.isWhitespace || Self.opening.contains(before))
        }
        return true
    }

    private static func isSentenceStart(_ context: String) -> Bool {
        guard let last = context.last else { return false }
        if last == "\n" { return true }
        guard last == " " else { return false }
        // Look past the spaces and any closing quotes or brackets: `said." ` ends a sentence.
        let end = context.reversed().first { $0 != " " && !closing.contains($0) }
        return end == "." || end == "!" || end == "?"
    }

    private mutating func append(_ s: String) {
        let combined = (recent ?? "") + s
        recent = String(combined.suffix(Self.keep))
    }
}
