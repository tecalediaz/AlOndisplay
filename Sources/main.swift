import Cocoa

MainActor.assumeIsolated {
    let app = NSApplication.shared
    // NSApplication keeps a weak delegate; this stays alive because run() never returns.
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
