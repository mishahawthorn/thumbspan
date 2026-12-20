import AppKit
import Backdrop
import ThumbspanCore

/// The whole screen: a wallpaper and one document window with a real text view in it.
final class StageWindow: NSWindow {
    let textView = NSTextView(usingTextLayoutManager: false)

    /// The bottom of the screen, where the keyboard is: what gets recorded. The same height as
    /// the README's images.
    static let recordedHeight: CGFloat = 600

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        isReleasedWhenClosed = false
        let size = screen.frame.size
        let page = NSRect(x: (size.width - 700) / 2, y: size.height - Self.recordedHeight + 44, width: 700, height: Self.recordedHeight)
        let view = StageView(frame: NSRect(origin: .zero, size: size), page: page)
        contentView = view

        textView.frame = Backdrop.textArea(in: page)
        textView.font = Backdrop.textFont
        textView.textColor = Backdrop.textColor
        textView.insertionPointColor = Backdrop.caretColor
        textView.selectedTextAttributes = [.backgroundColor: Backdrop.selectionColor, .foregroundColor: Backdrop.textColor]
        textView.drawsBackground = false
        textView.isRichText = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        // What is typed must be what appears: no corrections, replacements or predictions.
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.inlinePredictionType = .no
        if #available(macOS 15, *) { textView.writingToolsBehavior = .none }
        view.addSubview(textView)
        initialFirstResponder = textView
    }

    /// While scenes play, only Thumbspan's own keystrokes get in. Someone still typing when the
    /// stage takes focus would spoil the scene, and their text could end up in its results.
    var takesOnlyScriptedKeys = false

    override func sendEvent(_ event: NSEvent) {
        if takesOnlyScriptedKeys, event.type == .keyDown || event.type == .keyUp,
           event.cgEvent?.getIntegerValueField(.eventSourceUserData) != TypedEvent.marker { return }
        super.sendEvent(event)
    }

    var caption: String? {
        didSet {
            guard let view = contentView as? StageView else { return }
            view.caption = caption
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class StageView: NSView {
    private let page: NSRect
    var caption: String? { didSet { needsDisplay = true } }

    init(frame: NSRect, page: NSRect) {
        self.page = page
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Backdrop.drawWallpaper(in: bounds)
        Backdrop.drawWindow(page)
        if let caption { Backdrop.drawCaption(caption, in: bounds) }
    }
}
