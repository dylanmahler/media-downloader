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

/// The black neck between the island and the bar hanging just below it, with concave fillets where it
/// meets the bar's top edge, so the island reads as flowing down into the bar.
struct IslandBridge: Shape {
    let island: CGSize
    /// The space between the screen's top edge and the bar.
    let gap: CGFloat
    static let fillet: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        let r = Self.fillet
        let left = r, right = r + island.width
        var path = Path()
        path.move(to: CGPoint(x: left, y: 0))
        path.addLine(to: CGPoint(x: right, y: 0))
        path.addLine(to: CGPoint(x: right, y: gap - r))
        path.addQuadCurve(to: CGPoint(x: right + r, y: gap), control: CGPoint(x: right, y: gap))
        path.addLine(to: CGPoint(x: right + r, y: gap + r))
        path.addLine(to: CGPoint(x: 0, y: gap + r))
        path.addLine(to: CGPoint(x: 0, y: gap))
        path.addQuadCurve(to: CGPoint(x: left, y: gap - r), control: CGPoint(x: left, y: gap))
        path.closeSubpath()
        return path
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
        /// The panel is clear Liquid Glass that lenses what is behind it; the bar is regular glass under
        /// its near-solid black.
        var isClear: Bool { self == .panel }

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
                // Near-solid black, so the bar reads as the island stretched out; only the bottom edge softens.
                stops = [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.7),
                    .init(color: .black.opacity(0.92), location: 0.9),
                    .init(color: .black.opacity(0.82), location: 1),
                ]
            case .panel:
                stops = [
                    // Only a light shade so the rows' light text stays legible over a bright page.
                    .init(color: .black.opacity(0.32), location: 0),
                    .init(color: .black.opacity(0.22), location: 0.5),
                    .init(color: .black.opacity(0.32), location: 1),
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
        case .island:
            modifier(IslandSurface(shape: shape, fade: .panel))
        }
    }
}
