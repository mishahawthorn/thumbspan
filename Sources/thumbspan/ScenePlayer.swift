import AppKit
import ThumbspanCore

/// Plays a scene's fingers into the keyboard. They enter at `TouchRouter`, right after the point
/// where AppKit hands a real finger to `TouchRecognizer`, so everything from there on is the
/// code real touches use. What it can't show is whether macOS delivers touches at all.
final class ScenePlayer {
    private let scene: Scene
    private let controller: KeyboardController
    private var planner = ScenePlanner()
    private var step = 0
    /// Times it has waited, 0.05 s each, for the layout to be ready.
    private var waits = 0
    private var down: [Side: Set<TouchID>] = [:]
    private var timers: [InputTimer] = []
    private var done: ((SceneError?) -> Void)?
    /// Stands in for each panel's recognizer.
    private let sources: [Side: NSObject] = [.left: NSObject(), .right: NSObject()]

    /// Checked before every finger event: a reason to stop, or nil to go on.
    var mustStop: () -> String? = { nil }
    /// Shows a caption, or takes it away. The desktop isn't the keyboard's to draw on.
    var onCaption: (String?) -> Void = { _ in }
    /// Makes the keyboard's environment report these display options.
    var onLook: (DisplayOptions) -> Void = { _ in }

    private var clock: InputClock { controller.clock }

    init(_ scene: Scene, controller: KeyboardController) {
        self.scene = scene
        self.controller = controller
    }

    /// Runs every step, then calls `done`, with an error if a step couldn't be played.
    func start(done: @escaping (SceneError?) -> Void) {
        self.done = done
        next()
    }

    func stop(_ reason: String) { finish(SceneError(reason)) }

    private func next() {
        guard done != nil else { return }
        guard step < scene.steps.count else { return finish(nil) }
        // Changing to the one-handed layout may have to load the word list first.
        guard controller.isReady else {
            waits += 1
            guard waits < 200 else { return finish(SceneError("the word list didn't load")) }
            timers = [clock.schedule(after: 0.05, repeats: false) { [weak self] in self?.next() }]
            return
        }
        let current = scene.steps[step]
        step += 1
        switch current {
        case .set(let setting): apply(setting)
        case .caption(let text): onCaption(text)
        case .suggestion(let i):
            // Tapping an empty cell does nothing, which later typing could hide.
            let shown = controller.panels.values.first { $0.isShown }?.keyboardView.suggestions ?? []
            guard shown.indices.contains(i), !shown[i].isEmpty else {
                return finish(SceneError("no suggestion to tap (live, they need Input Monitoring)"))
            }
        default: break
        }
        var geometries: [Side: PanelGeometry] = [:]
        var frames: [Side: NSRect] = [:]
        for (side, panel) in controller.panels where panel.isShown {
            geometries[side] = controller.currentGeometry(side)
            frames[side] = panel.frame
        }
        let plan: ScenePlan
        do {
            plan = try planner.plan(current, panels: geometries)
        } catch {
            return finish(error as? SceneError ?? SceneError("\(error)"))
        }
        timers = plan.events.map { e in
            clock.schedule(after: e.time, repeats: false) { [weak self] in
                guard let self, self.done != nil, let frame = frames[e.side] else { return }
                if let reason = self.mustStop() { return self.stop(reason) }
                self.send(e, frame)
            }
        }
        timers.append(clock.schedule(after: plan.duration, repeats: false) { [weak self] in self?.next() })
    }

    private func apply(_ setting: Scene.Setting) {
        switch setting {
        case .layout(let mode): controller.mode = mode
        case .keySize(let mm): controller.keyPitchMM = mm
        case .opacity(let value): controller.opacity = value
        case .look(let highContrast, let largerLabels):
            onLook(DisplayOptions(increaseContrast: highContrast, largerLabels: largerLabels))
            controller.displayOptionsChanged()
        }
    }

    private func send(_ e: FingerEvent, _ frame: NSRect) {
        let phase: TouchRecognizer.Phase
        switch e.phase {
        case .began: phase = .began
        case .moved: phase = .moved
        case .ended: phase = .ended
        }
        deliver(phase, TouchID(scripted: e.finger), e.side, at: NSPoint(x: frame.minX + e.point.x, y: frame.maxY - e.point.y))
    }

    private func deliver(_ phase: TouchRecognizer.Phase, _ finger: TouchID, _ side: Side, at screen: NSPoint) {
        guard let view = controller.panels[side]?.keyboardView, let source = sources[side] else { return }
        let present = down[side, default: []].union([finger])
        switch phase {
        case .began: down[side, default: []].insert(finger)
        case .moved: break
        case .ended, .cancelled: down[side]?.remove(finger)
        }
        TouchRouter.shared.deliver([.init(phase: phase, finger: finger, screen: screen)], present: present,
                                   anyTouching: !(down[side] ?? []).isEmpty, timestamp: clock.now,
                                   source: ObjectIdentifier(source), receiver: view)
    }

    private func finish(_ error: SceneError?) {
        guard let done else { return }
        self.done = nil
        timers.forEach { $0.invalidate() }
        timers = []
        // Stopped with fingers down: a canceled press types nothing.
        for (side, fingers) in down { for f in fingers { deliver(.cancelled, f, side, at: .zero) } }
        done(error)
    }
}
