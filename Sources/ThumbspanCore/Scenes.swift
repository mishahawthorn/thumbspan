import CoreGraphics

extension Scene {
    /// Scenes worth watching: `make gifs` films them and `make demo` plays them on the stage.
    public static let films: [Scene] = [tour, split, oneHanded, editing, looks]

    /// Everything notable in one go, most interesting first: the top of the README.
    static let tour = Scene("tour", .split, expected: "Two thumbs, no desk\nOne hand works fine\nEasy to read", [
        .caption("Type with two thumbs"),
        .pause(0.35),
        .press("shift", side: .right),
        .pause(0.06),
        .type("two thumbs, no desk", interval: 0.095),
        .pause(0.45),

        .caption("Or swipe with just one"),
        .set(.layout(.oneHanded(.right))),
        .pause(0.3),
        .press("return"),
        .press("shift"),
        .pause(0.1),
        .swipe("one", duration: 0.45),
        .pause(0.12),
        .swipe("hand", duration: 0.5),
        .pause(0.12),
        .swipe("works", duration: 0.55),
        .pause(0.12),
        .swipe("too", duration: 0.4),
        .pause(0.3),
        .caption("Wrong guess? Tap the right one"),
        .pause(0.45),
        .suggestion(0),
        .pause(0.6),

        .caption("Move both halves at once"),
        .set(.layout(.split)),
        .pause(0.25),
        .dragHalves(left: CGVector(dx: 60, dy: -150), right: CGVector(dx: -60, dy: -150), duration: 1.3),
        .pause(0.2),

        .caption("Arrows, shortcuts, selection"),
        .press("123", side: .left),
        .pause(0.18),
        .press("⌘ ←"),
        .pause(0.18),
        .press("⌥ option", side: .left),
        .pause(0.18),
        .press("shift", side: .left),
        .pause(0.18),
        .press("left"),
        .pause(0.4),
        .press("ABC", side: .left),
        .pause(0.15),
        .type("fine", interval: 0.1),
        .pause(0.4),

        .caption("Adjust size and opacity"),
        .set(.keySize(14)),
        .pause(0.5),
        .set(.keySize(8.5)),
        .pause(0.5),
        .set(.keySize(10)),
        .pause(0.4),
        .set(.opacity(0.7)),
        .pause(0.3),
        .set(.opacity(0.4)),
        .pause(0.6),

        .caption("High contrast, larger labels"),
        .set(.opacity(1)),
        .set(.look(highContrast: true, largerLabels: true)),
        .pause(0.35),
        .press("return"),
        .press("shift", side: .right),
        .type("easy to read", interval: 0.095),
    ])

    /// Getting around and fixing text with no physical keyboard.
    static let editing = Scene("editing", .split, expected: "Meet at 7 on Friday", [
        .pause(0.4),
        .press("shift", side: .right),
        .pause(0.1),
        .type("meet at noon on ", interval: 0.1),
        .press("shift", side: .left),
        .type("friday", interval: 0.1),
        .pause(0.5),
        .press("123", side: .left),
        .pause(0.3),
        .press("⌘ ←"),
        .pause(0.4),
        // Two taps keep ⌥ on: back three words, then ⇧ to select one.
        .press("⌥ option", side: .left),
        .pause(0.08),
        .press("⌥ option", side: .left),
        .pause(0.4),
        .press("left"),
        .pause(0.25),
        .press("left"),
        .pause(0.25),
        .press("left"),
        .pause(0.4),
        .press("shift", side: .left),
        .pause(0.3),
        .press("right"),
        .pause(0.5),
        .press("⌥ option", side: .left),
        .pause(0.3),
        .press("123", side: .left),
        .pause(0.3),
        .press("7"),
        .pause(0.4),
    ])

    /// Sizes, opacity and the display options.
    static let looks = Scene("looks", .split, expected: "Make it yours", [
        .pause(0.4),
        .press("shift", side: .right),
        .pause(0.1),
        .type("make", interval: 0.12),
        .pause(0.3),
        .set(.keySize(14)),
        .pause(0.4),
        .type(" it", interval: 0.16),
        .pause(0.5),
        .set(.keySize(8.5)),
        .pause(0.6),
        .set(.keySize(10)),
        .pause(0.4),
        .set(.opacity(0.7)),
        .pause(0.3),
        .set(.opacity(0.4)),
        .pause(0.7),
        .set(.opacity(1)),
        .set(.look(highContrast: true, largerLabels: true)),
        .pause(0.5),
        .type(" yours", interval: 0.14),
    ])

    static let split = Scene("split", .split, expected: "Two thumbs on a touchscreen", [
        .pause(0.5),
        .press("shift", side: .right),
        .pause(0.12),
        .type("two thumbs on a touchscreen", interval: 0.14),
        .pause(0.5),
        .dragHalves(left: CGVector(dx: 60, dy: -110), right: CGVector(dx: -60, dy: -110), duration: 2),
    ])

    static let oneHanded = Scene("one-handed", .oneHanded(.right), expected: "Swipe a whole word", [
        .pause(0.5),
        .press("shift"),
        .pause(0.15),
        .swipe("swipe", duration: 0.9),
        .pause(0.35),
        .press("a"),
        .pause(0.3),
        .swipe("whole", duration: 0.9),
        .pause(0.35),
        .swipe("word", duration: 0.8),
        .pause(0.4),
    ])

    /// Scenes that check behavior, each ending in text that only comes out right if it worked.
    public static let checks: [Scene] = [
        // Fast typing: when the thumbs alternate, the second key lands and lifts while the first is
        // still down, and must come out second all the same.
        Scene("rollover", .split, expected: "the quick brown fox jumps", [
            .type("the quick brown fox jumps", interval: 0.05, holds: [0.16, 0.05]),
        ]),
        // Long enough to clear the page at any sensible key repeat setting.
        Scene("backspace-repeat", .split, expected: "gone", [
            .type("delete me", interval: 0.12),
            .press("delete", hold: 2.5),
            .type("gone", interval: 0.12),
        ]),
        Scene("caps-lock-by-holding", .split, expected: "CAPS off", [
            .press("shift", side: .left, hold: 0.8),
            .type("caps ", interval: 0.12),
            .press("shift", side: .left),
            .type("off", interval: 0.12),
        ]),
        Scene("numbers-and-return", .split, expected: "room 42\nup", [
            .type("room ", interval: 0.12),
            .press("123", side: .left),
            .press("4"),
            .press("2"),
            .press("ABC", side: .left),
            .press("return"),
            .type("up", interval: 0.12),
        ]),
        // Sticky ⌥ and ⇧, then an arrow: selects the last word, which typing replaces.
        Scene("select-word", .split, expected: "one three", [
            .type("one two", interval: 0.12),
            .press("123", side: .left),
            .press("⌘ ←"),
            .press("⌥ option", side: .left),
            .press("shift", side: .left),
            .press("left"),
            .press("ABC", side: .left),
            .type("three", interval: 0.12),
        ]),
        Scene("select-all", .split, expected: "new", [
            .type("old text", interval: 0.12),
            .press("123", side: .left),
            .press("⌘ ←"),
            .press("⌘ command", side: .left),
            .press("ABC", side: .left),
            .press("a"),
            .type("new", interval: 0.12),
        ]),
        Scene("swipe-spacing", .oneHanded(.left), expected: "hello from one thumb.", [
            .swipe("hello", duration: 0.7),
            .pause(0.1),
            .swipe("from", duration: 0.7),
            .pause(0.1),
            .swipe("one", duration: 0.7),
            .pause(0.1),
            .swipe("thumb", duration: 0.8),
            .pause(0.1),
            .press("."),
        ]),
        // Backspace right after a swipe takes the whole word (with Input Monitoring granted).
        Scene("swipe-undo", .oneHanded(.right), expected: "good word", [
            .swipe("good", duration: 0.7),
            .pause(0.1),
            .swipe("hello", duration: 0.7),
            .pause(0.1),
            .press("delete"),
            .swipe("word", duration: 0.7),
        ]),
    ]

    public static let all = films + checks
}
