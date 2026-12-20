import Foundation
import ThumbspanCore

/// How scripts/stage.sh asks for things.
struct StageOptions {
    /// Scenes to play one after another; empty for a stage to use by hand.
    var scenes: [Scene] = []
    /// Names given with --scenes that don't exist.
    var unknown: [String] = []
    /// Where recordings go. Scripted scenes are only recorded if this was given.
    var recordings: URL?
    /// One line per scene, then "done". The stage is launched with `open`, which loses exit codes.
    var results: URL?
    var mode: KeyboardMode = .split

    init(_ arguments: [String]) {
        func value(_ name: String) -> String? {
            guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        for name in (value("--scenes") ?? "").split(separator: ",").map(String.init) {
            switch name {
            case "films": scenes += Scene.films
            case "all": scenes += Scene.all
            default:
                if let s = Scene.all.first(where: { $0.name == name }) { scenes.append(s) } else { unknown.append(name) }
            }
        }
        recordings = value("--recordings").map { URL(fileURLWithPath: $0) }
        results = value("--results").map { URL(fileURLWithPath: $0) }
        mode = KeyboardMode(storageValue: value("--layout"))
    }
}
