import AppKit
import SwiftUI
import ZtickiesCore

/// What the New Board name bar holds while it shows (visual pass block 1: making and editing boards). Its own
/// object, so a key press draws the bar again and not the whole spread.
@MainActor @Observable
final class BoardNameDraft {
    var text = BoardNameDraft.untitled
    static let untitled = "Untitled board"
}

/// New Board asks for the name in a glass capsule inside the spread, so the open board stays open: a plain bubble
/// with the first letter of what is typed, the field, and the round button that creates the board.
struct BoardNameBar: View {
    let draft: BoardNameDraft
    let created: (NSTextField) -> Void
    let accept: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: Theme.boardNameBarSpacing) {
            BoardLetterBubble(name: draft.text)
            BoardNameField(created: created, changed: { draft.text = $0 }, accept: accept, cancel: cancel)
            PlusButton(diameter: Theme.boardNameButton, glyph: Theme.boardNameButtonGlyph, symbol: "checkmark",
                       label: "Create board", action: accept)
        }
        .padding(.horizontal, Theme.boardNameBarInset)
        .frame(width: Theme.boardNameBarWidth, height: Theme.boardNameBarHeight)
        // The one true capsule for every layer, as the bubble and the button are: `Capsule()` is continuous, and its
        // flattened round ends read as a short straight edge (visual pass, design review).
        .chromeSurface(Capsule(style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New board")
    }

    /// Grows from its top-leading corner with a fade; goes with a fade. Reduce Motion: the fades only.
    static func transition(reduced: Bool) -> AnyTransition {
        let fadeIn = AnyTransition.opacity.animation(Motion.easeOut(Motion.boardNameAppear))
        let grow = AnyTransition.scale(scale: Theme.boardNameAppearScale, anchor: .topLeading)
            .combined(with: .opacity).animation(Motion.easeOut(Motion.boardNameAppear))
        return .asymmetric(insertion: reduced ? fadeIn : grow,
                           removal: AnyTransition.opacity.animation(Motion.easeOut(Motion.boardNameDisappear)))
    }
}

/// A board's plain bubble, as the toolbar draws one that is not open: its first letter on a faint fill.
struct BoardLetterBubble: View {
    let name: String

    var body: some View {
        let shape = Capsule(style: .circular)
        Text(BoardBubbleLayout.letter(for: name))
            .font(.system(size: Theme.bubbleLetterFont, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: Theme.bubble, height: Theme.bubble)
            .background(shape.fill(Color.primary.opacity(Theme.bubbleFill)))
            .overlay(shape.strokeBorder(Color.primary.opacity(Theme.increasedContrast ? Theme.bubbleContrastStroke : 0),
                                        lineWidth: Theme.bubbleStrokeWidth))
            .accessibilityHidden(true)
    }
}

/// The name bar's field: an AppKit text field, as the search field is, so dictation into text fields reaches it.
private struct BoardNameField: NSViewRepresentable {
    let created: (NSTextField) -> Void
    let changed: (String) -> Void
    let accept: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(changed: changed, accept: accept, cancel: cancel) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: BoardNameDraft.untitled)
        field.placeholderString = "Board name"
        field.font = .systemFont(ofSize: Theme.boardNameFont)
        field.setAccessibilityLabel("Board name")
        field.usesSingleLineMode = true
        field.cell?.lineBreakMode = .byTruncatingTail
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        created(field)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.changed = changed
        context.coordinator.accept = accept
        context.coordinator.cancel = cancel
        created(nsView)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var changed: (String) -> Void
        var accept: () -> Void
        var cancel: () -> Void
        init(changed: @escaping (String) -> Void, accept: @escaping () -> Void, cancel: @escaping () -> Void) {
            self.changed = changed
            self.accept = accept
            self.cancel = cancel
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            changed(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                // Return while an input method is still composing belongs to the input method.
                if textView.hasMarkedText() { return false }
                accept()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                if textView.hasMarkedText() { return false }
                cancel()
                return true
            default:
                return false
            }
        }
    }
}
