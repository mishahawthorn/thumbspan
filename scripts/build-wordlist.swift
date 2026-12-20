// Builds Resources/words.txt, the swipe decoder's word list, from a frequency list.
//
//     swift scripts/build-wordlist.swift <input> <output> [maxWords]
//
// Input: one "word count" pair per line (tab or space separated), most frequent first.
// Written for FrequencyWords' en_full.txt (OpenSubtitles 2018, https://github.com/hermitdave/
// FrequencyWords, content CC BY-SA 4.0), which splits contractions into pieces ("don" + "'t",
// "i" + "'m"). It also accepts Norvig's count_1w.txt, which has no apostrophes at all; then the
// contraction counts fall back to the apostrophe-less keys ("dont", "im").
//
// Output: "word<TAB>count", most frequent first, with a # header that the Lexicon parser skips.
//
// Cleaning, with NSSpellChecker (English):
//   - keep a lowercase word if it is spelled correctly;
//   - otherwise keep its Capitalized form if that is correct (Monday, London);
//   - otherwise drop it. "i" becomes "I"; single letters other than "a" and "I" are dropped;
//   - a small denylist removes junk the spell checker accepts (www, pdf, html...), two-letter
//     words must be on a short allowlist (the checker accepts nearly any pair of letters), and
//     a few abbreviations get their capitals (Mr, TV).
// Contractions come from the hand table below. The script stops once it has maxWords words
// (default 50,000), so only the head of a big input is spell-checked.
//
// FrequencyWords: https://github.com/hermitdave/FrequencyWords, file content/2018/en/en_full.txt.

import AppKit
import CryptoKit

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write("usage: swift build-wordlist.swift <input> <output> [maxWords]\n".data(using: .utf8)!)
    exit(2)
}
let inputPath = args[1], outputPath = args[2]
let maxWords = args.count > 3 ? (Int(args[3]) ?? 50_000) : 50_000

// MARK: - Read the input

guard let text = try? String(contentsOfFile: inputPath, encoding: .utf8) else {
    FileHandle.standardError.write("cannot read \(inputPath) as UTF-8\n".data(using: .utf8)!)
    exit(1)
}

/// Lowercased token -> count. Tokens may contain apostrophes ("'m", "'t"); words are filtered later.
var counts: [String: Double] = [:]
for line in text.split(whereSeparator: \.isNewline) {
    let fields = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
    guard fields.count >= 2, let c = Double(fields[1]), c.isFinite, c > 0 else { continue }
    counts[fields[0].lowercased(), default: 0] += c
}
func count(_ token: String) -> Double { counts[token] ?? 0 }

// MARK: - Contractions

/// Whether the contraction or its apostrophe-less key should win when both are kept.
enum Order { case contractionFirst, wordFirst, natural }

/// One contraction. Its count is `share` x count(piece) when the input has the piece
/// (FrequencyWords: "'re" is shared by you're/we're/they're; "didn" is all didn't), else the
/// apostrophe-less key's count x `keyShare` (Norvig). `host` is the input token that also
/// counted each occurrence ("i" in "i 'm", "can" in "can 't"), so its count is reduced.
/// `keyIsWord`: the key is a real word that stays in the list (well/we'll); otherwise the
/// key is dropped.
struct Contraction {
    let word: String, key: String, piece: String, share: Double, host: String?
    var keyIsWord = false, keyShare = 1.0, order = Order.natural
}

let ntStems: [(String, String)] = [
    ("don't", "don"), ("didn't", "didn"), ("doesn't", "doesn"), ("isn't", "isn"), ("wasn't", "wasn"),
    ("aren't", "aren"), ("couldn't", "couldn"), ("wouldn't", "wouldn"), ("shouldn't", "shouldn"),
    ("haven't", "haven"), ("hasn't", "hasn"), ("weren't", "weren"), ("hadn't", "hadn"),
    ("ain't", "ain"), ("mustn't", "mustn"), ("needn't", "needn"),
]
var table: [Contraction] = ntStems.map { word, stem in
    Contraction(word: word, key: word.replacingOccurrences(of: "'", with: ""), piece: stem, share: 1, host: nil)
}
table += [
    // "won" also counts the verb; "can't" gets whatever "'t" is left after every other n't.
    Contraction(word: "won't", key: "wont", piece: "won", share: 0.6, host: "won", keyIsWord: true, keyShare: 0.85, order: .contractionFirst),
    Contraction(word: "can't", key: "cant", piece: "*n't", share: 1, host: "can", keyIsWord: true, keyShare: 0.85, order: .contractionFirst),

    Contraction(word: "I'm", key: "im", piece: "'m", share: 1, host: "i"),

    Contraction(word: "you're", key: "youre", piece: "'re", share: 0.50, host: "you"),
    Contraction(word: "we're", key: "were", piece: "'re", share: 0.30, host: "we", keyIsWord: true, keyShare: 0.3, order: .wordFirst),
    Contraction(word: "they're", key: "theyre", piece: "'re", share: 0.20, host: "they"),

    Contraction(word: "I'll", key: "ill", piece: "'ll", share: 0.38, host: "i", keyIsWord: true, keyShare: 0.8, order: .contractionFirst),
    Contraction(word: "you'll", key: "youll", piece: "'ll", share: 0.17, host: "you"),
    Contraction(word: "we'll", key: "well", piece: "'ll", share: 0.13, host: "we", keyIsWord: true, keyShare: 0.02, order: .wordFirst),
    Contraction(word: "he'll", key: "hell", piece: "'ll", share: 0.08, host: "he", keyIsWord: true, keyShare: 0.3),
    Contraction(word: "she'll", key: "shell", piece: "'ll", share: 0.04, host: "she", keyIsWord: true, keyShare: 0.2),
    Contraction(word: "it'll", key: "itll", piece: "'ll", share: 0.06, host: "it"),
    Contraction(word: "they'll", key: "theyll", piece: "'ll", share: 0.08, host: "they"),
    Contraction(word: "that'll", key: "thatll", piece: "'ll", share: 0.04, host: "that"),

    Contraction(word: "I've", key: "ive", piece: "'ve", share: 0.45, host: "i"),
    Contraction(word: "you've", key: "youve", piece: "'ve", share: 0.20, host: "you"),
    Contraction(word: "we've", key: "weve", piece: "'ve", share: 0.14, host: "we"),
    Contraction(word: "they've", key: "theyve", piece: "'ve", share: 0.09, host: "they"),
    Contraction(word: "could've", key: "couldve", piece: "'ve", share: 0.04, host: "could"),
    Contraction(word: "would've", key: "wouldve", piece: "'ve", share: 0.05, host: "would"),
    Contraction(word: "should've", key: "shouldve", piece: "'ve", share: 0.03, host: "should"),

    Contraction(word: "I'd", key: "id", piece: "'d", share: 0.45, host: "i", keyIsWord: true, keyShare: 0.8, order: .contractionFirst),
    Contraction(word: "you'd", key: "youd", piece: "'d", share: 0.17, host: "you"),
    Contraction(word: "he'd", key: "hed", piece: "'d", share: 0.09, host: "he"),
    Contraction(word: "she'd", key: "shed", piece: "'d", share: 0.06, host: "she", keyIsWord: true, keyShare: 0.3),
    Contraction(word: "we'd", key: "wed", piece: "'d", share: 0.09, host: "we", keyIsWord: true, keyShare: 0.3),
    Contraction(word: "they'd", key: "theyd", piece: "'d", share: 0.08, host: "they"),
    Contraction(word: "it'd", key: "itd", piece: "'d", share: 0.03, host: "it"),

    // "'s" also covers possessives (about a fifth here) and "has".
    Contraction(word: "it's", key: "its", piece: "'s", share: 0.26, host: "it", keyIsWord: true, keyShare: 0.3, order: .contractionFirst),
    Contraction(word: "that's", key: "thats", piece: "'s", share: 0.17, host: "that"),
    Contraction(word: "what's", key: "whats", piece: "'s", share: 0.07, host: "what"),
    Contraction(word: "he's", key: "hes", piece: "'s", share: 0.08, host: "he"),
    Contraction(word: "she's", key: "shes", piece: "'s", share: 0.04, host: "she"),
    Contraction(word: "there's", key: "theres", piece: "'s", share: 0.05, host: "there"),
    Contraction(word: "here's", key: "heres", piece: "'s", share: 0.02, host: "here"),
    Contraction(word: "let's", key: "lets", piece: "'s", share: 0.06, host: "let", keyIsWord: true, keyShare: 0.5),
    Contraction(word: "where's", key: "wheres", piece: "'s", share: 0.015, host: "where"),
    Contraction(word: "who's", key: "whos", piece: "'s", share: 0.015, host: "who"),
    Contraction(word: "how's", key: "hows", piece: "'s", share: 0.005, host: "how"),

    Contraction(word: "o'clock", key: "oclock", piece: "'clock", share: 1, host: nil),
    Contraction(word: "ma'am", key: "maam", piece: "'am", share: 1, host: "ma"),
]

/// "'t" left over after every listed n't contraction: that is can't.
let ntLeft = max(0, count("'t") - ntStems.reduce(0) { $0 + count($1.1) } - 0.6 * count("won"))
let hasPieces = count("'m") > 0 || count("'t") > 0

var contractionCounts: [String: Double] = [:]
var hostCuts: [String: Double] = [:]
var droppedTokens = Set<String>()     // tokens consumed by contractions
for c in table {
    let pieceCount = c.piece == "*n't" ? ntLeft : count(c.piece)
    var n = hasPieces ? c.share * pieceCount : 0
    if n <= 0 { n = count(c.key) * (c.keyIsWord ? c.keyShare : 1) }   // Norvig-style fallback
    guard n > 0 else { continue }
    contractionCounts[c.word, default: 0] += n
    if hasPieces, let host = c.host { hostCuts[host, default: 0] += n }
    if !c.keyIsWord { droppedTokens.insert(c.key) }
    if hasPieces, c.share >= 1, !c.piece.hasPrefix("'") { droppedTokens.insert(c.piece) }  // "didn"
}
for (host, cut) in hostCuts where counts[host] != nil {
    counts[host] = max(counts[host]! - cut, 0.1 * counts[host]!)
}
// The apostrophe-less key that is also a word keeps its own count; the order rules then
// make sure can't beats cant, I'll beats ill and it's beats its, while were/well stay ahead.
for c in table where c.keyIsWord {
    guard let n = contractionCounts[c.word], let k = counts[c.key] else { continue }
    switch c.order {
    case .contractionFirst: contractionCounts[c.word] = max(n, 1.25 * k)
    case .wordFirst: contractionCounts[c.word] = min(n, 0.8 * k)
    case .natural: break
    }
}

// MARK: - Spell-check

/// Junk the spell checker accepts: web/file tokens, roman numerals, interjection spellings
/// that are really subtitle noise, and abbreviations nobody swipes.
let denylist: Set<String> = [
    "www", "http", "https", "html", "htm", "pdf", "com", "org", "net", "jpg", "jpeg", "gif", "png",
    "php", "xml", "url", "mp3", "dvd", "ftp", "edu", "gov", "asp", "cgi", "rss", "faq", "usr", "src",
    "ii", "iii", "iv", "vi", "vii", "viii", "ix", "xi", "xii", "xiii", "xiv", "xv", "xx",
    "mmm", "mmmm", "hmmm", "uhh", "ahh", "ohh", "aah", "shh",
    "etc", "vs", "pp", "nd", "rd", "th",
    // Fragments of multi-word names, and fillers.
    "san", "los", "hong", "kong", "del", "von", "jin", "tae", "wha", "erm", "heh",
]
/// Subtitle artifacts that are real words but rarely typed (sound tags, credits, dropped-g
/// spellings): kept, but at a twentieth of their count so they don't take suggestion slots.
let downweighted: Set<String> = [
    "sighs", "laughs", "chuckles", "grunts", "gasps", "groans", "screams", "bleep", "beeps",
    "panting", "sobbing", "groaning", "grunting", "laughing", "gasping", "screaming", "sniffs",
    "subtitles", "ripped", "sync", "corrected", "subtitle", "captioning",
    "goin", "doin", "nothin", "somethin", "comin", "lookin", "talkin", "gettin", "fuckin",
]
/// The spell checker accepts almost any two letters (symbols, abbreviations, OCR noise such as
/// "ls" for "Is"), and short junk competes with real words, so two-letter words need a pass.
let twoLetterWords: Set<String> = [
    "am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it", "me", "my",
    "no", "of", "oh", "ok", "on", "or", "so", "to", "up", "us", "we", "ah", "eh", "ha", "uh", "um",
    "yo", "ya", "ye", "ex", "ad", "ax", "ox", "pa", "ma", "ow", "aw", "id", "lo",
    "Mr", "Ms", "Dr", "TV", "DJ", "UK", "OK",
]
/// Abbreviations the spell checker accepts in lowercase but which are typed with capitals.
let casing: [String: String] = [
    "mr": "Mr", "mrs": "Mrs", "ms": "Ms", "dr": "Dr", "tv": "TV", "dj": "DJ", "uk": "UK",
    "usa": "USA", "fbi": "FBI", "cia": "CIA", "dna": "DNA", "ceo": "CEO",
    // Always capitalized, but the spell checker also accepts them in lowercase and the
    // subtitle counts carry no case. Languages, nationalities, places, religions, and first
    // names that aren't also everyday words.
    "english": "English", "french": "French", "spanish": "Spanish", "german": "German",
    "italian": "Italian", "chinese": "Chinese", "japanese": "Japanese", "russian": "Russian",
    "american": "American", "british": "British", "european": "European", "african": "African",
    "canadian": "Canadian", "mexican": "Mexican", "irish": "Irish", "scottish": "Scottish",
    "indian": "Indian", "korean": "Korean", "greek": "Greek", "dutch": "Dutch", "latin": "Latin",
    "japan": "Japan", "china": "China", "france": "France", "germany": "Germany",
    "england": "England", "america": "America", "europe": "Europe", "africa": "Africa",
    "canada": "Canada", "mexico": "Mexico", "india": "India", "russia": "Russia", "italy": "Italy",
    "spain": "Spain", "ireland": "Ireland", "london": "London", "paris": "Paris",
    "christian": "Christian", "christmas": "Christmas", "bible": "Bible", "jew": "Jew",
    "jews": "Jews", "jewish": "Jewish", "muslim": "Muslim", "catholic": "Catholic",
    "satan": "Satan", "jesus": "Jesus", "monday": "Monday", "tuesday": "Tuesday",
    "wednesday": "Wednesday", "thursday": "Thursday", "friday": "Friday",
    "saturday": "Saturday", "sunday": "Sunday", "january": "January", "february": "February",
    "april": "April", "june": "June", "july": "July", "september": "September",
    "october": "October", "november": "November", "december": "December",
    "john": "John", "peter": "Peter", "henry": "Henry", "george": "George", "david": "David",
    "michael": "Michael", "james": "James", "paul": "Paul", "thomas": "Thomas", "charles": "Charles",
    "sarah": "Sarah", "mary": "Mary", "elizabeth": "Elizabeth", "anna": "Anna", "emily": "Emily",
    "sam": "Sam", "ben": "Ben", "ned": "Ned", "tom": "Tom", "joe": "Joe", "frank": "Frank",
    "mike": "Mike", "jack": "Jack", "nick": "Nick", "harry": "Harry", "charlie": "Charlie",
]

/// Slurs are left out entirely, so a sloppy swipe can never produce one. The list is kept as
/// SHA-256 hashes in wordlist-blocklist.sha256 next to this script.
let blockedHashes: Set<String> = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("wordlist-blocklist.sha256")
    guard let text = try? String(contentsOf: url, encoding: .utf8) else {
        FileHandle.standardError.write("missing \(url.path)\n".data(using: .utf8)!)
        exit(1)
    }
    return Set(text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.hasPrefix("#") && !$0.isEmpty })
}()
func isBlocked(_ token: String) -> Bool {
    blockedHashes.contains(SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined())
}

let checker = NSSpellChecker.shared
func isCorrect(_ word: String) -> Bool {
    // Never let words taught to this Mac ("Learn Spelling") into a committed file.
    if checker.hasLearnedWord(word) { return false }
    return checker.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false,
                          inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
}
let asciiLower = Set("abcdefghijklmnopqrstuvwxyz")

var output: [String: Double] = contractionCounts
var checked = 0, droppedSpelling = 0, blocked = 0
for (token, n) in counts.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }) {
    if output.count >= maxWords { break }
    guard !token.isEmpty, token.allSatisfy({ asciiLower.contains($0) }),
          !droppedTokens.contains(token), !denylist.contains(token) else { continue }
    if isBlocked(token) { blocked += 1; continue }
    var word: String
    if token == "i" { word = "I" }
    else if token.count == 1 { if token != "a" { continue }; word = "a" }
    else if let cased = casing[token] { word = cased }
    else {
        checked += 1
        let capitalized = token.prefix(1).uppercased() + token.dropFirst()
        if isCorrect(token) { word = token }
        else if isCorrect(capitalized) { word = capitalized }
        else { droppedSpelling += 1; continue }
    }
    if word.count == 2, !twoLetterWords.contains(word) { continue }
    output[word, default: 0] += downweighted.contains(token) ? n / 20 : n
}

// MARK: - Write

let inputHash: String = {
    guard let data = FileManager.default.contents(atPath: inputPath) else { return "unknown" }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}()
let sorted = output.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
let source = hasPieces
    ? """
      #
      # Derived from FrequencyWords by Hermit Dave (https://github.com/hermitdave/FrequencyWords),
      # which is built from the OpenSubtitles 2018 corpus (https://www.opensubtitles.org,
      # http://opus.nlpl.eu/OpenSubtitles2018.php). Changes made here: filtered to the most
      # frequent correctly spelled words, contractions rebuilt from their pieces, some words
      # capitalized, some counts reduced, offensive slurs removed.
      #
      # This file is licensed under Creative Commons Attribution-ShareAlike 4.0 International
      # (https://creativecommons.org/licenses/by-sa/4.0/), as is the list it derives from. It is
      # provided as is, without warranties of any kind. The rest of the repository is under a
      # different license; see LICENSE.

      """
    : """
      #
      # NOT FOR DISTRIBUTION AS IS: the input was not recognized as FrequencyWords, so this
      # header carries no attribution or license for it. Add the source's own before sharing
      # this file.

      """
var out = """
# Thumbspan swipe word list: word<TAB>count, most frequent first.
# Generated by scripts/build-wordlist.swift from \((inputPath as NSString).lastPathComponent);
# cleaned with NSSpellChecker, contractions from the script's hand table.
# Input SHA-256 \(inputHash); macOS \(ProcessInfo.processInfo.operatingSystemVersionString).
\(source)
"""
for (word, n) in sorted { out += "\(word)\t\(max(1, Int(n.rounded())))\n" }
do {
    try out.write(toFile: outputPath, atomically: true, encoding: .utf8)
} catch {
    FileHandle.standardError.write("cannot write \(outputPath): \(error)\n".data(using: .utf8)!)
    exit(1)
}
print("tokens read: \(counts.count), spell-checked: \(checked), dropped by spelling: \(droppedSpelling)")
print("contractions: \(contractionCounts.count), blocked: \(blocked), words written: \(sorted.count)")
