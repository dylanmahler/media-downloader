import SwiftUI

/// Per-frame motion for the pill's icon and ring, stepped from a display-linked timeline so nothing
/// moves only when a progress tick arrives.
///
/// The icon spins in its own plane while the whole stack leans back. A download kicks it off fast and it
/// eases down to a cruise; each layer chases the one behind it on a spring, so the layers fan out while
/// it's fast and stack up again as it slows. When done it rolls on to the next upright turn and stops
/// without overshoot, then flattens and shows the check.
final class IconMotion {
    enum Phase: Equatable { case idle, downloading, done }

    /// Spin of the back layer, then each layer in front of it, in degrees.
    private(set) var layers: [Double] = [0, 0, 0]
    private var velocities: [Double] = [0, 0, 0]
    /// Lean back, in degrees.
    private(set) var tilt: Double = 0
    /// The ring's progress, gliding toward the real value.
    private(set) var progress: Double = 0
    /// True once a finished spin has come to rest upright.
    private(set) var settled = true

    private var phase: Phase = .idle
    private var lastTime: Double?
    private var settleTarget: Double?

    static let cruise: Double = 1.2 * 360
    static let kick: Double = 3 * 360
    static let lean: Double = 22
    /// Stiffness of the settle; it can't overshoot as long as it has more than `cruise / settleRate` degrees left.
    static let settleRate: Double = 14
    /// How tightly each layer follows the one behind it.
    static let follow: Double = 30

    /// How fast the spin is relative to the kick, 0...1; the layers spread with it.
    var speed: Double { min(abs(velocities[0]) / Self.kick, 1) }

    /// A value copy for drawing; SwiftUI only redraws a view whose inputs change, so the view can't take this class.
    var pose: IconPose { IconPose(layers: layers, tilt: tilt, speed: speed) }

    var isAtRest: Bool { phase != .downloading && settled && tilt < 0.05 }

    func step(time: Double, phase newPhase: Phase, progress target: Double?, reduceMotion: Bool) {
        let dt = lastTime.map { min(max(time - $0, 0), 1.0 / 30) } ?? 0
        lastTime = time

        if newPhase != phase {
            if newPhase == .downloading {
                velocities[0] = max(velocities[0], Self.kick)
                settled = false
            }
            settleTarget = nil
            phase = newPhase
        }

        if reduceMotion {
            layers = [0, 0, 0]
            velocities = [0, 0, 0]
            settled = true
        } else {
            stepSpin(dt: dt)
        }

        let leanTarget = phase == .downloading ? Self.lean : 0
        tilt += (leanTarget - tilt) * (1 - exp(-dt * 7))

        let progressTarget = phase == .done ? 1 : (target ?? 0)
        if phase == .downloading, progressTarget < progress - 0.25 { progress = progressTarget } // a new download
        progress += (progressTarget - progress) * (1 - exp(-dt * 8))
    }

    private func stepSpin(dt: Double) {
        guard dt > 0 else { return }
        if phase == .downloading {
            // Ease out from the kick to cruising speed.
            velocities[0] += (Self.cruise - velocities[0]) * (1 - exp(-dt * 3))
            layers[0] += velocities[0] * dt
        } else if !settled {
            if settleTarget == nil {
                let runway = abs(velocities[0]) / Self.settleRate + 30
                settleTarget = ((layers[0] + runway) / 360).rounded(.up) * 360
            }
            let k = Self.settleRate
            let target = settleTarget!
            velocities[0] += (k * k * (target - layers[0]) - 2 * k * velocities[0]) * dt
            layers[0] += velocities[0] * dt
        }

        // Each layer follows the one behind it, critically damped, in small steps so it stays stable.
        let substeps = 4
        let h = dt / Double(substeps)
        let w = Self.follow
        for _ in 0..<substeps {
            for i in 1..<layers.count {
                velocities[i] += (w * w * (layers[i - 1] - layers[i]) - 2 * w * velocities[i]) * h
                layers[i] += velocities[i] * h
            }
        }

        if phase != .downloading, let target = settleTarget,
           layers.allSatisfy({ abs($0 - target) < 1.5 }), velocities.allSatisfy({ abs($0) < 30 }) {
            // Upright again; drop the full turns so the numbers stay small.
            layers = [0, 0, 0]
            velocities = [0, 0, 0]
            settleTarget = nil
            settled = true
        }
    }
}

struct IconPose: Equatable {
    var layers: [Double] = [0, 0, 0]
    var tilt: Double = 0
    var speed: Double = 0
}

/// The app icon rebuilt as layers: yellow tile at the back, black screen in the middle, the arrow in front.
/// It only draws; `IconMotion` decides where every layer is.
struct AnimatedAppIcon: View {
    let motion: IconPose
    var showsCheck: Bool
    var size: CGFloat = 26

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        let screenInset = size * 0.15
        let screen = RoundedRectangle(cornerRadius: size * 0.225 - screenInset, style: .continuous)
        let spread = motion.speed
        // Leaning back, the front layers sit a touch higher, as if stacked.
        let lift = size * 0.05 * (motion.tilt / IconMotion.lean)

        ZStack {
            ZStack {
                tile.fill(Color(red: 0.98, green: 0.80, blue: 0.24))
                HStack {
                    Capsule().fill(.black.opacity(0.75)).frame(width: size * 0.035, height: size * 0.3)
                    Spacer()
                    Capsule().fill(.black.opacity(0.75)).frame(width: size * 0.035, height: size * 0.3)
                }
                .padding(.horizontal, size * 0.05)
                // A highlight that sweeps round with the spin.
                LinearGradient(
                    colors: [.clear, .white.opacity(0.3 * spread), .clear],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .rotationEffect(.degrees(-motion.layers[0]))
                .clipShape(tile)
                .blendMode(.plusLighter)
            }
            .rotationEffect(.degrees(motion.layers[0]))

            ZStack {
                screen.fill(.black)
                DotGlow().clipShape(screen)
            }
            .padding(.horizontal, screenInset)
            .padding(.vertical, size * 0.06)
            .rotationEffect(.degrees(motion.layers[1]))
            .offset(y: -lift)

            Image(systemName: showsCheck ? "checkmark" : "arrow.down")
                .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: Color.orange.opacity(0.9), radius: size * 0.08)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: showsCheck)
                .rotationEffect(.degrees(motion.layers[2]))
                .offset(y: -lift * 2)
        }
        .frame(width: size, height: size)
        .scaleEffect(1 + 0.08 * spread)
        .rotation3DEffect(.degrees(motion.tilt), axis: (x: 1, y: 0, z: 0), anchor: .center, perspective: 0.5)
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
