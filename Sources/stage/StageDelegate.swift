import AppKit
import ScreenCaptureKit
import ThumbspanCore

@MainActor final class StageDelegate: NSObject, NSApplicationDelegate {
    private let options: StageOptions
    private var window: StageWindow!
    private var screen: NSScreen!
    private let keyboard = Keyboard()
    private var controls: Controls?
    private var recorder: Any?
    private var captions: NSObjectProtocol?
    private var lines: [String] = []
    private var closing = false
    /// Every scene asked for has been played (whether or not it passed).
    private var completed = false
    private var closed = false

    nonisolated init(_ options: StageOptions) {
        self.options = options
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Thumbspan's answers must arrive even if the stage isn't the active app.
        DistributedNotificationCenter.default().suspended = false
        turnOffTypingAids()
        captions = DistributedNotificationCenter.default().addObserver(
            forName: StageLink.caption, object: String(getpid()), queue: .main) { [weak self] note in
            let text = note.userInfo?[StageLink.textKey] as? String
            MainActor.assumeIsolated { self?.window?.caption = text }
        }
        guard let screen = NSScreen.screens.first(where: Self.isBuiltIn) ?? NSScreen.main else { return NSApp.terminate(nil) }
        self.screen = screen
        buildMenu()
        window = StageWindow(screen: screen)
        window.takesOnlyScriptedKeys = !options.scenes.isEmpty
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task {
            do {
                guard options.unknown.isEmpty else { throw StageError("no scene named \(options.unknown.joined(separator: ", "))") }
                try await keyboard.quitOthers()
                if options.scenes.isEmpty { try await openByHand(options.mode) } else { try await playAll() }
            } catch {
                report("FAIL \(error)")
                covering = false
                if options.results == nil { NSAlert(error: NSError(domain: "stage", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(error)"])).runModal() }
                NSApp.terminate(nil)
            }
        }
    }

    /// Above everything but the keyboard while scenes play or a recording runs, so that no
    /// notification shows or takes a touch. (Recordings leave them out anyway.) Not otherwise,
    /// and never while another app is active: permission prompts and the Finder must be usable.
    private var covering = false { didSet { updateLevels() } }

    private func updateLevels() {
        let up = covering && NSApp.isActive
        window?.level = up ? .screenSaver : .normal
        controls?.level = up ? NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1) : .floating
    }

    func applicationDidBecomeActive(_ notification: Notification) { updateLevels() }
    func applicationDidResignActive(_ notification: Notification) { updateLevels() }

    /// The text view has no switches of its own for these; saved for the stage only.
    private func turnOffTypingAids() {
        for key in ["NSAutomaticCapitalizationEnabled", "NSAutomaticPeriodSubstitutionEnabled", "ApplePressAndHoldEnabled"] {
            UserDefaults.standard.set(false, forKey: key)
        }
    }

    private static func isBuiltIn(_ s: NSScreen) -> Bool {
        let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return CGDisplayIsBuiltin(id) != 0
    }

    private func buildMenu() {
        let main = NSMenu(), item = NSMenuItem(), menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Quit Thumbspan Stage", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.submenu = menu
        main.addItem(item)
        // ⌘A only works in the text view through a menu item.
        let editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    /// Gives the user's own Thumbspan back before going. Cancels and quits again when done:
    /// `.terminateLater` would wait in a nested run loop, which deadlocks if quitting started
    /// in a main-queue task, as it does after the last scene.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if closed || Self.isLoggingOut { return .terminateNow }
        if !closing {
            closing = true
            covering = false
            Task {
                try? await stopRecording()
                await keyboard.reopenUsers()
                // Without this line scripts/stage.sh counts the run as failed.
                report(completed || options.scenes.isEmpty ? "done" : "FAIL cut short")
                closed = true
                NSApp.terminate(nil)
            }
        }
        return .terminateCancel
    }

    /// The system is asking everyone to quit: holding that up would cancel it.
    private static var isLoggingOut: Bool {
        let reason = AEKeyword(0x7768_793F)  // kAEQuitReason, 'why?'
        return NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: reason) != nil
    }

    private func report(_ line: String) {
        lines.append(line)
        guard let url = options.results else { return }
        try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
    }

    // MARK: Scripted

    private func playAll() async throws {
        if options.recordings != nil { try await checkCanRecord() }
        covering = true
        for scene in options.scenes {
            if closing { return }
            do {
                try await play(scene)
                report("PASS \(scene.name)")
            } catch {
                report("FAIL \(scene.name): \(error)")
            }
        }
        completed = !closing
        NSApp.terminate(nil)
    }

    private func play(_ scene: Scene) async throws {
        clear()
        try await keyboard.launch(StageSession(mode: scene.mode, stage: getpid(), scene: scene.name, reopen: keyboard.resume?.path))
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.textView)
        if let dir = options.recordings { try await startRecording(to: dir.appendingPathComponent("\(scene.name).mov")) }
        var problem: String?
        do {
            problem = try await keyboard.play()
            // Let the last keystrokes land, and the film end on the finished text.
            try await Task.sleep(nanoseconds: options.recordings == nil ? 400_000_000 : 1_200_000_000)
        } catch {
            problem = "\(error)"
        }
        try await stopRecording()
        if let problem { throw StageError(problem) }
        let text = window.textView.string
        guard text == scene.expected else { throw StageError("typed \"\(text)\", expected \"\(scene.expected)\"") }
    }

    private func clear() {
        window.caption = nil
        window.textView.string = ""
        window.textView.undoManager?.removeAllActions()
    }

    // MARK: By hand

    private func openByHand(_ mode: KeyboardMode) async throws {
        let controls = Controls(mode: mode)
        controls.onMode = { [weak self] mode in self?.attempt { try await $0.use(mode) } }
        controls.onRecord = { [weak self] in self?.attempt { try await $0.toggleRecording() } }
        controls.onClear = { [weak self] in self?.clear() }
        self.controls = controls
        controls.place(on: screen)
        try await use(mode)
    }

    private func use(_ mode: KeyboardMode) async throws {
        try await keyboard.launch(StageSession(mode: mode, stage: getpid(), reopen: keyboard.resume?.path))
        window.makeFirstResponder(window.textView)
    }

    /// One at a time: the controls are off until it is done.
    private func attempt(_ body: @escaping (StageDelegate) async throws -> Void) {
        guard controls?.isBusy == false else { return }
        controls?.isBusy = true
        Task {
            do { try await body(self) } catch { controls?.say("\(error)") }
            controls?.isBusy = false
        }
    }

    private func toggleRecording() async throws {
        if recorder != nil {
            let url = currentURL
            // Even if it failed, there is no recording any more.
            defer { controls?.recording = false }
            do {
                // Before the Finder comes forward.
                defer { covering = false }
                try await stopRecording()
            }
            controls?.say("Saved \(url?.lastPathComponent ?? "")")
            if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            return
        }
        try await checkCanRecord()
        clear()
        covering = true
        defer { if recorder == nil { covering = false } }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let dir = options.recordings ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
        for n in [3, 2, 1] {
            controls?.say("Recording in \(n)…")
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        try await startRecording(to: dir.appendingPathComponent("Thumbspan \(stamp.string(from: Date())).mov"))
        controls?.recording = true
        controls?.say("Recording. These controls aren't in it.")
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.textView)
    }

    // MARK: Recording

    private var currentURL: URL?

    /// Before covering the screen: anything macOS wants to ask must be seen.
    private func checkCanRecord() async throws {
        guard #available(macOS 15, *) else { throw StageError("recording needs macOS 15") }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            throw StageError("recording needs the Screen Recording permission: allow Thumbspan Stage in System Settings, Privacy & Security, then start it again")
        }
        _ = try await SCShareableContent.current
    }

    private func startRecording(to url: URL) async throws {
        guard #available(macOS 15, *) else { throw StageError("recording needs macOS 15") }
        guard let pid = keyboard.pid else { throw StageError("Thumbspan isn't running") }
        let r = Recorder(to: url)
        // Before it starts, so that quitting meanwhile still stops it.
        recorder = r
        currentURL = url
        // By hand, as if Stop had been pressed, which also says why. A scene stops it itself.
        r.onEnd = { [weak self] in
            guard let self, recorder != nil, controls != nil else { return }
            attempt { try await $0.toggleRecording() }
        }
        do {
            try await r.start(screen: screen, apps: [getpid(), pid], hidden: controls.map { [$0.windowNumber] } ?? [])
        } catch {
            recorder = nil
            currentURL = nil
            throw error
        }
    }

    private func stopRecording() async throws {
        guard #available(macOS 15, *), let r = recorder as? Recorder else { return }
        recorder = nil
        currentURL = nil
        try await r.stop()
    }
}
