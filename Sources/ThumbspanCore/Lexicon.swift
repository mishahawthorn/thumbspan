import Foundation

/// A word list with relative frequencies, the swipe decoder's vocabulary and prior.
public struct Lexicon: Sendable {
    public struct Entry: Equatable, Sendable {
        /// Exactly as it should be typed: "the", "I", "don't", "Monday".
        public let word: String
        /// Relative count, > 0.
        public let frequency: Double

        public init(word: String, frequency: Double) {
            self.word = word
            self.frequency = frequency
        }
    }

    public let entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    /// Lines "word<TAB>count"; blank lines and lines starting with # are ignored; malformed lines
    /// skipped. A line is malformed unless it has exactly one tab, a non-empty word and a finite
    /// count above zero. Spaces around either field are trimmed; LF, CRLF and CR all end a line.
    public init(parsing text: String) {
        var entries: [Entry] = []
        let body = text.hasPrefix("\u{FEFF}") ? text.dropFirst() : Substring(text)   // byte-order mark
        // "\r\n" is a single Character, and isNewline is true for it, so CRLF splits correctly.
        for line in body.split(whereSeparator: \.isNewline) {
            guard let first = line.first(where: { $0 != " " && $0 != "\t" }), first != "#" else { continue }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 2 else { continue }
            let word = fields[0].trimmingCharacters(in: .whitespaces)
            guard !word.isEmpty,
                  let count = Double(fields[1].trimmingCharacters(in: .whitespaces)),
                  count.isFinite, count > 0 else { continue }
            entries.append(Entry(word: word, frequency: count))
        }
        self.entries = entries
    }
}
