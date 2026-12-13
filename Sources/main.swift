// Stack — native window for the organizer, study planner and sorter.
//
// Starts ~/.local/bin/sorter_app.py (the engine: a small JSON server on 127.0.0.1 with a secret
// token) and shows SwiftUI screens beside a floating Liquid Glass sidebar. The screens and AppCore
// talk to the engine through StackAPI. Quitting the app stops the engine.
//
// Build: swiftc -O Sources/*.swift -o Stack

import Cocoa

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
