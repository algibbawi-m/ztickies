import AppKit

// AppKit owns the process and windows; SwiftUI draws their content.
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()
