import AppKit
import Backdrop
import ThumbspanCore

/// `thumbspan --render-preview <dir>`: draws every layout and layer into PNGs, using the same
/// renderer as the live panels. For checking layout and drawing without touching
/// anything on screen.
enum PreviewRenderer {
    struct RenderError: Error, CustomStringConvertible {
        let description: String
    }

    /// Display variants written as `<variant>/...` beside the standard images, one folder each.
    static let variants: [(name: String, options: DisplayOptions)] = [
        ("increase-contrast", DisplayOptions(increaseContrast: true)),
        ("reduce-transparency", DisplayOptions(reduceTransparency: true)),
        ("differentiate-without-color", DisplayOptions(differentiateWithoutColor: true)),
        ("larger-labels", DisplayOptions(largerLabels: true)),
        ("contrast-larger-labels", DisplayOptions(increaseContrast: true, largerLabels: true)),
        ("all", DisplayOptions(increaseContrast: true, reduceTransparency: true, differentiateWithoutColor: true,
                               reduceMotion: true, largerLabels: true)),
    ]

    /// Standard images in `dir`, then each display variant in a subfolder, then Larger Labels at
    /// the smallest Key Size (5 pt per mm, as on a 14-inch screen), where overflow would show first.
    static func render(to dir: URL, pitch: CGFloat = 50) throws {
        try renderAll(to: dir, pitch: pitch, options: .standard)
        for v in variants {
            try renderAll(to: dir.appendingPathComponent(v.name), pitch: pitch, options: v.options)
        }
        let smallest = CGFloat(KeyboardController.sizes[0].mm) * 5
        try renderAll(to: dir.appendingPathComponent("larger-labels-smallest"), pitch: smallest.rounded(),
                      options: DisplayOptions(increaseContrast: true, largerLabels: true))
    }

    private static func renderAll(to dir: URL, pitch: CGFloat, options: DisplayOptions) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cases: [(name: String, layer: Layer, shift: ShiftState, pressed: [String])] = [
            ("letters", .letters, .off, ["f", "j"]),
            ("letters-shift", .letters, .once, []),
            ("letters-capslock", .letters, .locked, []),
            ("numbers", .numbers, .off, []),
            ("symbols", .symbols, .off, []),
            // ⌘ pressed: how a latched ⌘ looks.
            ("controls", .controls, .off, ["⌘ command"]),
        ]
        for c in cases {
            let halves = Side.allCases.map { PanelGeometry.split(c.layer, $0, pitch: pitch) }
            let margin: CGFloat = 24
            let middle: CGFloat = 160
            let width = halves[0].size.width + middle + halves[1].size.width + margin * 2
            let height = max(halves[0].size.height, halves[1].size.height) + margin * 2
            let png = try image(width: width, height: height) {
                NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.52, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: width, height: height).fill()
                var x = margin
                for g in halves {
                    let pressed = Set(g.keys.indices.filter { !g.keys[$0].isGhost && c.pressed.contains(g.keys[$0].spec.label) })
                    NSGraphicsContext.saveGraphicsState()
                    let t = NSAffineTransform()
                    t.translateX(by: x, yBy: height - margin - g.size.height)
                    t.concat()
                    KeyboardRenderer.draw(g, shift: c.shift, highlighted: pressed, bounds: CGRect(origin: .zero, size: g.size),
                                          options: options)
                    NSGraphicsContext.restoreGraphicsState()
                    x += g.size.width + middle
                }
            }
            try png.write(to: dir.appendingPathComponent("\(c.name).png"))
        }
        try renderOneHanded(to: dir, pitch: (pitch * CGFloat(KeyboardController.oneHandedScale)).rounded(), options: options)
    }

    /// The one-handed keyboard per layer; the letters image shows a swipe trail for "hello"
    /// and the suggestion strip as it looks after the swipe.
    private static func renderOneHanded(to dir: URL, pitch: CGFloat, options: DisplayOptions) throws {
        for layer in Layer.allCases {
            let g = PanelGeometry.oneHanded(layer, .right, pitch: pitch)
            var trail: [CGPoint] = []
            var suggestions: [String] = []
            if layer == .letters {
                let center: (String) -> CGPoint? = { l in g.keys.first { $0.spec.label == l }.map { CGPoint(x: $0.cell.midX, y: $0.cell.midY) } }
                trail = ["h", "e", "l", "o"].compactMap(center)
                suggestions = ["gello", "hello", "jello"]
            }
            let margin: CGFloat = 24
            let width = g.size.width + margin * 2, height = g.size.height + margin * 2
            let png = try image(width: width, height: height) {
                NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.52, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: width, height: height).fill()
                NSGraphicsContext.saveGraphicsState()
                let t = NSAffineTransform()
                t.translateX(by: margin, yBy: margin)
                t.concat()
                KeyboardRenderer.draw(g, shift: .off, highlighted: [], bounds: CGRect(origin: .zero, size: g.size),
                                      suggestions: suggestions, trail: trail, options: options)
                NSGraphicsContext.restoreGraphicsState()
            }
            try png.write(to: dir.appendingPathComponent("one-handed-\(layer.rawValue).png"))
        }
    }

    // MARK: README images

    /// `thumbspan --render-docs <dir>`: the keyboard at true scale on a mock 14-inch desktop
    /// (1512 pt wide, 5 pt per mm), cropped to the lower part of the screen. Drawn with the
    /// same renderer as the live panels; the desktop and window behind are stand-ins.
    static func renderDocs(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ppm: CGFloat = 5
        let canvas = CGSize(width: 1512, height: 600)
        let pitch = (10 * ppm).rounded()
        func place(_ g: PanelGeometry, _ side: Side) -> CGPoint {
            CGPoint(x: side == .left ? 6 * ppm : canvas.width - 6 * ppm - g.size.width,
                    y: canvas.height - 18 * ppm - g.size.height)
        }
        func panel(_ g: PanelGeometry, at origin: CGPoint, pressed: [String] = [], suggestions: [String] = [], trail: [CGPoint] = []) {
            let held = Set(g.keys.indices.filter { !g.keys[$0].isGhost && pressed.contains(g.keys[$0].spec.label) })
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.35)
            shadow.shadowBlurRadius = 24
            shadow.shadowOffset = NSSize(width: 0, height: -8)
            shadow.set()
            let t = NSAffineTransform()
            t.translateX(by: origin.x, yBy: origin.y)
            t.concat()
            KeyboardRenderer.draw(g, shift: .off, highlighted: held, bounds: CGRect(origin: .zero, size: g.size),
                                  suggestions: suggestions, trail: trail)
            NSGraphicsContext.restoreGraphicsState()
        }

        // 1x keeps the files small; at README width that is still sharper than 1:1.
        let split = try image(width: canvas.width, height: canvas.height, scale: 1) {
            desktop(canvas, text: "Typed with two thumbs")
            for side in Side.allCases {
                let g = PanelGeometry.split(.letters, side, pitch: pitch)
                panel(g, at: place(g, side), pressed: side == .left ? ["s"] : [])
            }
        }
        try split.write(to: dir.appendingPathComponent("split.png"))

        let one = try image(width: canvas.width, height: canvas.height, scale: 1) {
            desktop(canvas, text: "Swipe a word: hello")
            let g = PanelGeometry.oneHanded(.letters, .right, pitch: (pitch * CGFloat(KeyboardController.oneHandedScale)).rounded())
            let c = g.letterCenters()
            panel(g, at: place(g, .right), suggestions: ["jello", "hello", "help"],
                  trail: SwipePath(through: "helo".compactMap { c[$0] }).points)
        }
        try one.write(to: dir.appendingPathComponent("one-handed.png"))
    }

    /// The stand-in desktop with one line of text.
    private static func desktop(_ size: CGSize, text: String) {
        Backdrop.drawWallpaper(in: NSRect(origin: .zero, size: size))
        let window = NSRect(x: (size.width - 700) / 2, y: 44, width: 700, height: size.height)
        Backdrop.drawWindow(window)
        Backdrop.drawText(text, selection: NSRange(location: text.utf16.count, length: 0), in: window)
    }

    /// Renders into a top-left-origin context at `scale` pixels per point.
    static func image(width: CGFloat, height: CGFloat, scale: CGFloat = 2, draw: () -> Void) throws -> Data {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let base = NSGraphicsContext(bitmapImageRep: rep) else {
            throw RenderError(description: "could not create bitmap")
        }
        let cg = base.cgContext
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: 0, y: height)
        cg.scaleBy(x: 1, y: -1)
        let flipped = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flipped
        draw()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw RenderError(description: "could not encode PNG")
        }
        return data
    }
}
