import CoreGraphics

/// Thresholds for interpreting a press, in key pitches.
public enum PressRules {
    /// A press on a hidden key, near miss or the strip that moves this far becomes a drag.
    public static let dragThreshold: CGFloat = 0.4
    /// A press on a letter that moves this far from where it landed becomes a swipe. Shorter
    /// slides stay ordinary presses (slide to correct within about a key).
    public static let swipeThreshold: CGFloat = 0.7
    /// How far outside the panel a sliding press still resolves to the nearest key.
    public static let slideSlop: CGFloat = 0.5
}

public struct KeyFrame: Equatable, Sendable {
    public var spec: KeySpec
    /// Hit area: the full cell, with no gaps between neighboring keys.
    public var cell: CGRect
    public var row: Int
    public var isGhost: Bool
}

/// Lays out one keyboard panel in a top-left-origin (flipped) coordinate space and hit-tests it.
/// A panel is one half of the split keyboard or the whole one-handed keyboard.
///
/// ```
///  split, left half               split, right half
///  ┌────── top strip ──────┬──┐   ┌──┬────── top strip ───────┐   The top strip, the margins and
///  │     q  w  e  r  t     │y │   │t │  y  u  i  o  p  ⌫     │   the ends of short rows are
///  │     a  s  d  f  g     │h │   │g │  h  j  k  l  '  ⏎     │   background: a press there
///  │     ⇧  z  x  c  v     │b │   │v │  b  n  m  ,  .  ⇧     │   drags the panel.
///  │     123  space        │  │   │  │  space  123  hide     │
///  └───────────────────────┴──┘   └──┴────────────────────────┘
///                  inner edge ┘   └ inner edge
/// ```
///
/// Rows of a split half sit flush against its inner edge. Outside that edge is a narrow column
/// of hidden ("ghost") keys: the other half's nearest letters, so overshooting the edge still
/// types the letter that was meant. The one-handed keyboard centers its rows, has no hidden
/// keys, and its top strip is taller and holds the three suggestion cells.
public struct PanelGeometry: Sendable {
    public enum Hit: Equatable, Sendable {
        case key(Int)
        /// Hidden key or near miss: a still tap types it, a moving touch drags the panel.
        case nearKey(Int)
        /// Background (the top strip, margins, short-row ends): moves the panel.
        case drag
        /// A cell of the suggestion strip (one-handed): a still tap picks it, moving drags.
        case suggestion(Int)
        case outside
    }

    public let side: Side
    public let pitch: CGFloat
    public let gap: CGFloat
    public let padding: CGFloat
    /// Height of the top strip above the keys.
    public let handleHeight: CGFloat
    public let ghostMargin: CGFloat
    public let size: CGSize
    public let innerEdgeX: CGFloat
    public let keys: [KeyFrame]
    /// Suggestion strip cells, left to right (empty without a strip).
    public let suggestionCells: [CGRect]
    public let rowCount: Int
    let rowsTop: CGFloat

    /// - Parameter contentUnits: minimum content width in key units. Pass the widest row across
    ///   all layers so the panel keeps the same size when switching layers.
    public init(layout: PanelLayout, side: Side, pitch requestedPitch: CGFloat, contentUnits: Double? = nil) {
        // Hit-testing divides by the pitch; never let a nonsense value through.
        let pitch = requestedPitch.isFinite ? max(requestedPitch, 1) : 1
        self.side = side
        self.pitch = pitch
        let rowUnits = layout.rowUnits
        let units = max(contentUnits ?? 0, layout.maxRowUnits)
        padding = (pitch * 0.18).rounded()
        gap = max(3, (pitch * 0.1).rounded())
        handleHeight = (pitch * (layout.hasSuggestions ? 0.9 : 0.5)).rounded()
        // Centered layouts have no hidden keys, so no column for them.
        ghostMargin = layout.centered ? 0 : (pitch * 0.45).rounded()
        let contentW = CGFloat(units) * pitch
        let width = padding * 2 + ghostMargin + contentW
        rowsTop = handleHeight
        let height = handleHeight + CGFloat(layout.rows.count) * pitch + padding
        size = CGSize(width: width, height: height)
        let inner = side == .left ? padding + contentW : padding + ghostMargin
        innerEdgeX = inner
        rowCount = layout.rows.count
        if layout.hasSuggestions {
            let pad = padding, top = (pad * 0.6).rounded()
            let cellW = (width - pad * 2) / 3
            let cellH = handleHeight - top - gap
            suggestionCells = (0..<3).map { CGRect(x: pad + CGFloat($0) * cellW, y: top, width: cellW, height: cellH) }
        } else {
            suggestionCells = []
        }

        var frames: [KeyFrame] = []
        for (r, row) in layout.rows.enumerated() {
            let y = handleHeight + CGFloat(r) * pitch
            let rowW = CGFloat(rowUnits[r]) * pitch
            var x: CGFloat
            if layout.centered {
                x = padding + ghostMargin + (contentW - rowW) / 2
            } else {
                x = side == .left ? inner - rowW : inner
            }
            for spec in row {
                let w = CGFloat(spec.width) * pitch
                frames.append(KeyFrame(spec: spec, cell: CGRect(x: x, y: y, width: w, height: pitch), row: r, isGhost: false))
                x += w
            }
            if r < layout.ghosts.count, let ghost = layout.ghosts[r] {
                let gx: CGFloat = side == .left ? inner : 0
                let gw: CGFloat = side == .left ? width - inner : inner
                frames.append(KeyFrame(spec: ghost, cell: CGRect(x: gx, y: y, width: gw, height: pitch), row: r, isGhost: true))
            }
        }
        keys = frames
    }

    /// Which key a point belongs to.
    /// - `.key`: on a visible key. Keys tile their rows with no gaps between them, and also claim
    ///   half a gap of background around the key block.
    /// - `.nearKey`: a hidden key at the inner edge, or a near miss within 0.3 key widths of a
    ///   key. Ambiguous: the app types it on a still tap and drags the half if the touch moves.
    /// - `.drag`: background further out.
    /// - Parameter slop: how far outside the panel still counts (used while a touch slides).
    public func hit(_ p: CGPoint, slop: CGFloat = 0) -> Hit {
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -slop, dy: -slop)
        guard bounds.contains(p), rowCount > 0 else { return .outside }
        let reach = gap / 2
        let near = pitch * 0.3
        let rowsBottom = rowsTop + CGFloat(rowCount) * pitch
        let dy: CGFloat = p.y < rowsTop ? rowsTop - p.y : (p.y > rowsBottom ? p.y - rowsBottom : 0)
        // Above the top row the near band stops short of the drag pill (centered in the handle),
        // so a tap on the pill never types.
        if !suggestionCells.isEmpty, p.y < rowsTop - reach, p.y >= 0 {
            // The strip runs down to the middle of the gap above the keys, exactly what's drawn,
            // so a slightly low tap on a suggestion never types a top-row key (and vice versa).
            // Anywhere in the strip picks the nearest cell.
            let cellW = suggestionCells[0].width
            let i = Int(((p.x - suggestionCells[0].minX) / cellW).rounded(.down))
            return .suggestion(min(max(i, 0), suggestionCells.count - 1))
        }
        let nearAbove = suggestionCells.isEmpty ? min(near, rowsTop - handleHeight * 0.65) : reach
        guard dy <= (p.y < rowsTop ? nearAbove : near) else { return .drag }
        let r = min(max(Int(((p.y - rowsTop) / pitch).rounded(.down)), 0), rowCount - 1)
        var best: Int?
        var bestDistance = CGFloat.infinity
        for (i, k) in keys.enumerated() where k.row == r {
            if k.isGhost {
                // Open-ended toward the panel edge, so slop past the edge still counts.
                if side == .left ? p.x >= k.cell.minX : p.x < k.cell.maxX { return .nearKey(i) }
                continue
            }
            let dx: CGFloat = p.x < k.cell.minX ? k.cell.minX - p.x : (p.x > k.cell.maxX ? p.x - k.cell.maxX : 0)
            if dx < bestDistance {
                bestDistance = dx
                best = i
            }
        }
        guard let best, bestDistance <= near else { return .drag }
        return bestDistance <= reach && dy <= reach ? .key(best) : .nearKey(best)
    }
}

extension PanelGeometry {
    /// Centers of the single-letter keys (lowercase), divided by `unit`.
    public func letterCenters(unit: CGFloat = 1) -> [Character: CGPoint] {
        var out: [Character: CGPoint] = [:]
        for k in keys where !k.isGhost {
            if case .text(let t) = k.spec.action, t.count == 1, let c = t.first, c.isASCII, c.isLetter {
                out[Character(c.lowercased())] = CGPoint(x: k.cell.midX / unit, y: k.cell.midY / unit)
            }
        }
        return out
    }

    /// Maps a path drawn on this geometry onto `reference` (the same layout at another pitch),
    /// in the reference's key-pitch units. Aligning on the q key cancels the rounded padding.
    /// Points beyond half a key outside the panel (strip and padding included) are pulled back
    /// to that edge, so a thumb that runs off the panel before lifting doesn't stretch the
    /// swipe out of shape.
    public func mapPath(_ path: [CGPoint], onto reference: PanelGeometry) -> [CGPoint]? {
        guard let q = letterCenters(unit: pitch)["q"], let rq = reference.letterCenters(unit: reference.pitch)["q"] else { return nil }
        let w = reference.size.width / reference.pitch, h = reference.size.height / reference.pitch
        return path.map {
            CGPoint(x: min(max($0.x / pitch - q.x + rq.x, -0.5), w + 0.5),
                    y: min(max($0.y / pitch - q.y + rq.y, -0.5), h + 0.5))
        }
    }
}

extension PanelGeometry {
    /// One half of the split keyboard. Sized for the widest layer, so the panel doesn't change
    /// size when switching between letters, numbers and symbols.
    public static func split(_ layer: Layer, _ side: Side, pitch: CGFloat) -> PanelGeometry {
        let widest = Layer.allCases.map { Layouts.split($0, side).maxRowUnits }.max()
        return PanelGeometry(layout: Layouts.split(layer, side), side: side, pitch: pitch, contentUnits: widest)
    }

    /// The one-handed keyboard, docked on `side`.
    public static func oneHanded(_ layer: Layer, _ side: Side, pitch: CGFloat) -> PanelGeometry {
        PanelGeometry(layout: Layouts.oneHanded(layer), side: side, pitch: pitch, contentUnits: Layouts.oneHandedUnits)
    }
}
