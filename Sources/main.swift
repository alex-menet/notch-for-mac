import Cocoa

// Point d'entrée : une appli sans fenêtre ni icône dans le Dock,
// seulement une icône dans la barre des menus.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
