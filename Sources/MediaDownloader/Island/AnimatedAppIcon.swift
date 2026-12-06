import SwiftUI

/// The app icon rebuilt as layers with depth: yellow tile at the back, black screen in the middle,
/// the arrow floating in front. While downloading it sways in 3D so the layers parallax, a highlight
/// slides across, and the arrow keeps dropping through the screen. When done it settles flat and
/// the arrow lands and turns into a checkmark.
struct AnimatedAppIcon: View {
    enum Phase: Equatable { case idle, downloading, done }

    let phase: Phase
    var size: CGFloat = 26
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 1 while downloading, springs to 0 when done so the sway settles instead of stopping.
    @State private var motion: CGFloat = 0

    var body: some View {
        TimelineView(.animation(paused: motion == 0 && phase != .downloading)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let sway = reduceMotion ? 0 : motion
            let tiltX = sin(t * 1.7) * 14 * sway
            let tiltY = cos(t * 1.3) * 20 * sway
            icon(time: t, sway: sway)
                .frame(width: size, height: size)
                .rotation3DEffect(.degrees(tiltY), axis: (x: 0.2, y: 1, z: 0), anchor: .center, perspective: 0.5)
                .rotation3DEffect(.degrees(tiltX), axis: (x: 1, y: 0, z: 0), anchor: .center, perspective: 0.5)
        }
        .frame(width: size, height: size)
        .onAppear { motion = phase == .downloading ? 1 : 0 }
        .onChange(of: phase) { _, phase in
            withAnimation(.spring(response: 0.55, dampingFraction: 0.7)) {
                motion = phase == .downloading ? 1 : 0
            }
        }
    }

    private func icon(time t: Double, sway: CGFloat) -> some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        let screenInset = size * 0.15
        let screen = RoundedRectangle(cornerRadius: size * 0.225 - screenInset, style: .continuous)
        let parallax = CGSize(width: sin(t * 1.3) * size * 0.04 * sway, height: sin(t * 1.7) * size * 0.03 * sway)

        return ZStack {
            tile.fill(Color(red: 0.98, green: 0.80, blue: 0.24))

            // The two grips on the yellow frame.
            HStack {
                Capsule().fill(.black.opacity(0.75)).frame(width: size * 0.035, height: size * 0.3)
                Spacer()
                Capsule().fill(.black.opacity(0.75)).frame(width: size * 0.035, height: size * 0.3)
            }
            .padding(.horizontal, size * 0.05)

            ZStack {
                screen.fill(.black)
                DotGlow()
                    .clipShape(screen)
                arrow(time: t)
                    .offset(x: parallax.width * 2, y: parallax.height * 2)
            }
            .padding(.horizontal, screenInset)
            .padding(.vertical, size * 0.06)
            .offset(x: parallax.width, y: parallax.height)

            // A soft highlight sliding across the face as it turns.
            if sway > 0.01 {
                LinearGradient(
                    colors: [.clear, .white.opacity(0.35 * sway), .clear],
                    startPoint: UnitPoint(x: 0.5 + sin(t * 1.3) * 0.8 - 0.3, y: 0),
                    endPoint: UnitPoint(x: 0.5 + sin(t * 1.3) * 0.8 + 0.3, y: 1)
                )
                .clipShape(tile)
                .blendMode(.plusLighter)
            }
        }
    }

    @ViewBuilder
    private func arrow(time t: Double) -> some View {
        let isDone = phase == .done
        // Falls through the screen, fades, re-enters from the top.
        let cycle = phase == .downloading && !reduceMotion ? (t * 0.9).truncatingRemainder(dividingBy: 1) : 0.5
        let y = (cycle - 0.5) * size * 0.5
        let fade = phase == .downloading && !reduceMotion ? min(1, min(cycle, 1 - cycle) * 5) : 1

        Image(systemName: isDone ? "checkmark" : "arrow.down")
            .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: Color.orange.opacity(0.9), radius: size * 0.08)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: isDone)
            .offset(y: isDone ? 0 : y)
            .opacity(fade)
    }
}

/// The warm dot grid on the icon's screen, brightest at the top.
private struct DotGlow: View {
    var body: some View {
        Canvas { context, size in
            let step = max(size.width / 7, 2)
            let dot = step * 0.28
            var y = step / 2
            while y < size.height * 0.7 {
                var x = step / 2
                let alpha = 0.55 * (1 - y / (size.height * 0.7))
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot)),
                                 with: .color(Color.orange.opacity(alpha)))
                    x += step
                }
                y += step
            }
        }
    }
}
