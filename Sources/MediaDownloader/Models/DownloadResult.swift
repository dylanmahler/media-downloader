import Foundation

struct DownloadResult {
    let fileURL: URL
    let title: String
    /// True when the source is an X/Twitter "GIF" (served by X as a silent, looping MP4).
    var isAnimatedGIF: Bool = false
    /// Temporary cover-art file for audio downloads; used for the history thumbnail.
    var artworkURL: URL? = nil
}
