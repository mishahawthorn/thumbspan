import CoreGraphics
import Foundation

/// A scripted run of the keyboard: what the fingers do, and what must have been typed when they
/// are done. The same scenes drive the offscreen tests, the README's animations and the live
/// demo on the stage.
public struct Scene: Sendable {
    public enum Step: Equatable, Sendable {
        /// Types characters found on the letters layer, one tap each, changing thumbs in the
        /// split layout. `interval` is from one touch-down to the next; `holds` is how long the
        /// taps last, used in turn.
        case type(String, interval: TimeInterval, holds: [TimeInterval] = [Scene.tapLength])
        /// Presses the key with this label. `side` picks the half when both have it (space,
        /// shift); nil takes the first half that has the key.
        case press(String, side: Side? = nil, hold: TimeInterval = Scene.tapLength)
        /// Draws a path through a word's letters (one-handed).
        case swipe(String, duration: TimeInterval)
        /// Taps a cell of the suggestion strip: 0, 1 or 2 from the left.
        case suggestion(Int)
        /// Holds each half by its background and moves it, both at once (split): there and back,
        /// or with `stay` just there.
        case dragHalves(left: CGVector, right: CGVector, duration: TimeInterval, stay: Bool = false)
        case pause(TimeInterval)
        /// Changes a setting, as the menu would. Takes no time.
        case set(Setting)
        /// Shows a line of text over the desktop until the next one; nil takes it away.
        case caption(String?)
    }

    public enum Setting: Equatable, Sendable {
        case layout(KeyboardMode)
        /// Key Size, in millimeters.
        case keySize(Double)
        case opacity(Double)
        /// Increase Contrast (a system setting) and Larger Labels.
        case look(highContrast: Bool, largerLabels: Bool)
    }

    /// How long a finger stays down for an ordinary tap.
    public static let tapLength: TimeInterval = 0.09

    public let name: String
    public let mode: KeyboardMode
    public let steps: [Step]
    /// The document's text once every step has run.
    public let expected: String

    public init(_ name: String, _ mode: KeyboardMode, expected: String, _ steps: [Step]) {
        self.name = name
        self.mode = mode
        self.expected = expected
        self.steps = steps
    }
}

/// One change of one scripted finger.
public struct FingerEvent: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case began, moved, ended }

    /// Seconds from the start of the step.
    public let time: TimeInterval
    public let finger: Int
    public let side: Side
    public let phase: Phase
    /// In the panel's own top-left-origin coordinates, as the panel lay when the step began.
    public let point: CGPoint
}

public struct ScenePlan: Equatable, Sendable {
    public var events: [FingerEvent] = []
    public var duration: TimeInterval = 0
}

public struct SceneError: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Turns a step into finger movements on the panels as they are when the step begins.
public struct ScenePlanner {
    /// How often a moving finger reports, in seconds.
    static let sampling: TimeInterval = 1.0 / 60
    /// A finger can't be on two keys at once: the least time between lifting and landing again.
    static let reland: TimeInterval = 0.02

    private var nextFinger = 0
    private var lastSide: Side = .right

    public init() {}

    public mutating func plan(_ step: Scene.Step, panels: [Side: PanelGeometry]) throws -> ScenePlan {
        switch step {
        case .pause(let t):
            return ScenePlan(duration: t)
        case .set, .caption:
            return ScenePlan()
        case .press(let label, let side, let hold):
            let sides = side.map { [$0] } ?? Side.allCases
            guard let (s, p) = sides.lazy.compactMap({ s in Self.center(label, in: panels[s]).map { (s, $0) } }).first else {
                throw SceneError("no \(label) key is showing")
            }
            var plan = ScenePlan(duration: hold)
            tap(s, p, at: 0, hold: hold, into: &plan)
            return plan
        case .type(let text, let interval, let holds):
            return try type(text, interval: interval, holds: holds, panels: panels)
        case .swipe(let word, let duration):
            return try swipe(word, duration: duration, panels: panels)
        case .suggestion(let i):
            guard let (s, g) = panels.first(where: { !$0.value.suggestionCells.isEmpty }), g.suggestionCells.indices.contains(i) else {
                throw SceneError("no suggestion strip is showing")
            }
            var plan = ScenePlan(duration: Scene.tapLength)
            tap(s, CGPoint(x: g.suggestionCells[i].midX, y: g.suggestionCells[i].midY), at: 0, hold: Scene.tapLength, into: &plan)
            return plan
        case .dragHalves(let left, let right, let duration, let stay):
            guard let l = panels[.left], let r = panels[.right] else { throw SceneError("dragging both halves needs the split layout") }
            var plan = ScenePlan(duration: duration)
            for (side, g, by) in [(Side.left, l, left), (.right, r, right)] {
                // The top strip, near the outer edge: where a thumb takes hold.
                let x = side == .left ? g.size.width * 0.3 : g.size.width * 0.7
                let start = CGPoint(x: x, y: g.handleHeight * 0.4)
                guard g.hit(start) == .drag else { throw SceneError("the top strip doesn't drag") }
                move(side, over: duration, into: &plan) { t in
                    // Easing at both ends.
                    let s = (1 - cos((stay ? 1 : 2) * .pi * t)) / 2
                    return CGPoint(x: start.x + by.dx * s, y: start.y + by.dy * s)
                }
            }
            return plan.sorted()
        }
    }

    /// The center of the visible key with this label.
    static func center(_ label: String, in g: PanelGeometry?) -> CGPoint? {
        g?.keys.first { !$0.isGhost && $0.spec.label == label }.map { CGPoint(x: $0.cell.midX, y: $0.cell.midY) }
    }

    private mutating func type(_ text: String, interval: TimeInterval, holds: [TimeInterval], panels: [Side: PanelGeometry]) throws -> ScenePlan {
        var plan = ScenePlan()
        var t: TimeInterval = 0
        var lifted: [Side: TimeInterval] = [:]
        for (i, ch) in text.enumerated() {
            let hold = holds.isEmpty ? Scene.tapLength : holds[i % holds.count]
            let label = ch == " " ? "space" : String(ch)
            // A key on both halves (space) goes to the thumb that didn't type last.
            let order = lastSide == .left ? [Side.right, .left] : [.left, .right]
            guard let (side, p) = order.lazy.compactMap({ s in Self.center(label, in: panels[s]).map { (s, $0) } }).first else {
                throw SceneError("no key on the letters layer types \(label)")
            }
            lastSide = side
            // The same thumb has to lift before it can land on its next key.
            if let free = lifted[side] { t = max(t, free + Self.reland) }
            tap(side, p, at: t, hold: hold, into: &plan)
            lifted[side] = t + hold
            t += interval
        }
        plan.duration = max(t, (lifted.values.max() ?? 0) + Self.reland)
        return plan.sorted()
    }

    private mutating func swipe(_ word: String, duration: TimeInterval, panels: [Side: PanelGeometry]) throws -> ScenePlan {
        guard let (side, g) = panels.first(where: { !$0.value.suggestionCells.isEmpty }) else {
            throw SceneError("swiping needs the one-handed layout")
        }
        let centers = g.letterCenters()
        var points: [CGPoint] = []
        for c in word.lowercased() {
            guard let p = centers[c] else { throw SceneError("\(c) isn't on the letters layer") }
            if points.last != p { points.append(p) }
        }
        guard points.count > 1 else { throw SceneError("a swipe needs two different letters") }
        let path = SwipePath(through: points)
        var plan = ScenePlan(duration: duration)
        move(side, over: duration, into: &plan) { t in path.point(at: (1 - cos(.pi * t)) / 2) }
        return plan.sorted()
    }

    private mutating func tap(_ side: Side, _ p: CGPoint, at t: TimeInterval, hold: TimeInterval, into plan: inout ScenePlan) {
        nextFinger += 1
        plan.events.append(FingerEvent(time: t, finger: nextFinger, side: side, phase: .began, point: p))
        plan.events.append(FingerEvent(time: t + hold, finger: nextFinger, side: side, phase: .ended, point: p))
    }

    /// One finger along `path`, which takes 0...1.
    private mutating func move(_ side: Side, over duration: TimeInterval, into plan: inout ScenePlan, _ path: (Double) -> CGPoint) {
        nextFinger += 1
        let samples = max(2, Int((duration / Self.sampling).rounded()))
        for i in 0...samples {
            let t = Double(i) / Double(samples)
            let phase: FingerEvent.Phase = i == 0 ? .began : i == samples ? .ended : .moved
            plan.events.append(FingerEvent(time: t * duration, finger: nextFinger, side: side, phase: phase, point: path(t)))
        }
    }
}

extension ScenePlan {
    /// By time; events at the same time keep the order they were planned in.
    fileprivate func sorted() -> ScenePlan {
        var p = self
        p.events = events.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        return p
    }
}

/// A rounded line through key centers, the way a thumb draws it.
public struct SwipePath: Sendable {
    public let points: [CGPoint]
    /// Distance along the line at each point.
    private let lengths: [CGFloat]

    public init(through keys: [CGPoint], stepsPerKey: Int = 16) {
        var out: [CGPoint] = []
        if keys.count > 2 {
            for i in 0..<(keys.count - 1) {
                let p0 = keys[max(i - 1, 0)], p1 = keys[i], p2 = keys[i + 1], p3 = keys[min(i + 2, keys.count - 1)]
                for step in 0..<stepsPerKey {
                    let t = CGFloat(step) / CGFloat(stepsPerKey), t2 = t * t, t3 = t2 * t
                    func catmullRom(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                        0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (3 * b - a - 3 * c + d) * t3)
                    }
                    out.append(CGPoint(x: catmullRom(p0.x, p1.x, p2.x, p3.x), y: catmullRom(p0.y, p1.y, p2.y, p3.y)))
                }
            }
            out.append(keys[keys.count - 1])
        } else {
            out = keys
        }
        points = out
        var total: CGFloat = 0
        lengths = out.indices.map { i in
            if i > 0 { total += hypot(out[i].x - out[i - 1].x, out[i].y - out[i - 1].y) }
            return total
        }
    }

    /// The point this fraction (0...1) of the way along, by distance.
    public func point(at fraction: Double) -> CGPoint {
        guard let last = points.last, let total = lengths.last, total > 0 else { return points.first ?? .zero }
        let d = CGFloat(min(max(fraction, 0), 1)) * total
        guard let i = lengths.firstIndex(where: { $0 >= d }) else { return last }
        guard i > 0 else { return points[0] }
        let part = (d - lengths[i - 1]) / max(lengths[i] - lengths[i - 1], .ulpOfOne)
        let a = points[i - 1], b = points[i]
        return CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
    }
}
