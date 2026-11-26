import SwiftUI

/// The one switch for chrome (PLAN.md 5.5): system glass, or a plain opaque surface.
/// Plain is used under Reduce Transparency, and when the Motion Lab forces it.
struct ChromeSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var accentTint = false

    func body(content: Content) -> some View {
        if Surface.usesGlass(reduceTransparency: reduceTransparency) {
            content.glassEffect(accentTint ? .regular.tint(.accentColor).interactive() : .regular, in: shape)
                // Section 13, Increase Contrast: glass gets a 1 pt label-colour stroke.
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(Color.primary, lineWidth: Theme.contrastChromeEdgeWidth).allowsHitTesting(false)
                    }
                }
        } else {
            content
                .background(shape.fill(accentTint ? Color.accentColor : Theme.plainChromeFill))
                .overlay(shape.strokeBorder(contrast == .increased ? Color.primary : Theme.plainChromeStroke,
                                            lineWidth: Theme.plainChromeStrokeWidth))
                .shadow(color: Theme.plainChromeShadow, radius: Theme.plainChromeShadowBlur / 2,
                        y: Theme.plainChromeShadowY)
        }
    }
}

enum Surface {
    @MainActor static func usesGlass(reduceTransparency: Bool) -> Bool {
        switch MotionTuning.shared.surface {
        case .glass: true
        case .plain: false
        case .automatic: !reduceTransparency
        }
    }
}

extension View {
    func chromeSurface<S: InsettableShape>(_ shape: S, accentTint: Bool = false) -> some View {
        modifier(ChromeSurface(shape: shape, accentTint: accentTint))
    }
}
