import AppKit
import ThumbspanCore

let args = CommandLine.arguments
// Started by a running Thumbspan to ask macOS afresh (see TypingPermission).
if args.dropFirst().first == TypingQuestions.argument { TypingQuestions.answerAndExit() }

if let i = args.firstIndex(of: "--render-preview") {
    // Offscreen render of every layer to PNGs; no windows, no permissions, no key events.
    let dir = i + 1 < args.count ? args[i + 1] : "build/preview"
    do {
        try PreviewRenderer.render(to: URL(fileURLWithPath: dir))
        print("wrote previews to \(dir)")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("preview failed: \(error)\n".utf8))
        exit(1)
    }
}

if let i = args.firstIndex(of: "--render-docs") {
    // The README's images: the keyboard at true scale on a mock desktop.
    let dir = i + 1 < args.count ? args[i + 1] : "docs/images"
    do {
        try PreviewRenderer.renderDocs(to: URL(fileURLWithPath: dir))
        print("wrote README images to \(dir)")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("render failed: \(error)\n".utf8))
        exit(1)
    }
}

if let i = args.firstIndex(of: "--film-scenes") {
    // The README's animations, as numbered PNGs per scene (scripts/make-gifs.sh joins them).
    // Offscreen: no windows, no permissions, no key events.
    // With a scene's name after the folder, only that one.
    let dir = URL(fileURLWithPath: i + 1 < args.count ? args[i + 1] : "build/scenes")
    let only = i + 2 < args.count ? args[i + 2] : nil
    let scenes = Scene.films.filter { only == nil || $0.name == only }
    guard !scenes.isEmpty else {
        FileHandle.standardError.write(Data("no film named \(only ?? "")\n".utf8))
        exit(1)
    }
    for scene in scenes {
        do {
            try SceneStudio.film(scene, to: dir.appendingPathComponent(scene.name), fps: 25)
            print("filmed \(scene.name)")
        } catch {
            FileHandle.standardError.write(Data("\(scene.name): \(error)\n".utf8))
            exit(1)
        }
    }
    exit(0)
}

let session = StageSession(arguments: args)
if let session { UserDefaults.app = AppDelegate.sessionSettings(session) }

let app = NSApplication.shared
let delegate = AppDelegate(session: session)
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
