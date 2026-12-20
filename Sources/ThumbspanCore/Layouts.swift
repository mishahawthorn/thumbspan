import Foundation

/// The key layouts, rows listed top to bottom. The split halves are laid out flush against
/// their inner edge; the one-handed keyboard is centered with the usual QWERTY stagger.
public enum Layouts {
    static func keys(_ s: String) -> [KeySpec] {
        s.split(separator: " ").map { KeySpec.char(String($0)) }
    }

    static let shift = KeySpec("shift", .shift, width: 1.3, symbol: "shift")
    static let backspace = KeySpec("delete", .backspace, width: 1.3, symbol: "delete.left")
    static func enter(_ width: Double) -> KeySpec { KeySpec("return", .enter, width: width, symbol: "return") }
    static func space(_ width: Double) -> KeySpec { KeySpec("space", .space, width: width) }
    static let hide = KeySpec("hide", .hide, width: 1.5, symbol: "keyboard.chevron.compact.down")

    static func to(_ layer: Layer, _ width: Double) -> KeySpec {
        let label: String
        switch layer {
        case .letters: label = "ABC"
        case .numbers: label = "123"
        case .symbols: label = "#+="
        case .controls: label = "⌘ ←"
        }
        return KeySpec(label, .layer(layer), width: width)
    }

    /// Glyph and name, as printed on Mac keys: the "control" symbol alone looks like a caret
    /// next to the up arrow.
    static func modifier(_ m: Modifier, _ width: Double) -> KeySpec {
        switch m {
        case .control: return KeySpec("⌃ control", .modifier(m), width: width)
        case .option: return KeySpec("⌥ option", .modifier(m), width: width)
        case .command: return KeySpec("⌘ command", .modifier(m), width: width)
        }
    }

    /// Escape and Tab as words: the ⎋ symbol is not widely recognized.
    static func nav(_ key: NavigationKey, _ width: Double) -> KeySpec {
        switch key {
        case .tab: return KeySpec("tab", .navigation(key), width: width)
        case .escape: return KeySpec("esc", .navigation(key), width: width)
        case .left: return KeySpec("left", .navigation(key), width: width, symbol: "arrow.left")
        case .right: return KeySpec("right", .navigation(key), width: width, symbol: "arrow.right")
        case .up: return KeySpec("up", .navigation(key), width: width, symbol: "arrow.up")
        case .down: return KeySpec("down", .navigation(key), width: width, symbol: "arrow.down")
        }
    }

    static func shift(_ width: Double) -> KeySpec { KeySpec("shift", .shift, width: width, symbol: "shift") }

    /// Width of the one-handed keyboard in key units.
    public static let oneHandedUnits = 10.0

    /// The one-handed keyboard: full QWERTY with the usual stagger, docked on either side.
    /// Letters can be tapped or swiped.
    public static func oneHanded(_ layer: Layer) -> PanelLayout {
        let wideShift = KeySpec("shift", .shift, width: 1.5, symbol: "shift")
        let wideBackspace = KeySpec("delete", .backspace, width: 1.5, symbol: "delete.left")
        func wide(_ s: String) -> [KeySpec] { s.split(separator: " ").map { KeySpec(String($0), .text(String($0)), width: 1.4) } }
        func bottom(_ target: Layer) -> [KeySpec] {
            [to(target, 1.5), .char(","), space(3.5), .char("."), enter(1.5), hide]
        }
        // Numbers, symbols and controls: the key after ABC toggles between 123 and the controls
        // layer, so tapping it twice lands back where it started instead of typing.
        func bottom(toggle: Layer) -> [KeySpec] {
            [to(.letters, 1.5), to(toggle, 1.3), .char(","), space(2.2), .char("."), enter(1.5), hide]
        }
        let rows: [[KeySpec]]
        switch layer {
        case .letters:
            rows = [
                keys("q w e r t y u i o p"),
                keys("a s d f g h j k l"),
                [wideShift] + keys("z x c v b n m") + [wideBackspace],
                bottom(.numbers),
            ]
        case .numbers:
            rows = [
                keys("1 2 3 4 5 6 7 8 9 0"),
                keys("- / : ; ( ) $ & @ \""),
                [to(.symbols, 1.5)] + wide("' ? ! % *") + [wideBackspace],
                bottom(toggle: .controls),
            ]
        case .symbols:
            rows = [
                keys("[ ] { } # ^ + = _ \\"),
                keys("| ~ < > € £ ¥ • ` …"),
                [to(.numbers, 1.5)] + wide("' \" ° § ¢") + [wideBackspace],
                bottom(toggle: .controls),
            ]
        case .controls:
            // Modifiers in their usual order (⌃ ⌥ ⌘) above shift, arrows as an inverted T on
            // the right. Wide keys: the layer has few keys and they are aimed at one by one.
            rows = [
                [nav(.escape, 5), nav(.tab, 5)],
                [modifier(.control, 2), modifier(.option, 2), modifier(.command, 2), nav(.up, 2),
                 KeySpec("delete", .backspace, width: 2, symbol: "delete.left")],
                [shift(4), nav(.left, 2), nav(.down, 2), nav(.right, 2)],
                bottom(toggle: .numbers),
            ]
        }
        return PanelLayout(rows: rows, ghosts: rows.map { _ in nil }, centered: true, hasSuggestions: true)
    }

    public static func split(_ layer: Layer, _ side: Side) -> PanelLayout {
        switch (layer, side) {
        case (.letters, .left):
            return PanelLayout(rows: [
                keys("q w e r t"),
                keys("a s d f g"),
                [shift] + keys("z x c v"),
                [to(.numbers, 1.3), space(4)],
            ], ghosts: [.char("y"), .char("h"), .char("b"), nil])

        case (.letters, .right):
            return PanelLayout(rows: [
                keys("y u i o p") + [backspace],
                keys("h j k l '") + [enter(1.3)],
                keys("b n m , .") + [shift],
                [space(3.3), to(.numbers, 1.5), hide],
            ], ghosts: [.char("t"), .char("g"), .char("v"), nil])

        case (.numbers, .left):
            return PanelLayout(rows: [
                keys("1 2 3 4 5"),
                keys("- / : ; ("),
                [to(.symbols, 1.3)] + keys(". , ? !"),
                [to(.letters, 1.3), to(.controls, 1.3), space(2.7)],
            ], ghosts: [.char("6"), nil, nil, nil])

        case (.numbers, .right):
            return PanelLayout(rows: [
                keys("6 7 8 9 0") + [backspace],
                keys(") $ & @ \"") + [enter(1.3)],
                keys("' % * + =") + [to(.symbols, 1.3)],
                [space(3.3), to(.letters, 1.5), hide],
            ], ghosts: [.char("5"), nil, nil, nil])

        case (.symbols, .left):
            return PanelLayout(rows: [
                keys("[ ] { } #"),
                keys("_ \\ | ~ <"),
                [to(.numbers, 1.3)] + keys("> € £ ¥"),
                [to(.letters, 1.3), to(.controls, 1.3), space(2.7)],
            ], ghosts: [nil, nil, nil, nil])

        case (.symbols, .right):
            return PanelLayout(rows: [
                keys("^ ` % * +") + [backspace],
                keys("= • … ° §") + [enter(1.3)],
                keys("¢ ¡ ¿ ' \"") + [to(.numbers, 1.3)],
                [space(3.3), to(.letters, 1.5), hide],
            ], ghosts: [nil, nil, nil, nil])

        // Left: Escape, Tab and the modifiers as wide keys, shift where it is on the letters.
        // Right: ⌘ ⌥ again, so one thumb can latch them and press an arrow, with shift beside
        // the arrows for selecting. Arrows are an inverted T in the two rows nearest the thumb.
        case (.controls, .left):
            return PanelLayout(rows: [
                [nav(.escape, 2.65), nav(.tab, 2.65)],
                [modifier(.control, 2.65), modifier(.option, 2.65)],
                [shift(2.65), modifier(.command, 2.65)],
                [to(.letters, 1.3), to(.numbers, 1.3), space(2.7)],
            ], ghosts: [nil, nil, nil, nil])

        case (.controls, .right):
            return PanelLayout(rows: [
                [modifier(.command, 2.5), modifier(.option, 2.5), backspace],
                [shift(2.1), nav(.up, 2.1), enter(2.1)],
                [nav(.left, 2.1), nav(.down, 2.1), nav(.right, 2.1)],
                [space(3.3), to(.letters, 1.5), hide],
            ], ghosts: [nil, nil, nil, nil])
        }
    }
}
