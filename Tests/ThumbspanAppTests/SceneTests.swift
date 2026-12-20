import AppKit
import Testing
import ThumbspanCore
@testable import thumbspan

/// Scripted fingers through the app's own router, views and controller (everything after AppKit
/// hands over a finger), offscreen. Serialized: a replay takes over the process's settings.
@MainActor @Suite(.serialized) struct SceneTests {
    @Test(arguments: Scene.all.map(\.name))
    func typesWhatItShould(_ name: String) throws {
        let scene = try #require(Scene.all.first { $0.name == name })
        do {
            try SceneStudio(scene).run()
        } catch let e as SceneError {
            Issue.record("\(name): \(e)")
        }
    }

    @Test func sceneNamesAreUnique() {
        #expect(Set(Scene.all.map(\.name)).count == Scene.all.count)
    }

    /// Without this, a scene whose text is always "right" would prove nothing.
    @Test func wrongTextFails() {
        #expect(throws: SceneError.self) {
            try SceneStudio(Scene("wrong", .split, expected: "no", [.type("yes", interval: 0.1)])).run()
        }
    }

    @Test func missingKeyFails() {
        #expect(throws: SceneError("no 4 key is showing")) {
            try SceneStudio(Scene("missing", .split, expected: "", [.press("4")])).run()
        }
    }

    /// Nothing swiped yet, so there is nothing to tap.
    @Test func missingSuggestionFails() {
        #expect(throws: SceneError.self) {
            try SceneStudio(Scene("empty", .oneHanded(.right), expected: "", [.suggestion(0)])).run()
        }
    }

    /// One delete on touch, one after the delay (0.5 s), then one every 0.1 s: five in 0.85 s.
    @Test func backspaceRepeatsOnTime() throws {
        try SceneStudio(Scene("repeat", .split, expected: "abc", [
            .type("abcdefgh", interval: 0.1), .press("delete", hold: 0.85),
        ])).run()
    }

    @Test func bothHalvesMoveAtOnceAndStayPut() throws {
        let studio = SceneStudio(Scene("drag", .split, expected: "", [
            .dragHalves(left: CGVector(dx: 50, dy: -80), right: CGVector(dx: -50, dy: -80), duration: 1),
        ]))
        let left = try #require(studio.panelFrame(.left)), right = try #require(studio.panelFrame(.right))
        var halfway: (NSRect, NSRect)?
        var n = 0
        try studio.run(fps: 60) { s in
            if n == 30, let l = s.panelFrame(.left), let r = s.panelFrame(.right) { halfway = (l, r) }
            n += 1
        }
        let (l, r) = try #require(halfway)
        #expect(abs(l.minX - left.minX - 50) < 2 && abs(l.minY - left.minY - 80) < 2)
        #expect(abs(r.minX - right.minX + 50) < 2 && abs(r.minY - right.minY - 80) < 2)
        #expect(studio.panelFrame(.left) == left && studio.panelFrame(.right) == right)
    }

    /// Dropped somewhere else, both halves stay there, and that is what is saved.
    @Test func halvesStayWhereTheyAreDropped() throws {
        let studio = SceneStudio(Scene("drop", .split, expected: "", [
            .dragHalves(left: CGVector(dx: 50, dy: -80), right: CGVector(dx: -30, dy: -40), duration: 0.5, stay: true),
        ]))
        let left = try #require(studio.panelFrame(.left)), right = try #require(studio.panelFrame(.right))
        var dots: [NSPoint] = []
        try studio.run { dots += $0.fingerDots(.left) }
        // Within a point: panels sit on whole ones.
        let l = try #require(studio.panelFrame(.left)), r = try #require(studio.panelFrame(.right))
        #expect(abs(l.minX - left.minX - 50) <= 1 && abs(l.minY - left.minY - 80) <= 1)
        #expect(abs(r.minX - right.minX + 30) <= 1 && abs(r.minY - right.minY - 40) <= 1)
        let saved = try #require(UserDefaults.app.point(forKey: DefaultsKey.offset(.left, oneHanded: false)))
        // 5 points per millimeter, from the default 6 by 18 mm.
        #expect(abs(saved.x - 16) <= 0.2 && abs(saved.y - 34) <= 0.2)
        // The finger holds one spot on the panel, so its dot must not slide about on it.
        let first = try #require(dots.first)
        #expect(dots.count > 20)
        #expect(dots.allSatisfy { hypot($0.x - first.x, $0.y - first.y) <= 1 })
    }

    /// Settings change the real keyboard, and a caption changes the picture.
    @Test func settingsAndCaptionsTakeEffect() throws {
        let studio = SceneStudio(Scene("settings", .split, expected: "", [
            .pause(0.1), .set(.keySize(14)), .pause(0.1), .caption("Hello"), .pause(0.1),
            .set(.look(highContrast: true, largerLabels: false)), .pause(0.1),
            .set(.layout(.oneHanded(.right))), .pause(0.1),
        ]))
        let before = try #require(studio.panelFrame(.left)).width
        var widths: Set<CGFloat> = [], pictures: Set<Data> = []
        try studio.run(fps: 20) { s in
            if let w = s.panelFrame(.left)?.width { widths.insert(w) }
            pictures.insert(try PreviewRenderer.image(width: 1512, height: 600, scale: 1) { s.draw() })
        }
        let bigger = try #require(widths.max())
        #expect(widths.count == 2 && abs(bigger / before - 1.4) < 0.02)
        #expect(pictures.count == 5)
        #expect(studio.panelFrame(.left) == nil && studio.panelFrame(.right) != nil)
    }

    /// The hide key acts on release and takes both halves away.
    @Test func hideKeyHides() throws {
        let studio = SceneStudio(Scene("hide", .split, expected: "", [.press("hide")]))
        try studio.run()
        #expect(studio.panelFrame(.left) == nil && studio.panelFrame(.right) == nil)
    }

    /// A replay must not read or change the settings saved on this Mac.
    @Test func settingsStayInMemory() throws {
        let key = "offset.left"
        let before = UserDefaults.standard.object(forKey: key) as? NSObject
        try SceneStudio(Scene("drag", .split, expected: "", [
            .dragHalves(left: CGVector(dx: 50, dy: -80), right: .zero, duration: 0.5),
        ])).run()
        #expect(UserDefaults.app !== UserDefaults.standard)
        #expect(UserDefaults.app.object(forKey: key) != nil)
        #expect(UserDefaults.standard.object(forKey: key) as? NSObject == before)
    }

    @Test func framesAreIdenticalEveryRun() throws {
        func frames() throws -> [Data] {
            var out: [Data] = []
            // A double letter: its two finger dots overlap, so drawing order shows.
            let scene = Scene("short", .oneHanded(.right), expected: "see hello", [
                .type("see", interval: 0.14), .swipe("hello", duration: 0.5),
            ])
            try SceneStudio(scene).run(fps: 12) { s in
                out.append(try PreviewRenderer.image(width: 1512, height: 600, scale: 1) { s.draw() })
            }
            return out
        }
        let first = try frames()
        #expect(first.count > 5 && Set(first).count > 3)
        // Dark Mode or not, whatever this Mac is set to.
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let before = NSAppearance.current
            NSAppearance.current = NSAppearance(named: name)
            defer { NSAppearance.current = before }
            #expect(try frames() == first)
        }
    }

    /// While a finger is down only timers in the common run-loop modes fire. Key repeat, hold-to-lock
    /// and Ignore Brief Touches all depend on it.
    @Test func realTimersFireOutsideTheDefaultMode() {
        _ = NSApplication.shared  // adds the event-tracking mode to the common ones
        var fired = false
        let timer = SystemClock().schedule(after: 0.01, repeats: false) { fired = true }
        defer { timer.invalidate() }
        let end = Date(timeIntervalSinceNow: 1)
        while !fired, Date() < end { RunLoop.main.run(mode: .eventTracking, before: Date(timeIntervalSinceNow: 0.05)) }
        #expect(fired)
    }
}
