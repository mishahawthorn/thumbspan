import AppKit

/// Key-press clicks from the trackpad's haptic engine. The touchscreen has no actuator of its
/// own, so this is felt through the trackpad and palm rest.
///
/// Drives the actuator directly (as HapticKey does), which works without a finger on the
/// trackpad; falls back to NSHapticFeedbackManager, which generally doesn't.
final class Haptics {
    /// Waveforms come from MultitouchSupport's embedded actuation table: IDs 1-6 are short
    /// Gaussian clicks (6 has the highest amplitude, about 2.4x ID 3 on current trackpads);
    /// 15/16 are a 100 Hz low buzz. Each also scales with System Settings → Trackpad → Click
    /// (Firm is up to 1.3x). "Extra strong" plays the strongest click twice, 25 ms apart.
    enum Strength: Int, CaseIterable {
        case off = 0, light, medium, strong, extraStrong, buzz

        var title: String {
            switch self {
            case .off: return "Off"
            case .light: return "Light"
            case .medium: return "Medium"
            case .strong: return "Strong"
            case .extraStrong: return "Extra Strong (double pulse)"
            case .buzz: return "Buzz (low thud)"
            }
        }

        var actuationID: Int32 {
            switch self {
            case .off: return 0
            case .light: return 3
            case .medium: return 4
            case .strong, .extraStrong: return 6
            case .buzz: return 15
            }
        }
    }

    var strength: Strength {
        get { Strength(rawValue: UserDefaults.app.integer(forKey: DefaultsKey.haptics)) ?? .medium }
        set { UserDefaults.app.set(newValue.rawValue, forKey: DefaultsKey.haptics) }
    }

    private let deviceID: UInt64?
    private var actuator: CFTypeRef?
    private var lastFire: TimeInterval = -.infinity
    private var loggedFallback = false
    private var loggedFailures: Set<Int32> = []
    private var wakeObserver: NSObjectProtocol?
    /// After the actuator fails, don't retry it on every key press for a while.
    private var actuatorRetryAfter: TimeInterval = 0

    private let muted: Bool

    /// - Parameter muted: never plays anything, whatever the strength (scenes replayed offscreen).
    init(muted: Bool = false) {
        self.muted = muted
        let devices = MultitouchDevice.all()
        let trackpad = devices.first { $0.builtIn && $0.actuationSupported }
            ?? devices.first { $0.actuationSupported }
        deviceID = trackpad?.id
        Log.info("haptics: \(trackpad.map { "actuator on \($0.product)" } ?? "no trackpad actuator found; using NSHapticFeedbackManager")")
        // A handle from before sleep may be stale without reporting errors: reopen on next use.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.closeActuator()
            self?.actuatorRetryAfter = 0
        }
    }

    deinit {
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        closeActuator()
    }

    /// `isRepeat`: key-repeat ticks always play, so the count you feel matches the characters.
    func tap(isRepeat: Bool = false) {
        guard !muted, strength != .off else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Two thumbs landing together each get a click; only a true duplicate is dropped.
        guard isRepeat || now - lastFire >= 0.015 else { return }
        lastFire = now
        if fireActuator() {
            if strength == .extraStrong {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in _ = self?.fireActuator() }
            }
            return
        }
        if !loggedFallback {
            loggedFallback = true
            Log.info("haptics: trackpad actuator unavailable; falling back to NSHapticFeedbackManager")
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    private func fireActuator() -> Bool {
        guard let actuate = MT.actuatorActuate, let deviceID else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= actuatorRetryAfter else { return false }
        let waveform = strength.actuationID
        var status: Int32 = 0
        // If the actuator went stale (e.g. after sleep), reopen once and retry.
        for attempt in 0..<2 {
            if actuator == nil { openActuator(deviceID) }
            guard let a = actuator else {
                // Can't even open it: stop trying on every key press for a while.
                actuatorRetryAfter = now + 10
                Log.info("haptics: could not open the trackpad actuator; retrying in 10 s")
                return false
            }
            status = actuate(a, waveform, 0, 0, 2.0)
            if status == 0 { return true }
            if attempt == 0 { closeActuator() }
        }
        // The actuator opens but rejects this waveform: other strengths may still work, so no
        // backoff, just say so once per waveform.
        if loggedFailures.insert(waveform).inserted {
            Log.info("haptics: trackpad rejected waveform \(waveform) (status \(status))")
        }
        return false
    }

    private func openActuator(_ id: UInt64) {
        guard let create = MT.actuatorCreate, let open = MT.actuatorOpen,
              let a = create(id)?.takeRetainedValue() else { return }
        if open(a) == 0 { actuator = a }
    }

    private func closeActuator() {
        if let a = actuator { _ = MT.actuatorClose?(a) }
        actuator = nil
    }
}
