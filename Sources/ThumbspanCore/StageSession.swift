import Foundation

/// What the stage (Sources/stage) tells the copy of Thumbspan it launches, as a JSON argument
/// after `--session`. A session has settings of its own, so nothing done on the stage changes
/// the saved ones.
public struct StageSession: Codable, Equatable, Sendable {
    public static let argument = "--session"

    /// `KeyboardMode.storageValue`.
    public var mode: String
    /// The stage's process: the session ends when it does, and a scene types only into it.
    public var stage: Int32
    /// A scene to play once told to (`StageLink.play`); nil to leave the keyboard to real thumbs.
    public var scene: String?

    /// The user's own Thumbspan, to open if the stage dies without doing it itself.
    public var reopen: String?

    public init(mode: KeyboardMode, stage: Int32, scene: String? = nil, reopen: String? = nil) {
        self.mode = mode.storageValue
        self.stage = stage
        self.scene = scene
        self.reopen = reopen
    }

    public var encoded: String {
        // Plain fields: encoding can't fail.
        String(decoding: try! JSONEncoder().encode(self), as: UTF8.self)
    }

    public init?(arguments: [String]) {
        guard let i = arguments.firstIndex(of: Self.argument), i + 1 < arguments.count,
              let s = try? JSONDecoder().decode(Self.self, from: Data(arguments[i + 1].utf8)) else { return nil }
        self = s
    }
}

public enum TypedEvent {
    /// Stamped into every key event Thumbspan posts (`eventSourceUserData`), so the
    /// physical-keyboard monitor and the stage can tell them from anyone else's.
    public static let marker: Int64 = 0x5448_4B59
}

/// Distributed notifications between the stage and its Thumbspan. The object is the stage's
/// process ID. None carries anything typed: `caption` has the scene's own words, and `finished`
/// the reason a scene stopped, if it did.
public enum StageLink {
    /// Thumbspan → stage: the keyboard is up.
    public static let ready = Notification.Name("io.github.mishahawthorn.thumbspan.stage.ready")
    /// Stage → Thumbspan: play the session's scene.
    public static let play = Notification.Name("io.github.mishahawthorn.thumbspan.stage.play")
    /// Thumbspan → stage: the scene is over.
    public static let finished = Notification.Name("io.github.mishahawthorn.thumbspan.stage.finished")
    public static let problemKey = "problem"
    /// Thumbspan → stage: show this caption, or none if it has no text.
    public static let caption = Notification.Name("io.github.mishahawthorn.thumbspan.stage.caption")
    public static let textKey = "text"
}
