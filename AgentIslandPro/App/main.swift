import AppKit

// AppKit lifecycle: the app is a menu bar utility with a floating island,
// so windows are created on demand by the app delegate.
let application = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
application.delegate = delegate
application.run()
