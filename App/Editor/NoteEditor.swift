import AppKit
import SwiftUI

/// SwiftUI owns the paper; AppKit owns text input, selection, IME and its native find bar.
struct NoteEditor: NSViewRepresentable {
    let document: EditorDocument
    let dark: Bool
    let insertionIndex: Int
    let viewportSize: CGSize
    let ready: (EditorTextView) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        #if DEBUG
        EditorCheck.focusStage("native creation begin")
        #endif
        let (scroll, text) = Self.native(document: document, dark: dark, viewportSize: viewportSize,
                                         padding: Theme.focusPadding)
        #if DEBUG
        EditorCheck.focusStage("native configured")
        FocusTrace.textView = text
        #endif
        text.onHeight = { [weak document, weak text] height in
            guard let document, abs(document.contentHeight - height) > 1 else { return }
            // Native layout callbacks can occur while SwiftUI is updating; publish on the next turn.
            DispatchQueue.main.async { [weak document, weak text] in
                // A height queued by an editor that Focus has since replaced must not resize the new one.
                guard let document, let text, document.textView === text else { return }
                document.contentHeight = height
                #if DEBUG
                EditorCheck.focusStage("height published")
                #endif
            }
        }
        text.onWindowReady = { [weak text, weak scroll, weak document] in
            #if DEBUG
            EditorCheck.focusStage("ready attempt window=\(text?.window != nil) current=\(document?.textView === text) width=\(scroll?.contentSize.width ?? -1)")
            #endif
            guard let text, let scroll, document?.textView === text, text.window != nil,
                  scroll.contentSize.width > 2 * Theme.focusPadding else { return }
            #if DEBUG
            FocusTrace.injectStall()
            #endif
            text.frame.size.width = scroll.contentSize.width
            text.sizeToFit()
            text.measureContent()
            text.setSelectedRange(NSRange(location: min(insertionIndex, (text.string as NSString).length), length: 0))
            ready(text)
            text.preparedForWindow = true
            #if DEBUG
            EditorCheck.focusStage("editor sized and ready")
            #endif
        }
        // Attachment can happen after makeNSView's first main-loop turn; native attachment/size events retry.
        text.scheduleWindowPreparation()
        return scroll
    }

    /// Both the board and the floating paper edit through the same native text view and draft.
    static func native(document: EditorDocument, dark: Bool, viewportSize: CGSize,
                       padding: CGFloat) -> (NSScrollView, EditorTextView) {
        let scroll = NSScrollView(frame: CGRect(origin: .zero, size: viewportSize))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // Overlay scrollers take no width. With the "always show scroll bars" setting, a legacy scroller
        // would narrow the text after Focus measured it at full width, and the card would open at the wrong height.
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        let text = EditorTextView(usingTextLayoutManager: true)
        text.frame = scroll.contentView.bounds
        text.configure(text: document.text, dark: dark, padding: padding)
        text.onChange = { [weak document] in document?.changed($0) }
        scroll.documentView = text
        document.textView = text
        text.onFormat = { [weak document, weak text] state in
            // Selection changes can arrive while SwiftUI is updating; publish on the next turn.
            DispatchQueue.main.async { [weak document, weak text] in
                guard let document, let text, document.textView === text, document.format != state else { return }
                document.format = state
            }
        }
        return (scroll, text)
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        document.textView?.setAppearance(dark: dark)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        guard let text = scroll.documentView as? EditorTextView else { return }
        text.onChange = nil
        text.onHeight = nil
        text.onFormat = nil
        text.onWindowReady = nil
        text.undoManager?.removeAllActions()
    }
}
