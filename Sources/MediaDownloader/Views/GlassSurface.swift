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
struct GlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26, *) {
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

/// The island bubble, like the system's Siri bubble: real Liquid Glass with a darkness that is solid
/// near the island and fades out going down, so the lower part is clear glass. A thin rim catches the
/// light along the clear lower edge, and the shadow stays soft so it adds no darkness of its own.
/// While `collapsed` it is solid black, so it reads as the island itself before it springs out.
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
                    shape.fill(fade.gradient)
                    shape.fill(Color.black).opacity(collapsed ? 1 : 0)
                }
            }
            .modifier(IslandGlass(shape: shape))
            .clipShape(shape)
            .overlay { shape.strokeBorder(IslandStyle.rim, lineWidth: 1).opacity(collapsed ? 0 : 1) }
            .shadow(color: .black.opacity(collapsed ? 0 : 0.16), radius: 24, x: 0, y: 12)
    }
}

/// Clear glass behind the content; the frosted material before macOS 26.
private struct IslandGlass<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

enum IslandStyle {
    /// How far the darkness reaches. Eased stops, so it melts away rather than ending on a line.
    enum Fade {
        /// The bar: nearly black at the top, clear glass along the bottom edge.
        case bar
        /// The history panel: rows sit all the way down, so it never goes fully clear.
        case panel

        var gradient: LinearGradient {
            let stops: [Gradient.Stop]
            switch self {
            case .bar:
                // Stays dark through the line of text, then melts to clear glass along the lower edge.
                stops = [
                    .init(color: .black.opacity(0.9), location: 0),
                    .init(color: .black.opacity(0.84), location: 0.45),
                    .init(color: .black.opacity(0.62), location: 0.66),
                    .init(color: .black.opacity(0.2), location: 0.86),
                    .init(color: .black.opacity(0), location: 1),
                ]
            case .panel:
                stops = [
                    .init(color: .black.opacity(0.72), location: 0),
                    .init(color: .black.opacity(0.5), location: 0.35),
                    .init(color: .black.opacity(0.36), location: 0.7),
                    .init(color: .black.opacity(0.3), location: 1),
                ]
            }
            return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
        }
    }

    /// Faint where the bubble is dark, brightest along the clear lower edge.
    static let rim = LinearGradient(
        stops: [
            .init(color: .white.opacity(0.1), location: 0),
            .init(color: .white.opacity(0.06), location: 0.45),
            .init(color: .white.opacity(0.4), location: 1),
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
