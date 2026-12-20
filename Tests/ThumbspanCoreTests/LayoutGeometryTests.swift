import CoreGraphics
import Testing
@testable import ThumbspanCore

@Suite struct LayoutTests {
    @Test(arguments: Layer.allCases)
    func ghostsLineUpWithRows(layer: Layer) {
        for side in Side.allCases {
            let l = Layouts.split(layer, side)
            #expect(l.rows.count == 4)
            #expect(l.ghosts.count == l.rows.count)
        }
    }

    @Test func lettersCoverAlphabetOnce() {
        var letters: [String] = []
        for side in Side.allCases {
            for row in Layouts.split(.letters, side).rows {
                for key in row {
                    if case .text(let t) = key.action, t.count == 1, t.first!.isLetter { letters.append(t) }
                }
            }
        }
        #expect(letters.sorted() == "abcdefghijklmnopqrstuvwxyz".map(String.init))
    }

    @Test func ghostsMirrorTheOtherHalfsInnerKeys() {
        // Left ghosts must be the first key of the right half's row, and vice versa.
        for layer in Layer.allCases {
            let left = Layouts.split(layer, .left), right = Layouts.split(layer, .right)
            for r in 0..<4 {
                if let g = left.ghosts[r] { #expect(g.action == right.rows[r].first?.action, "\(layer) row \(r)") }
                if let g = right.ghosts[r] { #expect(g.action == left.rows[r].last?.action, "\(layer) row \(r)") }
            }
        }
    }

    @Test func everyHalfHasSpaceAndBothHaveShiftInLetters() {
        for side in Side.allCases {
            let actions = Layouts.split(.letters, side).rows.flatMap { $0 }.map(\.action)
            #expect(actions.contains(.space))
            #expect(actions.contains(.shift))
        }
    }
}

@Suite struct GeometryTests {
    let pitch: CGFloat = 50

    func geometry(_ layer: Layer, _ side: Side) -> PanelGeometry {
        PanelGeometry.split(layer, side, pitch: pitch)
    }

    /// Label of the key a hit resolves to, whether exact or near (hidden key / near miss).
    func label(_ g: PanelGeometry, _ hit: PanelGeometry.Hit) -> String? {
        switch hit {
        case .key(let i), .nearKey(let i): return g.keys[i].spec.label
        case .drag, .outside, .suggestion: return nil
        }
    }

    @Test(arguments: Layer.allCases)
    func centerOfEveryVisibleKeyHitsThatKey(layer: Layer) {
        for side in Side.allCases {
            let g = geometry(layer, side)
            for (i, k) in g.keys.enumerated() where !k.isGhost {
                #expect(g.hit(CGPoint(x: k.cell.midX, y: k.cell.midY)) == .key(i), "\(layer) \(side) \(k.spec.label)")
            }
        }
    }

    @Test func panelSizeIsStableAcrossLayers() {
        for side in Side.allCases {
            let sizes = Set(Layer.allCases.map { "\(geometry($0, side).size)" })
            #expect(sizes.count == 1, "\(side): \(sizes)")
        }
    }

    @Test func overshootPastInnerEdgeTypesGhostKey() {
        let left = geometry(.letters, .left)
        let t = left.keys.first { $0.spec.label == "t" && !$0.isGhost }!
        #expect(label(left, left.hit(CGPoint(x: left.innerEdgeX + 5, y: t.cell.midY))) == "y")

        let right = geometry(.letters, .right)
        let y = right.keys.first { $0.spec.label == "y" && !$0.isGhost }!
        #expect(label(right, right.hit(CGPoint(x: right.innerEdgeX - 5, y: y.cell.midY))) == "t")
    }

    @Test func slidingPastThePanelEdgeStillHitsGhostKey() {
        let left = geometry(.letters, .left)
        let t = left.keys.first { $0.spec.label == "t" && !$0.isGhost }!
        #expect(label(left, left.hit(CGPoint(x: left.size.width + 10, y: t.cell.midY), slop: 25)) == "y")

        let right = geometry(.letters, .right)
        let y = right.keys.first { $0.spec.label == "y" && !$0.isGhost }!
        #expect(label(right, right.hit(CGPoint(x: -10, y: y.cell.midY), slop: 25)) == "t")
    }

    @Test func hiddenKeysAreNearKeys() {
        let left = geometry(.letters, .left)
        let t = left.keys.first { $0.spec.label == "t" && !$0.isGhost }!
        guard case .nearKey(let i) = left.hit(CGPoint(x: left.innerEdgeX + 5, y: t.cell.midY)) else {
            Issue.record("expected nearKey"); return
        }
        #expect(left.keys[i].isGhost)
    }

    @Test func nearMissesAroundTheKeyBlockAreNearKeys() {
        let g = geometry(.letters, .right)
        let y = g.keys.first { $0.spec.label == "y" && !$0.isGhost }!
        let space = g.keys.first { $0.spec.action == .space }!
        let del = g.keys.first { $0.spec.action == .backspace }!
        // Just above the top row, just below the bottom row, just past the outer edge.
        #expect(g.hit(CGPoint(x: y.cell.midX, y: y.cell.minY - 5)).isNear(labeled: "y", in: g))
        #expect(g.hit(CGPoint(x: space.cell.midX, y: space.cell.maxY + 5)).isNear(labeled: "space", in: g))
        #expect(g.hit(CGPoint(x: del.cell.maxX + 5, y: del.cell.midY)).isNear(labeled: "delete", in: g))
    }

    @Test func theDragPillNeverTypes() {
        let g = geometry(.letters, .right)
        // The pill is centered in the handle strip; check its whole height across the panel.
        for x in stride(from: CGFloat(1), to: g.size.width, by: 5) {
            for y in stride(from: g.handleHeight * 0.3, through: g.handleHeight * 0.65, by: 1) {
                #expect(g.hit(CGPoint(x: x, y: y)) == .drag, "(\(x), \(y))")
            }
        }
    }

    @Test func withinHalfAGapIsStillAnExactHit() {
        let g = geometry(.letters, .right)
        let y = g.keys.first { $0.spec.label == "y" && !$0.isGhost }!
        #expect(g.hit(CGPoint(x: y.cell.midX, y: y.cell.minY - g.gap / 2 + 0.5)).isKey(labeled: "y", in: g))
    }

    @Test func farBackgroundIsDrag() {
        let g = geometry(.letters, .right)
        #expect(g.hit(CGPoint(x: g.size.width / 2, y: 2)) == .drag)  // top strip, above the near zone
        let left = geometry(.letters, .left)
        let q = left.keys.first { $0.spec.label == "q" }!
        #expect(left.hit(CGPoint(x: 2, y: q.cell.midY)) == .drag)    // outer end of a short row
        let space = left.keys.first { $0.spec.action == .space }!
        #expect(left.hit(CGPoint(x: left.innerEdgeX + left.pitch * 0.3 + 2, y: space.cell.midY)) == .drag)
    }

    @Test func boundaryBetweenAdjacentKeysIsAnExactHit() {
        let g = geometry(.letters, .right)
        let u = g.keys.first { $0.spec.label == "u" }!
        guard case .key = g.hit(CGPoint(x: u.cell.minX, y: u.cell.minY + 1)) else { Issue.record("gap at key boundary"); return }
        guard case .key = g.hit(CGPoint(x: u.cell.midX, y: u.cell.maxY)) else { Issue.record("gap between rows"); return }
    }

    @Test func numbersRowsWithoutHiddenKeysFallBackToNearestKeyOrDrag() {
        let left = geometry(.numbers, .left)
        let dash = left.keys.first { $0.spec.label == "(" }!  // row 1 has no hidden key
        #expect(left.hit(CGPoint(x: left.innerEdgeX + 3, y: dash.cell.midY)).isNear(labeled: "(", in: left))
        #expect(left.hit(CGPoint(x: left.size.width - 1, y: dash.cell.midY)) == .drag)
    }

    @Test func outsidePointsMissUnlessWithinSlop() {
        let g = geometry(.letters, .left)
        let p = CGPoint(x: g.size.width + 10, y: g.size.height / 2)
        #expect(g.hit(p) == .outside)
        #expect(g.hit(p, slop: 25) != .outside)
    }
}

extension PanelGeometry.Hit {
    func isKey(labeled label: String, in g: PanelGeometry) -> Bool {
        guard case .key(let i) = self else { return false }
        return g.keys[i].spec.label == label
    }

    func isNear(labeled label: String, in g: PanelGeometry) -> Bool {
        guard case .nearKey(let i) = self else { return false }
        return g.keys[i].spec.label == label
    }
}
