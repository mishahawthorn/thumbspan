import AppKit
import ApplicationServices
import ThumbspanCore

/// Keeps track of where Thumbspan may type. No single call tells (see `TypingAccess`), so on
/// macOS 27.3 a short-lived copy of this program is started to get a fresh answer. That happens
/// when something suggests the answer changed, not on a timer.
final class TypingPermission {
    private(set) var access: TypingAccess
    private let system: TypingQuestions
    private let onChange: (TypingAccess) -> Void
    private var isAsking = false
    /// Something changed while a question was out: its answer may be out of date.
    private var askAgain = false
    private var failures = 0

    init(_ system: TypingQuestions = .live, onChange: @escaping (TypingAccess) -> Void) {
        self.system = system
        self.onChange = onChange
        access = TypingAccess(trusted: system.isTrusted(), unrestricted: system.atLaunch, canBeLimited: system.canBeLimited)
    }

    /// Cheap enough for a timer: only notices the permission coming or going.
    func poll() {
        if !isAsking, system.isTrusted() != (access != .none) { refresh() }
    }

    /// Finds out for certain. On 27.3 the answer arrives a moment later, through `onChange`.
    func refresh() {
        guard system.isTrusted(), system.canBeLimited else { return settle(unrestricted: nil) }
        guard !isAsking else { askAgain = true; return }
        isAsking = true
        system.ask { [weak self] in self?.answered($0) }
    }

    private func answered(_ answer: Bool?) {
        isAsking = false
        failures = answer == nil ? failures + 1 : 0
        if askAgain || (answer == nil && failures < 3) {
            askAgain = false
            return refresh()
        }
        failures = 0
        // Still no answer: what was known stands. A new permission counts as a full one.
        settle(unrestricted: answer ?? (access == .someApps ? false : nil))
    }

    private func settle(unrestricted: Bool?) {
        let now = TypingAccess(trusted: system.isTrusted(), unrestricted: unrestricted, canBeLimited: system.canBeLimited)
        guard now != access else { return }
        access = now
        onChange(now)
    }
}

/// What `TypingPermission` asks of macOS.
struct TypingQuestions {
    /// Whether this macOS can limit typing to chosen apps.
    var canBeLimited: Bool
    /// The unrestricted answer, which is only fresh when the process starts.
    var atLaunch: Bool
    var isTrusted: () -> Bool
    /// Answers on the main queue, later; nil if there was no finding out.
    var ask: (@escaping (Bool?) -> Void) -> Void

    static var live: TypingQuestions {
        let canBeLimited = if #available(macOS 27.3, *) { true } else { false }
        return TypingQuestions(canBeLimited: canBeLimited, atLaunch: CGPreflightPostEventAccess(),
                               isTrusted: { AXIsProcessTrusted() }, ask: askCopy)
    }

    static let argument = "--check-typing"

    /// What the copy does, first thing in main.swift: no windows, no events, just an exit code.
    static func answerAndExit() -> Never { exit(CGPreflightPostEventAccess() ? 0 : 1) }

    /// Starts the copy. (An ad-hoc signed app rebuilt while it runs gets a wrong no: the copy
    /// is then the new build, which has no permission yet.)
    private static func askCopy(_ done: @escaping (Bool?) -> Void) {
        func finish(_ answer: Bool?) {
            DispatchQueue.main.async {
                if answer == nil { Log.info("could not check whether typing is limited to some apps") }
                done(answer)
            }
        }
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [argument]
        process.terminationHandler = { p in
            // Killed or crashed is no answer.
            finish(p.terminationReason == .exit && p.terminationStatus <= 1 ? p.terminationStatus == 0 : nil)
        }
        do { try process.run() } catch { return finish(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if process.isRunning { process.terminate() } }
    }
}
