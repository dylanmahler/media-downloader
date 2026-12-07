import SwiftUI

/// Liquid Glass on macOS 26 and later; the original frosted material, hairline and shadow before that.
struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var shadowRadius: CGFloat = 24
    var shadowY: CGFloat = 14

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 1) }
                .shadow(color: .black.opacity(0.18), radius: shadowRadius, x: 0, y: shadowY)
        }
    }
}

/// Groups glass surfaces so neighbours blend as they move (macOS 26+); a plain stack before that.
/// Off for the island chrome: in a container the glass is drawn by the container, so the panel's own
/// opacity and blur can't fade it in and out.
struct GlassGroup<Content: View>: View {
    let spacing: CGFloat
    var isEnabled = true
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26, *), isEnabled {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

extension View {
    func glassSurface<S: InsettableShape>(_ shape: S) -> some View {
        modifier(GlassSurface(shape: shape))
    }
}

/// The island bubble, like the system's Siri bubble: real Liquid Glass with a dark veil that is deepest
/// at the top and eases out further down. The veil is a share of the surface's height, so it stretches
/// with the surface as it grows or shrinks, and it stops short of the edges so the glass still bends the
/// light and catches the highlight all the way round. While `collapsed` it is solid black, so it reads as
/// the island itself before it springs out.
struct IslandSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var fade: IslandStyle.Fade = .bar
    var collapsed = false

    func body(content: Content) -> some View {
        content
            // The veil sits right behind the content, and the glass goes behind both. The glass has to be
            // applied to the content itself: inside a GlassEffectContainer, glass on a separate background
            // view is drawn over its siblings and smears the text.
            .background {
                ZStack {
                    if fade == .bar {
                        // The bar's top is the island: black right up to the edge, or a lighter ring of
                        // glass shows round the island.
                        shape.fill(fade.gradient)
                    } else {
                        shape.inset(by: IslandStyle.veilInset)
                            .fill(fade.gradient)
                            .blur(radius: IslandStyle.veilInset)
                    }
                    shape.fill(Color.black).opacity(collapsed ? 1 : 0)
                }
            }
            .modifier(IslandGlass(shape: shape, clear: fade.isClear))
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(IslandStyle.rim, lineWidth: 1)
                    .mask(fade.rimMask)
                    .opacity(collapsed ? 0 : 1)
            }
            .shadow(color: .black.opacity(collapsed ? 0 : 0.14), radius: 24, x: 0, y: 12)
    }
}

/// Interactive glass behind the content; the frosted material before macOS 26.
private struct IslandGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let clear: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(clear ? .clear.interactive() : .regular.interactive(), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

/// Solid black over the island and a little around it, so the open bubble swallows the island whole:
/// no edge of it shows through the glass. Softened so it melts into the bubble's own dark top.
struct IslandCover: View {
    let island: CGSize
    static let margin: CGFloat = 6

    var body: some View {
        Capsule(style: .continuous)
            .fill(Color.black)
            .frame(width: island.width + Self.margin * 2, height: island.height + Self.margin)
            .blur(radius: Self.margin * 2)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
    }
}

enum IslandStyle {
    /// The veil stops this far inside the edge, and is softened by as much, so the glass rim stays clear.
    static let veilInset: CGFloat = 4

    /// How the darkness falls off, as a share of the surface's height. Eased stops, so it melts away
    /// rather than ending on a line.
    enum Fade {
        /// The bar: black where it meets the island and through the text, then lighter along the bottom edge.
        case bar
        /// The history panel: dark behind the first row, clear glass through the middle, and a touch
        /// darker again at the very bottom.
        case panel

        /// The panel's glass is lifted lighter, like Siri's results; the bar stays dark.
        /// Both use regular glass, which blurs the page behind so the text stays readable, as Siri's does.
        var isClear: Bool { false }

        /// The bar has no rim where it meets the island and the screen edge, only down its sides and bottom.
        var rimMask: LinearGradient {
            let stops: [Gradient.Stop] = self == .bar
                ? [.init(color: .clear, location: 0.45), .init(color: .white, location: 0.75)]
                : [.init(color: .white, location: 0), .init(color: .white, location: 1)]
            return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
        }

        var gradient: LinearGradient {
            let stops: [Gradient.Stop]
            switch self {
            case .bar:
                // Measured from Siri's bar: black where it swallows the island, easing off below the text.
                stops = [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.3),
                    .init(color: .black.opacity(0.9), location: 0.6),
                    .init(color: .black.opacity(0.78), location: 0.8),
                    .init(color: .black.opacity(0.62), location: 1),
                ]
            case .panel:
                stops = [
                    // Measured from Siri's results: darkest under the bar, lighter further down, so the
                    // light text reads over any page.
                    .init(color: .black.opacity(0.62), location: 0),
                    .init(color: .black.opacity(0.45), location: 0.25),
                    .init(color: .black.opacity(0.32), location: 0.6),
                    .init(color: .black.opacity(0.27), location: 1),
                ]
            }
            return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
        }
    }

    /// A bright rim all the way round, a little stronger along the top and bottom curves.
    static let rim = LinearGradient(
        stops: [
            .init(color: .white.opacity(0.3), location: 0),
            .init(color: .white.opacity(0.12), location: 0.5),
            .init(color: .white.opacity(0.32), location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

extension View {
    /// Glass or island surface, whichever the window is using.
    @ViewBuilder
    func chromeSurface<S: InsettableShape>(_ chrome: WindowChrome, _ shape: S) -> some View {
        switch chrome {
        case .glass:
            glassSurface(shape)
        case .island, .notch:
            modifier(IslandSurface(shape: shape, fade: .panel))
        }
    }
}

/// The bar's shape: a capsule, or on a notch the notch's own outline grown wider: flush with the screen's
/// top edge, flaring out into it through concave corners like the hardware notch, and round below.
/// The radius follows the shape's size, so it still collapses to the cutout's own size.
struct CutoutBarShape: InsettableShape {
    var flatTop: Bool
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard flatTop else { return Capsule(style: .continuous).path(in: rect) }
        return NotchShape(bottomRadius: min(rect.width, rect.height) / 2).path(in: rect)
    }

    func inset(by amount: CGFloat) -> CutoutBarShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

/// A notch's outline: the body fills the rect with rounded bottom corners, and along the top edge it flares
/// outward past the rect's sides through concave fillets, the way the hardware notch meets the screen edge.
/// The flares draw outside the rect, so give the view room either side.
struct NotchShape: Shape {
    /// The concave fillet where the shape meets the screen's top edge.
    static let flare: CGFloat = 10
    var bottomRadius: CGFloat
    var flare: CGFloat = NotchShape.flare

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        guard w > 0, h > 0 else { return Path() }
        let flare = min(self.flare, h / 2)
        let bottom = max(0, min(bottomRadius, w / 2, h - flare))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - flare, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX + flare, y: rect.minY))
        // Concave: tangent to the top edge, turning down into the right side.
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: flare)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: bottom)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: bottom)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.minX - flare, y: rect.minY), radius: flare)
        path.closeSubpath()
        return path
    }
}
