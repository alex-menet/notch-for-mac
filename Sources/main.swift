import Cocoa

// Entry point: an app with no Dock icon.
// It is controlled from the notch, the menu bar icon and the settings window.
CrashReporter.install()
CrashReporter.symbolicatePending()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
