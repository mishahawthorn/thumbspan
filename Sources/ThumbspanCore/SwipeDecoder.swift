import CoreGraphics
import Foundation

/// Decodes a swipe path into words, SHARK2 style (Kristensson & Zhai, 2004).
///
/// Every word has a template: the polyline through the centers of its letter keys. Both the swipe
/// and every template are resampled to `sampleCount` points equally spaced along their length,
/// so point i of each is "the same fraction of the way along", whatever the finger's speed.
///
/// All geometry is in pitch units (one key width), so the decoder doesn't care about the
/// keyboard's size or position.
///
/// Decoding:
/// 1. **Clean the path.** Non-finite points are dropped, and points closer than `minStep` to the
///    previous kept point are skipped, which removes duplicates and the zig-zag of jitter where
///    the finger moves slowly. The rest is redrawn as a spline (a fast swipe with only 5 samples
///    is better joined by curves than by chords) and lightly smoothed. A path shorter than
///    `minSwipeLength` is a tap, not a swipe.
/// 2. **Prune.** Only words whose first key is near the path's start and whose last key is near
///    its end are considered (an index keyed by first and last key), and only if their template
///    length is compatible with the path length.
/// 3. **Coarse pass.** Location, endpoints, length and frequency (below), abandoning a word as
///    soon as its location distance can't make the shortlist. The best `shortlistSize` words go
///    on to step 4.
/// 4. **Full score**, a log-likelihood-like sum (higher is better):
///
///        score = - location  * loc²        mean distance between corresponding points
///                - shape     * shp²        the same, with both paths centered and scaled to unit size
///                - letters   * lettersMS   does the path pass near every letter, in order?
///                - endpoints * (dStart² + dEnd²)   path ends to first and last key centers
///                - length    * ln(pathLength / templateLength)²
///                + frequency * ln(f / fMax)
///
///    Location is SHARK2's location channel in its simplest form; shape is its shape channel and
///    catches a word drawn too small or offset. The letters channel aligns each letter key with
///    the path segment it is closest to, keeping the letters in order (a small dynamic program),
///    and takes the mean squared distance: it penalizes a word whose template is close overall
///    but has a letter the path never went near. The endpoint term reflects that people start and
///    end on the right keys more reliably than they hit the middle letters. The length term is
///    measured on a more heavily smoothed copy of the path so that jitter doesn't lengthen it.
///
/// The weights were tuned on synthetic swipes (see SwipeDecoderTests); they should be re-tuned
/// on recorded real swipes.
public struct SwipeDecoder: Sendable {
    public struct Candidate: Equatable, Sendable {
        public let word: String
        public let score: Double

        public init(word: String, score: Double) {
            self.word = word
            self.score = score
        }
    }

    /// The scoring weights; see the type's documentation for the formula.
    public struct Weights: Equatable, Sendable {
        public var location: Double
        public var shape: Double
        public var letters: Double
        public var length: Double
        public var endpoints: Double
        public var frequency: Double

        public init(location: Double, shape: Double, letters: Double, length: Double, endpoints: Double, frequency: Double) {
            self.location = location
            self.shape = shape
            self.letters = letters
            self.length = length
            self.endpoints = endpoints
            self.frequency = frequency
        }

        /// Tuned with the synthetic accuracy harness in SwipeDecoderTests.
        public static let tuned = Weights(location: 3, shape: 37, letters: 2, length: 9.4, endpoints: 1.8, frequency: 0.29)
    }

    /// Points per resampled path.
    static let sampleCount = 32
    /// Paths shorter than this (pitch units) are taps.
    static let minSwipeLength: Float = 0.5
    /// Raw points closer than this to the previous kept point are skipped (pitch units).
    static let minStep: Float = 0.12
    /// The cleaned path is redrawn with points about this far apart (pitch units), at most
    /// maxDensePoints of them, joined by a spline if splineInterpolation, then smoothed with
    /// smoothingPasses passes (lengthSmoothingPasses more for measuring its length).
    static let denseSpacing: Float = 0.1, maxDensePoints = 512
    static let splineInterpolation = true
    static let smoothingPasses = 1
    static let lengthSmoothingPasses = 3
    /// Keys within this distance of the path's start (end) may be the first (last) letter.
    static let endpointRadius: Float = 1.6
    /// The nearest keys to the start (end) are always considered, however far away.
    static let endpointNearest = 2
    /// Template length must be between pathLength * minLengthRatio - lengthSlack and
    /// pathLength * maxLengthRatio + lengthSlack.
    static let minLengthRatio: Float = 0.45, maxLengthRatio: Float = 2.2, lengthSlack: Float = 1.0
    /// Words whose mean location distance exceeds this (pitch units) are implausible.
    static let maxLocationDistance: Float = 1.6
    /// How many words survive the coarse pass.
    static let shortlistSize = 40

    public var weights: Weights

    // Keys, in pitch units.
    private let keyX: [Float], keyY: [Float]
    private let keyIndex: [Character: Int]
    private let scale: CGFloat                      // coordinate units per pitch

    // Templates, flattened. Template t's points are at t * sampleCount ..< (t + 1) * sampleCount.
    private let words: [String]
    private let tX: [Float], tY: [Float]
    private let tLength: [Float]
    private let tCentroidX: [Float], tCentroidY: [Float], tSize: [Float]
    private let tLogFreq: [Float]                   // ln(f / fMax) <= 0
    private let tLetterStart: [Int32]               // letters of t: tLetters[tLetterStart[t] ..< tLetterStart[t + 1]]
    private let tLetters: [Int32]
    /// Template indices by first key * keyCount + last key.
    private let buckets: [[Int32]]
    /// For a word whose path coincides exactly with another word's ("our"/"or": u lies on the
    /// line from o to r; "too"/"to"), the most frequent other word on that path; -1 if none.
    /// Geometry can't tell twins apart, so `decode` always offers the twin as an alternative.
    private let tTwin: [Int32]

    /// keyCenters: center of each letter key "a"..."z" (lowercase Characters) in the same coordinate
    /// space as the paths (y grows downward); pitch: key pitch (one key width) in that space.
    public init(lexicon: Lexicon, keyCenters: [Character: CGPoint], pitch: CGFloat) {
        self.init(lexicon: lexicon, keyCenters: keyCenters, pitch: pitch, weights: .tuned)
    }

    public init(lexicon: Lexicon, keyCenters: [Character: CGPoint], pitch: CGFloat, weights: Weights) {
        self.weights = weights
        let n = Self.sampleCount

        // Keys, sorted for determinism; lowercased; non-finite centers ignored.
        var keyIndex: [Character: Int] = [:]
        var rawKeys: [(Character, CGPoint)] = []
        for (ch, p) in keyCenters.sorted(by: { $0.key < $1.key }) where p.x.isFinite && p.y.isFinite {
            let lowered = String(ch).lowercased()
            let lower = lowered.count == 1 ? Character(lowered) : ch
            if keyIndex[lower] == nil {
                keyIndex[lower] = rawKeys.count
                rawKeys.append((lower, p))
            }
        }
        let scale = Self.validPitch(pitch, keys: rawKeys.map(\.1))
        self.scale = scale
        self.keyIndex = keyIndex
        let keyX = rawKeys.map { Float($0.1.x / scale) }, keyY = rawKeys.map { Float($0.1.y / scale) }
        self.keyX = keyX
        self.keyY = keyY
        let keyCount = rawKeys.count

        // One entry per word, ignoring case ("May"/"may" have the same path): the most
        // frequent spelling wins.
        var bestEntry: [String: Int] = [:]
        var unique: [Lexicon.Entry] = []
        for e in lexicon.entries where e.frequency.isFinite && e.frequency > 0 && !e.word.isEmpty {
            let key = e.word.lowercased()
            if let i = bestEntry[key] {
                if e.frequency > unique[i].frequency { unique[i] = e }
            } else {
                bestEntry[key] = unique.count
                unique.append(e)
            }
        }

        var words: [String] = [], logFreq: [Float] = []
        var tX: [Float] = [], tY: [Float] = [], tLength: [Float] = []
        var cX: [Float] = [], cY: [Float] = [], size: [Float] = []
        var letterStart: [Int32] = [0], letters: [Int32] = []
        var buckets = [[Int32]](repeating: [], count: keyCount * keyCount)
        words.reserveCapacity(unique.count)
        tX.reserveCapacity(unique.count * n)
        tY.reserveCapacity(unique.count * n)

        var seq: [Int] = [], px: [Float] = [], py: [Float] = []
        var maxLog = -Float.infinity
        for e in unique {
            // Letters with keys, repeats collapsed ("hello" -> h e l o, "don't" -> d o n t).
            seq.removeAll(keepingCapacity: true)
            for ch in e.word.lowercased() {
                guard let k = keyIndex[ch] else { continue }
                if seq.last != k { seq.append(k) }
            }
            guard seq.count >= 2 else { continue }   // fewer than 2 distinct points: tapped
            px.removeAll(keepingCapacity: true)
            py.removeAll(keepingCapacity: true)
            var pathLength: Float = 0
            for k in seq {
                if let x = px.last, let y = py.last { pathLength += ((keyX[k] - x) * (keyX[k] - x) + (keyY[k] - y) * (keyY[k] - y)).squareRoot() }
                px.append(keyX[k]); py.append(keyY[k])
            }
            guard pathLength > 1e-4 else { continue }   // distinct keys drawn at the same spot

            let t = Int32(words.count)
            words.append(e.word)
            let lf = Float(log(e.frequency))
            logFreq.append(lf)
            maxLog = max(maxLog, lf)
            let length = Self.resample(px, py, count: n, into: &tX, &tY)
            tLength.append(length)
            let (cx, cy, s) = Self.centroidAndSize(tX, tY, from: Int(t) * n, count: n)
            cX.append(cx); cY.append(cy); size.append(s)
            for k in seq { letters.append(Int32(k)) }
            letterStart.append(Int32(letters.count))
            buckets[seq[0] * keyCount + seq[seq.count - 1]].append(t)
        }
        if maxLog.isFinite { for i in logFreq.indices { logFreq[i] -= maxLog } }

        // Twins: templates in the same bucket that trace the same line. Two words do when
        // their key sequences are equal once every key lying on the straight line between its
        // neighbors is dropped (o-u-r is o-r; p-o-u-t is p-t).
        var twin = [Int32](repeating: -1, count: words.count)
        for bucket in buckets where bucket.count > 1 {
            var groups: [[Int32]: [Int32]] = [:]
            for t in bucket {
                let seq = letters[Int(letterStart[Int(t)])..<Int(letterStart[Int(t) + 1])]
                groups[Self.corners(seq, keyX, keyY), default: []].append(t)
            }
            for members in groups.values where members.count > 1 {
                let ranked = members.sorted { logFreq[Int($0)] != logFreq[Int($1)] ? logFreq[Int($0)] > logFreq[Int($1)] : $0 < $1 }
                twin[Int(ranked[0])] = ranked[1]
                for m in ranked.dropFirst() { twin[Int(m)] = ranked[0] }
            }
        }

        self.words = words
        self.tX = tX; self.tY = tY; self.tLength = tLength
        self.tCentroidX = cX; self.tCentroidY = cY; self.tSize = size
        self.tLogFreq = logFreq
        self.tLetterStart = letterStart; self.tLetters = letters
        self.buckets = buckets
        self.tTwin = twin
    }

    /// Number of swipeable words (templates).
    public var templateCount: Int { words.count }

    /// Best first, at most `limit`, no duplicate words. Empty if the path is too short to be a
    /// swipe or nothing is plausible.
    public func decode(_ path: [CGPoint], limit: Int = 3) -> [Candidate] {
        guard limit > 0, !words.isEmpty, let input = prepare(path) else { return [] }
        let n = Self.sampleCount
        let w = weights
        let keyCount = keyX.count

        // 2. Candidate first and last keys.
        let startKeys = nearbyKeys(input.x[0], input.y[0])
        let endKeys = nearbyKeys(input.x[n - 1], input.y[n - 1])
        let minLength = input.length * Self.minLengthRatio - Self.lengthSlack
        let maxLength = input.length * Self.maxLengthRatio + Self.lengthSlack
        let lnInput = log(max(input.length, 0.1))

        // 3. Coarse pass: location, endpoints, length and frequency, with early abandoning.
        var shortlist: [(score: Float, t: Int)] = []
        shortlist.reserveCapacity(Self.shortlistSize + 1)
        var threshold = -Float.infinity                // the shortlist's worst score once full
        let wLoc = Float(w.location), wFreq = Float(w.frequency), wLen = Float(w.length), wEnds = Float(w.endpoints)
        let maxLocSum = Self.maxLocationDistance * Float(n)
        input.x.withUnsafeBufferPointer { ux in
        input.y.withUnsafeBufferPointer { uy in
        tX.withUnsafeBufferPointer { tx in
        tY.withUnsafeBufferPointer { ty in
            for s in startKeys {
                for e in endKeys {
                    // Endpoints: squared distance from the path's ends to the first and last keys.
                    let sx = ux[0] - keyX[s], sy = uy[0] - keyY[s]
                    let ex = ux[n - 1] - keyX[e], ey = uy[n - 1] - keyY[e]
                    let ends = wEnds * (sx * sx + sy * sy + ex * ex + ey * ey)
                    for t32 in buckets[s * keyCount + e] {
                        let t = Int(t32)
                        let tl = tLength[t]
                        guard tl >= minLength, tl <= maxLength else { continue }
                        let lr = lnInput - log(tl)
                        let prior = wFreq * tLogFreq[t] - wLen * lr * lr - ends
                        // score = prior - wLoc * (sum / n)^2 must beat the threshold.
                        var limitSum = maxLocSum
                        if threshold > -Float.infinity {
                            let room = prior - threshold
                            if room <= 0 { continue }
                            limitSum = min(limitSum, Float(n) * (room / wLoc).squareRoot())
                        }
                        let base = t * n
                        var sum: Float = 0
                        var i = 0
                        while i < n {
                            let dx = ux[i] - tx[base + i], dy = uy[i] - ty[base + i]
                            sum += (dx * dx + dy * dy).squareRoot()
                            i += 1
                            if i & 7 == 0, sum > limitSum { break }
                        }
                        guard sum <= limitSum else { continue }
                        let loc = sum / Float(n)
                        let score = prior - wLoc * loc * loc
                        Self.insert((score, t), into: &shortlist, limit: Self.shortlistSize)
                        if shortlist.count == Self.shortlistSize { threshold = shortlist[shortlist.count - 1].score }
                    }
                }
            }
        }}}}
        guard !shortlist.isEmpty else { return [] }

        // 4. Full score: add the shape and letters channels.
        let wShape = Float(w.shape), wLetters = Float(w.letters)
        var dpPrev = [Float](repeating: 0, count: n - 1), dpCur = dpPrev
        var scored: [(candidate: Candidate, t: Int)] = []
        scored.reserveCapacity(shortlist.count)
        for (coarse, t) in shortlist {
            let base = t * n
            // Shape: both paths centered on their centroids and scaled to unit size.
            let ts = 1 / tSize[t], us = 1 / input.size
            var shapeSum: Float = 0
            for i in 0..<n {
                let dx = (input.x[i] - input.cx) * us - (tX[base + i] - tCentroidX[t]) * ts
                let dy = (input.y[i] - input.cy) * us - (tY[base + i] - tCentroidY[t]) * ts
                shapeSum += (dx * dx + dy * dy).squareRoot()
            }
            let shape = shapeSum / Float(n)
            let lettersMS = letterAlignment(t, input, &dpPrev, &dpCur)
            let score = coarse - wShape * shape * shape - wLetters * lettersMS
            scored.append((Candidate(word: words[t], score: Double(score)), t))
        }
        scored.sort { $0.candidate.score != $1.candidate.score ? $0.candidate.score > $1.candidate.score : $0.candidate.word < $1.candidate.word }
        var seen = Set<String>(), result: [Candidate] = []
        for c in scored where result.count < limit && seen.insert(c.candidate.word).inserted { result.append(c.candidate) }
        // The best word's twin (same line on the keyboard) is always offered as the first
        // alternative: it is the likeliest thing the swipe meant instead. It may be promoted
        // past words that scored higher; its reported score is then raised to theirs so that
        // the result stays ordered by score.
        if limit >= 2, let top = scored.first, tTwin[top.t] >= 0 {
            let twin = Int(tTwin[top.t]), word = words[twin]
            if result.count < 2 || result[1].word != word {
                let own = scored.first { $0.t == twin }?.candidate.score
                    ?? top.candidate.score + w.frequency * Double(tLogFreq[twin] - tLogFreq[top.t])
                result.removeAll { $0.word == word }
                let next = result.count > 1 ? result[1].score : -Double.infinity
                result.insert(Candidate(word: word, score: min(top.candidate.score, max(own, next))), at: 1)
                if result.count > limit { result.removeLast() }
            }
        }
        return result
    }

    /// `seq` without the keys that lie on the straight line between their neighbors, going
    /// the same way: what is left are the corners of the word's ideal path.
    private static func corners(_ seq: ArraySlice<Int32>, _ keyX: [Float], _ keyY: [Float]) -> [Int32] {
        var out: [Int32] = []
        out.reserveCapacity(seq.count)
        for k in seq {
            while out.count >= 2 {
                let a = Int(out[out.count - 2]), b = Int(out[out.count - 1]), c = Int(k)
                let abx = keyX[b] - keyX[a], aby = keyY[b] - keyY[a]
                let bcx = keyX[c] - keyX[b], bcy = keyY[c] - keyY[b]
                let cross = abx * bcy - aby * bcx, dot = abx * bcx + aby * bcy
                let scale = (abx * abx + aby * aby).squareRoot() * (bcx * bcx + bcy * bcy).squareRoot()
                guard dot > 0, abs(cross) <= 1e-3 * scale else { break }
                out.removeLast()
            }
            out.append(k)
        }
        return out
    }

    // MARK: - Path preparation

    private struct Prepared {
        var x: [Float], y: [Float]      // sampleCount points, pitch units
        var length: Float               // after cleaning, pitch units
        var cx: Float, cy: Float, size: Float
    }

    /// Step 1: drop non-finite points, skip points closer than minStep to the last kept one
    /// (keeping the true end point), redraw as a smoothed spline, reject taps, resample.
    private func prepare(_ path: [CGPoint]) -> Prepared? {
        var px: [Float] = [], py: [Float] = []
        px.reserveCapacity(path.count)
        py.reserveCapacity(path.count)
        var lastX: Float = 0, lastY: Float = 0, haveLast = false, lastSkipped = false
        let minStep2 = Self.minStep * Self.minStep
        for p in path {
            let x = Float(p.x / scale), y = Float(p.y / scale)
            guard x.isFinite, y.isFinite else { continue }
            if px.isEmpty {
                px.append(x); py.append(y)
            } else {
                let dx = x - px[px.count - 1], dy = y - py[py.count - 1]
                if dx * dx + dy * dy >= minStep2 {
                    px.append(x); py.append(y)
                    lastSkipped = false
                } else {
                    lastSkipped = true
                }
            }
            lastX = x; lastY = y; haveLast = true
        }
        // The end point matters: put it back, replacing a kept point too close to it.
        if haveLast, lastSkipped, lastX != px[px.count - 1] || lastY != py[py.count - 1] {
            if px.count >= 2 { px[px.count - 1] = lastX; py[py.count - 1] = lastY } else { px.append(lastX); py.append(lastY) }
        }
        guard px.count >= 2 else { return nil }
        var (sx, sy) = Self.densify(px, py)
        Self.smooth(&sx, &sy, passes: Self.smoothingPasses)
        var x: [Float] = [], y: [Float] = []
        x.reserveCapacity(Self.sampleCount)
        y.reserveCapacity(Self.sampleCount)
        let rawLength = Self.resample(sx, sy, count: Self.sampleCount, into: &x, &y)
        guard rawLength.isFinite, rawLength >= Self.minSwipeLength else { return nil }
        let (cx, cy, size) = Self.centroidAndSize(x, y, from: 0, count: Self.sampleCount)
        guard cx.isFinite, cy.isFinite, size.isFinite else { return nil }
        // Jitter makes a path look longer than it is, and the length channel is sensitive, so
        // the length is measured on a more heavily smoothed copy.
        Self.smooth(&sx, &sy, passes: Self.lengthSmoothingPasses)
        var length: Float = 0
        for i in 1..<sx.count {
            let dx = sx[i] - sx[i - 1], dy = sy[i] - sy[i - 1]
            length += (dx * dx + dy * dy).squareRoot()
        }
        return Prepared(x: x, y: y, length: max(length, Self.minSwipeLength), cx: cx, cy: cy, size: size)
    }

    /// Keys within endpointRadius of the point, plus the endpointNearest nearest keys.
    private func nearbyKeys(_ x: Float, _ y: Float) -> [Int] {
        var d: [(Float, Int)] = []
        d.reserveCapacity(keyX.count)
        for k in keyX.indices {
            let dx = keyX[k] - x, dy = keyY[k] - y
            d.append((dx * dx + dy * dy, k))
        }
        d.sort { $0.0 < $1.0 }
        let r2 = Self.endpointRadius * Self.endpointRadius
        var keys: [Int] = []
        for (i, (dist, k)) in d.enumerated() where i < Self.endpointNearest || dist <= r2 { keys.append(k) }
        return keys
    }

    // MARK: - Letters channel

    /// Aligns template t's letters, in order, with the input's segments so that the sum of squared
    /// letter-to-segment distances is minimal (letters may share a segment); returns the mean
    /// squared distance per letter, in pitch units squared.
    private func letterAlignment(_ t: Int, _ input: Prepared, _ prev: inout [Float], _ cur: inout [Float]) -> Float {
        let segs = Self.sampleCount - 1
        let start = Int(tLetterStart[t]), end = Int(tLetterStart[t + 1])
        for j in start..<end {
            let kx = keyX[Int(tLetters[j])], ky = keyY[Int(tLetters[j])]
            var best = Float.infinity
            for i in 0..<segs {
                let ax = input.x[i], ay = input.y[i]
                let dx = input.x[i + 1] - ax, dy = input.y[i + 1] - ay
                let len2 = dx * dx + dy * dy
                var u: Float = len2 > 0 ? ((kx - ax) * dx + (ky - ay) * dy) / len2 : 0
                u = min(max(u, 0), 1)
                let ex = ax + u * dx - kx, ey = ay + u * dy - ky
                let d2 = ex * ex + ey * ey
                // cur[i]: best cost with this letter on segment i; earlier letters on segments <= i.
                let c = j == start ? d2 : d2 + prev[i]
                best = min(best, c)
                cur[i] = best          // prefix minimum, ready to be the next letter's prev
            }
            swap(&prev, &cur)
        }
        return prev[segs - 1] / Float(end - start)
    }

    // MARK: - Geometry helpers

    /// Points about every `denseSpacing` along a centripetal Catmull-Rom spline through the
    /// points (a finger moves smoothly, so a sparse fast swipe is better joined by curves than by
    /// chords), or along straight segments if `splineInterpolation` is off.
    static func densify(_ xs: [Float], _ ys: [Float]) -> ([Float], [Float]) {
        let m = xs.count
        var lengths: [Float] = []
        var total: Float = 0
        for i in 1..<max(m, 1) {
            let dx = xs[i] - xs[i - 1], dy = ys[i] - ys[i - 1]
            lengths.append((dx * dx + dy * dy).squareRoot())
            total += lengths[i - 1]
        }
        guard m >= 2, total.isFinite, total > 0 else { return (xs, ys) }
        let h = max(denseSpacing, total / Float(maxDensePoints))
        var ox: [Float] = [xs[0]], oy: [Float] = [ys[0]]
        ox.reserveCapacity(Int(total / h) + m + 1)
        oy.reserveCapacity(Int(total / h) + m + 1)
        // Phantom end points: the first and last points reflected.
        func px(_ i: Int) -> Float { i < 0 ? 2 * xs[0] - xs[1] : i >= m ? 2 * xs[m - 1] - xs[m - 2] : xs[i] }
        func py(_ i: Int) -> Float { i < 0 ? 2 * ys[0] - ys[1] : i >= m ? 2 * ys[m - 1] - ys[m - 2] : ys[i] }
        for s in 0..<(m - 1) {
            let steps = max(1, min(maxDensePoints, Int((lengths[s] / h).rounded(.up))))
            // Knot intervals for the centripetal parametrization: sqrt of chord length.
            func knot(_ a: Int, _ b: Int) -> Float {
                let dx = px(b) - px(a), dy = py(b) - py(a)
                return max((dx * dx + dy * dy).squareRoot().squareRoot(), 1e-4)
            }
            let t1 = knot(s - 1, s), t2 = t1 + knot(s, s + 1), t3 = t2 + knot(s + 1, s + 2)
            for k in 1...steps {
                let u = Float(k) / Float(steps)
                if !splineInterpolation || k == steps {
                    ox.append(xs[s] + u * (xs[s + 1] - xs[s]))
                    oy.append(ys[s] + u * (ys[s + 1] - ys[s]))
                    continue
                }
                // Barry-Goldman pyramid with knots 0, t1, t2, t3, evaluated at t in t1...t2.
                let t = t1 + (t2 - t1) * u
                func lerp(_ a: Float, _ b: Float, _ ta: Float, _ tb: Float) -> Float { a + (b - a) * (t - ta) / (tb - ta) }
                func eval(_ p0: Float, _ p1: Float, _ p2: Float, _ p3: Float) -> Float {
                    let a1 = lerp(p0, p1, 0, t1), a2 = lerp(p1, p2, t1, t2), a3 = lerp(p2, p3, t2, t3)
                    return lerp(lerp(a1, a2, 0, t2), lerp(a2, a3, t1, t3), t1, t2)
                }
                ox.append(eval(px(s - 1), px(s), px(s + 1), px(s + 2)))
                oy.append(eval(py(s - 1), py(s), py(s + 1), py(s + 2)))
            }
        }
        return (ox, oy)
    }

    /// Smooths a polyline in place with `passes` passes of a [1 2 1] / 4 kernel; the end points
    /// stay put. On points `denseSpacing` apart this removes jitter but keeps the shape.
    static func smooth(_ xs: inout [Float], _ ys: inout [Float], passes: Int) {
        let n = xs.count
        guard n >= 3 else { return }
        for _ in 0..<passes {
            var prevX = xs[0], prevY = ys[0]
            for i in 1..<(n - 1) {
                let nx = 0.25 * prevX + 0.5 * xs[i] + 0.25 * xs[i + 1]
                let ny = 0.25 * prevY + 0.5 * ys[i] + 0.25 * ys[i + 1]
                prevX = xs[i]; prevY = ys[i]
                xs[i] = nx; ys[i] = ny
            }
        }
    }

    /// Appends `n` (>= 2) points spaced equally along the polyline (xs, ys) to outX/outY and
    /// returns the polyline's length. A zero-length polyline gives n copies of its first point.
    static func resample(_ xs: [Float], _ ys: [Float], count n: Int, into outX: inout [Float], _ outY: inout [Float]) -> Float {
        let m = xs.count
        var total: Float = 0
        for i in 1..<max(m, 1) {
            let dx = xs[i] - xs[i - 1], dy = ys[i] - ys[i - 1]
            total += (dx * dx + dy * dy).squareRoot()
        }
        guard m >= 2, total > 0, total.isFinite else {
            for _ in 0..<n { outX.append(xs.first ?? 0); outY.append(ys.first ?? 0) }
            return 0
        }
        let step = total / Float(n - 1)
        outX.append(xs[0]); outY.append(ys[0])
        var seg = 1, segStart: Float = 0
        func segLength(_ s: Int) -> Float {
            let dx = xs[s] - xs[s - 1], dy = ys[s] - ys[s - 1]
            return (dx * dx + dy * dy).squareRoot()
        }
        var segLen = segLength(1)
        for k in 1..<(n - 1) {
            let target = step * Float(k)
            while segStart + segLen < target, seg < m - 1 {
                segStart += segLen
                seg += 1
                segLen = segLength(seg)
            }
            let u = segLen > 0 ? min(max((target - segStart) / segLen, 0), 1) : 0
            outX.append(xs[seg - 1] + u * (xs[seg] - xs[seg - 1]))
            outY.append(ys[seg - 1] + u * (ys[seg] - ys[seg - 1]))
        }
        outX.append(xs[m - 1]); outY.append(ys[m - 1])
        return total
    }

    /// Centroid and size (the larger bounding-box side, at least half a pitch so that a tiny
    /// path isn't blown up into a shape) of `count` points starting at `from`.
    static func centroidAndSize(_ xs: [Float], _ ys: [Float], from: Int, count: Int) -> (Float, Float, Float) {
        var sx: Float = 0, sy: Float = 0
        var minX = Float.infinity, maxX = -Float.infinity, minY = Float.infinity, maxY = -Float.infinity
        for i in from..<(from + count) {
            sx += xs[i]; sy += ys[i]
            minX = min(minX, xs[i]); maxX = max(maxX, xs[i])
            minY = min(minY, ys[i]); maxY = max(maxY, ys[i])
        }
        return (sx / Float(count), sy / Float(count), max(maxX - minX, maxY - minY, 0.5))
    }

    /// Inserts into a list sorted best first, keeping at most `limit`.
    private static func insert(_ item: (score: Float, t: Int), into list: inout [(score: Float, t: Int)], limit: Int) {
        var i = list.count
        while i > 0, list[i - 1].score < item.score { i -= 1 }
        guard i < limit else { return }
        list.insert(item, at: i)
        if list.count > limit { list.removeLast() }
    }

    /// The pitch if usable; otherwise the median nearest-neighbor key distance; otherwise 1.
    private static func validPitch(_ pitch: CGFloat, keys: [CGPoint]) -> CGFloat {
        if pitch.isFinite, pitch > 0 { return pitch }
        var nearest: [CGFloat] = []
        for (i, a) in keys.enumerated() {
            var best = CGFloat.infinity
            for (j, b) in keys.enumerated() where i != j {
                let d = hypot(a.x - b.x, a.y - b.y)
                if d > 0 { best = min(best, d) }
            }
            if best.isFinite { nearest.append(best) }
        }
        guard !nearest.isEmpty else { return 1 }
        return nearest.sorted()[nearest.count / 2]
    }
}
