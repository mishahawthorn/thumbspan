import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    var isBuiltIn: Bool { CGDisplayIsBuiltin(displayID) != 0 }

    /// Points per physical millimeter, so key sizes can be specified in mm (thumb-sized keys
    /// stay thumb-sized regardless of the display scaling setting).
    var pointsPerMM: CGFloat {
        let mm = CGDisplayScreenSize(displayID)
        guard mm.width > 0, frame.width > 0 else { return 5 }
        // Displays can report nonsense sizes (projectors, some adapters); keep keys usable.
        return min(max(frame.width / mm.width, 2), 20)
    }

    /// The screen minus the camera housing strip at the top: where a panel may be placed.
    var usableFrame: CGRect {
        var f = frame
        f.size.height -= safeAreaInsets.top
        return f
    }

    /// The touchscreen is the built-in display; fall back to the main screen.
    static var keyboardScreen: NSScreen? {
        screens.first(where: \.isBuiltIn) ?? main ?? screens.first
    }
}
