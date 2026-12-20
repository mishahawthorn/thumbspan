import AppKit
import ThumbspanCore

/// The copy of Thumbspan the stage runs: the one beside it in the same folder.
@MainActor final class Keyboard {
    private static let bundleID = "io.github.mishahawthorn.thumbspan"
    private var running: NSRunningApplication?
    /// The user's own copy, quit while the stage is up and reopened after. Saved, so that the
    /// next stage can still do it if this one crashes (the running session copy tries first).
    private(set) var resume: URL? = UserDefaults.standard.string(forKey: "reopen").map { URL(fileURLWithPath: $0) } {
        didSet { UserDefaults.standard.set(resume?.path, forKey: "reopen") }
    }

    var pid: pid_t? { running.flatMap { $0.isTerminated ? nil : $0.processIdentifier } }

    private static var bundle: URL { Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Thumbspan.app") }

    /// Two copies would both put a keyboard on screen and fight over the hotkey.
    func quitOthers() async throws {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID) {
            if app.bundleURL?.standardizedFileURL != Self.bundle.standardizedFileURL { resume = app.bundleURL }
            try await quit(app)
        }
    }

    func launch(_ session: StageSession) async throws {
        await close()
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = [StageSession.argument, session.encoded]
        config.activates = false
        config.createsNewApplicationInstance = true
        config.addsToRecentItems = false
        let ready = Answer(StageLink.ready, within: 15)
        running = try await NSWorkspace.shared.openApplication(at: Self.bundle, configuration: config)
        _ = try await ready.value()
    }

    /// Plays the session's scene. Returns why it stopped early, if it did.
    func play() async throws -> String? {
        let finished = Answer(StageLink.finished, within: 60)
        DistributedNotificationCenter.default().postNotificationName(
            StageLink.play, object: String(getpid()), userInfo: nil, deliverImmediately: true)
        return try await finished.value()
    }

    func close() async {
        if let running { try? await quit(running) }
        running = nil
    }

    /// Last thing before the stage quits.
    func reopenUsers() async {
        await close()
        guard let resume else { return }
        self.resume = nil
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: resume, configuration: config)
    }

    private func quit(_ app: NSRunningApplication) async throws {
        app.terminate()
        for _ in 0..<50 {
            if app.isTerminated { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw StageError("a running Thumbspan wouldn't quit")
    }
}

/// One notification meant for this stage, listened for from the moment this is created (so that
/// a quick answer can't be missed). Everything happens on the main queue.
@MainActor private final class Answer {
    private var observer: NSObjectProtocol?
    private var result: Result<String?, Error>?
    private var waiting: CheckedContinuation<String?, Error>?

    init(_ name: Notification.Name, within seconds: Double) {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: name, object: String(getpid()), queue: .main) { [weak self] note in
            let problem = note.userInfo?[StageLink.problemKey] as? String
            MainActor.assumeIsolated { self?.finish(.success(problem)) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [self] in
            MainActor.assumeIsolated { finish(.failure(StageError("Thumbspan didn't answer"))) }
        }
    }

    /// The problem it reports, if any.
    func value() async throws -> String? {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { waiting = $0 }
    }

    private func finish(_ r: Result<String?, Error>) {
        guard result == nil else { return }
        result = r
        observer.map(DistributedNotificationCenter.default().removeObserver)
        waiting?.resume(with: r)
        waiting = nil
    }
}
