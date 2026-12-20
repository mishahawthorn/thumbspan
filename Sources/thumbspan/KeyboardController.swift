import AppKit
import Carbon.HIToolbox
import ThumbspanCore

/// A key on a specific half and layer. The layer is captured at touch-down so a touch that
/// started before a layer switch still commits the key it was on.
struct KeyRef: Equatable {
    let side: Side
    let layer: Layer
    let index: Int
    let spec: KeySpec
}

/// A press on one of the panels.
struct TouchToken: Hashable {
    let side: Side
    let id: PressID
}

/// Owns the keyboard panels and everything they share: shift and layer state, the tracker that
/// orders presses across both halves (so rollover works between thumbs), typing, key repeat,
/// swipe decoding and the settings.
final class KeyboardController {
    /// The two largest are for people who need bigger targets. At 17 mm the split halves are
    /// 104 and 121 mm wide by 79 mm (one-handed: 126 by 62 mm), so they still sit side by side
    /// on a 14-inch screen (302 by 196 mm) with room between them.
    static let sizes: [(name: String, mm: Double)] = [
        ("Small", 8.5), ("Medium", 10), ("Large", 11.5), ("Extra Large", 14), ("Largest", 17),
    ]
    static let opacities: [Double] = [1.0, 0.85, 0.7, 0.55, 0.4]
    /// One-handed keys are this much smaller than the split keys (Key Size), so ten columns
    /// fit a thumb's reach: 10 mm split keys give a one-handed keyboard about 72 mm wide.
    static let oneHandedScale = 0.72
    private static let defaultOffsetMM = CGPoint(x: 6, y: 18)
    /// Hand-edited defaults outside these are ignored.
    private static let pitchRangeMM = 5.0...20.0
    private static let opacityRange = 0.4...1.0

    // Not private: KeyboardController+Keys.swift (modifiers, hold-to-lock) uses these.
    var state = KeyboardState()
    private var composer = SwipeComposer()
    private var decoder: SwipeDecoder?
    private var decoderLoading = false
    /// A swipe is in progress: other presses are ignored until it ends.
    private(set) var swipeActive = false
    /// The panel's layout when the swipe began: the word is decoded against it even if the
    /// layer changes before the swipe ends.
    private var swipeGeometry: PanelGeometry?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var lockObserver: NSObjectProtocol?
    private var secureInputTimer: Timer?
    /// The layout the decoder's key centers come from; live paths are mapped onto it.
    private static let decoderReference = PanelGeometry.oneHanded(.letters, .right, pitch: 100)
    let environment: KeyboardEnvironment
    var clock: InputClock { environment.clock }
    var typist: Typist { environment.typist }
    /// Touch rules (Accessibility menu) are applied from the start; see KeyboardController+Touch.swift.
    let tracker: TouchTracker<TouchToken, KeyRef> = {
        let t = TouchTracker<TouchToken, KeyRef>(firesOnDown: { $0.spec.action.firesOnTouchDown })
        t.rules = KeyboardController.storedTouchRules
        return t
    }()
    var panels: [Side: KeyboardPanel] = [:]
    var repeatTimer: InputTimer?
    var repeatToken: TouchToken?
    /// The key the repeating press was on when it started: sliding off it stops the repeat.
    var repeatKey: KeyRef?
    /// Fires when a press held under Ignore Brief Touches reaches its hold time.
    var acceptTimer: InputTimer?
    /// Locks shift or a modifier that is still held after `holdToLockInterval`.
    var holdTimer: InputTimer?
    private var pendingOffsets: [Side: CGPoint] = [:]
    /// Drags in progress per side. A count, not a flag: two fingers can hold the same panel,
    /// and the first to lift mustn't end the other's drag.
    private var dragCounts: [Side: Int] = [:]
    /// Bumped by hide(); event loops stop when it changes under them.
    private var generation = 0
    private let defaults = UserDefaults.app
    private var screenObserver: NSObjectProtocol?
    private var displayObservers: [NSObjectProtocol] = []
    /// The system's display accessibility settings and Larger Labels, as last read.
    private(set) var displayOptions: DisplayOptions
    let haptics: Haptics
    let tab = FloatingTab()

    private var now: TimeInterval { clock.now }

    init(environment: KeyboardEnvironment = KeyboardEnvironment()) {
        self.environment = environment
        displayOptions = environment.displayOptions()
        haptics = Haptics(muted: environment.offscreen)
        for side in Side.allCases {
            let panel = KeyboardPanel(side: side)
            panel.keyboardView.controller = self
            panels[side] = panel
        }
        if !environment.offscreen { observeScreen() }
        tab.onTap = { [weak self] byTouch in
            guard let self else { return }
            // Haptics only for fingers on the screen: a trackpad click already clicks.
            if byTouch { self.haptics.tap() }
            self.show()
        }
        relayout()
        applyDisplayOptions()
        if !environment.offscreen { observeDisplayOptions() }
        prepareDecoderIfNeeded()
        if !environment.offscreen { observeWorkspace() }
    }

    private func observeScreen() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.relayout()
            if self?.tab.isVisible == true { self?.tab.place() }
        }
    }

    private func observeWorkspace() {
        // Focus can move without a click (Cmd-Tab, a Space switch by gesture, an app focusing
        // itself): forget what we know about the text before the caret.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            workspaceObservers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.textContextChanged()
            })
        }
        // Sleep, lock or a user switch can swallow the release of a held key: drop every press
        // in flight so nothing (a repeating backspace above all) resumes afterward.
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspaceObservers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.cancelInput()
                self?.releaseLatches()
                self?.textContextChanged()
            })
        }
        // Locking the screen (⌃⌘Q, a hot corner) raises none of those while the display is on.
        lockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.cancelInput()
            self?.releaseLatches()
            self?.textContextChanged()
        }
    }

    /// Whole-word delete and swapping alternatives delete a known number of characters, which is
    /// only safe if every caret move is noticed. That needs Input Monitoring, and no Secure Event
    /// Input (password fields, Terminal's Secure Keyboard Entry), which hides key presses.
    private var caretTracked: Bool { environment.canListen() && !environment.secureInput() }

    /// While Secure Event Input is on, physical typing is invisible to us, so nothing we
    /// remember about the text can be trusted. Call before using the composer.
    private func distrustContextIfUnseen() {
        if environment.secureInput() { textContextChanged() }
    }

    /// Secure Event Input has no notification, and it can come and go between two of our own
    /// key presses (with unseen caret moves in between): poll for it while the keyboard is up.
    private func watchSecureInput(_ on: Bool) {
        secureInputTimer?.invalidate()
        secureInputTimer = nil
        guard on, !environment.offscreen else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.distrustContextIfUnseen()
        }
        timer.tolerance = 0.2
        secureInputTimer = timer
    }

    // MARK: Mode

    var mode: KeyboardMode {
        get { KeyboardMode(storageValue: defaults.string(forKey: DefaultsKey.mode)) }
        set {
            guard newValue != mode else { return }
            // Before the mode changes: a drag in flight is saved under the layout it belongs to.
            cancelInput()
            defaults.set(newValue.storageValue, forKey: DefaultsKey.mode)
            composer.resetContext()
            updateSuggestions()
            relayout()
            if isVisible {
                for (side, panel) in panels {
                    setShown(newValue.sides.contains(side), panel)
                }
            }
            prepareDecoderIfNeeded()
            Log.info("layout: \(newValue.storageValue)")
        }
    }

    private var isOneHanded: Bool {
        if case .oneHanded = mode { return true }
        return false
    }

    /// Drop every press in flight (mode change, hide).
    private func cancelInput() {
        swipeActive = false
        swipeGeometry = nil
        stopRepeat()
        // Timers that would act on presses that no longer exist: lock a held shift, accept a
        // press waiting for Ignore Brief Touches.
        holdTimer?.invalidate()
        holdTimer = nil
        acceptTimer?.invalidate()
        acceptTimer = nil
        tracker.cancelAll()
        dragCounts.removeAll()
        // A drag cut short still moved the panel: remember where it got to.
        for (side, o) in pendingOffsets { defaults.set([Double(o.x), Double(o.y)], forKey: offsetKey(side)) }
        pendingOffsets.removeAll()
        for panel in panels.values { panel.keyboardView.reset() }
    }

    var showsTab: Bool {
        get { defaults.bool(forKey: DefaultsKey.showTab) }
        set {
            defaults.set(newValue, forKey: DefaultsKey.showTab)
            if newValue && !isVisible && !environment.offscreen {
                tab.place()
                tab.orderFrontRegardless()
            } else if !newValue {
                tab.orderOut(nil)
            }
        }
    }

    /// Draws a dot under each finger, for recordings. A hidden default, off unless set.
    var showsTouches: Bool { defaults.bool(forKey: DefaultsKey.showTouches) }

    var layer: Layer { state.layer }

    func currentGeometry(_ side: Side) -> PanelGeometry? { panels[side]?.keyboardView.geometry }

    // MARK: Visibility

    var isVisible: Bool { panels.values.contains { $0.isShown } }

    private func setShown(_ shown: Bool, _ panel: KeyboardPanel) {
        if environment.offscreen {
            panel.shownOffscreen = shown
        } else if shown {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    func show() {
        tab.orderOut(nil)
        dragCounts.removeAll()
        swipeActive = false
        for panel in panels.values { panel.keyboardView.reset() }
        composer.resetContext()
        updateSuggestions()
        relayout()
        for (side, panel) in panels {
            setShown(mode.sides.contains(side), panel)
        }
        watchSecureInput(true)
        Log.info("keyboard shown")
    }

    func hide() {
        generation += 1
        cancelInput()
        state.reset()
        composer.resetContext()
        updateSuggestions()
        for panel in panels.values { setShown(false, panel) }
        watchSecureInput(false)
        relayout()
        if showsTab && !environment.offscreen {
            tab.place()
            tab.orderFrontRegardless()
        }
        Log.info("keyboard hidden")
    }

    func toggle() { isVisible ? hide() : show() }

    /// Sleep, screen lock, user switch: turn off modifiers and caps lock, since a forgotten locked
    /// ⌘ would turn typing into shortcuts. The layer is kept.
    private func releaseLatches() {
        state.releaseLatches()
        relayout()
        updateSuggestions()
    }

    // MARK: Settings

    var keyPitchMM: Double {
        get {
            let v = defaults.double(forKey: DefaultsKey.keyPitchMM)
            return Self.pitchRangeMM.contains(v) ? v : 10
        }
        set {
            defaults.set(newValue, forKey: DefaultsKey.keyPitchMM)
            relayout()
        }
    }

    var opacity: Double {
        get {
            let v = defaults.double(forKey: DefaultsKey.opacity)
            return Self.opacityRange.contains(v) ? v : 1
        }
        set {
            defaults.set(newValue, forKey: DefaultsKey.opacity)
            applyOpacity()
        }
    }

    /// Reduce Transparency and Increase Contrast override the Opacity setting without forgetting
    /// it: contrast measured against the key fills means nothing if the window is see-through.
    private func applyOpacity() {
        let alpha = displayOptions.overridesOpacity ? 1 : CGFloat(opacity)
        for panel in panels.values { panel.alphaValue = alpha }
    }

    // MARK: Display accessibility

    private func observeDisplayOptions() {
        displayObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.displayOptionsChanged() })
        displayObservers.append(NotificationCenter.default.addObserver(
            forName: .thumbspanDisplayOptionsChanged, object: nil, queue: .main
        ) { [weak self] _ in self?.displayOptionsChanged() })
        if displayOptions != .standard { Log.info("display options: \(displayOptions.summary)") }
    }

    /// Also called when the menu opens, in case a change notification was missed.
    func displayOptionsChanged() {
        let new = environment.displayOptions()
        guard new != displayOptions else { return }
        displayOptions = new
        Log.info("display options: \(new.summary)")
        applyDisplayOptions()
    }

    private func applyDisplayOptions() {
        for panel in panels.values {
            panel.keyboardView.displayOptions = displayOptions
            panel.animationBehavior = displayOptions.reduceMotion ? .none : .default
        }
        tab.displayOptions = displayOptions
        applyOpacity()
        updateModifierBadges()
    }

    func resetPositions() {
        for side in Side.allCases {
            defaults.removeObject(forKey: DefaultsKey.offset(side, oneHanded: false))
            defaults.removeObject(forKey: DefaultsKey.offset(side, oneHanded: true))
        }
        tab.resetPosition()
        relayout()
    }

    // MARK: Layout

    private var screen: KeyboardScreen? { environment.screen() }
    private var ppm: CGFloat { screen?.pointsPerMM ?? 5 }

    private func geometry(_ side: Side) -> PanelGeometry {
        if case .oneHanded(let s) = mode, s == side {
            return .oneHanded(state.layer, side, pitch: (CGFloat(keyPitchMM * Self.oneHandedScale) * ppm).rounded())
        }
        return .split(state.layer, side, pitch: (CGFloat(keyPitchMM) * ppm).rounded())
    }

    func relayout() {
        for (side, panel) in panels {
            let g = geometry(side)
            panel.keyboardView.apply(geometry: g, layer: state.layer, shift: state.shift)
            // Don't yank a half back to its saved spot while it's being dragged.
            if dragCounts[side, default: 0] == 0 {
                panel.setFrame(frame(side, size: g.size), display: true)
            }
        }
        refreshHighlights()
    }

    private func offsetKey(_ side: Side) -> String { DefaultsKey.offset(side, oneHanded: isOneHanded) }

    /// Offset in mm of the panel's outer-bottom corner from the screen's matching corner.
    private func offset(_ side: Side) -> CGPoint {
        defaults.point(forKey: offsetKey(side)) ?? Self.defaultOffsetMM
    }

    /// Keeps a panel on the screen (and out from under the camera housing). A panel larger
    /// than the screen is pinned to the bottom-left rather than pushed off it.
    private func clamp(_ origin: CGPoint, size: CGSize, in s: CGRect) -> CGPoint {
        CGPoint(x: max(min(origin.x, s.maxX - size.width), s.minX),
                y: max(min(origin.y, s.maxY - size.height), s.minY))
    }

    private func frame(_ side: Side, size: CGSize) -> NSRect {
        guard let s = screen?.usableFrame else { return NSRect(origin: .zero, size: size) }
        let o = offset(side)
        let x = side == .left ? s.minX + o.x * ppm : s.maxX - o.x * ppm - size.width
        let y = s.minY + o.y * ppm
        return NSRect(origin: clamp(CGPoint(x: x, y: y), size: size, in: s), size: size)
    }

    // MARK: Dragging (by the background)

    func beginDrag(_ side: Side) {
        dragCounts[side, default: 0] += 1
    }

    func dragPanel(_ side: Side, to origin: NSPoint) {
        guard let panel = panels[side], let s = screen?.usableFrame else { return }
        let size = panel.frame.size
        let o = clamp(origin, size: size, in: s)
        panel.setFrameOrigin(o)
        let dx = side == .left ? o.x - s.minX : s.maxX - o.x - size.width
        pendingOffsets[side] = CGPoint(x: dx / ppm, y: (o.y - s.minY) / ppm)
    }

    func endDrag(_ side: Side) {
        let remaining = max(0, dragCounts[side, default: 0] - 1)
        dragCounts[side] = remaining == 0 ? nil : remaining
        guard remaining == 0 else { return }
        if let o = pendingOffsets.removeValue(forKey: side) {
            defaults.set([Double(o.x), Double(o.y)], forKey: offsetKey(side))
        }
        // Pick up any size/screen change that was skipped while dragging.
        relayout()
    }

    // MARK: Touch routing (from both halves)

    // touchBegan/Moved/Ended/Cancelled, the touch rules and key repeat live in
    // KeyboardController+Touch.swift. These give that file the private parts it needs.
    var inputGeneration: Int { generation }
    func performKey(_ action: KeyAction, repeating: Bool = false) { perform(action, repeating: repeating) }
    func updateHighlights() { refreshHighlights() }

    /// - Parameter repeating: a key-repeat tick: replays the held key's first keystroke, so
    ///   ⇧→ keeps selecting and ⌥⌫ keeps deleting words.
    private func perform(_ action: KeyAction, repeating: Bool = false) {
        distrustContextIfUnseen()
        let before = (state.layer, state.shift)
        let time = now
        let outputs = repeating ? state.applyRepeat(action, at: time) : state.apply(action, at: time)
        for output in outputs {
            switch output {
            case .insert(let s):
                // After a swiped word, a tapped letter starts a new word: space first.
                let prefix = composer.willType(s)
                typist.type(prefix + s)
                composer.typed(s)
            case .delete:
                // Right after a swipe, backspace removes the whole word.
                for _ in 0..<composer.backspace(wholeWord: caretTracked) { typist.press(.delete) }
            case .enter:
                composer.enter()
                typist.press(.returnKey)
            case .hide:
                hide()
            case .keystroke(let stroke):
                postKeystroke(stroke)
            }
        }
        if before != (state.layer, state.shift) { relayout() } else { refreshHighlights() }
        if !repeating { armHoldToLock(action) }
        updateSuggestions()
    }

    /// Held keys, plus latched ⌃ ⌥ ⌘ keys, are drawn pressed.
    func refreshHighlights() {
        let held = tracker.heldKeys
        for (side, panel) in panels {
            var keys = Set(held.filter { $0.side == side && $0.layer == state.layer }.map(\.index))
            if let g = panel.keyboardView.geometry { keys.formUnion(latchedModifierKeys(in: g)) }
            panel.keyboardView.highlighted = keys
        }
        updateModifierBadges()
    }

    // MARK: Swipe typing (one-handed)

    /// Swipes are recognized on the one-handed letters layer once the word list is loaded.
    /// Not while ⌃ ⌥ ⌘ are latched: then a letter is a shortcut, even if the tap slides.
    var swipeEnabled: Bool { isOneHanded && state.layer == .letters && decoder != nil && state.latchedModifiers.isEmpty }

    /// Everything this layout needs has loaded.
    var isReady: Bool { !isOneHanded || decoder != nil }

    /// Builds the decoder in the background the first time one-handed mode is used.
    private func prepareDecoderIfNeeded() {
        guard isOneHanded, decoder == nil, !decoderLoading else { return }
        decoderLoading = true
        // Key centers in key-pitch units from a reference layout; live paths are mapped onto it.
        let ref = Self.decoderReference
        let centers = ref.letterCenters(unit: ref.pitch)
        if environment.offscreen {
            // A replay can't wait for another thread: its clock only moves when told to.
            decoder = Self.loadWordList().map { SwipeDecoder(lexicon: Lexicon(parsing: $0), keyCenters: centers, pitch: 1) }
            decoderLoading = false
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let start = ProcessInfo.processInfo.systemUptime
            guard let text = Self.loadWordList() else {
                DispatchQueue.main.async {
                    Log.info("swipe typing unavailable: words.txt not found in the app bundle")
                    self?.decoderLoading = false
                }
                return
            }
            let lexicon = Lexicon(parsing: text)
            let decoder = SwipeDecoder(lexicon: lexicon, keyCenters: centers, pitch: 1)
            let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            DispatchQueue.main.async {
                guard let self else { return }
                self.decoder = decoder
                Log.info("swipe decoder ready (\(lexicon.entries.count) words, \(ms) ms)")
            }
        }
    }

    private static func loadWordList() -> String? {
        if let url = Bundle.main.url(forResource: "words", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        #if DEBUG
        // `swift run` from the repo: no app bundle. Debug builds only, so that release
        // binaries don't carry the path of the machine they were built on.
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/words.txt").standardizedFileURL
        return try? String(contentsOf: dev, encoding: .utf8)
        #else
        return nil
        #endif
    }

    /// A press on a letter wants to become a swipe: the letter it started on must not be typed.
    /// Refused (false) if that letter was already committed by a rollover from another press.
    func swipeStarted(side: Side, id: PressID) -> Bool {
        guard tracker.isPending(TouchToken(side: side, id: id)) else { return false }
        // Captured first: what follows can still fire a press that was already due, a layer key
        // included, and the path so far was drawn on this layout.
        let g = currentGeometry(side)
        touchCancelled(side: side, id: id)
        // A held hide press that was already due may just have hidden the keyboard.
        guard isVisible else { return false }
        // Holding shift while swiping isn't "nothing else pressed": no lock by holding.
        cancelHoldToLock()
        // A press still waiting for Ignore Brief Touches (backspace, shift, 123) mustn't fire in
        // the middle of the word.
        cancelWaitingPresses()
        swipeActive = true
        swipeGeometry = g
        return true
    }

    func swipeCancelled() {
        swipeActive = false
        swipeGeometry = nil
    }

    /// A swipe ended. `path` is in the panel's own (flipped) coordinates.
    func swipeEnded(side: Side, id: PressID, path: [CGPoint]) {
        swipeActive = false
        let started = swipeGeometry
        swipeGeometry = nil
        distrustContextIfUnseen()
        guard isVisible, let g = started ?? currentGeometry(side), let decoder else { return }
        guard let mapped = g.mapPath(path, onto: Self.decoderReference) else { return }
        let start = now
        let words = decoder.decode(mapped, limit: 3).map(\.word)
        // Counts and timing only, never the words.
        Log.input("swipe: \(path.count) points, \(words.count) candidates, \(Int((now - start) * 1000)) ms")
        guard let text = composer.swiped(words, shift: state.shift) else { return }
        typist.type(text)
        let before = state.shift
        state.consumeShiftOnce()
        if before != state.shift { relayout() }
        if id.isTouch { haptics.tap() }
        updateSuggestions()
    }

    /// Strip slots, left to right: an alternative, the word that was typed, another alternative.
    private var suggestionSlots: [String] {
        // Latched modifiers are shown in the strip instead (ModifierBadgeView).
        guard caretTracked, state.latchedModifiers.isEmpty, let s = composer.lastSwipe else { return [] }
        return [s.alternatives.first ?? "", s.word, s.alternatives.dropFirst().first ?? ""]
    }

    func updateSuggestions() {
        let slots = suggestionSlots
        for panel in panels.values { panel.keyboardView.suggestions = slots }
    }

    func suggestionTapped(side: Side, id: PressID, index: Int) {
        distrustContextIfUnseen()
        let slots = suggestionSlots
        guard isVisible, index != 1, slots.indices.contains(index), !slots[index].isEmpty,
              let change = composer.choose(slots[index]) else { return }
        cancelHoldToLock()
        for _ in 0..<change.delete { typist.press(.delete) }
        typist.type(change.insert)
        if id.isTouch { haptics.tap() }
        Log.input("suggestion picked")
        updateSuggestions()
    }

    /// Something outside Thumbspan may have moved the caret (a click elsewhere): forget what
    /// we know about the text before it.
    func textContextChanged() {
        guard composer.recent != nil || composer.lastSwipe != nil else { return }
        composer.resetContext()
        updateSuggestions()
    }
}
