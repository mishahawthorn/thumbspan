import AppKit

let app = NSApplication.shared
let delegate = StageDelegate(StageOptions(CommandLine.arguments))
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
