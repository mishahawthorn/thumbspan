import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.hid
import ThumbspanCore

/// Live permission checks. CGPreflight*Access can keep returning the launch-time answer for the
/// life of the process; these reflect grants made while running.
enum Permissions {
    static var canType: Bool { AXIsProcessTrusted() }
    static var canListen: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private(set) var controller: KeyboardController!
    private var hotKey: HotKey?
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private static let modes: [(title: String, mode: KeyboardMode)] = [
        ("Split", .split),
        ("One-Handed, Left", .oneHanded(.left)),
        ("One-Handed, Right", .oneHanded(.right)),
    ]
    private let defaults = UserDefaults.app
    /// Set when the stage launched this copy; see AppDelegate+Session.swift.
    private let session: StageSession?
    var sessionObservers: [NSObjectProtocol] = []
    var scenePlayer: ScenePlayer?
    /// Display options a scene asked for, instead of the system's.
    var sceneLook: DisplayOptions?
    private lazy var injector = Self.injector(for: session)
    private(set) var typing: TypingPermission!
    /// Always in the menu, hidden when there is nothing to do: it can change while the menu is open.
    private lazy var typingItem = item("", #selector(grantPermission))

    init(session: StageSession? = nil) {
        self.session = session
        super.init()
    }

    private var hideOnPhysicalKeyboard: Bool { defaults.bool(forKey: DefaultsKey.hideOnPhysicalKeyboard) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Name and version only: the bundle's path would put the user name in the log.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        Log.info("Thumbspan \(version) launched")
        // This app is never active, and AppKit suspends distributed notifications for inactive
        // apps; input-source changes must still reach the text-input system here.
        DistributedNotificationCenter.default().suspended = false
        defaults.register(defaults: [
            DefaultsKey.showTab: true,
            DefaultsKey.hideOnPhysicalKeyboard: true,
            DefaultsKey.haptics: Haptics.Strength.medium.rawValue,
        ])
        // A scene looks the same whatever this Mac's display settings are.
        if session?.scene != nil { sceneLook = .standard }
        controller = KeyboardController(environment: KeyboardEnvironment(
            typist: injector, displayOptions: { [weak self] in self?.sceneLook ?? .current }))

        typing = TypingPermission { [weak self] access in self?.typingAccessChanged(access) }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Thumbspan")
        statusItem.button?.imagePosition = .imageLeading
        showTypingAccess()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        hotKey = HotKey(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey | optionKey)) { [weak self] in
            self?.controller.toggle()
        }
        if hotKey == nil { Log.info("could not register the ⌃⌥K hotkey") }

        switch typing.access {
        case .everywhere: break
        case .someApps: Log.info(Self.limitedMessage)
        case .none:
            Log.info("permission to post key events is missing; requesting it. If no prompt appears (common after a rebuild), run `tccutil reset Accessibility io.github.mishahawthorn.thumbspan` and relaunch.")
            _ = CGRequestPostEventAccess()
        }
        updateKeyMonitor()
        // A click in another app may move the caret: swipe spacing and capitals must stop
        // relying on what Thumbspan typed before. (Taps on our own panels aren't seen here.)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.controller.textContextChanged()
        }
        couldListen = Permissions.canListen
        watchPermissions()
        settingsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == "com.apple.systempreferences" { self?.typing.refresh() }
        }
        controller.show()
        if let session { startSession(session) }
    }

    private var permissionTimer: Timer?
    private var settingsObserver: NSObjectProtocol?
    private var couldListen = false
    private static let limitedMessage = "macOS lets Thumbspan type into some apps only; anywhere else its keystrokes are dropped. To type everywhere: menu → Typing Is Limited to Some Apps…"
    /// macOS shows the Input Monitoring prompt once; asking again only fills the log.
    private var askedToListen = false

    /// A key monitor set up before permission was granted usually stays dead. Until both
    /// permissions are present, check every 2 s and re-create it when one flips.
    /// After that the timer stops. A later change is picked up when the menu opens (a limit set
    /// in System Settings also on leaving it), and starts the timer again if something is missing.
    private func watchPermissions() {
        guard permissionTimer == nil, !(typing.access == .everywhere && couldListen) else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.typing.poll()
            self.recheckListening()
            if self.typing.access == .everywhere && self.couldListen {
                timer.invalidate()
                self.permissionTimer = nil
            }
        }
    }

    private func recheckListening() {
        let now = Permissions.canListen
        guard now != couldListen else { return }
        couldListen = now
        Log.info("input monitoring permission changed: \(now)")
        rearmMonitors()
    }

    private func typingAccessChanged(_ access: TypingAccess) {
        switch access {
        case .none: Log.info("typing permission changed: none")
        case .someApps: Log.info(Self.limitedMessage)
        case .everywhere: Log.info("typing permission changed: everywhere")
        }
        showTypingAccess()
        rearmMonitors()
    }

    /// A "!" beside the menu bar icon while typing doesn't fully work, and the way to fix it in
    /// the menu.
    private func showTypingAccess() {
        let problem: String?
        switch typing.access {
        case .none: (problem, typingItem.title) = ("no permission to type", "Grant Typing Permission…")
        case .someApps: (problem, typingItem.title) = ("typing is limited to some apps", "Typing Is Limited to Some Apps…")
        case .everywhere: problem = nil
        }
        injector.isLimited = typing.access == .someApps
        typingItem.isHidden = problem == nil
        statusItem.button?.title = problem == nil ? "" : "!"
        statusItem.button?.toolTip = problem.map { "Thumbspan: \($0)" }
        statusItem.button?.setAccessibilityLabel(problem.map { "Thumbspan, \($0)" } ?? "Thumbspan")
    }

    private func rearmMonitors() {
        watchPermissions()
        updateKeyMonitor()
        // What we knew about the text depended on seeing every key press.
        controller.textContextChanged()
    }

    /// Watches the physical keyboard (needs Input Monitoring; events Thumbspan posts itself
    /// carry a marker and are ignored). Any physical key may move the caret, so it always resets
    /// the swipe context; it also hides the keyboard if that setting is on.
    private func updateKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if !Permissions.canListen, !askedToListen {
            askedToListen = true
            Log.info("Input Monitoring permission missing (needed to notice the physical keyboard); requesting it")
            _ = CGRequestListenEventAccess()
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return }
            if let cg = event.cgEvent, KeyInjector.isOurs(cg) { return }
            // Our own toggle hotkey.
            if event.keyCode == UInt16(kVK_ANSI_K), event.modifierFlags.contains([.control, .option]) { return }
            self.controller.textContextChanged()
            guard self.hideOnPhysicalKeyboard, self.controller.isVisible else { return }
            Log.info("physical keyboard used; hiding")
            self.controller.hide()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        typing.refresh()
        recheckListening()
        menu.removeAllItems()
        menu.addItem(item(controller.isVisible ? "Hide Keyboard  (⌃⌥K)" : "Show Keyboard  (⌃⌥K)", #selector(toggle)))

        let layoutItem = NSMenuItem(title: "Layout", action: nil, keyEquivalent: "")
        let layouts = NSMenu()
        for (i, m) in Self.modes.enumerated() {
            let it = item(m.title, #selector(setMode(_:)))
            it.tag = i
            it.state = controller.mode == m.mode ? .on : .off
            layouts.addItem(it)
        }
        layoutItem.submenu = layouts
        menu.addItem(layoutItem)

        let sizeItem = NSMenuItem(title: "Key Size", action: nil, keyEquivalent: "")
        let sizes = NSMenu()
        for (i, size) in KeyboardController.sizes.enumerated() {
            let it = item("\(size.name) (\(String(format: "%g", size.mm)) mm)", #selector(setSize(_:)))
            it.tag = i
            it.state = abs(controller.keyPitchMM - size.mm) < 0.01 ? .on : .off
            sizes.addItem(it)
        }
        sizeItem.submenu = sizes
        menu.addItem(sizeItem)
        menu.addItem(item("Reset Positions", #selector(resetPositions)))

        // Reduce Transparency and Increase Contrast draw the panels opaque; the saved choice
        // stays ticked for later.
        controller.displayOptionsChanged()
        let display = DisplayOptions.current
        let opaque = display.overridesOpacity
        let overriddenBy = display.reduceTransparency ? "Reduce Transparency" : "Increase Contrast"
        let opacityItem = NSMenuItem(title: opaque ? "Opacity (off: \(overriddenBy))" : "Opacity", action: nil, keyEquivalent: "")
        let opacities = NSMenu()
        opacities.autoenablesItems = false
        for (i, value) in KeyboardController.opacities.enumerated() {
            let it = item("\(Int((value * 100).rounded()))%", #selector(setOpacity(_:)))
            it.tag = i
            it.state = abs(controller.opacity - value) < 0.01 ? .on : .off
            it.isEnabled = !opaque
            opacities.addItem(it)
        }
        opacityItem.submenu = opacities
        menu.addItem(opacityItem)

        let hapticsItem = NSMenuItem(title: "Haptics (Trackpad)", action: nil, keyEquivalent: "")
        let strengths = NSMenu()
        for strength in Haptics.Strength.allCases {
            let it = item(strength.title, #selector(setHaptics(_:)))
            it.tag = strength.rawValue
            it.state = controller.haptics.strength == strength ? .on : .off
            strengths.addItem(it)
        }
        hapticsItem.submenu = strengths
        menu.addItem(hapticsItem)

        // Each group lives in its own file: AppDelegate+Display/Touch.swift.
        let accessibility = NSMenu()
        for add in [addDisplayAccessibilityItems, addTouchAccessibilityItems] {
            if !accessibility.items.isEmpty { accessibility.addItem(.separator()) }
            add(accessibility)
        }
        if !accessibility.items.isEmpty {
            let accessibilityItem = NSMenuItem(title: "Accessibility", action: nil, keyEquivalent: "")
            accessibilityItem.submenu = accessibility
            menu.addItem(accessibilityItem)
        }

        menu.addItem(.separator())
        let tabItem = item("Show Floating Tab When Hidden", #selector(toggleTab))
        tabItem.state = controller.showsTab ? .on : .off
        menu.addItem(tabItem)
        let physical = item("Hide When Physical Keyboard Is Used", #selector(togglePhysicalKeyboard))
        physical.state = hideOnPhysicalKeyboard ? .on : .off
        menu.addItem(physical)
        menu.addItem(.separator())
        menu.addItem(typingItem)
        if !Permissions.canListen {
            menu.addItem(item("Grant Input Monitoring…", #selector(grantListenPermission)))
        }
        menu.addItem(item("Open Log", #selector(openLog)))
        menu.addItem(item("Quit Thumbspan", #selector(quit)))
    }

    func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        return it
    }

    @objc private func toggle() { controller.toggle() }

    @objc private func setMode(_ sender: NSMenuItem) {
        guard Self.modes.indices.contains(sender.tag) else { return }
        controller.mode = Self.modes[sender.tag].mode
    }

    @objc private func setSize(_ sender: NSMenuItem) {
        guard KeyboardController.sizes.indices.contains(sender.tag) else { return }
        controller.keyPitchMM = KeyboardController.sizes[sender.tag].mm
    }

    @objc private func resetPositions() { controller.resetPositions() }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        guard KeyboardController.opacities.indices.contains(sender.tag) else { return }
        controller.opacity = KeyboardController.opacities[sender.tag]
    }

    @objc private func setHaptics(_ sender: NSMenuItem) {
        guard let strength = Haptics.Strength(rawValue: sender.tag) else { return }
        controller.haptics.strength = strength
        // Preview, after the trackpad's own click for choosing the menu item has died away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.controller.haptics.tap() }
    }

    @objc private func toggleTab() {
        controller.showsTab.toggle()
    }

    @objc private func togglePhysicalKeyboard() {
        defaults.set(!hideOnPhysicalKeyboard, forKey: DefaultsKey.hideOnPhysicalKeyboard)
        updateKeyMonitor()
    }

    @objc private func grantPermission() {
        _ = CGRequestPostEventAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func grantListenPermission() {
        _ = CGRequestListenEventAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openLog() { NSWorkspace.shared.open(Log.url) }

    @objc private func quit() { NSApp.terminate(nil) }
}
