import AppKit
import ScreenCaptureKit

struct StageError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Records the stage and the keyboard, and nothing else: the capture is limited to the two apps'
/// windows, so the menu bar, notifications and other apps can't appear in it.
@available(macOS 15, *)
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private let url: URL
    /// Both kept until the file is complete: stopping finishes it in the background.
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var stopping = false
    /// The recording ended by itself.
    var onEnd: (@MainActor () -> Void)?
    private var finished: CheckedContinuation<Void, Error>?
    private var outcome: Result<Void, Error>?

    init(to url: URL) { self.url = url }

    /// - Parameters:
    ///   - hidden: window numbers to leave out (the stage's own controls).
    @MainActor func start(screen: NSScreen, apps: [pid_t], hidden: [Int]) async throws {
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        // A keyboard that has only just opened can take a moment to be listed.
        for _ in 0..<20 where !apps.allSatisfy({ pid in content.applications.contains { $0.processID == pid } }) {
            try await Task.sleep(nanoseconds: 100_000_000)
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw StageError("the screen can't be captured") }
        let shown = content.applications.filter { apps.contains($0.processID) }
        guard shown.count == apps.count else { throw StageError("the keyboard isn't on screen") }
        let filter = SCContentFilter(display: display, including: shown,
                                     exceptingWindows: content.windows.filter { hidden.contains(Int($0.windowID)) })
        let config = SCStreamConfiguration()
        let height = min(StageWindow.recordedHeight, screen.frame.height)
        config.sourceRect = CGRect(x: 0, y: screen.frame.height - height, width: screen.frame.width, height: height)
        config.width = Int(screen.frame.width * screen.backingScaleFactor)
        config.height = Int(height * screen.backingScaleFactor)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.showsCursor = false
        config.capturesAudio = false

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        let film = SCRecordingOutputConfiguration()
        film.outputURL = url
        film.outputFileType = .mov
        film.videoCodecType = .h264
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        let output = SCRecordingOutput(configuration: film, delegate: self)
        try stream.addRecordingOutput(output)
        self.output = output
        try await stream.startCapture()
        self.stream = stream
        // Stopped while it was starting.
        if stopping { try await stream.stopCapture() }
    }

    /// Returns once the file is complete, or throws if it isn't within 10 seconds.
    @MainActor func stop() async throws {
        guard !stopping else { return }
        stopping = true
        guard let stream else { return }
        defer {
            self.stream = nil
            output = nil
        }
        if outcome == nil { try await stream.stopCapture() }
        if let outcome { return try outcome.get() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.end(.failure(StageError("the recording was never finished"))) }
        try await withCheckedThrowingContinuation { finished = $0 }
    }

    private func end(_ result: Result<Void, Error>) {
        DispatchQueue.main.async {
            guard self.outcome == nil else { return }
            self.outcome = result
            self.finished?.resume(with: result)
            self.finished = nil
            if !self.stopping { self.onEnd?() }
        }
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { end(.success(())) }
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) { end(.failure(error)) }
    func stream(_ stream: SCStream, didStopWithError error: Error) { end(.failure(error)) }
}
