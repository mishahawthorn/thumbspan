import CoreGraphics
import Foundation
import Testing
@testable import ThumbspanCore

// MARK: - Fixtures

enum Swipe {
    /// The app's one-handed QWERTY, key centers in pitch units, y down.
    static let layout: [Character: CGPoint] = {
        var keys: [Character: CGPoint] = [:]
        for (i, ch) in "qwertyuiop".enumerated() { keys[ch] = CGPoint(x: 0.5 + Double(i), y: 0.5) }
        for (i, ch) in "asdfghjkl".enumerated() { keys[ch] = CGPoint(x: 1.0 + Double(i), y: 1.5) }
        for (i, ch) in "zxcvbnm".enumerated() { keys[ch] = CGPoint(x: 2.0 + Double(i), y: 2.5) }
        return keys
    }()

    /// An arbitrary pitch and origin, so nothing relies on pitch-unit coordinates.
    static let pitch: CGFloat = 36
    static let origin = CGPoint(x: 217, y: 593)

    static func keyCenters(pitch: CGFloat = pitch, origin: CGPoint = origin) -> [Character: CGPoint] {
        layout.mapValues { CGPoint(x: origin.x + $0.x * pitch, y: origin.y + $0.y * pitch) }
    }

    static let lexicon = TestWords.lexicon

    static let decoder = SwipeDecoder(lexicon: lexicon, keyCenters: keyCenters(), pitch: pitch)

    /// The keys a word's template visits: lowercase, keyless characters dropped, repeats collapsed.
    static func letters(_ word: String) -> [Character] {
        var out: [Character] = []
        for ch in word.lowercased() where layout[ch] != nil && out.last != ch { out.append(ch) }
        return out
    }

    static func isSwipeable(_ word: String) -> Bool { Set(letters(word)).count >= 2 }

    /// The straight path through the word's key centers (repeated letters give duplicate points),
    /// with `perSegment` points per segment.
    static func templatePath(_ word: String, perSegment: Int = 6, pitch: CGFloat = pitch, origin: CGPoint = origin) -> [CGPoint] {
        let keys = keyCenters(pitch: pitch, origin: origin)
        let pts = word.lowercased().compactMap { keys[$0] }
        guard let first = pts.first else { return [] }
        var path = [first]
        for (a, b) in zip(pts, pts.dropFirst()) {
            for k in 1...perSegment {
                let u = CGFloat(k) / CGFloat(perSegment)
                path.append(CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u))
            }
        }
        return path
    }
}

/// SplitMix64: small, fast, deterministic.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func gaussian() -> Double {
        let u1 = Double.random(in: Double.ulpOfOne..<1, using: &self), u2 = Double.random(in: 0..<1, using: &self)
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

/// Synthetic human-ish swipes.
enum SyntheticSwipe {
    /// - Each letter's target is jittered by a Gaussian of `letterSigma` pitch per axis.
    /// - Inner targets are pulled up to `cornerCut` pitch toward their neighbors' midpoint.
    /// - The finger follows a centripetal Catmull-Rom spline through the targets (rounded corners).
    /// - Time per segment grows with its length and varies randomly; within a segment the finger
    ///   eases in and out, so samples bunch up near letters (non-uniform spacing).
    /// - 5...60 raw samples, equally spaced in time, each with a little sensor jitter; sometimes an
    ///   overshoot past the last letter and a duplicated sample.
    static func make(_ word: String, rng: inout SeededRNG, letterSigma: Double = 0.25, cornerCut: Double = 0.3,
                     pitch: CGFloat = Swipe.pitch, origin: CGPoint = Swipe.origin) -> [CGPoint] {
        var targets: [CGPoint] = Swipe.letters(word).map { ch in
            let c = Swipe.layout[ch]!
            return CGPoint(x: c.x + letterSigma * rng.gaussian(), y: c.y + letterSigma * rng.gaussian())
        }
        // Lazy corners: each inner target is pulled toward the midpoint of its neighbors, by
        // up to `cornerCut` pitch, so the finger cuts corners a little.
        let aimed = targets
        for i in aimed.indices.dropFirst().dropLast() where cornerCut > 0 {
            let mx = (aimed[i - 1].x + aimed[i + 1].x) / 2 - aimed[i].x
            let my = (aimed[i - 1].y + aimed[i + 1].y) / 2 - aimed[i].y
            let d = hypot(mx, my)
            guard d > 0 else { continue }
            let pull = min(d, Double.random(in: 0...cornerCut, using: &rng))
            targets[i].x += mx / d * pull
            targets[i].y += my / d * pull
        }
        let segCount = targets.count - 1
        var durations: [Double] = []
        var ease: [Double] = []
        for s in 0..<segCount {
            let len = hypot(targets[s + 1].x - targets[s].x, targets[s + 1].y - targets[s].y)
            durations.append(pow(max(len, 0.05), 0.7) * Double.random(in: 0.7...1.3, using: &rng))
            ease.append(Double.random(in: 0...0.9, using: &rng))
        }
        let total = durations.reduce(0, +)
        let count = Int.random(in: 5...60, using: &rng)
        var points: [CGPoint] = []
        for k in 0..<count {
            var t = total * Double(k) / Double(count - 1)
            var s = 0
            while s < segCount - 1, t > durations[s] { t -= durations[s]; s += 1 }
            let local = min(max(t / durations[s], 0), 1)
            // Ease in/out: velocity drops near the letters by up to `ease[s]`.
            let u = local - ease[s] * sin(2 * .pi * local) / (2 * .pi)
            var p = catmullRom(targets, segment: s, u: u)
            p.x += 0.03 * rng.gaussian()
            p.y += 0.03 * rng.gaussian()
            points.append(p)
        }
        if Double.random(in: 0..<1, using: &rng) < 0.3, points.count >= 2 {
            // Overshoot past the end along the last direction.
            let a = points[points.count - 2], b = points[points.count - 1]
            let d = hypot(b.x - a.x, b.y - a.y)
            if d > 0 {
                let over = Double.random(in: 0.1...0.4, using: &rng)
                points.append(CGPoint(x: b.x + (b.x - a.x) / d * over, y: b.y + (b.y - a.y) / d * over))
            }
        }
        if Double.random(in: 0..<1, using: &rng) < 0.2 {
            let i = Int.random(in: 0..<points.count, using: &rng)
            points.insert(points[i], at: i)
        }
        return points.map { CGPoint(x: origin.x + $0.x * pitch, y: origin.y + $0.y * pitch) }
    }

    /// Centripetal Catmull-Rom between targets[s] and targets[s + 1], u in 0...1; the end
    /// segments use reflected phantom points.
    static func catmullRom(_ p: [CGPoint], segment s: Int, u: Double) -> CGPoint {
        func at(_ i: Int) -> CGPoint {
            if i < 0 { return CGPoint(x: 2 * p[0].x - p[1].x, y: 2 * p[0].y - p[1].y) }
            if i >= p.count { let n = p.count; return CGPoint(x: 2 * p[n - 1].x - p[n - 2].x, y: 2 * p[n - 1].y - p[n - 2].y) }
            return p[i]
        }
        let p0 = at(s - 1), p1 = at(s), p2 = at(s + 1), p3 = at(s + 2)
        func knot(_ a: CGPoint, _ b: CGPoint) -> Double { max(pow(hypot(b.x - a.x, b.y - a.y), 0.5), 1e-4) }
        let t0 = 0.0, t1 = t0 + knot(p0, p1), t2 = t1 + knot(p1, p2), t3 = t2 + knot(p2, p3)
        let t = t1 + (t2 - t1) * u
        func lerp(_ a: CGPoint, _ b: CGPoint, _ ta: Double, _ tb: Double) -> CGPoint {
            let w = (t - ta) / (tb - ta)
            return CGPoint(x: a.x + (b.x - a.x) * w, y: a.y + (b.y - a.y) * w)
        }
        let a1 = lerp(p0, p1, t0, t1), a2 = lerp(p1, p2, t1, t2), a3 = lerp(p2, p3, t2, t3)
        let b1 = lerp(a1, a2, t0, t2), b2 = lerp(a2, a3, t1, t3)
        return lerp(b1, b2, t1, t2)
    }
}

// MARK: - Lexicon

@Suite struct LexiconTests {
    @Test func parsesWordsAndCounts() {
        let lex = Lexicon(parsing: "the\t100\nI\t50\ndon't\t7.5\n")
        #expect(lex.entries == [.init(word: "the", frequency: 100), .init(word: "I", frequency: 50),
                                .init(word: "don't", frequency: 7.5)])
    }

    @Test func skipsCommentsBlankAndMalformedLines() {
        let text = """
        # a comment
          # an indented comment

        good\t3
        nocount
        notanumber\tabc
        zero\t0
        negative\t-4
        nan\tnan
        inf\tinf
        \t5
        three\tfields\t9
        spaced \t 2
        last\t1
        """
        let lex = Lexicon(parsing: text)
        #expect(lex.entries.map(\.word) == ["good", "spaced", "last"])
        #expect(lex.entries.map(\.frequency) == [3, 2, 1])
    }

    @Test func handlesCRLFAndCR() {
        #expect(Lexicon(parsing: "# c\r\nthe\t10\r\nand\t5\r\n\r\n").entries.map(\.word) == ["the", "and"])
        #expect(Lexicon(parsing: "the\t10\rand\t5").entries.map(\.word) == ["the", "and"])
        #expect(Lexicon(parsing: "\u{FEFF}the\t10\r\nand\t5\n").entries.map(\.word) == ["the", "and"])
    }

    @Test func emptyText() {
        #expect(Lexicon(parsing: "").entries.isEmpty)
    }

    @Test func realWordListLoads() throws {
        let entries = Swipe.lexicon.entries
        #expect(entries.count >= 40_000 && entries.count <= 60_000)
        #expect(entries.first?.word == "you" || entries.first?.word == "the")
        let words = Set(entries.map(\.word))
        for w in ["I", "a", "don't", "can't", "I'm", "I'll", "Monday", "London", "keyboard"] { #expect(words.contains(w), "\(w)") }
        for w in ["i", "dont", "im", "www", "pdf", "html", "b", "monday"] { #expect(!words.contains(w), "\(w)") }
        // Sorted by count, most frequent first.
        #expect(zip(entries, entries.dropFirst()).allSatisfy { $0.frequency >= $1.frequency })
        let f = Dictionary(entries.map { ($0.word, $0.frequency) }, uniquingKeysWith: max)
        // Each pair shares a swipe path; the first must be the one a swipe produces.
        for (preferred, other) in [("can't", "cant"), ("won't", "wont"), ("I'll", "ill"), ("I'd", "id"),
                                   ("it's", "its"),  // it's is ~20x more common in the data
                                   ("were", "we're"), ("well", "we'll")] {
            let a = try #require(f[preferred], "\(preferred) is missing"), b = try #require(f[other], "\(other) is missing")
            #expect(a > b, "\(preferred) should outrank \(other)")
        }
    }
}

// MARK: - Decoder

@Suite struct SwipeDecoderTests {
    @Test(arguments: ["the", "and", "hello", "keyboard", "quick", "typing", "don't", "I'm", "you", "that",
                      "what", "this", "have", "know", "just", "right", "people", "because", "thanks", "Monday"])
    func exactTemplateDecodes(word: String) {
        let result = Swipe.decoder.decode(Swipe.templatePath(word))
        #expect(result.first?.word == word, "\(word): \(result.map(\.word))")
    }

    @Test func dontUsesDONT() {
        // Typed d-o-n-t, no apostrophe key.
        let path = Swipe.templatePath("dont")
        #expect(Swipe.decoder.decode(path).first?.word == "don't")
    }

    @Test func resultsAreSortedLimitedAndUnique() {
        let result = Swipe.decoder.decode(Swipe.templatePath("there"), limit: 8)
        #expect(result.count <= 8 && result.count > 1)
        #expect(Set(result.map(\.word)).count == result.count)
        #expect(zip(result, result.dropFirst()).allSatisfy { $0.score >= $1.score })
        #expect(Swipe.decoder.decode(Swipe.templatePath("there"), limit: 0).isEmpty)
    }

    @Test func scaleAndTranslationInvariant() {
        let small = SwipeDecoder(lexicon: Swipe.lexicon, keyCenters: Swipe.keyCenters(pitch: 1, origin: .zero), pitch: 1)
        let big = SwipeDecoder(lexicon: Swipe.lexicon, keyCenters: Swipe.keyCenters(pitch: 97, origin: CGPoint(x: -500, y: 40)), pitch: 97)
        for word in ["the", "keyboard", "quick", "people"] {
            let a = small.decode(Swipe.templatePath(word, pitch: 1, origin: .zero)).map(\.word)
            let b = big.decode(Swipe.templatePath(word, pitch: 97, origin: CGPoint(x: -500, y: 40))).map(\.word)
            let c = Swipe.decoder.decode(Swipe.templatePath(word)).map(\.word)
            #expect(a == b && b == c, "\(word): \(a) \(b) \(c)")
        }
    }

    @Test func robustToOvershootOffsetStartAndDuplicates() {
        let p = Swipe.pitch
        var path = Swipe.templatePath("hello")
        // Start a third of a key off h, overshoot o by 0.4 keys, and repeat every point.
        path[0].x -= 0.33 * p
        path[0].y += 0.2 * p
        let end = path[path.count - 1]
        path.append(CGPoint(x: end.x + 0.4 * p, y: end.y - 0.1 * p))
        path = path.flatMap { [$0, $0] }
        #expect(Swipe.decoder.decode(path).first?.word == "hello")
    }

    /// A fast swipe: a few samples taken evenly in time along the word's spline, so corners
    /// between samples are cut short. Five points can't trace an eight-letter word, so long words
    /// get a few more.
    @Test(arguments: [("the", 5), ("and", 5), ("you", 5), ("hello", 5), ("what", 5), ("people", 7), ("keyboard", 10)])
    func fastSwipeWithFewPoints(word: String, count: Int) {
        let targets = Swipe.letters(word).map { Swipe.layout[$0]! }
        let path: [CGPoint] = (0..<count).map { k in
            let t = Double(k) / Double(count - 1) * Double(targets.count - 1)
            let s = min(Int(t), targets.count - 2)
            let p = SyntheticSwipe.catmullRom(targets, segment: s, u: t - Double(s))
            return CGPoint(x: Swipe.origin.x + p.x * Swipe.pitch, y: Swipe.origin.y + p.y * Swipe.pitch)
        }
        let result = Swipe.decoder.decode(path).map(\.word)
        #expect(result.first == word, "\(word): \(result)")
    }

    @Test func jitteryInput() {
        var rng = SeededRNG(seed: 11)
        var misses: [String] = []
        let words = ["the", "and", "hello", "keyboard", "quick", "typing", "people", "because", "something", "really"]
        for word in words {
            // A dense path with 0.1-pitch sensor noise on every sample.
            let path = Swipe.templatePath(word, perSegment: 20).map {
                CGPoint(x: $0.x + 0.1 * Swipe.pitch * rng.gaussian(), y: $0.y + 0.1 * Swipe.pitch * rng.gaussian())
            }
            let got = Swipe.decoder.decode(path).map(\.word)
            if got.first != word { misses.append("\(word): \(got)") }
        }
        #expect(misses.isEmpty, "\(misses)")
    }

    // MARK: Edge cases

    @Test func degenerateInputsReturnNothing() {
        let d = Swipe.decoder
        let c = Swipe.keyCenters()["g"]!
        #expect(d.decode([]).isEmpty)
        #expect(d.decode([c]).isEmpty)
        #expect(d.decode(Array(repeating: c, count: 50)).isEmpty)
        #expect(d.decode([c, CGPoint(x: c.x + 3, y: c.y)]).isEmpty)          // a tap with a wobble
        #expect(d.decode([CGPoint(x: CGFloat.nan, y: 1), CGPoint(x: 2, y: CGFloat.nan)]).isEmpty)
        #expect(d.decode([CGPoint(x: CGFloat.infinity, y: 0), CGPoint(x: -CGFloat.infinity, y: 0)]).isEmpty)
        #expect(d.decode([CGPoint(x: 1e300, y: 0), CGPoint(x: -1e300, y: 0)]).isEmpty)
    }

    @Test func nanPointsInsideAPathAreIgnored() {
        var path = Swipe.templatePath("hello")
        path.insert(CGPoint(x: CGFloat.nan, y: CGFloat.nan), at: 3)
        path.insert(CGPoint(x: CGFloat.infinity, y: 4), at: 8)
        #expect(Swipe.decoder.decode(path).first?.word == "hello")
    }

    @Test func emptyLexicon() {
        let d = SwipeDecoder(lexicon: Lexicon(entries: []), keyCenters: Swipe.keyCenters(), pitch: Swipe.pitch)
        #expect(d.templateCount == 0)
        #expect(d.decode(Swipe.templatePath("hello")).isEmpty)
    }

    @Test func oddLexiconAndKeys() {
        let lex = Lexicon(entries: [
            .init(word: "aaa", frequency: 10),         // one distinct point: tapped, not swiped
            .init(word: "I", frequency: 10),
            .init(word: "café", frequency: 5),         // é has no key: c-a-f
            .init(word: "quiz", frequency: 5),         // q and z are missing below
            .init(word: "hello", frequency: 3),
            .init(word: "hello", frequency: 1),        // duplicate
            .init(word: "", frequency: 4),
            .init(word: "nan", frequency: CGFloat.nan),
            .init(word: "zero", frequency: 0),
            .init(word: "'''", frequency: 9),
        ])
        var keys = Swipe.keyCenters()
        keys["q"] = nil
        keys["z"] = nil
        keys["x"] = CGPoint(x: CGFloat.nan, y: 0)
        let d = SwipeDecoder(lexicon: lex, keyCenters: keys, pitch: Swipe.pitch)
        #expect(d.templateCount == 3)   // café (c-a-f), quiz (u-i), hello
        let result = d.decode(Swipe.templatePath("hello"), limit: 10)
        #expect(result.first?.word == "hello")
        #expect(result.filter { $0.word == "hello" }.count == 1)
        #expect(d.decode(Swipe.templatePath("caf")).first?.word == "café")
        _ = d.decode(Swipe.templatePath("ui"))
    }

    @Test func badPitchAndNoKeys() {
        let lex = Lexicon(entries: [.init(word: "hello", frequency: 1)])
        for pitch in [0, -3, CGFloat.nan, .infinity] {
            let d = SwipeDecoder(lexicon: lex, keyCenters: Swipe.keyCenters(), pitch: pitch)
            #expect(d.decode(Swipe.templatePath("hello")).first?.word == "hello")
        }
        let none = SwipeDecoder(lexicon: lex, keyCenters: [:], pitch: 36)
        #expect(none.decode(Swipe.templatePath("hello")).isEmpty)
        // Two keys drawn at the same spot: "as" has no distinct points and is skipped.
        var keys = Swipe.keyCenters()
        keys["s"] = keys["a"]
        let stacked = SwipeDecoder(lexicon: Lexicon(entries: [.init(word: "as", frequency: 1), .init(word: "hello", frequency: 1)]),
                                   keyCenters: keys, pitch: Swipe.pitch)
        #expect(stacked.templateCount == 1)
        #expect(stacked.decode(Swipe.templatePath("hello")).first?.word == "hello")
    }

    // MARK: Accuracy and timing

    struct Accuracy {
        var top1 = 0.0, top3 = 0.0, weightedTop1 = 0.0
        var misses: [String] = []          // "word -> top guess", in harness order
    }

    /// Decodes one synthetic swipe per word (seeded per word, so the result doesn't depend on
    /// thread scheduling) and reports top-1, top-3 and frequency-weighted top-1.
    static func measure(_ decoder: SwipeDecoder, words: [Lexicon.Entry], seed: UInt64, cornerCut: Double = 0.3) -> Accuracy {
        var results = [(rank: Int, top: String)](repeating: (-1, ""), count: words.count)
        results.withUnsafeMutableBufferPointer { out in
            let buffer = out
            DispatchQueue.concurrentPerform(iterations: words.count) { i in
                var rng = SeededRNG(seed: seed &+ UInt64(i) &* 0x9E37_79B9)
                let path = SyntheticSwipe.make(words[i].word, rng: &rng, cornerCut: cornerCut)
                let got = decoder.decode(path, limit: 3).map(\.word)
                buffer[i] = (got.firstIndex(of: words[i].word) ?? -1, got.first ?? "")
            }
        }
        var acc = Accuracy()
        var weightSum = 0.0
        for (entry, r) in zip(words, results) {
            if r.rank == 0 { acc.top1 += 1; acc.weightedTop1 += entry.frequency }
            if r.rank >= 0 { acc.top3 += 1 }
            if r.rank != 0 { acc.misses.append("\(entry.word) -> \(r.top.isEmpty ? "(none)" : r.top)") }
            weightSum += entry.frequency
        }
        acc.top1 /= Double(words.count)
        acc.top3 /= Double(words.count)
        acc.weightedTop1 /= weightSum
        return acc
    }

    static let harnessWords: [Lexicon.Entry] = Array(Swipe.lexicon.entries.filter { Swipe.isSwipeable($0.word) }.prefix(2000))

    @Test func syntheticAccuracy() {
        #expect(Self.harnessWords.count == 2000)
        // The seeds differ from the ones the weights were tuned on.
        let clean = Self.measure(Swipe.decoder, words: Self.harnessWords, seed: 20261212, cornerCut: 0)
        let acc = Self.measure(Swipe.decoder, words: Self.harnessWords, seed: 20261213, cornerCut: 0.3)
        for (name, a) in [("Catmull-Rom through jittered letters", clean), ("plus corner cutting up to 0.3 pitch", acc)] {
            print(String(format: "Swipe accuracy over %d words, %@: top-1 %.1f%%, top-3 %.1f%%, frequency-weighted top-1 %.1f%%",
                         Self.harnessWords.count, name, a.top1 * 100, a.top3 * 100, a.weightedTop1 * 100))
        }
        print("Misses (word -> top guess): " + acc.misses.prefix(15).joined(separator: ", "))
        #expect(clean.top1 >= 0.85)
        #expect(clean.top3 >= 0.95)
        #expect(clean.weightedTop1 >= 0.92)
        #expect(acc.top1 >= 0.82)
        #expect(acc.top3 >= 0.94)
        #expect(acc.weightedTop1 >= 0.91)
    }

    /// Budgets: init with 50k words under about 1 s in a debug build; decode under about 15 ms in
    /// release. The printed numbers are what to look at. The limits are only enforced in release
    /// builds (`swift test -c release -Xswiftc -enable-testing`), and loosely: a debug build on a
    /// busy CI machine says nothing about the speed users get.
    @Test func timing() {
        let text = TestWords.text ?? ""
        var clock = ContinuousClock.now
        let lex = Lexicon(parsing: text)
        let parse = ContinuousClock.now - clock
        clock = .now
        let decoder = SwipeDecoder(lexicon: lex, keyCenters: Swipe.keyCenters(), pitch: Swipe.pitch)
        let initTime = ContinuousClock.now - clock

        var rng = SeededRNG(seed: 99)
        let paths = Self.harnessWords.prefix(300).map { SyntheticSwipe.make($0.word, rng: &rng) }
        _ = decoder.decode(paths[0])
        var found = 0
        var slowest = Duration.zero
        clock = .now
        for p in paths {
            let start = ContinuousClock.now
            found += decoder.decode(p).count
            slowest = max(slowest, ContinuousClock.now - start)
        }
        let perDecode = (ContinuousClock.now - clock) / paths.count
        print("Swipe timing: parse \(parse), init \(initTime) for \(decoder.templateCount) templates, " +
              "decode \(perDecode) average, \(slowest) slowest")
        #expect(found > 0)
        #if !DEBUG
        #expect(initTime < .seconds(2))
        #expect(perDecode < .milliseconds(30))
        #endif
    }
}

// MARK: - Words with the same path

@Suite struct SwipeTwinTests {
    /// o-u-r passes through no key that o-r doesn't, so only frequency separates the two.
    @Test func identicalPathsOfferEachOther() {
        let lexicon = Lexicon(entries: [
            .init(word: "or", frequency: 1000), .init(word: "our", frequency: 400),
            .init(word: "oar", frequency: 5), .init(word: "poor", frequency: 50), .init(word: "it", frequency: 5000),
        ])
        let d = SwipeDecoder(lexicon: lexicon, keyCenters: Swipe.keyCenters(), pitch: Swipe.pitch)
        for word in ["or", "our"] {
            let got = d.decode(Swipe.templatePath(word), limit: 3).map(\.word)
            #expect(Array(got.prefix(2)) == ["or", "our"], "swiping \(word) gave \(got)")
        }
    }

    @Test func twinIsOfferedEvenWhenTheLimitIsTwo() {
        let lexicon = Lexicon(entries: [
            .init(word: "to", frequency: 1000), .init(word: "too", frequency: 1), .init(word: "top", frequency: 900),
            .init(word: "tip", frequency: 900), .init(word: "yo", frequency: 900),
        ])
        let d = SwipeDecoder(lexicon: lexicon, keyCenters: Swipe.keyCenters(), pitch: Swipe.pitch)
        let got = d.decode(Swipe.templatePath("to"), limit: 2).map(\.word)
        #expect(got == ["to", "too"])
        #expect(d.decode(Swipe.templatePath("to"), limit: 1).map(\.word) == ["to"])
    }

    /// A twin that scored third on its own is moved up, and the scores stay in order.
    @Test func twinIsPromotedPastOtherWordsAndScoresStaySorted() {
        let lexicon = Lexicon(entries: [
            .init(word: "pit", frequency: 1000), .init(word: "put", frequency: 900), .init(word: "pot", frequency: 800),
            .init(word: "pout", frequency: 5), .init(word: "pity", frequency: 700), .init(word: "pat", frequency: 700),
            .init(word: "post", frequency: 700), .init(word: "pet", frequency: 700),
        ])
        let d = SwipeDecoder(lexicon: lexicon, keyCenters: Swipe.keyCenters(), pitch: Swipe.pitch)
        // p, o, i, u and t are all on the top row: four words, one line.
        for word in ["pit", "put", "pot", "pout"] {
            for limit in [2, 3, 5] {
                let got = d.decode(Swipe.templatePath(word), limit: limit)
                let words = got.map(\.word)
                #expect(Set(words.prefix(2)).isSubset(of: ["pit", "put", "pot", "pout"]), "swiping \(word), limit \(limit): \(words)")
                #expect(Set(words).count == words.count)
                #expect(words.count <= limit)
                #expect(zip(got, got.dropFirst()).allSatisfy { $0.score >= $1.score }, "scores out of order: \(got)")
            }
        }
    }

    /// Going back along the same line is a different path: t-o-t is not t-o.
    @Test func reversingDirectionIsNotATwin() {
        let lexicon = Lexicon(entries: [.init(word: "tot", frequency: 10), .init(word: "to", frequency: 1000), .init(word: "tut", frequency: 10)])
        let d = SwipeDecoder(lexicon: lexicon, keyCenters: Swipe.keyCenters(), pitch: Swipe.pitch)
        #expect(d.decode(Swipe.templatePath("tot"), limit: 3).first?.word == "tot")
        #expect(d.decode(Swipe.templatePath("tut"), limit: 3).first?.word == "tut")
    }

    @Test(arguments: [("to", "too"), ("or", "our"), ("of", "off")])
    func commonTwinsInTheRealWordList(a: String, b: String) {
        for word in [a, b] {
            let got = Swipe.decoder.decode(Swipe.templatePath(word), limit: 3).map(\.word)
            #expect(Set(got.prefix(2)) == [a, b], "swiping \(word) gave \(got)")
        }
    }
}
