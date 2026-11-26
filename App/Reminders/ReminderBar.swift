import AppKit
import SwiftUI
import ZtickiesCore

/// The times the Remind Me bar offers, in its chip order: the date found in the note when there is one, then the
/// three quick choices, then "Other…", which shows the date picker.
enum ReminderChoice: Hashable {
    case found, laterToday, tomorrow, nextWeek, other

    var quick: ReminderQuickChoice? {
        switch self {
        case .laterToday: .laterToday
        case .tomorrow: .tomorrow
        case .nextWeek: .nextWeek
        case .found, .other: nil
        }
    }
}

/// What the Remind Me bar holds while it shows (visual pass block 2: Reminders). Nothing is written until Add.
@MainActor @Observable
final class ReminderForm {
    let noteID: UUID
    /// The card the bar belongs to: it stays lifted while the bar shows.
    let cardID: String
    var title: String
    let foundDate: Date?
    var choice: ReminderChoice
    /// The date picker's time, under "Other…".
    var otherDate: Date
    var adding = false
    /// Reminders access has not been granted yet: the bar says what Ztickies does with it.
    let showsPrivacy: Bool
    /// The sticky's place on the board, in the window's top-left coordinates: the editor in Focus, else the card.
    let sticky: CGRect
    /// The bar sits above the sticky: chosen when it opens, kept while it grows.
    var above = false
    /// As wide as its chips need, at least `Theme.reminderBarMinWidth`; it does not change while the bar shows.
    let width: CGFloat
    /// As SwiftUI measured it; an estimate until then.
    var height: CGFloat
    @ObservationIgnored private let quickDates: [ReminderChoice: Date]

    init(note: UUID, cardID: String, suggestion: ReminderSuggestion, sticky: CGRect, showsPrivacy: Bool,
         now: Date = Date()) {
        noteID = note
        self.cardID = cardID
        title = suggestion.title
        let found = suggestion.hasDetectedDate ? suggestion.date : nil
        foundDate = found
        // Exactly one time is chosen: the found date, else Tomorrow (the suggestion's own default).
        choice = suggestion.hasDetectedDate ? .found : .tomorrow
        otherDate = suggestion.date
        self.showsPrivacy = showsPrivacy
        self.sticky = sticky
        var dates: [ReminderChoice: Date] = [:]
        for choice in [ReminderChoice.laterToday, .tomorrow, .nextWeek] {
            if let quick = choice.quick { dates[choice] = quick.date(after: now) }
        }
        quickDates = dates
        let labels = Self.choices(found: found).map { Self.label($0, found: found) }
        width = ReminderBarMetrics.width(chips: labels)
        height = ReminderBarMetrics.estimatedHeight(privacy: showsPrivacy)
    }

    var hasDetectedDate: Bool { foundDate != nil }
    var choices: [ReminderChoice] { Self.choices(found: foundDate) }
    /// The chosen time.
    var date: Date { date(of: choice) }
    var canAdd: Bool { !adding && date > Date() }

    func date(of choice: ReminderChoice) -> Date {
        switch choice {
        case .found: foundDate ?? otherDate
        case .other: otherDate
        default: quickDates[choice] ?? otherDate
        }
    }

    func label(of choice: ReminderChoice) -> String { Self.label(choice, found: foundDate) }

    private static func choices(found: Date?) -> [ReminderChoice] {
        (found == nil ? [] : [.found]) + [.laterToday, .tomorrow, .nextWeek, .other]
    }

    private static func label(_ choice: ReminderChoice, found: Date?) -> String {
        switch choice {
        case .found: found.map { ReminderTimeText.short($0) } ?? ""
        case .other: "Other…"
        default: choice.quick?.title ?? ""
        }
    }
}

/// The bar on its way out, drawn as a picture: into the card's bell after Add, or in place after a cancel.
struct ReminderLeaving: Identifiable {
    let id: Int
    let form: ReminderForm
    let frame: CGRect
    let above: Bool
    /// Where the card's bell is, in the window's top-left coordinates; nil for a plain fade.
    let target: CGPoint?
    /// The card whose bell waits for the bar to arrive, then fades in and pulses. Nil under Reduce Motion.
    let bellCardID: String?
    let reduced: Bool

    var duration: TimeInterval {
        if reduced { return Motion.reminderBarReducedFade }
        return target == nil ? Motion.reminderBarCancel : Motion.reminderBarShrink
    }

    /// The bell's place as a share of the bar: the bar shrinks about it, so it moves there as it shrinks.
    var anchor: UnitPoint {
        guard let target, frame.width > 0, frame.height > 0 else { return .center }
        return UnitPoint(x: (target.x - frame.minX) / frame.width, y: (target.y - frame.minY) / frame.height)
    }
}

/// Remind Me… on a sticky (visual pass block 2: Reminders): a glass bar under the sticky, made of the app's own
/// parts. A bell, the title as plain text, and the name bar's round button; the chosen time in words; the time
/// chips; under "Other…" a date picker; and the privacy line until access is granted.
struct ReminderBar: View {
    let form: ReminderForm
    let reduced: Bool
    /// False for the picture of the bar on its way out: plain text in the field's place, and nothing answers.
    var live = true
    var titleCreated: (NSTextField) -> Void = { _ in }
    var add: () -> Void = {}
    var cancel: () -> Void = {}

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.reminderBarRadius, style: .continuous)
        VStack(alignment: .leading, spacing: Theme.reminderBarLineGap) {
            HStack(spacing: Theme.reminderBarSpacing) {
                Image(systemName: Theme.reminderBarGlyph)
                    .font(.system(size: Theme.reminderBarGlyphFont))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                if live {
                    ReminderTitleField(title: form.title, created: titleCreated, changed: { form.title = $0 },
                                       accept: add, cancel: cancel)
                } else {
                    Text(form.title)
                        .font(.system(size: Theme.reminderBarTitleFont))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                PlusButton(diameter: Theme.reminderBarButton, glyph: Theme.reminderBarButtonGlyph, symbol: "checkmark",
                           label: "Add reminder", action: add)
                    // Not in the future: the button is dimmed and does nothing.
                    .opacity(form.date > Date() ? 1 : Theme.reminderBarAddingOpacity)
                    .disabled(form.date <= Date())
            }
            // The chosen time in words; it cross-fades when the choice changes.
            ZStack(alignment: .leading) {
                Text(ReminderTimeText.long(form.date))
                    .id(form.date)
                    .transition(.opacity)
            }
            .font(.system(size: Theme.reminderBarTimeFont))
            .foregroundStyle(.secondary)
            .animation(Motion.easeOut(Motion.reminderTimeFade), value: form.date)
            HStack(spacing: Theme.reminderChipGap) {
                ForEach(form.choices, id: \.self) { choice in
                    ReminderChip(title: form.label(of: choice), value: ReminderTimeText.long(form.date(of: choice)),
                                 chosen: form.choice == choice) { choose(choice) }
                }
            }
            if form.choice == .other {
                picker
                    .transition(reduced ? .opacity.animation(Motion.easeOut(Motion.reminderGrowReducedFade)) : .opacity)
            }
            if form.showsPrivacy {
                Text("Ztickies only adds this. It reads nothing.")
                    .font(.system(size: Theme.reminderBarPrivacyFont))
                    .foregroundStyle(Color.primary.opacity(Theme.quietChipLabel))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // While the add is in flight the bar is dimmed and takes nothing.
        .opacity(form.adding ? Theme.reminderBarAddingOpacity : 1)
        .animation(Motion.easeOut(Motion.values.fadeIn), value: form.adding)
        .disabled(form.adding || !live)
        .padding(Theme.reminderBarInset)
        .frame(width: form.width, alignment: .leading)
        .chromeSurface(shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reminder")
    }

    /// Under "Other…": a month to pick the day in, and the time as plain numbers in a chip. No clock face, no
    /// stepper and no box of their own: they sit on the bar's glass as the chips do.
    private var picker: some View {
        HStack(alignment: .top, spacing: Theme.reminderPickerGap) {
            ReminderDateControl(date: Bindable(form).otherDate, calendar: true)
                .fixedSize()
            VStack(alignment: .leading, spacing: Theme.reminderChipTickGap) {
                Text("Time")
                    .font(.system(size: Theme.reminderBarTimeFont))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                ReminderDateControl(date: Bindable(form).otherDate, calendar: false)
                    .fixedSize()
                    .padding(.horizontal, Theme.reminderChipPadding)
                    .frame(height: Theme.reminderChipHeight)
                    .background(Capsule(style: .circular).fill(Color.primary.opacity(Theme.reminderChipFill)))
                    .overlay(Capsule(style: .circular)
                        .strokeBorder(Color.primary.opacity(Theme.increasedContrast ? Theme.bubbleContrastStroke : 0),
                                      lineWidth: Theme.bubbleStrokeWidth))
            }
        }
    }

    /// "Other…" grows the bar on the spring to show the picker, starting from the time chosen before it.
    /// Reduce Motion: the picker fades in.
    private func choose(_ choice: ReminderChoice) {
        guard choice != form.choice else { return }
        if choice == .other { form.otherDate = form.date }
        if reduced {
            form.choice = choice
        } else {
            withAnimation(Motion.spring(Motion.reminderGrow)) { form.choice = choice }
        }
    }

    /// Grows from the edge next to the sticky with a fade. Reduce Motion: the fade only. It goes at once: the
    /// picture of it (`ReminderLeaving`) does the leaving.
    static func transition(reduced: Bool, above: Bool) -> AnyTransition {
        let fadeIn = AnyTransition.opacity.animation(Motion.easeOut(Motion.reminderBarAppear))
        let grow = AnyTransition.scale(scale: Theme.reminderBarAppearScale, anchor: above ? .bottom : .top)
            .combined(with: .opacity).animation(Motion.easeOut(Motion.reminderBarAppear))
        return .asymmetric(insertion: reduced ? fadeIn : grow, removal: .identity)
    }
}

/// One time to choose, drawn as the bubbles are: the chosen one filled, with a tick; the others quiet.
private struct ReminderChip: View {
    let title: String
    /// The full date, for VoiceOver.
    let value: String
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        let shape = Capsule(style: .circular)
        Button(action: action) {
            HStack(spacing: Theme.reminderChipTickGap) {
                if chosen {
                    Image(systemName: Theme.reminderChipTick)
                        .font(.system(size: Theme.reminderChipTickFont, weight: .bold))
                        .accessibilityHidden(true)
                }
                Text(title).lineLimit(1)
            }
            .font(.system(size: Theme.reminderChipFont, weight: .medium))
            .foregroundStyle(chosen ? Color.primary : Color.primary.opacity(Theme.quietChipLabel))
            .padding(.horizontal, Theme.reminderChipPadding)
            .frame(height: Theme.reminderChipHeight)
            .background(shape.fill(Color.primary.opacity(chosen ? Theme.reminderChipChosenFill : Theme.reminderChipFill)))
            // Increase Contrast: every chip gets the bubbles' edge, so a quiet one still reads as a button.
            .overlay(shape.strokeBorder(Color.primary.opacity(Theme.increasedContrast ? Theme.bubbleContrastStroke : 0),
                                        lineWidth: Theme.bubbleStrokeWidth))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .help(value)
    }
}

/// One half of the "Other…" picker: the month (`calendar`) or the time as plain numbers. AppKit's own date
/// picker with its bezel and background off, so it sits on the bar's glass. Both halves edit the same date: the
/// month changes the day and keeps the time, the numbers change the time and keep the day.
private struct ReminderDateControl: NSViewRepresentable {
    @Binding var date: Date
    let calendar: Bool

    func makeCoordinator() -> Coordinator { Coordinator(date: $date) }

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = calendar ? .clockAndCalendar : .textField
        picker.datePickerElements = calendar ? [.yearMonthDay] : [.hourMinute]
        picker.isBezeled = false
        picker.isBordered = false
        picker.drawsBackground = false
        picker.font = .systemFont(ofSize: Theme.reminderBarTitleFont)
        picker.focusRingType = .none
        // A reminder is for later: no day before today.
        picker.minDate = calendar ? Calendar.current.startOfDay(for: Date()) : nil
        picker.dateValue = date
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.changed(_:))
        picker.setAccessibilityLabel(calendar ? "Date" : "Time")
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.date = $date
        if picker.dateValue != date { picker.dateValue = date }
    }

    @MainActor
    final class Coordinator: NSObject {
        var date: Binding<Date>
        init(date: Binding<Date>) { self.date = date }
        @objc func changed(_ picker: NSDatePicker) { date.wrappedValue = picker.dateValue }
    }
}

/// The bar's size from the type it holds, measured in AppKit so it is known before SwiftUI draws it.
@MainActor
enum ReminderBarMetrics {
    static func width(chips labels: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: Theme.reminderChipFont, weight: .medium)
        let words = labels.reduce(CGFloat(0)) { total, label in
            // A little slack: SwiftUI and AppKit round text widths a little differently.
            total + ceil((label as NSString).size(withAttributes: [.font: font]).width) + Theme.reminderChipSlack
                + 2 * Theme.reminderChipPadding
        }
        let tick = NSImage(systemSymbolName: Theme.reminderChipTick, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.reminderChipTickFont, weight: .bold))?.size.width ?? Theme.reminderChipTickFont
        let gaps = CGFloat(max(0, labels.count - 1)) * Theme.reminderChipGap
        let row = words + gaps + ceil(tick) + Theme.reminderChipTickGap
        return max(Theme.reminderBarMinWidth, ceil(row + 2 * Theme.reminderBarInset))
    }

    static func estimatedHeight(privacy: Bool) -> CGFloat {
        func line(_ size: CGFloat) -> CGFloat {
            let font = NSFont.systemFont(ofSize: size)
            return ceil(font.ascender - font.descender + font.leading)
        }
        var height = 2 * Theme.reminderBarInset + Theme.reminderBarButton + Theme.reminderBarLineGap
            + line(Theme.reminderBarTimeFont) + Theme.reminderBarLineGap + Theme.reminderChipHeight
        if privacy { height += Theme.reminderBarLineGap + line(Theme.reminderBarPrivacyFont) }
        return height
    }
}

/// The title: an AppKit text field with no border or background, as the name bar's, so dictation into text
/// fields reaches it.
private struct ReminderTitleField: NSViewRepresentable {
    let title: String
    let created: (NSTextField) -> Void
    let changed: (String) -> Void
    let accept: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(changed: changed, accept: accept, cancel: cancel) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: title)
        field.placeholderString = "Reminder"
        field.font = .systemFont(ofSize: Theme.reminderBarTitleFont)
        field.setAccessibilityLabel("Reminder title")
        field.usesSingleLineMode = true
        field.cell?.lineBreakMode = .byTruncatingTail
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        // It takes the room between the bell and the button, and no more: a long title is cut, not the bar widened.
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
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
