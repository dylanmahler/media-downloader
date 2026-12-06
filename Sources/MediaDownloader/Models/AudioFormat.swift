import Foundation

/// Output format for audio-only sources (e.g. SoundCloud).
enum AudioFormat: String, CaseIterable, Codable {
    case m4a
    case mp3

    var displayName: String {
        rawValue.uppercased()
    }

    static let fileExtensions: Set<String> = Set(allCases.map(\.rawValue))
}
