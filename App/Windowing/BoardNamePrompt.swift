import AppKit

/// The standard name prompt stays on the normal event loop while speech recognition finishes.
@MainActor
final class BoardNamePrompt: NSObject, NSWindowDelegate {
    private let alert = NSAlert()
    private let field = NSTextField(string: "Untitled board")
    private var completion: ((String?) -> Void)?

    init(completion: @escaping (String?) -> Void) {
        self.completion = completion
        super.init()
        alert.messageText = "New Board"
        field.usesSingleLineMode = true
        field.setAccessibilityLabel("Board name")
        field.sizeToFit()
        field.frame.size.width = Theme.boardsEditorWidth / 2
        alert.accessoryView = field
        let create = alert.addButton(withTitle: "Create")
        let cancel = alert.addButton(withTitle: "Cancel")
        // The modeless path does not call runModal(), which normally lays out the controls.
        alert.layout()
        create.target = self
        create.action = #selector(accept)
        cancel.target = self
        cancel.action = #selector(cancelPrompt)
        cancel.keyEquivalent = "\u{1B}"
        let window = alert.window
        window.initialFirstResponder = field
        window.delegate = self
        // The name field must be reachable over a board on a full-screen app.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior.insert(.fullScreenAuxiliary)
    }

    func show() {
        NSApp.activate()
        let window = alert.window
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        field.selectText(nil)
    }

    @objc private func accept() {
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        finish(name.isEmpty ? "Untitled board" : name)
    }

    @objc func cancelPrompt() { finish(nil) }

    func windowWillClose(_ notification: Notification) { finish(nil) }

    private func finish(_ name: String?) {
        guard let completion else { return }
        self.completion = nil
        alert.window.orderOut(nil)
        completion(name)
    }
}
