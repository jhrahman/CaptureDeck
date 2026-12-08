import AVFoundation
import Foundation

/// How loud a video is along its length, in a few hundred bars, for the timeline. Read once, at a low sample rate, on a background
/// thread, and only as much as is needed; nothing but the bars is kept.
public enum Waveform {
    /// `buckets` values from 0 to 1, loudest = 1, for one sound track, or an empty list when there is no sound or it cannot be read. Cancellable.
    public static func peaks(of asset: AVAsset, buckets: Int = 400, track number: Int = 0) async -> [Float] {
        guard buckets > 0, let tracks = try? await asset.loadTracks(withMediaType: .audio), tracks.indices.contains(number),
              let length = try? await asset.load(.duration).seconds, length > 0.05 else { return [] }
        let track = tracks[number]
        let rate = 8000.0                                                      // the lowest the reader allows: plenty to see loudness
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: rate,
        ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        var peaks = [Float](repeating: 0, count: buckets)
        let total = length * rate
        var index = 0.0
        var finished = false
        while !finished {
            if Task.isCancelled { reader.cancelReading(); return [] }
            autoreleasepool {
            guard let sample = output.copyNextSampleBuffer() else { finished = true; return }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
            let bytes = CMBlockBufferGetDataLength(block)
            var data = [Int16](repeating: 0, count: bytes / 2)
            data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
            for value in data {
                let bucket = min(buckets - 1, Int(index / total * Double(buckets)))
                let level = abs(Float(value)) / 32768
                if level > peaks[bucket] { peaks[bucket] = level }
                index += 1
            }
            }
        }
        guard let loudest = peaks.max(), loudest > 0.002 else { return [] }       // silence is not a picture worth drawing
        return peaks.map { min(1, $0 / loudest) }
    }
}
