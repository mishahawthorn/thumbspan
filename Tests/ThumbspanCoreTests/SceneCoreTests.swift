import CoreGraphics
import Testing
@testable import ThumbspanCore

@Suite struct VirtualClockTests {
    @Test func firesInOrderAtTheTimeDue() {
        let clock = VirtualClock(now: 10)
        var log: [String] = []
        clock.schedule(after: 0.2, repeats: false) { log.append("b@\(clock.now)") }
        clock.schedule(after: 0.1, repeats: false) {
            log.append("a@\(clock.now)")
            clock.schedule(after: 0.1, repeats: false) { log.append("nested") }
        }
        clock.advance(to: 10.15)
        #expect(log == ["a@10.1"])
        clock.advance(to: 11)
        #expect(log == ["a@10.1", "b@10.2", "nested"])
        #expect(clock.now == 11)
    }

    @Test func repeatsUntilInvalidated() {
        let clock = VirtualClock()
        var count = 0
        var timer: InputTimer?
        timer = clock.schedule(after: 1, repeats: true) {
            count += 1
            if count == 3 { timer?.invalidate() }
        }
        clock.advance(to: 10)
        #expect(count == 3)
    }

    @Test func invalidatedTimerNeverFires() {
        let clock = VirtualClock()
        var fired = false
        clock.schedule(after: 1, repeats: false) { fired = true }.invalidate()
        clock.advance(to: 2)
        #expect(!fired)
    }

    /// A zero interval must not hang `advance`.
    @Test func zeroIntervalRepeatEnds() {
        let clock = VirtualClock()
        var count = 0
        clock.schedule(after: 0, repeats: true) { count += 1 }
        clock.advance(to: 0.01)
        #expect(count > 1 && count < 20)
    }
}

@Suite struct ReplayDocumentTests {
    @Test func editsAndSelections() {
        var d = ReplayDocument("one two")
        d.press(Keystroke(.navigation(.left), [.option, .shift]))
        #expect(d.selection == 4..<7)
        d.insert("three")
        #expect(d.text == "one three")
        d.press(Keystroke(.navigation(.left)))
        d.insert("X")
        #expect(d.text == "one threXe")
        d.press(Keystroke(.character("a"), .command))
        d.deleteBackward()
        #expect(d.text == "" && d.selection.isEmpty)
        d.deleteBackward()
        d.press(Keystroke(.navigation(.right)))
        #expect(d.text == "" && d.unknown.isEmpty)
    }

    @Test func arrowCollapsesASelection() {
        var d = ReplayDocument("abc")
        d.press(Keystroke(.navigation(.left), .shift))
        d.press(Keystroke(.navigation(.left), .shift))
        d.press(Keystroke(.navigation(.left)))
        #expect(d.caret == 1 && d.selection.isEmpty)
    }

    @Test func recordsWhatItDoesNotKnow() {
        var d = ReplayDocument("abc")
        d.press(Keystroke(.character("q"), .command))
        #expect(d.text == "abc" && d.unknown.count == 1)
    }
}

@Suite struct ScenePlannerTests {
    private let split: [Side: PanelGeometry] = [
        .left: .split(.letters, .left, pitch: 50), .right: .split(.letters, .right, pitch: 50),
    ]

    @Test func thumbsOverlapButNeverShareAFinger() throws {
        var planner = ScenePlanner()
        let plan = try planner.plan(.type("there was", interval: 0.05), panels: split)
        var down: [Side: Int] = [:]
        var overlapped = false
        for e in plan.events {
            if e.phase == .began {
                #expect(down[e.side] == nil)
                down[e.side] = e.finger
            } else {
                #expect(down[e.side] == e.finger)
                down[e.side] = nil
            }
            if down.count == 2 { overlapped = true }
        }
        #expect(down.isEmpty && overlapped)
        #expect(plan.events.last.map { $0.time <= plan.duration } == true)
    }

    @Test func tapsLandOnTheirKeys() throws {
        var planner = ScenePlanner()
        let text = "pack my box, with five dozen."
        let plan = try planner.plan(.type(text, interval: 0.2), panels: split)
        let typed = plan.events.filter { $0.phase == .began }.map { e -> String in
            guard case .key(let i) = split[e.side]!.hit(e.point) else { return "?" }
            return split[e.side]!.keys[i].spec.label == "space" ? " " : split[e.side]!.keys[i].spec.label
        }
        #expect(typed.joined() == text)
    }

    @Test func swipePathRunsThroughItsLettersAtAnEvenPace() throws {
        let g = PanelGeometry.oneHanded(.letters, .right, pitch: 36)
        let keys = try "wrd".map { try #require(g.letterCenters()[$0]) }
        let path = SwipePath(through: keys)
        #expect(path.point(at: 0) == keys[0] && path.point(at: 1) == keys[2])
        for k in keys { #expect(path.points.contains { hypot($0.x - k.x, $0.y - k.y) < 0.001 }) }
        let quarter = path.point(at: 0.25), half = path.point(at: 0.5)
        #expect(hypot(quarter.x - keys[0].x, quarter.y - keys[0].y) > 1 && quarter != half)
    }

    @Test func impossibleStepsAreErrors() {
        var planner = ScenePlanner()
        #expect(throws: SceneError.self) { try planner.plan(.swipe("hi", duration: 1), panels: split) }
        #expect(throws: SceneError.self) { try planner.plan(.type("é", interval: 0.1), panels: split) }
        #expect(throws: SceneError.self) { try planner.plan(.suggestion(0), panels: split) }
    }
}
