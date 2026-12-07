import SwiftUI

/// Per-frame motion for the pill's icon and ring, stepped from a display-linked timeline so nothing
/// moves only when a progress tick arrives.
///
/// The tile is tossed like a card: each toss flips it over around its vertical axis with a burst of speed
/// that bleeds off, landing face up exactly on a whole turn. A download opens with a double flip, then
/// tosses once every `tossInterval`. When done, one last flip lands showing the check. The screen and arrow
/// trail the tile slightly, so the layers separate while it's fast and line up as it lands.
final class IconMotion {
    enum Phase: Equatable { case idle, downloading, done }

    /// Flip of the tile, then the screen and the arrow, in degrees around the vertical axis.
    private(set) var layers: [Double] = [0, 0, 0]
    private var velocities: [Double] = [0, 0, 0]
    /// Lean back, in degrees.
    private(set) var tilt: Double = 0
    /// The ring's progress, gliding toward the real value.
    private(set) var progress: Double = 0
    /// True once the finishing flip has turned past edge-on, so it lands showing the check.
    private(set) var showsCheck = false
    /// True once a finished flip has landed face up.
    private(set) var settled = true

    private var phase: Phase = .idle
    private var lastTime: Double?
    private var target: Double = 0
    private var nextToss: Double = 0

    static let lean: Double = 18
    /// How fast a toss lands: the angle closes on its target as e^(-rate·t), fastest at the start.
    static let rate: Double = 6
    static let tossInterval: Double = 1.3
    /// How tightly the screen and arrow follow the tile.
    static let follow: Double = 34

    /// How fast it's flipping, 0...1, for the highlight and the slight lift.
    var speed: Double { min(abs(velocities[0]) / (Self.rate * 720), 1) }

    var isAtRest: Bool { phase != .downloading && settled && tilt < 0.05 }

    var pose: IconPose { IconPose(layers: layers, tilt: tilt, speed: speed) }

    func step(time: Double, phase newPhase: Phase, progress progressValue: Double?, reduceMotion: Bool) {
        let dt = lastTime.map { min(max(time - $0, 0), 1.0 / 30) } ?? 0
        lastTime = time

        if newPhase != phase {
            phase = newPhase
            switch newPhase {
            case .downloading:
                showsCheck = false
                toss(turns: 2)
                nextToss = time + Self.tossInterval + 0.4
            case .done:
                toss(turns: 1)
            case .idle:
                break
            }
        }
        if phase == .downloading, time >= nextToss {
            toss(turns: 1)
            nextToss = time + Self.tossInterval
        }

        if reduceMotion {
            layers = [0, 0, 0]
            velocities = [0, 0, 0]
            target = 0
            settled = true
            if phase == .done { showsCheck = true }
        } else {
            stepFlip(dt: dt)
        }

        let leanTarget = phase == .downloading ? Self.lean : 0
        tilt += (leanTarget - tilt) * (1 - exp(-dt * 6))

        let progressTarget = phase == .done ? 1 : (progressValue ?? 0)
        if phase == .downloading, progressTarget < progress - 0.25 { progress = progressTarget } // a new download
        progress += (progressTarget - progress) * (1 - exp(-dt * 8))
    }

    /// Adds whole turns to the landing angle and throws the tile toward it. Starting at `rate` times the
    /// distance left, a critically damped spring closes on the target without ever passing it.
    private func toss(turns: Double) {
        // Mid-flight, add the turns past where it was going to land.
        target = (settled ? 0 : target) + turns * 360
        velocities[0] = Self.rate * (target - layers[0])
        settled = false
    }

    private func stepFlip(dt: Double) {
        guard dt > 0, !settled else { return }
        // Small steps keep the stiff springs stable at any frame rate.
        let substeps = 4
        let h = dt / Double(substeps)
        let k = Self.rate
        let w = Self.follow
        for _ in 0..<substeps {
            velocities[0] += (k * k * (target - layers[0]) - 2 * k * velocities[0]) * h
            layers[0] += velocities[0] * h
            for i in 1..<layers.count {
                velocities[i] += (w * w * (layers[i - 1] - layers[i]) - 2 * w * velocities[i]) * h
                layers[i] += velocities[i] * h
            }
        }

        if phase == .done, target - layers[0] < 180 { showsCheck = true }

        if layers.allSatisfy({ abs($0 - target) < 1.5 }), velocities.allSatisfy({ abs($0) < 30 }) {
            layers = [0, 0, 0]
            velocities = [0, 0, 0]
            target = 0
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

    private static let perspective: CGFloat = 0.6

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        let screenInset = size * 0.15
        let screen = RoundedRectangle(cornerRadius: size * 0.225 - screenInset, style: .continuous)
        let spread = motion.speed
        let tileFacesUs = cos(motion.layers[0] * .pi / 180) >= 0

        ZStack {
            ZStack {
                // The back of the tile is a darker, plain yellow, so a flip reads as a flip.
                tile.fill(tileFacesUs ? Color(red: 0.98, green: 0.80, blue: 0.24) : Color(red: 0.78, green: 0.58, blue: 0.12))
                if tileFacesUs {
                    HStack {
                        Capsule().fill(.black.opacity(0.75)).frame(width: size * 0.035, height: size * 0.3)
                        Spacer()
                        Capsule().fill(.black.opacity(0.75)).frame(width: size * 0.035, height: size * 0.3)
                    }
                    .padding(.horizontal, size * 0.05)
                }
                // A glint that sweeps across as it turns.
                LinearGradient(
                    colors: [.clear, .white.opacity(0.35 * spread), .clear],
                    startPoint: UnitPoint(x: sin(motion.layers[0] * .pi / 180) * 0.8, y: 0),
                    endPoint: UnitPoint(x: 1 + sin(motion.layers[0] * .pi / 180) * 0.8, y: 1)
                )
                .clipShape(tile)
                .blendMode(.plusLighter)
            }
            .rotation3DEffect(.degrees(motion.layers[0]), axis: (x: 0, y: 1, z: 0), perspective: Self.perspective)

            ZStack {
                screen.fill(.black)
                DotGlow().clipShape(screen)
            }
            .padding(.horizontal, screenInset)
            .padding(.vertical, size * 0.06)
            .opacity(faces(motion.layers[1]) && tileFacesUs ? 1 : 0)
            .rotation3DEffect(.degrees(motion.layers[1]), axis: (x: 0, y: 1, z: 0), perspective: Self.perspective)

            Image(systemName: showsCheck ? "checkmark" : "arrow.down")
                .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: Color.orange.opacity(0.9), radius: size * 0.08)
                .opacity(faces(motion.layers[2]) && tileFacesUs ? 1 : 0)
                .rotation3DEffect(.degrees(motion.layers[2]), axis: (x: 0, y: 1, z: 0), perspective: Self.perspective)
        }
        .frame(width: size, height: size)
        .scaleEffect(1 + 0.06 * spread)
        .rotation3DEffect(.degrees(motion.tilt), axis: (x: 1, y: 0, z: 0), anchor: .center, perspective: 0.5)
    }

    private func faces(_ degrees: Double) -> Bool { cos(degrees * .pi / 180) >= 0 }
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
