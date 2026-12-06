import Foundation

struct DownloadResult {
    let fileURL: URL
    let title: String
    /// True when the source is an X/Twitter "GIF" (served by X as a silent, looping MP4).
    var isAnimatedGIF: Bool = false
    /// True when the source had no video track and was saved as an audio file.
    var isAudioOnly: Bool = false
}
