import AppKit
import ThumbspanCore

/// Tab, Escape, the arrows and the sticky modifiers: posting their keystrokes, hold-to-lock
/// for shift and the modifiers, and showing which modifiers are latched.
extension KeyboardController {
    /// Posts a keystroke (navigation key or shortcut). It can move the caret or change the text in
    /// ways Thumbspan can't follow, so the swipe context is dropped.
    func postKeystroke(_ stroke: Keystroke) {
        if !typist.press(stroke) {
            // Kind only, never the character.
            Log.input("shortcut not posted: no key for it on this layout")
        }
        textContextChanged()
    }

    /// After a tap turns shift or a modifier on, checks once `holdToLockInterval` later
    /// whether it is still held; if so (and nothing else was pressed), it locks.
    func armHoldToLock(_ action: KeyAction) {
        holdTimer?.invalidate()
        holdTimer = nil
        guard state.awaitsHold(action) else { return }
        holdTimer = clock.schedule(after: state.holdToLockInterval, repeats: false) { [weak self] in
            guard let self else { return }
            self.holdTimer = nil
            // The tracker keeps a touch-down key until its press lifts or is canceled.
            let holders = self.tracker.holders { $0.spec.action == action }
            guard self.isVisible, !holders.isEmpty else { return }
            if self.state.held(action, at: self.clock.now) {
                Log.input("\(action.logName) locked by holding")
                // Felt as well as seen: the moment it locks is the moment to let go.
                if holders.contains(where: { $0.id.isTouch }) { self.haptics.tap() }
                self.relayout()
            }
        }
    }

    /// Something other than the held key happened (another press counted, a swipe, a
    /// suggestion): a hold in progress can no longer lock.
    func cancelHoldToLock() {
        state.cancelHold()
        holdTimer?.invalidate()
        holdTimer = nil
    }

    /// Indices of the ⌃ ⌥ ⌘ keys in `g` whose modifier is latched, to be drawn pressed.
    func latchedModifierKeys(in g: PanelGeometry) -> Set<Int> {
        Set(g.keys.indices.filter { i in
            guard !g.keys[i].isGhost, case .modifier(let m) = g.keys[i].spec.action else { return false }
            return state.latch(m) != .off
        })
    }

    /// While ⌃ ⌥ ⌘ are latched, every visible panel shows them in its top strip, on every
    /// layer: the letters layer has no modifier keys to light up, and a forgotten locked ⌘
    /// would turn typing into shortcuts.
    func updateModifierBadges() {
        var items: [ModifierBadgeView.Item] = []
        if !state.latchedModifiers.isEmpty {
            // Apple's order: ⌃ ⌥ ⇧ ⌘. Shift is shown when it is on for the next key, since it is
            // then part of the shortcut; caps lock never is (KeyboardState).
            func add(_ glyph: String, _ s: ShiftState) {
                if s != .off { items.append(.init(glyph: glyph, locked: s == .locked)) }
            }
            add("⌃", state.latch(.control))
            add("⌥", state.latch(.option))
            add("⇧", state.shift == .once ? .once : .off)
            add("⌘", state.latch(.command))
        }
        for panel in panels.values {
            let view = panel.keyboardView
            let badge = view.subviews.compactMap { $0 as? ModifierBadgeView }.first ?? {
                let b = ModifierBadgeView()
                view.addSubview(b)
                return b
            }()
            badge.items = items
            badge.contrast = displayOptions.increaseContrast || displayOptions.differentiateWithoutColor
            guard let g = view.geometry, !items.isEmpty else { continue }
            badge.frame = ModifierBadgeView.frame(for: items.count, in: g, scale: displayOptions.labelScale)
        }
    }
}

/// The latched modifiers, drawn over the drag pill (or the emptied suggestion strip). Purely a
/// display: it never takes a press, so the strip still drags the panel.
final class ModifierBadgeView: NSView {
    struct Item: Equatable {
        let glyph: String
        let locked: Bool
    }

    var items: [Item] = [] {
        didSet {
            guard items != oldValue else { return }
            isHidden = items.isEmpty
            needsDisplay = true
        }
    }

    /// Increase Contrast or Differentiate Without Color: full-strength outlines and a border.
    var contrast = false {
        didSet { if contrast != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Centered in the strip above the keys, and at least as wide as the drag pill it covers. As
    /// tall as the strip allows (up to 0.7 pitch, more with Larger Labels): it is the only sign
    /// that a modifier is on while the letters are showing.
    static func frame(for count: Int, in g: PanelGeometry, scale: CGFloat = 1) -> CGRect {
        let h = max(12, min(g.handleHeight * 0.85, g.pitch * 0.7 * scale)).rounded()
        let chip = h * 1.25
        let w = max(CGFloat(count) * chip + h * 0.4, (g.pitch * 1.1).rounded())
        return CGRect(x: ((g.size.width - w) / 2).rounded(), y: ((g.handleHeight - h) / 2).rounded(), width: w, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !items.isEmpty else { return }
        let h = bounds.height
        NSColor(calibratedWhite: contrast ? 0 : 0.10, alpha: 1).setFill()
        let lozenge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: h / 2, yRadius: h / 2)
        lozenge.fill()
        if contrast {
            NSColor.white.setStroke()
            lozenge.lineWidth = 1.5
            lozenge.stroke()
        }
        let chip = h * 1.25
        let start = (bounds.width - CGFloat(items.count) * chip) / 2
        for (i, item) in items.enumerated() {
            let cell = CGRect(x: start + CGFloat(i) * chip, y: 0, width: chip, height: h).insetBy(dx: h * 0.08, dy: h * 0.1)
            let shape = NSBezierPath(roundedRect: cell, xRadius: cell.height * 0.3, yRadius: cell.height * 0.3)
            // Locked: filled, like a key held down. Once: outlined.
            if item.locked {
                NSColor.white.setFill()
                shape.fill()
            } else {
                NSColor(calibratedWhite: 1, alpha: contrast ? 1 : 0.85).setStroke()
                shape.lineWidth = max(contrast ? 1.5 : 1, h * 0.06)
                shape.stroke()
            }
            let str = NSAttributedString(string: item.glyph, attributes: [
                .font: NSFont.systemFont(ofSize: h * 0.55, weight: .semibold),
                .foregroundColor: item.locked ? NSColor.black : NSColor.white,
            ])
            let s = str.size()
            str.draw(at: NSPoint(x: cell.midX - s.width / 2, y: cell.midY - s.height / 2))
        }
    }
}
