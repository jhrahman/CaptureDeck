import AVFoundation
import Foundation
import Speech

/// One line of captions. Times are seconds of the ORIGINAL video, like every edit.
public struct Caption: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var span: TimeSpan
    public var text: String
    public init(span: TimeSpan, text: String) { self.span = span; self.text = text }
}

public enum CaptionFiles {
    /// An SRT file for the EDITED video: lines in cut-out stretches are left out, and times follow the speed changes.
    public static func srt(_ captions: [Caption], mapping: TimelineMapping) -> String {
        var number = 0
        var out = ""
        for caption in captions.sorted(by: { $0.span.start < $1.span.start }) {
            guard !caption.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let shown = shownSpan(caption.span, mapping: mapping) else { continue }
            number += 1
            out += "\(number)\n\(stamp(shown.start)) --> \(stamp(shown.end))\n\(caption.text)\n\n"
        }
        return out
    }

    /// Where `span` of the original lands in the edited video, or nil if all of it was cut out.
    static func shownSpan(_ span: TimeSpan, mapping: TimelineMapping) -> TimeSpan? {
        var start: Double?, end = 0.0
        for piece in mapping.pieces {
            guard let part = piece.source.overlap(span), part.duration > 0.001 else { continue }
            let a = piece.start + (part.start - piece.source.start) / piece.factor
            let b = piece.start + (part.end - piece.source.start) / piece.factor
            if start == nil { start = a }
            end = b
        }
        guard let start, end - start > 0.05 else { return nil }
        return TimeSpan(start, end)
    }

    static func stamp(_ seconds: Double) -> String {
        let ms = Int((max(0, seconds) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    /// Reads an SRT file. Lines it cannot make sense of are skipped.
    public static func parse(srt text: String) -> [Caption] {
        var result: [Caption] = []
        for block in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let arrow = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[arrow].components(separatedBy: "-->").map { $0.trimmingCharacters(in: .whitespaces) }
            guard times.count == 2, let a = seconds(times[0]), let b = seconds(times[1]), b > a else { continue }
            let words = lines[(arrow + 1)...].joined(separator: "\n")
            if !words.isEmpty { result.append(Caption(span: TimeSpan(a, b), text: words)) }
        }
        return result
    }

    private static func seconds(_ stamp: String) -> Double? {
        // WebVTT may leave the hours out, and may put position settings after a time.
        var parts = stamp.replacingOccurrences(of: ",", with: ".").split(separator: " ").first?.split(separator: ":") ?? []
        if parts.count == 2 { parts.insert("0", at: 0) }
        guard parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) else { return nil }
        return h * 3600 + m * 60 + s
    }

    /// Captions as labels to draw on the picture, along the bottom.
    public static func labels(_ captions: [Caption], look: CaptionLook = CaptionLook()) -> [StudioAnnotation] {
        captions.compactMap { caption in
            guard !caption.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var label = StudioAnnotation(kind: .text, span: caption.span, x: 0.5, y: look.place.y, text: caption.text, size: look.size)
            label.style = look.style
            return label
        }
    }

    /// A WebVTT file for the edited video.
    public static func vtt(_ captions: [Caption], mapping: TimelineMapping) -> String {
        // The same lines and times as SRT; the stamps use a point, and lines need no numbers.
        let body = srt(captions, mapping: mapping).components(separatedBy: "\n\n").filter { !$0.isEmpty }.map { block in
            var lines = block.components(separatedBy: "\n")
            lines.removeFirst()
            if !lines.isEmpty { lines[0] = lines[0].replacingOccurrences(of: ",", with: ".") }
            return lines.joined(separator: "\n")
        }
        return "WEBVTT\n\n" + body.map { $0 + "\n\n" }.joined()
    }
}

/// How captions are drawn on the picture.
public struct CaptionLook: Codable, Equatable, Sendable {
    public enum Place: String, Codable, CaseIterable, Sendable {
        case top, middle, bottom
        var y: Double { self == .top ? 0.1 : (self == .middle ? 0.5 : 0.9) }
    }
    public var style = TextStyle()
    public var size = 0.045
    public var place = Place.bottom
    public init() {}
}

/// Turns speech into captions, on this Mac. Needs the user's permission for speech recognition.
public enum CaptionTranscriber {
    public enum Failure: LocalizedError {
        case notAllowed, unavailable, noSound, nothingHeard, failed(String)
        public var errorDescription: String? {
            switch self {
            case .notAllowed: "Allow speech recognition for CaptureDeck in System Settings > Privacy & Security."
            case .unavailable: "Speech recognition is not available for this language on this Mac."
            case .noSound: "This video has no sound, so there is nothing to write down."
            case .nothingHeard: "No speech was found in this video."
            case .failed(let why): why
            }
        }
    }

    /// Groups words into lines of at most `maximumWords` words or `maximumSeconds` seconds, breaking at pauses.
    public static func lines(from words: [(text: String, start: Double, end: Double)], maximumWords: Int = 8, maximumSeconds: Double = 4) -> [Caption] {
        var result: [Caption] = []
        var current: [(text: String, start: Double, end: Double)] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            result.append(Caption(span: TimeSpan(first.start, max(last.end, first.start + 0.5)), text: current.map(\.text).joined(separator: " ")))
            current = []
        }
        for word in words {
            if let last = current.last, word.start - last.end > 0.8 || current.count >= maximumWords || word.end - current[0].start > maximumSeconds { flush() }
            current.append(word)
        }
        flush()
        return result
    }

    public static func transcribe(_ url: URL, locale: Locale = .current) async throws -> [Caption] {
        // Checked first: the system's recognizer crashes the whole app on a video without a sound track.
        let sound = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        guard !sound.isEmpty else { throw Failure.noSound }
        let status = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard status == .authorized else { throw Failure.notAllowed }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { throw Failure.unavailable }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }       // the audio never leaves the Mac
        let words: [(text: String, start: Double, end: Double)] = try await withCheckedThrowingContinuation { continuation in
            let done = Done()
            recognizer.recognitionTask(with: request) { result, error in
                if let error, done.set() { continuation.resume(throwing: Failure.failed(error.localizedDescription)); return }
                guard let result, result.isFinal, done.set() else { return }
                continuation.resume(returning: result.bestTranscription.segments.map { ($0.substring, $0.timestamp, $0.timestamp + $0.duration) })
            }
        }
        guard !words.isEmpty else { throw Failure.nothingHeard }
        return lines(from: words)
    }

    private final class Done: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() -> Bool { lock.withLock { if value { return false }; value = true; return true } }
    }
}
