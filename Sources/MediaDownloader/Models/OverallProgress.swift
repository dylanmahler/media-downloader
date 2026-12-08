import Foundation

/// Folds yt-dlp's per-stream percentages into one bar that only moves forward.
///
/// yt-dlp reports each stream on its own (often the video, then the audio, each 0→100%), fragmented
/// streams can dip early on, and converting has no percentage at all. Shown raw, the ring emptied and
/// refilled several times for one link, which read as several downloads.
struct OverallProgress: Equatable {
    /// How far the first stream fills the bar; later streams share what's left up to `ceiling`.
    static let firstStreamShare = 0.9
    static let ceiling = 0.97

    private(set) var value: Double = 0
    private var streamCount = 0
    private var base: Double = 0
    private var lastFraction: Double = 0

    /// Takes one stream's own 0...1 and returns the overall value.
    @discardableResult
    mutating func update(streamFraction raw: Double) -> Double {
        let fraction = min(max(raw, 0), 1)
        // A big drop means a new stream started over; a small one is a fragmented stream's estimate wobbling.
        if streamCount == 0 || lastFraction - fraction >= 0.5 {
            if streamCount > 0 { base = value }
            streamCount += 1
        }
        lastFraction = fraction
        let top = streamCount == 1 ? Self.firstStreamShare : Self.ceiling
        let target = base + (top - base) * fraction
        value = max(value, target)
        return value
    }
}
