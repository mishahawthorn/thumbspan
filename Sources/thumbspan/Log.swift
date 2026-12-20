import Foundation

/// Appends to ~/Library/Logs/thumbspan.log.
///
/// What is logged (see Privacy in DESIGN.md):
/// - `info`: what the app did (launched, shown, hidden, permissions, failures). Always on.
/// - `input`: one line per press, saying how it arrived and what kind of key fired. Off unless
///   `defaults write io.github.mishahawthorn.thumbspan logInput -bool true`, because even key kinds with
///   timestamps say something about what was typed (lengths, rhythm).
/// - Positions are added to input lines only with `logTouchPositions`, since they reveal keys.
///
/// Characters, words and swipe paths are never logged under any setting.
enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/thumbspan.log")

    private static let maxBytes: UInt64 = 5_000_000
    /// Serializes writers: most logging is on the main thread, but not all of it has to be.
    private static let queue = DispatchQueue(label: "thumbspan.log")
    private static var handle: FileHandle? = open()

    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Whether per-press lines are logged.
    static var inputEnabled: Bool { UserDefaults.app.bool(forKey: DefaultsKey.logInput) }
    /// Whether touch positions may be logged (they reveal which keys were pressed). Implies
    /// per-press lines.
    static var positions: Bool { UserDefaults.app.bool(forKey: DefaultsKey.logTouchPositions) }

    /// Off while scenes are replayed offscreen: they aren't the app being used.
    static var isOn = true

    static func info(_ message: String) { write("info", message) }

    /// The message is only built if input logging is on.
    static func input(_ message: @autoclosure () -> String) {
        guard inputEnabled || positions else { return }
        write("input", message())
    }

    private static func open() -> FileHandle? {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? UInt64, size > maxBytes {
            try? fm.removeItem(at: url)
        }
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        let h = try? FileHandle(forWritingTo: url)
        _ = try? h?.seekToEnd()
        return h
    }

    private static func write(_ tag: String, _ message: String) {
        guard isOn else { return }
        let line = "\(formatter.string(from: Date())) [\(tag)] \(message)\n"
        let data = Data(line.utf8)
        queue.async {
            try? FileHandle.standardError.write(contentsOf: data)
            if handle == nil || !FileManager.default.fileExists(atPath: url.path) {
                // Deleted while running (or never opened): start a new file rather than write
                // into the void.
                try? handle?.close()
                handle = open()
            } else if let handle, let size = try? handle.offset(), size > maxBytes {
                // Keep it simple: start over rather than rotate.
                try? handle.truncate(atOffset: 0)
                try? handle.seek(toOffset: 0)
            }
            try? handle?.write(contentsOf: data)
        }
    }
}
