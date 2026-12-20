import AppKit
import ThumbspanCore

/// The stage's buttons, at the top of the screen and left out of recordings. The panel never
/// takes focus, so typing stays in the document.
@MainActor final class Controls: NSPanel {
    var onMode: ((KeyboardMode) -> Void)?
    var onRecord: (() -> Void)?
    var onClear: (() -> Void)?

    private static let modes: [(String, KeyboardMode)] = [
        ("Split", .split), ("Left", .oneHanded(.left)), ("Right", .oneHanded(.right)),
    ]
    private let layouts = NSSegmentedControl(labels: Controls.modes.map(\.0), trackingMode: .selectOne, target: nil, action: nil)
    private let recordButton = NSButton(title: "Record", target: nil, action: nil)
    private let clearButton = NSButton(title: "Clear", target: nil, action: nil)
    private let quitButton = NSButton(title: "Quit", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")

    var isBusy = false { didSet { updateButtons() } }
    var recording = false {
        didSet {
            recordButton.title = recording ? "Stop" : "Record"
            updateButtons()
        }
    }

    init(mode: KeyboardMode) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 76), styleMask: [.titled, .nonactivatingPanel, .utilityWindow],
                   backing: .buffered, defer: false)
        title = "Thumbspan Stage"
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        layouts.selectedSegment = Self.modes.firstIndex { $0.1 == mode } ?? 0
        for (control, action) in [(layouts, #selector(changeLayout)), (recordButton, #selector(record)),
                                  (clearButton, #selector(clear)), (quitButton, #selector(quit))] as [(NSControl, Selector)] {
            control.target = self
            control.action = action
            control.controlSize = .large
        }
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [layouts, recordButton, clearButton, quitButton])
        let stack = NSStackView(views: [row, status])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        contentView = stack
        status.widthAnchor.constraint(lessThanOrEqualToConstant: 700).isActive = true
    }

    override var canBecomeKey: Bool { false }

    func place(on screen: NSScreen) {
        layoutIfNeeded()
        setFrameOrigin(NSPoint(x: screen.frame.midX - frame.width / 2, y: screen.frame.maxY - frame.height - 60))
        orderFrontRegardless()
    }

    func say(_ text: String) {
        status.stringValue = text
        status.toolTip = text
    }

    private func updateButtons() {
        recordButton.isEnabled = !isBusy
        clearButton.isEnabled = !isBusy
        // Changing the layout restarts the keyboard, which would cut it out of the recording.
        layouts.isEnabled = !isBusy && !recording
    }

    @objc private func changeLayout() { onMode?(Self.modes[layouts.selectedSegment].1) }
    @objc private func record() { onRecord?() }
    @objc private func clear() { onClear?() }
    @objc private func quit() { NSApp.terminate(nil) }
}
