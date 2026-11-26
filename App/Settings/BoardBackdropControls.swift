import AppKit
import SwiftUI

/// An appearance can come from saved Settings or from the tutorial's temporary preview.
struct BoardBackdropAppearance: Equatable {
    var tint: UInt32?
    var frosting = Theme.defaultBackdropFrosting

    static var saved: Self { Self(tint: Preferences.backdropTint, frosting: Preferences.backdropFrosting) }
}

/// The backdrop's two choices, with the Mac's own colour well and slider. In Settings they are rows of the form.
/// On the tutorial's card they are the same two controls at the small size, with labels in the card's ink.
struct BoardBackdropControls: View {
    enum Place {
        case settings
        /// On the tutorial's paper card, whose ink is given.
        case card(ink: Color)
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var place = Place.settings
    @Binding var tint: UInt32?
    @Binding var frosting: Double

    var body: some View {
        switch place {
        case .settings: rows
        case .card(let ink): card(ink: ink)
        }
    }

    private var isDefault: Bool { tint == nil && frosting == Theme.defaultBackdropFrosting }

    @ViewBuilder private var rows: some View {
        LabeledContent("Tint") {
            ColorPicker("Board tint colour", selection: tintColour, supportsOpacity: false)
                .labelsHidden()
                .accessibilityLabel("Board tint colour")
        }
        LabeledContent("Frosting") {
            Slider(value: $frosting, in: 0...1) {
                EmptyView()
            } minimumValueLabel: {
                Text("Clear").font(.caption).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text("Frosted").font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityLabel("Backdrop frosting")
        }
        .disabled(reduceTransparency)
        if reduceTransparency {
            Text("Reduce Transparency uses a flat backdrop.").font(.footnote).foregroundStyle(.secondary)
        }
        // One way back for both, where the Mac's own panes put it: last, at the trailing edge.
        HStack {
            Spacer()
            Button("Restore Defaults") {
                tint = nil
                frosting = Theme.defaultBackdropFrosting
            }
            .disabled(isDefault)
            .help("Use the original tint and frosting")
        }
    }

    private func card(ink: Color) -> some View {
        let label = { (words: String) in
            Text(words).font(.system(size: Theme.tutorialHint)).foregroundStyle(ink.opacity(Theme.secondaryInk))
        }
        return VStack(alignment: .leading, spacing: Theme.tutorialHintGap) {
            Grid(alignment: .leading, horizontalSpacing: Theme.tutorialGlyphGap, verticalSpacing: Theme.tutorialHintGap) {
                GridRow {
                    label("Tint").accessibilityHidden(true)
                    ColorPicker("Board tint colour", selection: tintColour, supportsOpacity: false)
                        .labelsHidden()
                        .accessibilityLabel("Board tint colour")
                }
                GridRow {
                    label("Frosting").accessibilityHidden(true)
                    Slider(value: $frosting, in: 0...1)
                        .tint(ink.opacity(Theme.tutorialSwitchInk))
                        .accessibilityLabel("Backdrop frosting")
                        .disabled(reduceTransparency)
                }
            }
            .controlSize(.small)
            if reduceTransparency { label("Reduce Transparency uses a flat backdrop.") }
        }
    }

    private var tintColour: Binding<CGColor> {
        Binding {
            NSColor(Theme.backdropTint(scheme, tint: tint)).cgColor
        } set: { colour in
            guard let rgb = NSColor(cgColor: colour)?.usingColorSpace(.sRGB) else { return }
            func byte(_ component: CGFloat) -> UInt32 {
                UInt32((255 * min(1, max(0, component))).rounded())
            }
            tint = (byte(rgb.redComponent) << 16) | (byte(rgb.greenComponent) << 8) | byte(rgb.blueComponent)
        }
    }
}
