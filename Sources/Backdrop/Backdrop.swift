import AppKit

/// The stand-in desktop behind the keyboard in the README's images, the replayed scenes and the
/// stage: a wallpaper and a plain document window. One place, so they all match. Everything
/// draws into a flipped (top-left origin) context.
public enum Backdrop {
    public static let titleBarHeight: CGFloat = 44
    /// Space between the window's edges and its text.
    public static let textInset = NSSize(width: 44, height: 40)
    public static let cornerRadius: CGFloat = 12
    public static let textFont = NSFont.systemFont(ofSize: 26)
    public static let textColor = NSColor(calibratedWhite: 0.12, alpha: 1)
    // Fixed colors, not the system's: those change with Dark Mode, and the images mustn't.
    public static let caretColor = NSColor(calibratedRed: 0, green: 0.48, blue: 1, alpha: 1)
    public static let selectionColor = NSColor(calibratedRed: 0.70, green: 0.84, blue: 1, alpha: 1)
    private static let buttonColors = [
        NSColor(calibratedRed: 1, green: 0.37, blue: 0.34, alpha: 1),
        NSColor(calibratedRed: 1, green: 0.74, blue: 0.18, alpha: 1),
        NSColor(calibratedRed: 0.16, green: 0.79, blue: 0.25, alpha: 1),
    ]

    public static func drawWallpaper(in rect: NSRect) {
        NSGradient(colors: [
            NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.42, alpha: 1),
            NSColor(calibratedRed: 0.30, green: 0.44, blue: 0.68, alpha: 1),
            NSColor(calibratedRed: 0.78, green: 0.66, blue: 0.72, alpha: 1),
        ])?.draw(in: rect, angle: 60)
    }

    /// The window's shadow, page and title bar.
    public static func drawWindow(_ window: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.3)
        shadow.shadowBlurRadius = 30
        shadow.shadowOffset = NSSize(width: 0, height: -10)
        shadow.set()
        NSColor(calibratedWhite: 0.99, alpha: 1).setFill()
        let page = NSBezierPath(roundedRect: window, xRadius: cornerRadius, yRadius: cornerRadius)
        page.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        page.addClip()
        NSColor(calibratedWhite: 0.93, alpha: 1).setFill()
        NSRect(x: window.minX, y: window.minY, width: window.width, height: titleBarHeight).fill()
        NSGraphicsContext.restoreGraphicsState()
        for (i, color) in buttonColors.enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: window.minX + 16 + CGFloat(i) * 20, y: window.minY + 16, width: 12, height: 12)).fill()
        }
    }

    /// Where the text goes in a window.
    public static func textArea(in window: NSRect) -> NSRect {
        NSRect(x: window.minX, y: window.minY + titleBarHeight, width: window.width, height: window.height - titleBarHeight)
            .insetBy(dx: textInset.width, dy: textInset.height)
    }

    /// One line in a dark pill near the bottom, between the halves of the split layout.
    public static func drawCaption(_ text: String, in rect: NSRect) {
        let line = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 32, weight: .semibold), .foregroundColor: NSColor(calibratedWhite: 1, alpha: 1),
        ])
        let size = line.size()
        let pill = captionFrame(in: rect).insetBy(dx: (captionSize.width - size.width - 56) / 2, dy: 0)
        NSColor(calibratedRed: 0.10, green: 0.13, blue: 0.27, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        line.draw(at: NSPoint(x: rect.midX - size.width / 2, y: pill.midY - size.height / 2))
    }

    private static let captionSize = NSSize(width: 640, height: 64)

    /// Room for the widest caption, in a flipped context.
    public static func captionFrame(in rect: NSRect) -> NSRect {
        NSRect(x: rect.midX - captionSize.width / 2, y: rect.maxY - 48 - captionSize.height,
               width: captionSize.width, height: captionSize.height)
    }

    /// The document's text with its caret, or its selection if it has one.
    public static func drawText(_ text: String, selection: NSRange, in window: NSRect) {
        let area = textArea(in: window)
        let storage = NSTextStorage(string: text, attributes: [.font: textFont, .foregroundColor: textColor])
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: area.width, height: area.height))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        if selection.length > 0 {
            selectionColor.setFill()
            let glyphs = layout.glyphRange(forCharacterRange: selection, actualCharacterRange: nil)
            layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: container) { r, _ in
                r.offsetBy(dx: area.minX, dy: area.minY).fill()
            }
        }
        layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: container), at: area.origin)
        guard selection.length == 0 else { return }
        let lineHeight = layout.defaultLineHeight(for: textFont)
        var caret = NSRect(x: 0, y: 0, width: 2, height: lineHeight)
        let length = storage.length
        if length > 0, selection.location >= length {
            let extra = layout.extraLineFragmentRect  // after a trailing newline
            if extra.height > 0 {
                caret.origin = extra.origin
            } else {
                // After the last character, trailing spaces included.
                let last = layout.boundingRect(forGlyphRange: NSRange(location: layout.numberOfGlyphs - 1, length: 1), in: container)
                caret.origin = NSPoint(x: last.maxX, y: last.minY)
            }
        } else if length > 0 {
            let at = layout.boundingRect(forGlyphRange: NSRange(location: layout.glyphIndexForCharacter(at: selection.location), length: 1), in: container)
            caret.origin = at.origin
        }
        caretColor.setFill()
        caret.offsetBy(dx: area.minX + 1, dy: area.minY).fill()
    }
}
