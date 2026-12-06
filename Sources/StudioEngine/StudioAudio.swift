import AVFoundation
import Foundation

/// The sound added to a video, and how loud each part is.
public struct StudioAudio: Codable, Equatable, Sendable {
    /// A music or voice-over file, laid from the start of the edited video.
    public var musicPath: String?
    public var musicVolume = 1.0
    /// How loud the video's own sound is, 0 (silent) to 2.
    public var originalVolume = 1.0

    public init(musicPath: String? = nil, musicVolume: Double = 1, originalVolume: Double = 1) {
        self.musicPath = musicPath
        self.musicVolume = min(max(musicVolume, 0), 2)
        self.originalVolume = min(max(originalVolume, 0), 2)
    }

    /// Nothing is changed about the sound.
    public var isDefault: Bool { musicPath == nil && abs(originalVolume - 1) < 0.001 }
    public var musicURL: URL? { musicPath.map { URL(fileURLWithPath: $0) } }
}

extension StudioComposition {
    /// Lays the music file on its own sound track, from the start, as long as it lasts or the video does.
    static func addMusic(_ url: URL, to composition: AVMutableComposition) async throws {
        let music = AVURLAsset(url: url)
        guard let source = try await music.loadTracks(withMediaType: .audio).first,
              let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw StudioError.failed("That file has no sound that can be used.")
        }
        let length = min(try await music.load(.duration).seconds, composition.duration.seconds)
        guard length > 0.05 else { return }
        try target.insertTimeRange(CMTimeRange(start: .zero, duration: time(length)), of: source, at: .zero)
    }

    /// The loudness of each sound track of `composition`; nil when nothing is changed. The music, when there is any, is the last track.
    public static func audioMix(for composition: AVAsset, audio: StudioAudio?) async throws -> AVAudioMix? {
        guard let audio, !audio.isDefault else { return nil }
        let tracks = try await composition.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.enumerated().map { index, track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            let isMusic = audio.musicPath != nil && index == tracks.count - 1
            parameters.setVolume(Float(isMusic ? audio.musicVolume : audio.originalVolume), at: .zero)
            return parameters
        }
        return mix
    }
}
