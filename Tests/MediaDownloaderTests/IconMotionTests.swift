import XCTest
@testable import MediaDownloader

final class IconMotionTests: XCTestCase {
    /// Steps the model at 60fps through a download whose progress arrives in uneven ticks, then a finish.
    private func run(_ motion: IconMotion, frames: Int, from start: Int, phase: IconMotion.Phase,
                     progress: (Int) -> Double?) -> [(angle: Double, progress: Double)] {
        (start..<start + frames).map { f in
            motion.step(time: Double(f) / 60, phase: phase, progress: progress(f), reduceMotion: false)
            return (motion.layers[0], motion.progress)
        }
    }

    func testSpinAndProgressMoveSmoothly() {
        let motion = IconMotion()
        // Progress jumps every 0.4s, like yt-dlp output.
        let samples = run(motion, frames: 240, from: 0, phase: .downloading) { f in Double(f / 24) * 0.08 }
        let deltas = zip(samples.dropFirst(), samples).map { $0.angle - $1.angle }
        // Kicks off fast, slows to cruise, never stops or jumps.
        XCTAssertGreaterThan(deltas[1], deltas.last! * 1.8)
        XCTAssertEqual(deltas.last!, IconMotion.cruise / 60, accuracy: 0.5)
        for (a, b) in zip(deltas.dropFirst(), deltas.dropFirst(2)) {
            XCTAssertLessThan(abs(b - a), 1.5, "angle step changed abruptly")
        }
        let progressSteps = zip(samples.dropFirst(), samples).map { $0.progress - $1.progress }
        XCTAssertLessThan(progressSteps.max()!, 0.015, "ring jumped")
        XCTAssertGreaterThanOrEqual(progressSteps.min()!, 0, "ring went backwards")
    }

    func testFinishRollsToUprightWithoutOvershoot() {
        let motion = IconMotion()
        _ = run(motion, frames: 100, from: 0, phase: .downloading) { _ in 0.5 }
        let before = motion.layers[0]
        let target = ((before + IconMotion.cruise / IconMotion.settleRate + 30) / 360).rounded(.up) * 360
        let samples = run(motion, frames: 120, from: 100, phase: .done) { _ in 1 }
        let angles = samples.map(\.angle).filter { $0 != 0 }
        XCTAssertFalse(angles.isEmpty)
        for (a, b) in zip(angles, angles.dropFirst()) { XCTAssertGreaterThanOrEqual(b, a - 0.01, "spun backwards") }
        XCTAssertLessThanOrEqual(angles.max()!, target + 1.5, "overshot upright")
        XCTAssertTrue(motion.settled)
        XCTAssertEqual(motion.layers, [0, 0, 0])
        XCTAssertLessThan(motion.tilt, 0.1)
        XCTAssertTrue(motion.isAtRest)
    }

    func testLayersFanOutWhileFast() {
        let motion = IconMotion()
        _ = run(motion, frames: 4, from: 0, phase: .downloading) { _ in nil }
        XCTAssertGreaterThan(motion.layers[0] - motion.layers[2], 5)
    }
}
