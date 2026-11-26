import AppKit

@MainActor
enum MainMenu {
    static func install() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu(title: "Ztickies")
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Ztickies", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: #selector(EditorTextView.undo(_:)), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: #selector(EditorTextView.redo(_:)), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let plain = edit.addItem(withTitle: "Paste Plain Text", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
        plain.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Find in Sticky", action: #selector(EditorTextView.findInNote(_:)), keyEquivalent: "f")
        editItem.submenu = edit
        main.addItem(editItem)
        let formatItem = NSMenuItem()
        let format = NSMenu(title: "Format")
        for (title, action, key, shift) in [
            ("Bold", #selector(EditorTextView.toggleNoteBold(_:)), "b", false),
            ("Italic", #selector(EditorTextView.toggleNoteItalic(_:)), "i", false),
            ("Underline", #selector(EditorTextView.toggleNoteUnderline(_:)), "u", false),
            ("Strikethrough", #selector(EditorTextView.toggleNoteStrike(_:)), "x", true),
            ("Highlight", #selector(EditorTextView.toggleNoteHighlight(_:)), "h", true),
            ("Link", #selector(EditorTextView.editNoteLink(_:)), "k", false),
            ("Checklist", #selector(EditorTextView.toggleNoteChecklist(_:)), "l", true),
            ("Bulleted List", #selector(EditorTextView.toggleNoteBullets(_:)), "7", true),
            ("Numbered List", #selector(EditorTextView.toggleNoteNumbers(_:)), "9", true),
            ("Tick or Untick", #selector(EditorTextView.toggleNoteTick(_:)), "u", true)
        ] {
            let item = format.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = shift ? [.command, .shift] : .command
        }
        formatItem.submenu = format
        main.addItem(formatItem)
        NSApp.mainMenu = main
    }
}
