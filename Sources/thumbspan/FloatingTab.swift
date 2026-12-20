import AppKit

/// A small tab that floats at the screen edge while the keyboard is hidden. Tapping it shows
/// the keyboard (a tap on our own window, so nothing underneath gets clicked); dragging moves
/// it. Its position is remembered in millimeters from the screen's bottom-right corner.
final class FloatingTab: NSPanel {
    private let tabView = TabView()
    /// The argument says whether it was a finger on the screen (rather than a click).
    var onTap: ((_ byTouch: Bool) -> Void)?
    var displayOptions: DisplayOptions = .standard {
        didSet {
            tabView.options = displayOptions
            animationBehavior = displayOptions.reduceMotion ? .none : .default
        }
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 44, height: 44),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovable = false
        isReleasedWhenClosed = false
        contentView = tabView
        tabView.panel = self
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private static let defaultOffsetMM = CGPoint(x: 3, y: 70)

    override func orderOut(_ sender: Any?) {
        tabView.cancelPress()
        super.orderOut(sender)
    }

    /// Places the tab from its saved offset, sized for the screen's physical scale.
    func place() {
        guard !tabView.isDragging, let screen = NSScreen.keyboardScreen else { return }
        let ppm = screen.pointsPerMM
        let side = (11 * ppm).rounded()
        let s = screen.usableFrame
        let o = savedOffset() ?? Self.defaultOffsetMM
        var x = s.maxX - o.x * ppm - side
        var y = s.minY + o.y * ppm
        x = min(max(x, s.minX), s.maxX - side)
        y = min(max(y, s.minY), s.maxY - side)
        setFrame(NSRect(x: x, y: y, width: side, height: side), display: true)
    }

    private func savedOffset() -> CGPoint? {
        UserDefaults.app.point(forKey: DefaultsKey.tabOffset)
    }

    fileprivate func moved(to origin: CGPoint) {
        guard let screen = NSScreen.keyboardScreen else { return }
        let s = screen.usableFrame
        let o = CGPoint(x: min(max(origin.x, s.minX), s.maxX - frame.width),
                        y: min(max(origin.y, s.minY), s.maxY - frame.height))
        setFrameOrigin(o)
    }

    fileprivate func dragEnded() {
        guard let screen = NSScreen.keyboardScreen else { return }
        let ppm = screen.pointsPerMM, s = screen.frame
        UserDefaults.app.set([Double((s.maxX - frame.maxX) / ppm), Double((frame.minY - s.minY) / ppm)], forKey: DefaultsKey.tabOffset)
    }

    func resetPosition() {
        UserDefaults.app.removeObject(forKey: DefaultsKey.tabOffset)
        place()
    }
}

fileprivate final class TabView: NSView, TouchTarget {
    weak var panel: FloatingTab?
    var options: DisplayOptions = .standard {
        didSet { if options != oldValue { needsDisplay = true } }
    }
    private var press: (start: NSPoint, origin: NSPoint, dragging: Bool)?
    var isDragging: Bool { press?.dragging == true }

    /// The panel is going away mid-press (keyboard shown another way): forget the press.
    func cancelPress() {
        guard let p = press else { return }
        press = nil
        pressID = nil
        if p.dragging { panel?.dragEnded() }
        needsDisplay = true
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: r.width * 0.28, yRadius: r.width * 0.28)
        let o = options
        // Pressed: lighter gray normally; inverted (dark symbol on light) when shade alone
        // mustn't carry it. White on 0.12 is 14.6:1, on 0.3 6.4:1, black on 0.92 18.2:1.
        let inverted = press != nil && o.invertsActiveKeys
        let fillWhite: CGFloat = inverted ? 0.92 : press == nil ? (o.increaseContrast ? 0 : 0.12) : 0.3
        NSColor(calibratedWhite: fillWhite, alpha: o.reduceTransparency || o.increaseContrast ? 1 : 0.82).setFill()
        path.fill()
        if o.increaseContrast {
            NSColor(calibratedWhite: 1, alpha: 0.7).setStroke()
            path.lineWidth = 1.5
        } else {
            NSColor(calibratedWhite: 1, alpha: 0.15).setStroke()
        }
        path.stroke()
        let config = NSImage.SymbolConfiguration(pointSize: r.width * 0.42 * min(o.labelScale, 1.2),
                                                 weight: o.increaseContrast ? .semibold : .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [inverted ? .black : .white]))
        if let img = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Show keyboard")?.withSymbolConfiguration(config) {
            let s = img.size
            img.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        TouchRecognizer.attach(to: self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        TouchRecognizer.allowSimultaneousTouches(in: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The finger or pointer the current press belongs to; any other is ignored until it ends.
    private var pressID: PressID?

    func handleTouch(_ phase: TouchRecognizer.Phase, _ finger: TouchID, screen: NSPoint) {
        let id = PressID.touch(finger)
        switch phase {
        case .began: began(id, at: screen)
        case .moved: moved(id, to: screen)
        case .ended: ended(id)
        case .cancelled: if pressID == id { cancelPress() }
        }
    }

    override func mouseDown(with e: NSEvent) { began(.mouse, at: NSEvent.mouseLocation) }
    override func mouseDragged(with e: NSEvent) { moved(.mouse, to: NSEvent.mouseLocation) }
    override func mouseUp(with e: NSEvent) { ended(.mouse) }

    private func began(_ id: PressID, at screen: NSPoint) {
        // A second finger is ignored. The pointer, or the same finger again, replaces a press
        // whose end was never delivered, so the tab can't get stuck.
        if press != nil {
            guard id == .mouse || id == pressID else { return }
            cancelPress()
        }
        pressID = id
        press = (screen, panel?.frame.origin ?? .zero, false)
        needsDisplay = true
    }

    private func moved(_ id: PressID, to now: NSPoint) {
        guard id == pressID, var p = press, let panel else { return }
        if !p.dragging, hypot(now.x - p.start.x, now.y - p.start.y) > bounds.width * 0.3 {
            p.dragging = true
            press = p
        }
        if p.dragging {
            panel.moved(to: CGPoint(x: p.origin.x + now.x - p.start.x, y: p.origin.y + now.y - p.start.y))
        }
    }

    private func ended(_ id: PressID) {
        guard id == pressID, let p = press else { return }
        press = nil
        pressID = nil
        needsDisplay = true
        if p.dragging {
            panel?.dragEnded()
        } else {
            panel?.onTap?(id.isTouch)
        }
    }
}
