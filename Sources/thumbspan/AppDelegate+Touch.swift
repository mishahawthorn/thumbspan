import AppKit
import ThumbspanCore

extension AppDelegate {
    /// Touch rules for less precise touches (tremor and the like). All off by default.
    func addTouchAccessibilityItems(to menu: NSMenu) {
        let rules = controller.touchRules

        let landed = item("Type Key Where Finger Lands", #selector(toggleTypeWhereLanded))
        landed.state = rules.typeWhereLanded ? .on : .off
        landed.toolTip = "The key under your finger when it touches down is typed, even if it slides before lifting."
        menu.addItem(landed)

        menu.addItem(choices("Ignore Brief Touches", TouchRules.briefTouchChoices, current: rules.ignoreBriefTouches,
                             action: #selector(setIgnoreBriefTouches(_:)),
                             tip: "A key counts only once held this long. You feel the click when it counts."))
        menu.addItem(choices("Ignore Repeated Taps", TouchRules.repeatedTapChoices, current: rules.ignoreRepeatedTaps,
                             action: #selector(setIgnoreRepeatedTaps(_:)),
                             tip: "Another press on the same key this soon after lifting is ignored."))
    }

    private func choices(_ title: String, _ values: [TimeInterval], current: TimeInterval,
                         action: Selector, tip: String) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.toolTip = tip
        let sub = NSMenu()
        for (i, v) in values.enumerated() {
            let it = item(v == 0 ? "Off" : "\(String(format: "%g", v)) s", action)
            it.tag = i
            it.state = abs(current - v) < 0.001 ? .on : .off
            sub.addItem(it)
        }
        parent.submenu = sub
        return parent
    }

    @objc private func toggleTypeWhereLanded() {
        controller.touchRules.typeWhereLanded.toggle()
    }

    @objc private func setIgnoreBriefTouches(_ sender: NSMenuItem) {
        guard TouchRules.briefTouchChoices.indices.contains(sender.tag) else { return }
        controller.touchRules.ignoreBriefTouches = TouchRules.briefTouchChoices[sender.tag]
    }

    @objc private func setIgnoreRepeatedTaps(_ sender: NSMenuItem) {
        guard TouchRules.repeatedTapChoices.indices.contains(sender.tag) else { return }
        controller.touchRules.ignoreRepeatedTaps = TouchRules.repeatedTapChoices[sender.tag]
    }
}
