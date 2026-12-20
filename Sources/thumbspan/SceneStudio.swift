import AppKit
import Backdrop
import ThumbspanCore

/// Replays a scene with no windows, no permissions and no keystrokes: the real router, views and
/// controller, on a clock that only moves from frame to frame, typing into a `ReplayDocument`.
/// Two runs on the same macOS give the same text and the same pictures.
final class SceneStudio {
    /// A 14-inch screen at its default scaling, minus the camera strip: 5 pt per mm.
    static let screen = KeyboardScreen(usableFrame: CGRect(x: 0, y: 0, width: 1512, height: 950), pointsPerMM: 5)
    /// The part that is drawn: the bottom of that screen.
    static let canvas = CGSize(width: 1512, height: 600)
    static let pageWindow = NSRect(x: (canvas.width - 700) / 2, y: 44, width: 700, height: canvas.height)
    /// How long to keep filming after the last step.
    static let tail: TimeInterval = 1.2

    private final class Page: Typist {
        var document = ReplayDocument()
        func type(_ text: String) { document.insert(text) }
        func press(_ key: KeyInjector.SpecialKey) {
            switch key {
            case .delete: document.deleteBackward()
            case .returnKey: document.insert("\n")
            }
        }
        func press(_ stroke: Keystroke) -> Bool {
            document.press(stroke)
            return true
        }
    }

    /// The display settings a scene has asked for.
    private final class Look { var options = DisplayOptions.standard }

    private let scene: Scene
    private let page = Page()
    private let look = Look()
    private var caption: String?
    private let clock = VirtualClock(now: 1000)
    private let controller: KeyboardController
    var document: ReplayDocument { page.document }

    /// Takes over the process's settings and turns the log off (`UserDefaults.app`, `Log`): for
    /// command-line renders and tests, not for the running app.
    init(_ scene: Scene) {
        self.scene = scene
        Log.isOn = false
        UserDefaults.app = MemoryDefaults([
            DefaultsKey.mode: scene.mode.storageValue,
            DefaultsKey.showTouches: true,
        ])
        let page = page, look = look
        controller = KeyboardController(environment: KeyboardEnvironment(
            clock: clock, typist: page, canListen: { true }, secureInput: { false },
            displayOptions: { look.options }, keyRepeat: { KeyRepeat(systemDelay: 0.5, systemInterval: 0.1) },
            screen: { Self.screen }, offscreen: true))
        controller.show()
    }

    /// Plays the scene. `frame` is called `fps` times a second of scene time.
    /// Throws if a step can't be played, or if the text isn't what the scene expects.
    func run(fps: Double = 60, frame: ((SceneStudio) throws -> Void)? = nil) throws {
        var result: SceneError??
        let player = ScenePlayer(scene, controller: controller)
        player.onCaption = { [weak self] in self?.caption = $0 }
        player.onLook = { [look] in look.options = $0 }
        player.start { result = .some($0) }
        let start = clock.now
        var count = 0
        var end: TimeInterval?
        while end.map({ clock.now < $0 }) ?? true {
            try frame?(self)
            count += 1
            clock.advance(to: start + Double(count) / fps)
            if let result, end == nil {
                if let error = result { throw error }
                end = clock.now + Self.tail
            }
            guard clock.now - start < 120 else { throw SceneError("the scene never finished") }
        }
        guard document.unknown.isEmpty else { throw SceneError("keystrokes the page doesn't know: \(document.unknown)") }
        guard document.text == scene.expected else {
            throw SceneError("typed \"\(document.text)\", expected \"\(scene.expected)\"")
        }
    }

    /// Where the panels are now, for tests.
    func panelFrame(_ side: Side) -> NSRect? { controller.panels[side].flatMap { $0.isShown ? $0.frame : nil } }

    /// Where a half's finger dots are drawn, for tests.
    func fingerDots(_ side: Side) -> [NSPoint] { controller.panels[side].map { $0.keyboardView.fingerDots.values.map(\.at) } ?? [] }

    /// Draws the moment into a flipped context of `canvas` size.
    func draw() {
        Backdrop.drawWallpaper(in: NSRect(origin: .zero, size: Self.canvas))
        Backdrop.drawWindow(Self.pageWindow)
        let before = String(document.characters.prefix(document.selection.lowerBound))
        let selected = String(document.characters[document.selection])
        Backdrop.drawText(document.text, selection: NSRange(location: before.utf16.count, length: selected.utf16.count),
                          in: Self.pageWindow)
        if let caption { Backdrop.drawCaption(caption, in: NSRect(origin: .zero, size: Self.canvas)) }
        for side in Side.allCases {
            guard let panel = controller.panels[side], panel.isShown, let cg = NSGraphicsContext.current?.cgContext else { continue }
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.35)
            shadow.shadowBlurRadius = 24
            shadow.shadowOffset = NSSize(width: 0, height: -8)
            shadow.set()
            cg.setAlpha(panel.alphaValue)
            // One layer, so the panel casts one shadow rather than every key its own.
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            cg.translateBy(x: panel.frame.minX, y: Self.canvas.height - panel.frame.maxY)
            Self.draw(panel.keyboardView)
            cg.endTransparencyLayer()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private static func draw(_ view: NSView) {
        view.draw(view.bounds)
        for sub in view.subviews where !sub.isHidden {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.translateBy(x: sub.frame.minX, y: sub.frame.minY)
            draw(sub)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Plays a scene and writes one PNG per frame: 0000.png, 0001.png, ...
    static func film(_ scene: Scene, to dir: URL, fps: Double) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var n = 0
        try SceneStudio(scene).run(fps: fps) { studio in
            try autoreleasepool {
                let png = try PreviewRenderer.image(width: canvas.width, height: canvas.height, scale: 1) { studio.draw() }
                try png.write(to: dir.appendingPathComponent(String(format: "%04d.png", n)))
            }
            n += 1
        }
    }
}
