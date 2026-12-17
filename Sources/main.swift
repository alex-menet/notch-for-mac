import Cocoa

// Entry point: an app with no window and no Dock icon,
// just an icon in the menu bar.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
