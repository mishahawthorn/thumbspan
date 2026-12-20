import AppKit
import ThumbspanCore

/// Running on the stage (scripts/stage.sh): recordings with real thumbs, or a scripted scene
/// typed into the stage's own text view.
extension AppDelegate {
    /// Settings for a session: fixed where a recording should look the same every time.
    static func sessionSettings(_ session: StageSession) -> MemoryDefaults {
        var values: [String: Any] = [
            DefaultsKey.mode: session.mode,
            DefaultsKey.showTouches: true,
            DefaultsKey.showTab: false,
            DefaultsKey.hideOnPhysicalKeyboard: false,
        ]
        // How it feels is personal and doesn't show.
        values[DefaultsKey.haptics] = UserDefaults.standard.object(forKey: DefaultsKey.haptics)
        return MemoryDefaults(values)
    }

    /// A scene's keystrokes go to the stage's process and nowhere else, whatever has focus.
    static func injector(for session: StageSession?) -> KeyInjector {
        KeyInjector(only: session.flatMap { $0.scene == nil ? nil : $0.stage })
    }

    func startSession(_ session: StageSession) {
        sessionObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier == session.stage else { return }
            // The stage closes this copy before it quits, so it must have crashed or been killed.
            guard let reopen = session.reopen else { return NSApp.terminate(nil) }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.createsNewApplicationInstance = true  // this copy has the same bundle id
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: reopen), configuration: config) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        })
        guard NSRunningApplication(processIdentifier: session.stage) != nil else { return NSApp.terminate(nil) }
        sessionObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: StageLink.play, object: String(session.stage), queue: .main) { [weak self] _ in self?.play(session) })
        announceReady(session, tries: 50)
    }

    /// Once the word list is loaded: a swipe before that would be an ordinary press.
    private func announceReady(_ session: StageSession, tries: Int) {
        guard controller.isReady || tries == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.announceReady(session, tries: tries - 1) }
            return
        }
        post(StageLink.ready, session)
    }

    private func play(_ session: StageSession) {
        guard scenePlayer == nil else { return }
        guard let scene = Scene.all.first(where: { $0.name == session.scene }) else {
            return post(StageLink.finished, session, problem: "no such scene")
        }
        guard typing.access == .everywhere else {
            return post(StageLink.finished, session, problem: typing.access == .none
                ? "Thumbspan lacks the Accessibility permission" : "Thumbspan may only type into some apps")
        }
        let player = ScenePlayer(scene, controller: controller)
        player.mustStop = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == session.stage ? nil : "the stage lost focus (if macOS asked something, answer it and try again)"
        }
        player.onCaption = { [weak self] in self?.post(StageLink.caption, session, [StageLink.textKey: $0]) }
        player.onLook = { [weak self] in self?.sceneLook = $0 }
        scenePlayer = player
        player.start { [weak self] error in self?.post(StageLink.finished, session, problem: error?.description) }
    }

    private func post(_ name: Notification.Name, _ session: StageSession, problem: String? = nil) {
        post(name, session, [StageLink.problemKey: problem])
    }

    private func post(_ name: Notification.Name, _ session: StageSession, _ info: [String: String?]) {
        DistributedNotificationCenter.default().postNotificationName(
            name, object: String(session.stage), userInfo: info.compactMapValues { $0 }, deliverImmediately: true)
    }
}
