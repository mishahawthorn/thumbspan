import AppKit

/// One finger on the touchscreen, from the moment it lands until it lifts.
struct TouchID: Hashable {
    private let identity: NSObjectProtocol

    init(_ touch: NSTouch) { identity = touch.identity }
    /// A finger of a replayed scene.
    init(scripted number: Int) { identity = NSNumber(value: number) }

    // NSTouch objects don't persist; their identities compare with isEqual.
    static func == (a: TouchID, b: TouchID) -> Bool { a.identity.isEqual(b.identity) }
    func hash(into hasher: inout Hasher) { hasher.combine(identity.hash) }
}

/// One press on a panel: the mouse pointer, or one finger on the touchscreen.
enum PressID: Hashable {
    case mouse
    case touch(TouchID)

    var isTouch: Bool {
        if case .touch = self { return true }
        return false
    }
}

/// A view that handles touches handed to it by `TouchRouter`.
protocol TouchTarget: NSView {
    /// One finger changed. `screen` is where it is now, in screen coordinates.
    func handleTouch(_ phase: TouchRecognizer.Phase, _ finger: TouchID, screen: NSPoint)
}

extension TouchTarget {
    /// On screen, or standing in for it while a scene is replayed.
    fileprivate var isShown: Bool { (window as? KeyboardPanel)?.isShown ?? window?.isVisible ?? false }
}

/// Decides which view each finger belongs to: the visible target under the point where it
/// landed, for as long as it stays down.
///
/// On macOS 27.2.1 each finger has arrived at the recognizer of the panel it is on, but AppKit
/// doesn't promise that: one event can carry fingers in different phases, and can reach more
/// than one recognizer. So every recognizer reports every finger in every event, and this passes
/// each finger to its own view, once per change.
final class TouchRouter {
    static let shared = TouchRouter()

    struct Report {
        let phase: TouchRecognizer.Phase
        let finger: TouchID
        let screen: NSPoint
    }

    private struct Owner {
        weak var target: TouchTarget?
        var lastPhase: TouchRecognizer.Phase
        var lastTimestamp: TimeInterval
        /// The recognizers that have reported this finger.
        var sources: Set<ObjectIdentifier>
    }

    private let targets = NSHashTable<NSView>.weakObjects()
    private var owners: [TouchID: Owner] = [:]
    /// Fingers this router closed itself while they may still be down. Their later moves are
    /// dropped until they lift or land again, so a key can't fire a second time.
    private var closed: Set<TouchID> = []

    func register(_ target: TouchTarget) {
        targets.add(target)
    }

    /// Everything one recognizer saw in one event. `present` is every finger the event lists,
    /// including stationary ones; `anyTouching` is whether any of them is still down.
    func deliver(_ reports: [Report], present: Set<TouchID>, anyTouching: Bool, timestamp: TimeInterval,
                 source: ObjectIdentifier, receiver: TouchTarget) {
        for r in reports { route(r, timestamp: timestamp, source: source, receiver: receiver) }
        guard !anyTouching else { return }
        // No finger in this event is down any more. Fingers only ever reported by this
        // recognizer and missing from the event lost their end along the way. Fingers another
        // recognizer reports may well still be down, in another window.
        let stale = owners.filter { $0.value.sources == [source] && !present.contains($0.key) }
        guard !stale.isEmpty else { return }
        diag("\(stale.count) finger(s) never ended; canceling")
        for (finger, o) in stale {
            owners[finger] = nil
            closed.insert(finger)
            o.target?.handleTouch(.cancelled, finger, screen: NSEvent.mouseLocation)
        }
    }

    private func route(_ r: Report, timestamp: TimeInterval, source: ObjectIdentifier, receiver: TouchTarget) {
        let finger = r.finger
        switch r.phase {
        case .began:
            closed.remove(finger)
            if let old = owners[finger] {
                if old.lastPhase == .began, old.lastTimestamp == timestamp {
                    owners[finger]?.sources.insert(source)  // the same event through another view
                    return
                }
                // The identity came back without its end ever arriving: close the old press.
                owners[finger] = nil
                old.target?.handleTouch(.cancelled, finger, screen: r.screen)
            }
            begin(finger, at: r.screen, timestamp: timestamp, source: source, receiver: receiver, late: false)
        case .moved:
            guard var o = owners[finger], let target = o.target else {
                if closed.contains(finger) { return }
                // Its beginning went missing (or went to a view since gone): start it here.
                begin(finger, at: r.screen, timestamp: timestamp, source: source, receiver: receiver, late: true)
                return
            }
            o.sources.insert(source)
            let duplicate = o.lastPhase == .moved && o.lastTimestamp == timestamp
            o.lastPhase = .moved
            o.lastTimestamp = timestamp
            owners[finger] = o
            if !duplicate { target.handleTouch(.moved, finger, screen: r.screen) }
        case .ended, .cancelled:
            closed.remove(finger)
            guard let o = owners.removeValue(forKey: finger) else { return }
            if r.phase == .cancelled { diag("canceled by the system") }
            o.target?.handleTouch(r.phase, finger, screen: r.screen)
        }
    }

    private func begin(_ finger: TouchID, at screen: NSPoint, timestamp: TimeInterval,
                       source: ObjectIdentifier, receiver: TouchTarget, late: Bool) {
        let target = self.target(at: screen, receiver: receiver)
        diag("\(late ? "late " : "")began; on receiver \(isUnder(receiver, screen)), routed elsewhere \(target !== receiver), fingers down \(owners.count + 1)")
        owners[finger] = Owner(target: target, lastPhase: .began, lastTimestamp: timestamp, sources: [source])
        target.handleTouch(.began, finger, screen: screen)
    }

    /// The topmost of our visible views under the point; failing that, the view that received it.
    private func target(at screen: NSPoint, receiver: TouchTarget) -> TouchTarget {
        let under = targets.allObjects.compactMap { $0 as? TouchTarget }.filter { isUnder($0, screen) }
        let top = NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0)
        return under.first { $0.window?.windowNumber == top }
            ?? under.first { $0 === receiver }
            ?? under.first
            ?? receiver
    }

    private func isUnder(_ view: TouchTarget, _ screen: NSPoint) -> Bool {
        guard let window = view.window, view.isShown else { return false }
        return view.bounds.contains(view.convert(window.convertPoint(fromScreen: screen), from: nil))
    }

    // Routing details for debugging two-finger behavior, with the `logInput` switch. No
    // positions, keys or sides.
    private func diag(_ message: @autoclosure () -> String) { Log.input("touch route: " + message()) }

}

/// Passes the touchscreen's touches on to a view. It never recognizes a gesture.
///
/// Without a recognizer that allows direct touches, AppKit turns touches into mouse events: one
/// pointer for the whole screen, indistinguishable from a trackpad click. With one, each finger
/// arrives as its own `NSTouch` and the view gets no mouse events for it. Observed on macOS
/// 27.2.1. On a Mac without a touchscreen this never fires.
final class TouchRecognizer: NSGestureRecognizer {
    enum Phase { case began, moved, ended, cancelled }

    /// Attaches a recognizer to `view`, which then receives its touches through `TouchRouter`.
    /// Call `allowSimultaneousTouches(in:)` from the view's `viewDidMoveToWindow` too.
    static func attach(to view: TouchTarget) {
        view.addGestureRecognizer(TouchRecognizer())
        TouchRouter.shared.register(view)
    }

    /// A touch on one panel must not stop another panel's recognizer from taking a second finger.
    /// Without this, both halves can't be dragged at once (macOS 27.2.1). The default (`.inherit`)
    /// defers to the views above, so this goes all the way up.
    static func allowSimultaneousTouches(in view: NSView) {
        guard #available(macOS 27, *) else { return }
        var v: NSView? = view
        while let current = v {
            current.exclusiveGestureBehavior = .notExclusive
            v = current.superview
        }
    }

    private init() {
        super.init(target: nil, action: nil)
        allowedTouchTypes = [.direct]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // An event can hold fingers in different phases, and can arrive through more than one of
    // these; each call reads the whole event and the router drops what it has already seen.
    override func touchesBegan(with event: NSEvent) { forward(event) }
    override func touchesMoved(with event: NSEvent) { forward(event) }
    override func touchesEnded(with event: NSEvent) { forward(event) }
    override func touchesCancelled(with event: NSEvent) { forward(event) }

    private var reportedEventKind = false

    private func forward(_ event: NSEvent) {
        if !reportedEventKind {
            reportedEventKind = true
            Log.info("touch input: receiving touches (event type \(event.type.rawValue))")
        }
        guard let receiver = view as? TouchTarget, let window = receiver.window else { return }
        let touches = event.touches(matching: .any, in: nil).filter { $0.type == .direct }
        // Every position first, before any of them can move a window: they are relative to
        // this one.
        var reports: [TouchRouter.Report] = []
        for touch in touches {
            let phase: Phase
            if touch.phase.contains(.began) { phase = .began }
            else if touch.phase.contains(.moved) { phase = .moved }
            else if touch.phase.contains(.ended) { phase = .ended }
            else if touch.phase.contains(.cancelled) { phase = .cancelled }
            else { continue }  // stationary
            let screen = window.convertPoint(toScreen: receiver.convert(touch.location(in: receiver), to: nil))
            reports.append(.init(phase: phase, finger: TouchID(touch), screen: screen))
        }
        let anyTouching = touches.contains { !$0.phase.isDisjoint(with: .touching) }
        TouchRouter.shared.deliver(reports, present: Set(touches.map(TouchID.init)), anyTouching: anyTouching,
                                   timestamp: event.timestamp, source: ObjectIdentifier(self), receiver: receiver)
        // Back to the start once the last finger is up, so nothing lingers between presses.
        if !anyTouching { state = .failed }
    }
}
