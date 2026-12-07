import Foundation

struct DownloadResult {
    let fileURL: URL
    let title: String
    /// True when the source is an X/Twitter "GIF" (served by X as a silent, looping MP4).
    var isAnimatedGIF: Bool = false
    /// Temporary cover-art file for audio downloads; used for the history thumbnail.
    var artworkURL: URL? = nil
    /// Every file a post saved (photos, and any videos in a carousel), in order.
    /// Empty for ordinary single-file downloads.
    var files: [URL] = []
    /// The files in `files` that are X GIFs, still as MP4s.
    var animatedGIFs: Set<URL> = []
}
