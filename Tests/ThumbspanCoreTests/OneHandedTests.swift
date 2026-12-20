import CoreGraphics
import Foundation
import Testing
@testable import ThumbspanCore

@Suite struct OneHandedLayoutTests {
    func geometry(_ layer: Layer = .letters, side: Side = .right, pitch: CGFloat = 36) -> PanelGeometry {
        PanelGeometry.oneHanded(layer, side, pitch: pitch)
    }

    func center(_ g: PanelGeometry, _ label: String) -> CGPoint? {
        g.keys.first { $0.spec.label == label }.map { CGPoint(x: $0.cell.midX, y: $0.cell.midY) }
    }

    @Test func everyRowFitsTenUnits() {
        for layer in Layer.allCases {
            #expect(Layouts.oneHanded(layer).maxRowUnits <= Layouts.oneHandedUnits, "\(layer)")
            #expect(Layouts.oneHanded(layer).rows.count == 4)
        }
    }

    @Test func allLettersPresentOnce() {
        let letters = Layouts.oneHanded(.letters).rows.flatMap { $0 }.compactMap { spec -> String? in
            if case .text(let t) = spec.action, t.count == 1, t.first!.isLetter { return t }
            return nil
        }
        #expect(letters.sorted() == "abcdefghijklmnopqrstuvwxyz".map(String.init))
    }

    @Test func qwertyStagger() {
        // In key units: q at 0.5, a at 1.0, z at 2.0 from the content's left edge (as the
        // decoder's test layout assumes).
        let g = geometry()
        let left = g.padding
        func units(_ l: String) -> CGFloat { (center(g, l)!.x - left) / g.pitch }
        #expect(abs(units("q") - 0.5) < 0.01)
        #expect(abs(units("a") - 1.0) < 0.01)
        #expect(abs(units("z") - 2.0) < 0.01)
        #expect(abs(units("p") - 9.5) < 0.01)
    }

    @Test func sameShapeOnBothSides() {
        let l = geometry(side: .left), r = geometry(side: .right)
        #expect(l.size == r.size)
        #expect(center(l, "g") == center(r, "g"))
    }

    @Test func sizeStableAcrossLayers() {
        let sizes = Layer.allCases.map { geometry($0).size }
        #expect(Set(sizes.map { "\($0)" }).count == 1)
    }

    @Test func noGhostKeys() {
        #expect(!geometry().keys.contains { $0.isGhost })
    }

    @Test func stripCellsPickSuggestions() {
        let g = geometry()
        #expect(g.suggestionCells.count == 3)
        for (i, cell) in g.suggestionCells.enumerated() {
            #expect(g.hit(CGPoint(x: cell.midX, y: cell.midY)) == .suggestion(i))
        }
        // The far edges of the strip still pick the end cells.
        #expect(g.hit(CGPoint(x: 1, y: g.suggestionCells[0].midY)) == .suggestion(0))
        #expect(g.hit(CGPoint(x: g.size.width - 1, y: g.suggestionCells[2].midY)) == .suggestion(2))
    }

    @Test func stripAndTopRowMeetWhereTheyAreDrawn() {
        let g = geometry()
        let q = g.keys.firstIndex { $0.spec.label == "q" }!
        let cell = g.keys[q].cell
        #expect(g.hit(CGPoint(x: cell.midX, y: cell.minY + 1)) == .key(q))
        // Within half a gap above the key: still the key.
        #expect(g.hit(CGPoint(x: cell.midX, y: cell.minY - g.gap / 2 + 0.5)) == .key(q))
        // The whole drawn suggestion cell picks the suggestion, even its bottom edge.
        for (i, s) in g.suggestionCells.enumerated() {
            #expect(g.hit(CGPoint(x: s.midX, y: s.maxY - 1)) == .suggestion(i))
            #expect(g.hit(CGPoint(x: s.midX, y: s.minY + 1)) == .suggestion(i))
        }
    }

    @Test func splitLayoutsHaveNoStrip() {
        let g = PanelGeometry(layout: Layouts.split(.letters, .left), side: .left, pitch: 50)
        #expect(g.suggestionCells.isEmpty)
        #expect(g.hit(CGPoint(x: g.size.width / 2, y: 2)) == .drag)
    }

    @Test func modeStorageRoundTrips() {
        for m in [KeyboardMode.split, .oneHanded(.left), .oneHanded(.right)] {
            #expect(KeyboardMode(storageValue: m.storageValue) == m)
        }
        #expect(KeyboardMode(storageValue: nil) == .split)
        #expect(KeyboardMode(storageValue: "nonsense") == .split)
        #expect(KeyboardMode.oneHanded(.left).sides == [.left])
    }
}

@Suite struct SwipeComposerTests {
    @Test func unknownContextAddsNoSpaceOrCapital() {
        var c = SwipeComposer()
        #expect(c.swiped(["hello"], shift: .off) == "hello")
    }

    @Test func secondSwipeGetsALeadingSpace() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        #expect(c.swiped(["world"], shift: .off) == " world")
    }

    @Test func noSpaceAfterTypedSpaceOrOpeningBracket() {
        var c = SwipeComposer()
        c.typed("a")
        c.typed(" ")
        #expect(c.swiped(["word"], shift: .off) == "word")
        c.typed(" ")
        c.typed("(")
        #expect(c.swiped(["word"], shift: .off) == "word")
    }

    @Test func capitalAfterSentenceEnd() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        c.typed(".")
        #expect(c.swiped(["world"], shift: .off) == " World")
        c.typed("!")
        c.typed(" ")
        #expect(c.swiped(["again"], shift: .off) == "Again")
    }

    @Test func noCapitalAfterAbbreviationLikeContextUnknown() {
        var c = SwipeComposer()
        c.typed(",")
        #expect(c.swiped(["and"], shift: .off) == " and")
    }

    @Test func shiftCapitalizesAndCapsLockUppercases() {
        var c = SwipeComposer()
        #expect(c.swiped(["hello"], shift: .once) == "Hello")
        #expect(c.swiped(["world"], shift: .locked) == " WORLD")
    }

    @Test func tappedLetterAfterSwipeStartsNewWord() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        #expect(c.willType("x") == " ")
        c.typed("x")
        #expect(c.lastSwipe == nil)
    }

    @Test func tappedPunctuationAttaches() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        #expect(c.willType(",") == "")
        c.typed(",")
        #expect(c.swiped(["there"], shift: .off) == " there")
    }

    @Test func backspaceDeletesWholeSwipedWordAndItsSpace() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        _ = c.swiped(["world"], shift: .off)
        #expect(c.backspace() == 6)
        // Back to just after "hello": the next swipe gets a space again.
        #expect(c.backspace() == 1)
        #expect(c.recent == "ell")  // only the last 4 characters are kept
    }

    @Test func backspaceAfterOtherTypingIsSingle() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        c.typed(".")
        #expect(c.backspace() == 1)
    }

    @Test func chooseSwapsWordAndKeepsSwappingPossible() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        _ = c.swiped(["in", "on", "is"], shift: .off)
        let change = c.choose("on")
        #expect(change?.delete == 2)
        #expect(change?.insert == "on")
        #expect(c.lastSwipe?.word == "on")
        #expect(c.lastSwipe?.alternatives.contains("in") == true)
        // Backspace now deletes the replacement and its space.
        #expect(c.backspace() == 3)
    }

    @Test func chooseUnknownOrStaleReturnsNil() {
        var c = SwipeComposer()
        #expect(c.choose("x") == nil)
        _ = c.swiped(["in", "on"], shift: .off)
        #expect(c.choose("at") == nil)
        c.typed(" ")
        #expect(c.choose("on") == nil)
    }

    @Test func alternativesShareCapitalizationAndAreUnique() {
        var c = SwipeComposer()
        _ = c.swiped(["in", "In", "on"], shift: .once)
        #expect(c.lastSwipe?.word == "In")
        #expect(c.lastSwipe?.alternatives == ["On"])
    }

    @Test func emptyCandidatesTypeNothing() {
        var c = SwipeComposer()
        #expect(c.swiped([], shift: .off) == nil)
        #expect(c.lastSwipe == nil)
    }

    @Test func resetForgetsContext() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        c.resetContext()
        #expect(c.swiped(["world"], shift: .off) == "world")
        c.resetContext()
        #expect(c.backspace() == 1)
        #expect(c.recent == nil)
    }

    @Test func enterIsASentenceBoundary() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        c.enter()
        #expect(c.swiped(["world"], shift: .off) == "World")
    }
}

@Suite struct OneHandedSwipeIntegrationTests {
    static let reference = PanelGeometry.oneHanded(.letters, .right, pitch: 100)
    static let decoder = SwipeDecoder(lexicon: TestWords.lexicon, keyCenters: reference.letterCenters(unit: reference.pitch), pitch: 1)

    /// A path through the word's keys as drawn on a live panel (any side, any pitch), with
    /// a few points per segment.
    func path(_ word: String, on g: PanelGeometry) -> [CGPoint] {
        let c = g.letterCenters()
        let pts = word.compactMap { c[$0] }
        var out: [CGPoint] = []
        for (a, b) in zip(pts, pts.dropFirst()) {
            for t in stride(from: 0.0, to: 1.0, by: 0.25) {
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        if let last = pts.last { out.append(last) }
        return out
    }

    @Test(arguments: [(Side.left, CGFloat(31)), (.right, 36), (.right, 42)])
    func livePathsDecodeAtAnySizeAndSide(side: Side, pitch: CGFloat) throws {
        let g = PanelGeometry.oneHanded(.letters, side, pitch: pitch)
        for word in ["hello", "keyboard", "thanks", "typing", "quick"] {
            let mapped = try #require(g.mapPath(path(word, on: g), onto: Self.reference))
            #expect(Self.decoder.decode(mapped).first?.word == word, "\(word) at \(pitch) on \(side)")
        }
    }

    @Test func mappingAlignsKeyCentersExactly() throws {
        let g = PanelGeometry.oneHanded(.letters, .left, pitch: 33)
        let live = g.letterCenters(), ref = Self.reference.letterCenters(unit: Self.reference.pitch)
        for (letter, p) in live {
            let m = try #require(g.mapPath([p], onto: Self.reference)?.first)
            #expect(abs(m.x - ref[letter]!.x) < 0.03 && abs(m.y - ref[letter]!.y) < 0.03, "\(letter)")
        }
    }
}

@Suite struct SwipeComposerCaretTests {
    @Test func withoutCaretTrackingBackspaceIsSingle() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        #expect(c.backspace(wholeWord: false) == 1)
        #expect(c.lastSwipe == nil)
    }
}

extension OneHandedSwipeIntegrationTests {
    @Test func tailRunningOffThePanelStillDecodes() throws {
        let g = PanelGeometry.oneHanded(.letters, .right, pitch: 36)
        var p = path("hello", on: g)
        let last = p.last!
        // The thumb keeps going 10 keys past the right edge before lifting.
        for i in 1...20 { p.append(CGPoint(x: last.x + CGFloat(i) * 18, y: last.y)) }
        let mapped = try #require(g.mapPath(p, onto: Self.reference))
        // The runaway tail is pulled back to within half a key of the panel, so it can't
        // stretch the path's shape out of recognition. (Mapped points are in key units.)
        let xs = mapped.map(\.x)
        let widthInKeys = try #require(xs.max()) - (try #require(xs.min()))
        #expect(widthInKeys < Layouts.oneHandedUnits + 1.1, "tail not clamped: path is \(widthInKeys) keys wide")
        let words = Self.decoder.decode(mapped).map(\.word)
        #expect(!words.isEmpty)
        #expect(words.allSatisfy { $0.first == "h" }, "\(words)")
    }

    @Test func caseVariantsAreMerged() {
        let lexicon = Lexicon(entries: [.init(word: "may", frequency: 100), .init(word: "May", frequency: 10)])
        let d = SwipeDecoder(lexicon: lexicon, keyCenters: Self.reference.letterCenters(unit: Self.reference.pitch), pitch: 1)
        #expect(d.templateCount == 1)
    }
}

// MARK: - Quotes, brackets and other punctuation around swiped words

@Suite struct SwipeComposerPunctuationTests {
    /// A composer that has just had `text` tapped into it, one character at a time.
    func after(_ text: String) -> SwipeComposer {
        var c = SwipeComposer()
        for ch in text { c.typed(String(ch)) }
        return c
    }

    @Test(arguments: ["a (", "a [", "a {", "a “", "x/", "a-", "a @", "a #"])
    func noSpaceAfterAnOpeningMark(context: String) {
        var c = after(context)
        #expect(c.swiped(["word"], shift: .off) == "word", "after \(context)")
    }

    @Test(arguments: ["a)", "a]", "a”", "a,", "a;", "a:"])
    func spaceAfterAClosingMarkOrPunctuation(context: String) {
        var c = after(context)
        #expect(c.swiped(["word"], shift: .off) == " word", "after \(context)")
    }

    @Test func straightQuoteOpensAfterASpaceOrOpeningMark() {
        var c = after("he \"")
        #expect(c.swiped(["word"], shift: .off) == "word")
        c = after("a (\"")
        #expect(c.swiped(["word"], shift: .off) == "word")
        c = after("a '")
        #expect(c.swiped(["word"], shift: .off) == "word")
    }

    @Test func straightQuoteClosesAfterAWord() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        #expect(c.willType("\"") == "")       // attaches to the word
        c.typed("\"")
        #expect(c.swiped(["world"], shift: .off) == " world")
    }

    @Test func aLoneQuoteIsUnknownContext() {
        var c = after("\"")
        #expect(c.swiped(["word"], shift: .off) == "word")
    }

    @Test func sentenceEndIsSeenThroughClosingQuotesAndBrackets() {
        var c = after("d.\"")
        #expect(c.swiped(["then"], shift: .off) == " Then")
        c = after("k?)")
        #expect(c.swiped(["then"], shift: .off) == " Then")
        c = after("ok)")
        #expect(c.swiped(["then"], shift: .off) == " then")
    }

    @Test func tappedOpeningMarkAfterASwipeGetsASpace() {
        var c = SwipeComposer()
        _ = c.swiped(["hello"], shift: .off)
        #expect(c.willType("(") == " ")
        c.typed("(")
        #expect(c.swiped(["world"], shift: .off) == "world")
    }

    @Test func tappedClosingMarkAfterASwipeAttaches() {
        for mark in [")", "]", ".", ",", "!", "?", "'"] {
            var c = SwipeComposer()
            _ = c.swiped(["hello"], shift: .off)
            #expect(c.willType(mark) == "", "\(mark)")
        }
    }
}

@Suite struct GeometryGuardTests {
    @Test(arguments: [CGFloat(0), -40, .nan, .infinity, -.infinity])
    func nonsensePitchStillGivesAUsablePanel(pitch: CGFloat) {
        for g in [PanelGeometry.split(.letters, .left, pitch: pitch), .oneHanded(.letters, .right, pitch: pitch)] {
            #expect(g.pitch >= 1 && g.pitch.isFinite)
            #expect(g.size.width.isFinite && g.size.height.isFinite && g.size.width > 0)
            // Every key still has a cell that hit-testing finds, and odd points don't crash.
            for key in g.keys where !key.isGhost {
                let center = CGPoint(x: key.cell.midX, y: key.cell.midY)
                #expect(g.hit(center) != .outside, "\(key.spec.label) at pitch \(pitch)")
            }
            _ = g.hit(CGPoint(x: CGFloat.nan, y: 0), slop: 1)
            _ = g.hit(CGPoint(x: CGFloat.infinity, y: -CGFloat.infinity))
        }
    }

    @Test(arguments: Layer.allCases)
    func factoriesBuildTheNamedLayouts(layer: Layer) {
        for side in Side.allCases {
            let split = PanelGeometry.split(layer, side, pitch: 40)
            #expect(split.keys.filter { !$0.isGhost }.map(\.spec) == Layouts.split(layer, side).rows.flatMap { $0 })
            #expect(split.side == side)
            #expect(split.suggestionCells.isEmpty)
            // The same size on every layer, so switching never moves a key under a held thumb.
            #expect(split.size == PanelGeometry.split(.letters, side, pitch: 40).size)

            let one = PanelGeometry.oneHanded(layer, side, pitch: 30)
            #expect(one.keys.map(\.spec) == Layouts.oneHanded(layer).rows.flatMap { $0 })
            #expect(one.suggestionCells.count == 3)
            #expect(one.size == PanelGeometry.oneHanded(.letters, side, pitch: 30).size)
        }
    }
}

extension KeyboardStateTests {
    @Test func swipedWordUsesUpAOneShotShiftButNotCapsLock() {
        var s = KeyboardState()
        _ = s.apply(.shift, at: 0)
        #expect(s.shift == .once)
        s.consumeShiftOnce()
        #expect(s.shift == .off)

        _ = s.apply(.shift, at: 10)
        _ = s.apply(.shift, at: 10.1)
        #expect(s.shift == .locked)
        s.consumeShiftOnce()
        #expect(s.shift == .locked)
    }
}

