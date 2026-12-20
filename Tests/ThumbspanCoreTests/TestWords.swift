import Foundation
import Testing
@testable import ThumbspanCore

/// The shipped word list (`Resources/words.txt`), loaded once for every test that needs it.
enum TestWords {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/words.txt")

    static let text: String? = try? String(contentsOf: url, encoding: .utf8)

    /// Empty if the file is missing; `WordListTests.wordListIsPresent` then says why
    /// everything that depends on it failed.
    static let lexicon = Lexicon(parsing: text ?? "")
}

@Suite struct WordListTests {
    @Test func wordListIsPresent() throws {
        _ = try #require(TestWords.text, "Resources/words.txt is missing; regenerate it with scripts/build-wordlist.swift (see CONTRIBUTING.md)")
    }
}
