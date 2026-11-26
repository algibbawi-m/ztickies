import AppKit
import SwiftUI

/// A picture of a card that flies somewhere and fades, drawn apart from the grid (visual pass block 1: switching
/// workspaces): the cards gathered into the shoe at a board switch, and a card moved to another board's bubble.
/// Apart from the grid because the grid already holds the next cards: the model's card list changes at once, so
/// the checks and the keyboard read the new board while the old pictures are still in the air.
struct FlyingCard: Identifiable {
    let id: Int
    let card: SpreadCard
    let side: CGFloat
    /// Centres in the spread window's top-left coordinates: outside the scroll view, so a scroll reset at the
    /// swap does not move them.
    let from: CGPoint
    let to: CGPoint
    let fromRotation: Double
    let toRotation: Double
    let toScale: CGFloat
    /// Design seconds: the flight, ease-in, and the fade over its final part.
    let duration: Double
    let fadeTail: Double
    /// The deal's slower pace (`Motion.spread`) for the gather; the app's own for a move.
    let spreadPace: Bool
    /// Reduce Motion: the picture fades where it is, over `reducedFade`.
    let reduced: Bool
    let reducedFade: Double
    /// Visual pass block 4: the size it starts at (a hovered card is a little larger), how long it waits where it is
    /// before it flies (design seconds), and the foot it shows on the way (the tick that was clicked).
    var fromScale: CGFloat = 1
    var hold: Double = 0
    var footer: FlyingFooter?
}

struct FlyingCardView: View {
    @Environment(\.colorScheme) private var scheme
    let flight: FlyingCard
    let scale: CGFloat
    @State private var gone = false

    var body: some View {
        let clock = flight.spreadPace ? Motion.spread : Motion.standard
        let travel = gone && !flight.reduced
        let side = flight.side + 2 * Theme.snapshotMargin
        let hold = clock.seconds(flight.hold)
        let motion = clock.easeIn(flight.duration).delay(hold)
        let fade = flight.reduced ? clock.linear(flight.reducedFade).delay(hold)
            : clock.linear(flight.fadeTail).delay(hold + clock.seconds(flight.duration - flight.fadeTail))
        Image(nsImage: CardSnapshot.image(flight.card, side: flight.side, scheme: scheme, scale: scale))
            .resizable()
            .frame(width: side, height: side)
            // The foot whose tick was clicked: it pops on the picture, then flies with it.
            .overlay {
                if let footer = flight.footer {
                    FlyingFooterView(footer: footer, card: flight.card, side: flight.side, reduced: flight.reduced)
                        .padding(Theme.snapshotMargin)
                }
            }
            .rotationEffect(.degrees(travel ? flight.toRotation : flight.fromRotation))
            .scaleEffect(travel ? flight.toScale : flight.fromScale)
            .animation(motion, value: gone)
            .opacity(gone ? 0 : 1)
            .animation(fade, value: gone)
            .position(travel ? flight.to : flight.from)
            .animation(motion, value: gone)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // Inserted as it is: a board switch under Reduce Motion is one animated change, whose default fade
            // would bring the picture in while it should be fading out.
            .transition(.identity)
            .onAppear { gone = true }
    }
}
