import XCTest
@testable import MediaDownloader

final class IconMotionTests: XCTestCase {
    private struct Frame { let angle: Double; let progress: Double; let check: Bool; let settled: Bool }

    /// Steps the model at 60fps.
    private func run(_ motion: IconMotion, frames: Int, from start: Int, phase: IconMotion.Phase,
                     progress: (Int) -> Double?) -> [Frame] {
        (start..<start + frames).map { f in
            motion.step(time: Double(f) / 60, phase: phase, progress: progress(f), reduceMotion: false)
            return Frame(angle: motion.layers[0], progress: motion.progress, check: motion.showsCheck, settled: motion.settled)
        }
    }

    func testOpensWithADoubleFlipThatSlowsAndLandsWithoutOvershoot() {
        let motion = IconMotion()
        let frames = run(motion, frames: 95, from: 0, phase: .downloading) { _ in nil }
        // Until it lands (when it resets to 0), the angle only climbs toward two whole turns.
        let flight = frames.prefix { !$0.settled }.map(\.angle)
        XCTAssertGreaterThan(flight.max()!, 700)
        XCTAssertLessThanOrEqual(flight.max()!, 720.5, "passed the landing")
        let steps = zip(flight.dropFirst(), flight).map { $0 - $1 }
        XCTAssertGreaterThan(steps[1], 40, "starts fast")
        for (a, b) in zip(steps.dropFirst(), steps.dropFirst(2)) {
            XCTAssertLessThanOrEqual(b, a + 0.5, "speeds up mid-flip")
            XCTAssertGreaterThanOrEqual(b, -0.01, "flips backwards")
        }
        XCTAssertTrue(frames.last!.settled)
    }

    func testKeepsTossingWhileDownloadingAndTheRingGlides() {
        let motion = IconMotion()
        // Progress jumps every 0.4s, like yt-dlp output.
        let frames = run(motion, frames: 360, from: 0, phase: .downloading) { f in Double(f / 24) * 0.06 }
        let landings = zip(frames.dropFirst(), frames).filter { $0.settled && !$1.settled }.count
        XCTAssertGreaterThanOrEqual(landings, 3, "one toss every interval")
        let progressSteps = zip(frames.dropFirst(), frames).map { $0.progress - $1.progress }
        XCTAssertLessThan(progressSteps.max()!, 0.012, "ring jumped")
        XCTAssertGreaterThanOrEqual(progressSteps.min()!, 0, "ring went backwards")
    }

    func testFinishFlipsOnceAndLandsShowingTheCheck() {
        let motion = IconMotion()
        _ = run(motion, frames: 100, from: 0, phase: .downloading) { _ in 0.5 }
        let frames = run(motion, frames: 90, from: 100, phase: .done) { _ in 1 }
        let firstCheck = frames.firstIndex(where: \.check)!
        let landed = frames.firstIndex(where: { $0.settled })!
        XCTAssertLessThan(firstCheck, landed, "the check turns face up before it lands")
        XCTAssertLessThan(Double(landed) / 60, 1.2)
        XCTAssertEqual(motion.layers, [0, 0, 0])
        XCTAssertTrue(motion.isAtRest)
    }
}
