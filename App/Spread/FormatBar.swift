import AppKit
import SwiftUI
import ZtickiesCore

/// The format bar under the editor (DESIGN.md 8.5): one glass capsule.
/// The colour dot turns the bar into the seven papers to choose from. The design asked for a glass popover;
/// glass may not sit on glass (2.1), so the bar itself changes instead.
struct FormatBar: View {
    @Environment(\.colorScheme) private var scheme
    let document: EditorDocument
    var isDone = false
    var canDeleteDone = false
    let act: (CardAction) -> Void
    @State private var choosingColour = false
    @State private var reminderAnchor = CGRect.zero

    var body: some View {
        // Sticky colours at "One colour" or "Random": a sticky's own colour cannot be chosen, so no dot, no papers.
        let choosingColour = choosingColour && Preferences.colourPicking
        return ZStack {
            tools
                .opacity(choosingColour ? 0 : 1)
                .allowsHitTesting(!choosingColour)
                .accessibilityHidden(choosingColour)
            if choosingColour { swatches.transition(.opacity) }
        }
        .animation(Motion.easeOut(Motion.values.fadeIn), value: choosingColour)
        .padding(.horizontal, Theme.formatBarInset)
        .frame(height: Theme.formatBarHeight)
        .chromeSurface(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Format bar")
    }

    /// The seven papers; the current one carries a check. A click on any of them brings the tools back.
    private var swatches: some View {
        HStack(spacing: Theme.formatBarGap) {
            button("chevron.backward", "Back to formatting", active: false) { choosingColour = false }
            rule
            ForEach(Array(NoteColor.allCases.enumerated()), id: \.offset) { index, color in
                Button {
                    choosingColour = false
                    if index != document.colorIndex { act(.color(color)) }
                    returnKeyboard()
                } label: {
                    Swatch(index: index, current: index == document.colorIndex, diameter: Theme.formatBarSwatch)
                        .frame(width: Theme.formatBarTarget, height: Theme.formatBarTarget)
                        .modifier(StickyButtonHighlight(ink: .primary, restingInk: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Theme.paperNames[index])
                .help(Theme.paperNames[index])
                .accessibilityAddTraits(index == document.colorIndex ? .isSelected : [])
                .help(Theme.paperNames[index])
            }
        }
    }

    private func returnKeyboard() {
        guard let text = document.textView else { return }
        if text.window?.firstResponder !== text, text.window?.attachedSheet == nil { text.window?.makeFirstResponder(text) }
    }

    private var tools: some View {
        let format = document.format
        return HStack(spacing: Theme.formatBarGap) {
            item("bold", "Bold", active: format.bold) { $0.toggleNoteBold(nil) }
            item("italic", "Italic", active: format.italic) { $0.toggleNoteItalic(nil) }
            item("underline", "Underline", active: format.underline) { $0.toggleNoteUnderline(nil) }
            item("strikethrough", "Strikethrough", active: format.strike) { $0.toggleNoteStrike(nil) }
            item("highlighter", "Highlight", active: format.highlight) { $0.toggleNoteHighlight(nil) }
            rule
            item("checklist", "Checklist", active: format.list == .checkbox) { $0.toggleNoteChecklist(nil) }
            item("list.bullet", "Bulleted list", active: format.list == .bullet) { $0.toggleNoteBullets(nil) }
            item("list.number", "Numbered list", active: format.list == .number) { $0.toggleNoteNumbers(nil) }
            rule
            item("link", "Link", active: false) { $0.editNoteLink(nil) }
            if !isDone {
                button(Theme.reminderGlyph, "Remind Me…", active: false) { act(.remind(reminderAnchor)) }
                    .onGeometryChange(for: CGRect.self) { [space = SpreadView.space] in $0.frame(in: .named(space)) }
                    action: { reminderAnchor = $0 }
            }
            rule
            if Preferences.colourPicking {
                Button { choosingColour = true } label: {
                    Circle().fill(Theme.paper(document.colorIndex, scheme))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(Theme.swatchEdge), lineWidth: Theme.swatchEdgeWidth))
                        .frame(width: Theme.formatBarDot, height: Theme.formatBarDot)
                        .frame(width: Theme.formatBarTarget, height: Theme.formatBarTarget)
                        .modifier(StickyButtonHighlight(ink: .primary, restingInk: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Colour: \(Theme.paperNames[document.colorIndex])")
                .help("Colour")
            }
            button(document.pinned ? "pin.fill" : "pin", document.pinned ? "Unpin" : "Pin", active: document.pinned) {
                act(.togglePin)
            }
            Menu {
                Button(isDone ? "Restore" : "Mark Done") { act(isDone ? .restoreDone : .markDone) }
                if !isDone { Button("Duplicate") { act(.duplicate) } }
                Button("Share…") { act(.share) }
                Button("Export as Markdown…") { act(.export(.markdown)) }
                Button("Export as Rich Text…") { act(.export(.rtf)) }
                if canDeleteDone && isDone {
                    Divider()
                    Button("Delete now", role: .destructive) { act(.deleteDone) }
                }
            } label: {
                glyph("ellipsis", active: false)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
            .help("More")
        }
    }

    private var rule: some View {
        Rectangle().fill(Theme.plainChromeStroke)
            .frame(width: Theme.plainChromeStrokeWidth, height: Theme.formatBarRule)
            .accessibilityHidden(true)
    }

    /// A text format: it acts on the live editor and hands the keyboard straight back to it.
    private func item(_ symbol: String, _ label: String, active: Bool,
                      _ action: @escaping (EditorTextView) -> Void) -> some View {
        button(symbol, label, active: active) {
            guard let text = document.textView else { return }
            action(text)
            if text.window?.firstResponder !== text, text.window?.attachedSheet == nil {
                text.window?.makeFirstResponder(text)
            }
        }
    }

    private func button(_ symbol: String, _ label: String, active: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(symbol, active: active) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
            .help(label)
    }

    private func glyph(_ symbol: String, active: Bool) -> some View {
        StickyControlGlyph(symbol: symbol, size: Theme.formatBarGlyph)
            .frame(width: Theme.formatBarTarget, height: Theme.formatBarTarget)
            // Active: ink at 14 % behind the glyph (8.5), the same weight as the highlighter.
            .background(RoundedRectangle(cornerRadius: Theme.formatBarActiveRadius, style: .continuous)
                .fill(Color.primary.opacity(active ? Theme.editorHighlightOpacity : 0)))
            .modifier(StickyButtonHighlight(ink: .primary, restingInk: 1))
    }
}
