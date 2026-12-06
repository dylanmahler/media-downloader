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
