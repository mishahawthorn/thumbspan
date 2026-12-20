import AppKit
import ThumbspanCore

/// Draws one keyboard panel (a split half, or the one-handed keyboard) and turns presses on
/// it into calls on the controller.
///
/// Presses come from two places and are handled the same way from there on:
/// - fingers on the touchscreen, each one its own press, through `TouchRecognizer`;
/// - the mouse pointer (a trackpad or mouse click), one press at a time.
///
/// A press is in one of these states, held in the properties below:
/// - on a key (the controller's tracker has it; it may still become a swipe);
/// - a *candidate*: on a hidden key or a near miss, undecided between tap, key press and drag;
/// - on the suggestion strip (tap picks, moving drags, sliding down onto a letter swipes);
/// - a swipe;
/// - a drag of the panel.
final class KeyboardView: NSView, TouchTarget {
    let side: Side
    weak var controller: KeyboardController?
    private(set) var geometry: PanelGeometry?
    private(set) var keyLayer: Layer = .letters
    private var shift: ShiftState = .off

    var highlighted: Set<Int> = [] {
        didSet { if highlighted != oldValue { needsDisplay = true } }
    }

    /// How to draw for the system's display accessibility settings and Larger Labels.
    var displayOptions: DisplayOptions = .standard {
        didSet { if displayOptions != oldValue { needsDisplay = true } }
    }

    /// Suggestion strip slots (one-handed): alternative, typed word, alternative. Empty: none.
    var suggestions: [String] = [] {
        didSet { if suggestions != oldValue { needsDisplay = true } }
    }

    /// Letter presses that may still become swipes: the path so far, in view coordinates.
    private var swipePaths: [PressID: [NSPoint]] = [:]
    /// Presses that have become swipes.
    private var swiping: Set<PressID> = []
    /// The swipe trail drawn under the thumb (kept briefly after the swipe ends).
    private var trail: [NSPoint] = [] {
        didSet { needsDisplay = true }
    }
    private var trailGeneration = 0
    /// Presses on the suggestion strip: a still lift picks, moving drags.
    /// `at` is when the finger landed, for the touch rules if it slides down onto a letter.
    private var suggestionPresses: [PressID: (start: NSPoint, origin: NSPoint, index: Int, local: NSPoint, at: TimeInterval)] = [:]

    private var mouseActive = false
    /// Presses that began while a swipe was being drawn: ignored until they lift.
    private var ignored: Set<PressID> = []
    private var drags: [PressID: (start: NSPoint, origin: NSPoint)] = [:]
    /// With more than one finger dragging this panel, the one that moves it: the newest. The
    /// others only keep their own baseline fresh, so they can take over without a jump.
    private var dragDriver: PressID?
    /// Presses on a hidden key or a near miss: nothing happens until they either lift in place
    /// (type the key), slide onto a real key (normal press from there), or move away (drag).
    /// `at` is when the finger landed: the touch rules' hold and repeat times count from it.
    private var candidates: [PressID: (start: NSPoint, origin: NSPoint, key: KeyRef, local: NSPoint, at: TimeInterval)] = [:]

    init(side: Side) {
        self.side = side
        super.init(frame: .zero)
        TouchRecognizer.attach(to: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        TouchRecognizer.allowSimultaneousTouches(in: self)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func apply(geometry: PanelGeometry, layer: Layer, shift: ShiftState) {
        self.geometry = geometry
        self.keyLayer = layer
        self.shift = shift
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let g = geometry else { return }
        KeyboardRenderer.draw(g, shift: shift, highlighted: highlighted, bounds: bounds, suggestions: suggestions, trail: trail,
                              options: displayOptions)
        guard let controller, !fingerDots.isEmpty else { return }
        let now = controller.clock.now
        // In a fixed order, since it decides the color where dots overlap (a key tapped twice
        // has two, one fading): the ones lifted first at the bottom.
        let dots = fingerDots.values.sorted {
            ($0.lifted ?? .infinity, $0.at.x, $0.at.y) < ($1.lifted ?? .infinity, $1.at.x, $1.at.y)
        }
        KeyboardRenderer.drawFingers(dots.map { ($0.at, dotStrength($0.lifted, now)) }, pitch: g.pitch)
    }

    // MARK: Show Touches

    /// Where each finger is, for recordings (`showTouches`): a screen capture shows no fingers.
    /// `lifted` is when it left; the dot fades from then on.
    private(set) var fingerDots: [PressID: (at: NSPoint, lifted: TimeInterval?)] = [:]
    private static let dotFade: TimeInterval = 0.2

    private func dotStrength(_ lifted: TimeInterval?, _ now: TimeInterval) -> CGFloat {
        lifted.map { CGFloat(max(0, 1 - (now - $0) / Self.dotFade)) } ?? 1
    }

    private func showTouch(_ id: PressID, at p: NSPoint) {
        guard controller?.showsTouches == true else { return }
        fingerDots[id] = (p, nil)
        needsDisplay = true
    }

    private func fadeTouch(_ id: PressID) {
        guard let controller, fingerDots[id] != nil else { return }
        fingerDots[id]?.lifted = controller.clock.now
        fadeStep(id)
    }

    private func fadeStep(_ id: PressID) {
        needsDisplay = true
        guard let controller, let lifted = fingerDots[id]?.lifted else { return }
        if controller.clock.now - lifted >= Self.dotFade {
            fingerDots[id] = nil
        } else {
            controller.clock.schedule(after: 1.0 / 60, repeats: false) { [weak self] in self?.fadeStep(id) }
        }
    }

    // MARK: Touches

    func handleTouch(_ phase: TouchRecognizer.Phase, _ finger: TouchID, screen: NSPoint) {
        let id = PressID.touch(finger)
        // Through the window as it is now: the panel may be moving under the finger.
        guard let window else { return }
        let local = convert(window.convertPoint(fromScreen: screen), from: nil)
        switch phase {
        case .began:
            showTouch(id, at: local)
            Log.input("touch began" + (Log.positions ? " side=\(side.rawValue) at=\(fmt(local))" : ""))
            down(id: id, at: local, screen: screen)
        case .moved:
            move(id: id, at: local, screen: screen)
            // Worked out again: the panel may just have moved along with the finger.
            showTouch(id, at: convert(window.convertPoint(fromScreen: screen), from: nil))
        case .ended:
            fadeTouch(id)
            up(id: id, at: local, screen: screen)
        case .cancelled:
            fadeTouch(id)
            Log.input("touch canceled")
            cancel(id: id)
        }
    }

    // MARK: Mouse and trackpad

    override func mouseDown(with e: NSEvent) {
        let local = convert(e.locationInWindow, from: nil)
        Log.input("mouseDown subtype=\(e.subtype.rawValue) clicks=\(e.clickCount)" + (Log.positions ? " side=\(side.rawValue) at=\(fmt(local))" : ""))
        // A new press while the last one never got its mouseUp: finish that one first, or its
        // highlight, drag or key repeat would be left running.
        if mouseActive {
            Log.input("mouseDown while a press was still active; canceling it")
            cancel(id: .mouse)
        }
        mouseActive = true
        // Where the press happened, not where the pointer is by the time we handle it.
        let screen = window?.convertPoint(toScreen: e.locationInWindow) ?? NSEvent.mouseLocation
        down(id: .mouse, at: local, screen: screen)
    }

    override func mouseDragged(with e: NSEvent) {
        guard mouseActive else { return }
        // The global pointer location, not the window-relative one: the window may be moving.
        move(id: .mouse, at: convert(e.locationInWindow, from: nil), screen: NSEvent.mouseLocation)
    }

    override func mouseUp(with e: NSEvent) {
        guard mouseActive else { return }
        mouseActive = false
        up(id: .mouse, at: convert(e.locationInWindow, from: nil), screen: NSEvent.mouseLocation)
    }

    /// Forget all in-flight input. Called when the keyboard is hidden or shown, since touches
    /// that were down at that moment may never deliver their end events.
    func reset() {
        drags.removeAll()
        candidates.removeAll()
        suggestionPresses.removeAll()
        swipePaths.removeAll()
        if !swiping.isEmpty { controller?.swipeCancelled() }
        swiping.removeAll()
        ignored.removeAll()
        dragDriver = nil
        trail = []
        mouseActive = false
        highlighted = []
        fingerDots.removeAll()
    }

    // MARK: Shared handling

    private func ref(_ index: Int) -> KeyRef? {
        guard let g = geometry, g.keys.indices.contains(index) else { return nil }
        return KeyRef(side: side, layer: keyLayer, index: index, spec: g.keys[index].spec)
    }

    private func keyRef(at p: NSPoint) -> KeyRef? {
        guard let g = geometry else { return nil }
        switch g.hit(p, slop: g.pitch * PressRules.slideSlop) {
        case .key(let i), .nearKey(let i): return ref(i)
        case .drag, .outside, .suggestion: return nil
        }
    }

    /// Used only before the first layout; any sane value will do.
    private static let fallbackPitch: CGFloat = 50

    /// Movement (in points) that turns an ambiguous press into a drag.
    private var dragThreshold: CGFloat { (geometry?.pitch ?? Self.fallbackPitch) * PressRules.dragThreshold }

    /// Movement from where a letter press landed that turns it into a swipe. Short slides
    /// within about one key stay ordinary presses (slide to correct).
    private var swipeThreshold: CGFloat { (geometry?.pitch ?? Self.fallbackPitch) * PressRules.swipeThreshold }

    private func isLetter(_ i: Int) -> Bool {
        guard let g = geometry, g.keys.indices.contains(i), case .text(let t) = g.keys[i].spec.action,
              t.count == 1, let c = t.first else { return false }
        return c.isLetter
    }

    private func fadeTrail() {
        trailGeneration += 1
        let gen = trailGeneration
        controller?.clock.schedule(after: 0.25, repeats: false) { [weak self] in
            guard let self, self.trailGeneration == gen, self.swiping.isEmpty else { return }
            self.trail = []
        }
    }

    private func startDrag(_ id: PressID, start: NSPoint, origin: NSPoint) {
        drags[id] = (start, origin)
        dragDriver = id
        controller?.beginDrag(side)
    }

    /// Ends `id`'s drag if it has one. Returns whether it did.
    @discardableResult
    private func finishDrag(_ id: PressID) -> Bool {
        guard drags.removeValue(forKey: id) != nil else { return false }
        if dragDriver == id {
            // Hand over to another finger still holding the panel, from where the panel is now.
            dragDriver = drags.keys.first
            if let next = dragDriver, let origin = window?.frame.origin { drags[next]?.origin = origin }
        }
        controller?.endDrag(side)
        return true
    }

    /// A swipe has begun on `id`: every other press on this panel is out until it lifts.
    /// Otherwise it could type into the middle of the word, pick a suggestion, start a second
    /// swipe, or drag the panel out from under the path being drawn.
    private func ignoreOthers(than id: PressID) {
        for other in Set(candidates.keys).union(suggestionPresses.keys) where other != id {
            candidates[other] = nil
            suggestionPresses[other] = nil
            ignored.insert(other)
        }
        for other in Array(drags.keys) where other != id {
            finishDrag(other)
            ignored.insert(other)
        }
        // Presses already on keys carry on as ordinary presses; they just can't become swipes.
        for other in Array(swipePaths.keys) where other != id { swipePaths[other] = nil }
    }

    private func down(id: PressID, at p: NSPoint, screen: NSPoint) {
        guard let g = geometry, let controller, controller.isVisible else { return }
        // A press reusing an ID whose end we never saw (e.g. a lost mouseUp): drop the stale state.
        ignored.remove(id)
        candidates[id] = nil
        suggestionPresses[id] = nil
        swipePaths[id] = nil
        if swiping.remove(id) != nil { controller.swipeCancelled() }
        finishDrag(id)
        // While a word is being swiped, another finger mustn't type into the middle of it or
        // pull the panel out from under the swipe.
        if controller.swipeActive {
            ignored.insert(id)
            return
        }
        let origin = window?.frame.origin ?? .zero
        switch g.hit(p) {
        case .drag:
            startDrag(id, start: screen, origin: origin)
        case .suggestion(let i):
            suggestionPresses[id] = (screen, origin, i, p, controller.clock.now)
        case .key(let i):
            // Decide before touchBegan: a layer key fires on touch-down and re-lays the view out.
            let swipeable = controller.swipeEnabled && isLetter(i)
            controller.touchBegan(side: side, id: id, key: ref(i))
            // That may have committed an earlier press on the hide key.
            if swipeable, controller.isVisible { swipePaths[id] = [p] }
        case .nearKey(let i):
            if let key = ref(i) { candidates[id] = (screen, origin, key, p, controller.clock.now) }
        case .outside:
            break
        }
    }

    private func move(id: PressID, at p: NSPoint, screen: NSPoint) {
        guard let controller, !ignored.contains(id) else { return }
        if let s = suggestionPresses[id] {
            if let g = geometry, case .key(let i) = g.hit(p), isLetter(i), controller.swipeEnabled {
                // Landed a little high (in the strip) and slid down onto the letters: a swipe
                // aimed at the top row, not a drag.
                suggestionPresses[id] = nil
                controller.touchBegan(side: side, id: id, key: ref(i), landedAt: s.at)
                guard controller.isVisible else { return }
                swipePaths[id] = [s.local, p]
            } else {
                guard distance(screen, s.start) > dragThreshold else { return }
                suggestionPresses[id] = nil
                startDrag(id, start: s.start, origin: s.origin)
            }
        }
        if var path = swipePaths[id] {
            path.append(p)
            swipePaths[id] = path
            if swiping.contains(id) {
                trail = path
                return
            }
            if distance(p, path[0]) > swipeThreshold {
                swipePaths[id] = nil
                // Refused if the letter was already committed (rollover): stay an ordinary press.
                if controller.swipeStarted(side: side, id: id) {
                    ignoreOthers(than: id)
                    swipePaths[id] = path
                    swiping.insert(id)
                    trailGeneration += 1
                    trail = path
                    return
                }
            }
        }
        if let c = candidates[id] {
            if let g = geometry, case .key(let i) = g.hit(p),
               i == c.key.index || !g.keys[i].spec.action.firesOnTouchDown {
                // Slid onto a real key: from here on it's an ordinary press (slide to correct).
                // Keys that fire on touch-down are never reached by sliding.
                candidates[id] = nil
                let swipeable = controller.swipeEnabled && isLetter(i)
                controller.touchBegan(side: side, id: id, key: ref(i), landedAt: c.at)
                guard controller.isVisible else { return }
                // Still allowed to become a swipe, measured from where the press began.
                if swipeable { swipePaths[id] = [c.local, p] }
            } else if distance(screen, c.start) > dragThreshold {
                candidates[id] = nil
                startDrag(id, start: c.start, origin: c.origin)
            } else {
                return
            }
        }
        if let d = drags[id] {
            if id == dragDriver {
                controller.dragPanel(side, to: NSPoint(x: d.origin.x + screen.x - d.start.x,
                                                       y: d.origin.y + screen.y - d.start.y))
            } else {
                drags[id] = (screen, window?.frame.origin ?? d.origin)
            }
            return
        }
        controller.touchMoved(side: side, id: id, key: keyRef(at: p))
    }

    private func up(id: PressID, at p: NSPoint, screen: NSPoint) {
        guard let controller, ignored.remove(id) == nil else { return }
        if let s = suggestionPresses.removeValue(forKey: id) {
            if distance(screen, s.start) <= dragThreshold { controller.suggestionTapped(side: side, id: id, index: s.index) }
            return
        }
        if let path = swipePaths.removeValue(forKey: id), swiping.remove(id) != nil {
            controller.swipeEnded(side: side, id: id, path: path + [p])
            fadeTrail()
            return
        }
        if let c = candidates.removeValue(forKey: id) {
            // Lifted roughly where it landed: a tap on the hidden/near key. A flick that moved
            // further without any move events in between types nothing.
            if distance(screen, c.start) <= dragThreshold {
                controller.touchBegan(side: side, id: id, key: c.key, landedAt: c.at)
                controller.touchEnded(side: side, id: id, key: c.key)
            }
            return
        }
        if finishDrag(id) { return }
        controller.touchEnded(side: side, id: id, key: keyRef(at: p))
    }

    private func cancel(id: PressID) {
        if id == .mouse { mouseActive = false }
        guard let controller, ignored.remove(id) == nil else { return }
        if suggestionPresses.removeValue(forKey: id) != nil { return }
        swipePaths[id] = nil
        if swiping.remove(id) != nil {
            // The letter was already canceled when the swipe began; type nothing.
            trail = []
            controller.swipeCancelled()
            return
        }
        if candidates.removeValue(forKey: id) != nil { return }
        if finishDrag(id) { return }
        controller.touchCancelled(side: side, id: id)
    }

    private func distance(_ a: NSPoint, _ b: NSPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func fmt(_ p: NSPoint) -> String { "(\(Int(p.x)),\(Int(p.y)))" }
}
