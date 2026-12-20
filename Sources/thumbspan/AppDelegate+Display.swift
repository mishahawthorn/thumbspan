import AppKit

extension AppDelegate {
    /// Larger Labels, and a line saying which of the system's display settings are being
    /// followed (they are read from System Settings, not set here).
    func addDisplayAccessibilityItems(to menu: NSMenu) {
        let larger = item("Larger Labels", #selector(toggleLargerLabels))
        larger.state = DisplayOptions.largerLabelsSetting ? .on : .off
        menu.addItem(larger)

        let o = DisplayOptions.current
        let followed = [(o.increaseContrast, "Increase Contrast"), (o.reduceTransparency, "Reduce Transparency"),
                        (o.differentiateWithoutColor, "Differentiate Without Color"),
                        (o.reduceMotion, "Reduce Motion")].filter(\.0).map(\.1)
        let status = NSMenuItem(title: followed.isEmpty ? "Following System Display Settings (none on)"
                                    : "Following: \(followed.joined(separator: ", "))",
                                action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(item("Display Settings…", #selector(openDisplaySettings)))
    }

    @objc private func toggleLargerLabels() {
        DisplayOptions.largerLabelsSetting.toggle()
    }

    @objc private func openDisplaySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?Seeing_Display") {
            NSWorkspace.shared.open(url)
        }
    }
}
