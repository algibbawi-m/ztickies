// Debug-only receiver run on the unlocked Mac for the Accessibility check. All text is invented.
import AppKit

@MainActor
final class Receiver: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    private let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 560, height: 180),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
    )
    private let editor = NSTextView()
    private let original = "Before old after"
    private let mode = CommandLine.arguments.dropFirst().first ?? "insert"
    private var clipboardChangeCount = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Ztickies typing check"
        window.center()
        editor.frame = CGRect(x: 24, y: 24, width: 512, height: 132)
        editor.string = original
        editor.font = NSFont.systemFont(ofSize: 18)
        editor.isRichText = mode != "plain"
        editor.isEditable = mode != "read-only" && mode != "no-field"
        editor.delegate = self
        window.contentView?.addSubview(editor)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if mode == "no-field" {
            window.makeFirstResponder(nil)
        } else {
            window.makeFirstResponder(editor)
            editor.setSelectedRange(NSRange(location: 7, length: mode == "caret" ? 0 : 3))
        }
        // Read only the change counter, without opening or replacing any clipboard item.
        clipboardChangeCount = NSPasteboard.general.changeCount
        print("RECEIVER READY")
        fflush(nil)
    }

    func textDidChange(_ notification: Notification) {
        let suffix = mode == "caret" ? "old after" : " after"
        let expected = "Before mint lantern • café\nThe second line keeps the clipboard unchanged." + suffix
        print(editor.string == expected ? "RECEIVER EXACT MATCH" : "RECEIVER DIFFERS: \(editor.string.debugDescription)")
        print(NSPasteboard.general.changeCount == clipboardChangeCount
              ? "RECEIVER CLIPBOARD UNCHANGED" : "RECEIVER CLIPBOARD CHANGED")
        fflush(nil)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let receiver = Receiver()
app.delegate = receiver
app.run()
