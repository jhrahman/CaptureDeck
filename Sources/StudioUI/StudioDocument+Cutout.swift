import CryptoKit
import Foundation
import StudioEngine

/// Removing backgrounds: the setting on a clip, and the one-time pass that finds "any subject".
extension StudioDocument {
    var activeCutout: Cutout? { activeLook.cutout }

    func setCutout(_ name: String, _ change: (inout Cutout?) -> Void) {
        setLook(name) { change(&$0.cutout) }
        if activeCutout?.behind == .transparent, exportFormat != .mov {
            exportFormat = .mov
            say("The export is set to MOV, which keeps see-through parts.", symbol: "square.and.arrow.up", tone: .info)
        }
        makeMissingMasks()
    }

    /// Where a file's mask is kept: with this video's edits, under a name that changes if the file does.
    private func maskFile(for path: String) -> URL? {
        guard let sourceURL else { return nil }
        let changed = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = SHA256.hash(data: Data("\(path)|\(changed)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return maskStore.assetsDirectory(for: sourceURL, create: false).appendingPathComponent("mask-\(key).mp4")
    }

    /// The files that need a mask for the looks as they are now.
    private var filesNeedingMasks: [String] {
        var paths: [String] = []
        for segment in sequence.looks where segment.look.cutout?.subject == .anything {
            for (clip, offset) in zip(sequence.clips, sequence.offsets) where !clip.isMissing {
                if segment.span.overlap(TimeSpan(offset, offset + clip.duration)) != nil, !paths.contains(clip.path) { paths.append(clip.path) }
            }
        }
        return paths
    }

    func findReadyMasks() {
        var found: [String: String] = [:]
        for clip in sequence.clips {
            if let file = maskFile(for: clip.path), FileManager.default.fileExists(atPath: file.path) { found[clip.path] = file.path }
        }
        if found != readyMasks { readyMasks = found }
    }

    func withMasks(_ sequence: StudioSequence) -> StudioSequence {
        var copy = sequence
        copy.masks = readyMasks
        copy.plates = readyPlates
        return copy
    }

    /// Makes, one after another, the masks that are wanted and not there yet. Until one is ready the preview finds people.
    func makeMissingMasks() {
        guard Cutout.anythingIsAvailable, isLoaded else { return }
        let wanted = filesNeedingMasks.filter { readyMasks[$0] == nil }
        guard !wanted.isEmpty else {
            if filesNeedingMasks.isEmpty { cancelMasks() }
            return
        }
        guard maskTask == nil else { return }
        maskProgress = 0; maskMessage = nil
        maskTask = Task { [weak self] in
            var failed = false
            for (index, path) in wanted.enumerated() {
                guard let self, let file = self.maskFile(for: path) else { break }
                do {
                    // A picture is looked at through the little video it plays as.
                    var source = URL(fileURLWithPath: path)
                    if StudioFileKind(source) == .picture { source = try await StillClip.video(for: source) }
                    try await SubjectMaskPass.make(from: source, to: file) { value in
                        Task { @MainActor [weak self] in
                            if self?.maskProgress != nil { self?.maskProgress = (Double(index) + value) / Double(wanted.count) }
                        }
                    }
                    if Task.isCancelled { break }
                    self.readyMasks[path] = file.path
                } catch is CancellationError { break } catch {
                    self.maskMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    failed = true
                    break
                }
            }
            guard let self else { return }
            let cancelled = Task.isCancelled
            self.maskTask = nil
            self.maskProgress = nil
            if !cancelled {
                if !failed { self.say("The subject is found. The preview now shows it.", symbol: "person.and.background.dotted") }
                await self.updatePlayer(resumePlaying: self.isPlaying)
            }
        }
    }

    func cancelMasks() {
        maskTask?.cancel()
        maskTask = nil
        maskProgress = nil
    }
}
