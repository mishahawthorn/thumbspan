import AppKit
import ThumbspanCore

/// Draws one keyboard panel into the current (flipped) graphics context. Shared by the live view and
/// the offscreen preview renderer.
///
/// Grays, measured as WCAG contrast of the label against the key (sRGB):
/// - standard: white on letter keys (0.33) 5.6:1, on other keys (0.21) 9.5:1, black on a pressed
///   key (0.62) 9.5:1 (white there would be 2.2:1);
/// - Increase Contrast: white on 0.24 is 8.3:1, on 0.14 13.3:1, black on a pressed key (0.92)
///   18.2:1, and every key has a light outline against the black panel.
enum KeyboardRenderer {
    static func draw(_ g: PanelGeometry, shift: ShiftState, highlighted: Set<Int>, bounds: CGRect,
                     suggestions: [String] = [], trail: [CGPoint] = [], options o: DisplayOptions = .standard) {
        let radius = g.pitch * 0.2
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        let opaque = o.overridesOpacity
        NSColor(calibratedWhite: o.increaseContrast ? 0 : 0.10, alpha: opaque ? 1 : 0.94).setFill()
        background.fill()
        if o.increaseContrast {
            NSColor(calibratedWhite: 1, alpha: 0.6).setStroke()
            background.lineWidth = 1.5
        } else {
            NSColor(calibratedWhite: 1, alpha: 0.10).setStroke()
            background.lineWidth = 1
        }
        background.stroke()

        if !g.suggestionCells.isEmpty && suggestions.contains(where: { !$0.isEmpty }) {
            drawSuggestions(g, suggestions, o)
        } else {
            drawPill(g, bounds: bounds, o)
        }

        for (i, key) in g.keys.enumerated() where !key.isGhost {
            drawKey(g, key, active: highlighted.contains(i) || (key.spec.action == .shift && shift != .off), shift: shift, o)
        }

        if trail.count > 1 {
            let path = NSBezierPath()
            path.move(to: trail[0])
            for p in trail.dropFirst() { path.line(to: p) }
            let width = max(3, g.pitch * 0.16)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            if o.invertsActiveKeys {
                // A white line with a dark casing reads against light and dark keys alike,
                // by brightness and shape rather than by its blue.
                path.lineWidth = width + max(3, g.pitch * 0.08)
                NSColor(calibratedWhite: 0, alpha: 0.9).setStroke()
                path.stroke()
                path.lineWidth = width
                NSColor.white.setStroke()
            } else {
                path.lineWidth = width
                NSColor(calibratedRed: 0.45, green: 0.75, blue: 1, alpha: o.reduceTransparency ? 1 : 0.75).setStroke()
            }
            path.stroke()
        }
    }

    /// Fingers on the glass, for recordings: a light disc with a pale edge, see-through enough to
    /// read the key under it. `strength` fades from 1 to 0 after a lift.
    static func drawFingers(_ fingers: [(at: CGPoint, strength: CGFloat)], pitch: CGFloat) {
        let r = pitch * 0.42
        for f in fingers where f.strength > 0 {
            let dot = NSBezierPath(ovalIn: CGRect(x: f.at.x - r, y: f.at.y - r, width: r * 2, height: r * 2))
            NSColor(calibratedRed: 0.45, green: 0.75, blue: 1, alpha: 0.45 * f.strength).setFill()
            dot.fill()
            dot.lineWidth = max(1.5, pitch * 0.04)
            NSColor(calibratedWhite: 1, alpha: 0.9 * f.strength).setStroke()
            dot.stroke()
        }
    }

    private static func drawPill(_ g: PanelGeometry, bounds: CGRect, _ o: DisplayOptions) {
        let pillW = g.pitch * 0.9
        let pillH = max(4, (g.handleHeight * 0.14).rounded())
        let pill = NSRect(x: bounds.midX - pillW / 2, y: g.handleHeight * 0.5 - pillH / 2, width: pillW, height: pillH)
        NSColor(calibratedWhite: 1, alpha: o.increaseContrast ? 0.6 : 0.28).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pillH / 2, yRadius: pillH / 2).fill()
    }

    /// Alternative, typed word (bold), alternative; thin separators between.
    private static func drawSuggestions(_ g: PanelGeometry, _ words: [String], _ o: DisplayOptions) {
        for (i, cell) in g.suggestionCells.enumerated() {
            if i > 0 {
                NSColor(calibratedWhite: 1, alpha: o.increaseContrast ? 0.6 : 0.18).setFill()
                NSRect(x: cell.minX - 0.5, y: cell.minY + cell.height * 0.2, width: 1, height: cell.height * 0.6).fill()
            }
            guard i < words.count, !words[i].isEmpty else { continue }
            let weight: NSFont.Weight = o.increaseContrast ? (i == 1 ? .bold : .medium) : (i == 1 ? .semibold : .regular)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: g.pitch * 0.36 * o.labelScale, weight: weight),
                .foregroundColor: NSColor(calibratedWhite: 1, alpha: i == 1 || o.increaseContrast ? 1 : 0.8),
            ]
            let str = NSAttributedString(string: words[i], attributes: attributes)
            let s = str.size()
            let box = cell.insetBy(dx: 4, dy: 0)
            let width = min(s.width, box.width)
            str.draw(with: NSRect(x: box.midX - width / 2, y: box.midY - s.height / 2, width: width, height: s.height),
                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private static func drawKey(_ g: PanelGeometry, _ key: KeyFrame, active: Bool, shift: ShiftState, _ o: DisplayOptions) {
            let r = key.cell.insetBy(dx: g.gap / 2, dy: g.gap / 2)
            let isCharacter: Bool
            switch key.spec.action {
            case .text, .space: isCharacter = true
            default: isCharacter = false
            }
            let inverted = active && o.invertsActiveKeys
            let fill: NSColor
            if inverted {
                fill = NSColor(calibratedWhite: 0.92, alpha: 1)
            } else if active {
                fill = NSColor(calibratedWhite: 0.62, alpha: 1)
            } else if o.increaseContrast {
                fill = NSColor(calibratedWhite: isCharacter ? 0.24 : 0.14, alpha: 1)
            } else if isCharacter {
                fill = NSColor(calibratedWhite: 0.33, alpha: 1)
            } else {
                fill = NSColor(calibratedWhite: 0.21, alpha: 1)
            }
            fill.setFill()
            let corner = g.pitch * 0.12
            let shape = NSBezierPath(roundedRect: r, xRadius: corner, yRadius: corner)
            shape.fill()
            if o.increaseContrast {
                let w = max(1, (g.pitch * 0.03).rounded())
                let outline = NSBezierPath(roundedRect: r.insetBy(dx: w / 2, dy: w / 2), xRadius: corner, yRadius: corner)
                outline.lineWidth = w
                NSColor(calibratedWhite: 1, alpha: 0.7).setStroke()
                outline.stroke()
            }
            var ringInset: CGFloat = 0
            if inverted && o.differentiateWithoutColor {
                // A dark ring inside the light key: a pressed key differs in shape, not just shade.
                let w = max(2, (g.pitch * 0.07).rounded())
                ringInset = w * 2.5
                let ring = NSBezierPath(roundedRect: r.insetBy(dx: w * 1.5, dy: w * 1.5), xRadius: corner * 0.7, yRadius: corner * 0.7)
                ring.lineWidth = w
                NSColor.black.setStroke()
                ring.stroke()
            }
            drawLabel(key.spec, in: r, pitch: g.pitch, shift: shift, color: active ? .black : .white, o, ringInset: ringInset)
    }

    /// `ringInset`: the label stays inside a pressed key's ring (Differentiate Without Color).
    private static func drawLabel(_ spec: KeySpec, in r: CGRect, pitch: CGFloat, shift: ShiftState, color: NSColor,
                                  _ o: DisplayOptions, ringInset: CGFloat = 0) {
        var symbol = spec.symbol
        if spec.action == .shift {
            switch shift {
            case .off: symbol = "shift"
            case .once: symbol = "shift.fill"
            case .locked: symbol = "capslock.fill"
            }
        }
        let weight: NSFont.Weight = o.increaseContrast ? .semibold : .regular
        // Labels never spill out of their key: with Larger Labels on the smallest keys, shrink to fit.
        let room = CGSize(width: min(r.width * 0.86, r.width - 2.2 * ringInset),
                          height: min(r.height * 0.86, r.height - 2.2 * ringInset))
        if let name = symbol,
           let image = NSImage(systemSymbolName: name, accessibilityDescription: spec.label) {
            func tinted(_ size: CGFloat) -> NSImage? {
                image.withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: size, weight: weight)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [color])))
            }
            var size = pitch * 0.34 * o.labelScale
            if var img = tinted(size) {
                let fit = min(room.width / img.size.width, room.height / img.size.height)
                if fit < 1 {
                    size *= fit
                    img = tinted(size) ?? img
                }
                let s = img.size
                let rect = NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height)
                img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                return
            }
        }

        var text = spec.label
        if case .text(let t) = spec.action, shift != .off { text = t.uppercased() }
        let isWord = text.count > 1
        func string(_ size: CGFloat) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: color,
            ])
        }
        var size = pitch * (isWord ? 0.26 : 0.42) * o.labelScale
        var str = string(size)
        if str.size().width > room.width {
            size *= room.width / str.size().width
            str = string(size)
        }
        let s = str.size()
        str.draw(at: NSPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2))
    }
}
