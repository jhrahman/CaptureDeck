import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import StudioEngine
import UniformTypeIdentifiers

/// Taking things out of the picture: marking boxes, following moving things, and finding what was behind.
extension StudioDocument {
    var erases: [EraseItem] { sequence.erases }
    var pickedErase: EraseItem? { erases.first { $0.id == selectedErase } }

    func beginErasing() {
        guard isLoaded, !isErasing else { return }
        pause()
        endCrop()
        isErasing = true
        Task { await updatePlayer(resumePlaying: false) }
    }

    func endErasing() {
        guard isErasing else { return }
        isErasing = false
        Task { await updatePlayer(resumePlaying: false) }
    }

    /// A new box, over the whole of the clip it is drawn on.
    func addErase(_ rect: CGRect) {
        guard let clip = activeClip else { return }
        let item = EraseItem(span: clip, rect: rect)
        if commit("Erase area", { $0.sequence.erases.append(item) }) {
            selectedErase = item.id
            say("Box added. It covers this whole clip; change that in the panel.", symbol: "eraser", offersUndo: true)
        }
    }

    func changeErase(_ id: UUID, _ name: String, _ change: (inout EraseItem) -> Void) {
        guard var item = erases.first(where: { $0.id == id }) else { return }
        change(&item)
        commit(name) { if let index = $0.sequence.erases.firstIndex(where: { $0.id == id }) { $0.sequence.erases[index] = item } }
    }

    /// Moves or resizes the box as it is at the playhead.
    func placeErase(_ id: UUID, _ rect: CGRect) { changeErase(id, "Move box") { $0.place(rect, at: playhead) } }

    func removeErase(_ id: UUID) {
        if commit("Remove erase box", { $0.sequence.erases.removeAll { $0.id == id } }) { say("Box removed.", symbol: "eraser", offersUndo: true) }
    }

    func setEraseMethod(_ method: EraseItem.Method, of id: UUID) {
        changeErase(id, method.title) { $0.method = method }
        if method == .background { makePlate(for: id) }
    }

    // MARK: Background passes

    /// The file a box is drawn on, and the stretch of it the box covers, in the file's own seconds.
    private func file(of item: EraseItem) -> (clip: SequenceClip, offset: Double)? {
        guard let index = sequence.index(at: item.span.start + 0.001) else { return nil }
        return (sequence.clips[index], sequence.offsets[index])
    }

    private func finished() { eraseTask = nil; eraseProgress = nil }

    func cancelErasePass() { eraseTask?.cancel(); finished() }

    /// Works out what is behind the box from other moments of the file.
    func makePlate(for id: UUID) {
        guard let item = erases.first(where: { $0.id == id }), let (clip, offset) = file(of: item), clip.kind == .video, let sourceURL else {
            eraseMessage = "A picture has no other moments to take from. “Fill” works here."
            return
        }
        eraseTask?.cancel()
        eraseProgress = 0; eraseMessage = nil
        let union = item.keys.reduce(item.keys[0].rect) { $0.union($1.rect) }
        let store = maskStore
        eraseTask = Task { [weak self] in
            do {
                let covered: @Sendable (Double) -> CGRect? = { time in
                    let onSource = offset + time - clip.start
                    return item.span.contains(onSource) ? item.rect(at: onSource) : nil
                }
                let made = try await PlateBuilder.make(from: clip.url, covered: covered, union: union)
                try Task.checkCancellation()
                let folder = store.assetsDirectory(for: sourceURL)
                let url = folder.appendingPathComponent("plate-\(UUID().uuidString.prefix(8)).png")
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw StudioError.failed("The background could not be saved.") }
                CGImageDestinationAddImage(destination, made.image, nil)
                guard CGImageDestinationFinalize(destination) else { throw StudioError.failed("The background could not be saved.") }
                guard let self else { return }
                self.readyPlates[id] = PlateFile(path: url.path, area: made.area)
                self.finished()
                self.say("Background found.", symbol: "eraser")
                await self.updatePlayer(resumePlaying: false)
            } catch is CancellationError {
            } catch {
                self?.eraseMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self?.finished()
            }
        }
    }

    /// Boxes wanting their background after being opened again.
    func makeMissingPlates() {
        guard eraseTask == nil else { return }
        if let item = erases.first(where: { $0.method == .background && readyPlates[$0.id] == nil }) { makePlate(for: item.id) }
    }

    /// Follows what is in the box from the playhead to where the box stops.
    func follow(_ id: UUID) {
        guard let item = erases.first(where: { $0.id == id }), let (clip, offset) = file(of: item), clip.kind == .video else {
            eraseMessage = "Only a video has something to follow."
            return
        }
        let from = min(max(playhead, item.span.start), item.span.end - 0.2)
        let start = item.rect(at: from)
        eraseTask?.cancel()
        eraseProgress = 0; eraseMessage = nil
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in if self?.eraseProgress != nil { self?.eraseProgress = value } }
        }
        eraseTask = Task { [weak self] in
            do {
                let keys = try await BoxTracker.track(in: clip.url, rect: start, from: clip.start + from - offset, to: clip.start + item.span.end - offset, progress: report)
                try Task.checkCancellation()
                guard let self else { return }
                self.finished()
                let moved = keys.map { EraseKey(time: offset + $0.time - clip.start, rect: $0.rect) }
                self.changeErase(id, "Follow") { item in item.keys = item.keys.filter { $0.time < from - 0.05 } + moved }
                let reached = moved.last?.time ?? from
                if reached < item.span.end - 0.3 {
                    self.eraseMessage = "Lost sight of it at \(Timecode.precise(reached)). Go there, move the box onto it and press Follow again."
                } else {
                    self.say("The box now follows it.", symbol: "scope", offersUndo: true)
                }
            } catch is CancellationError {
            } catch {
                self?.eraseMessage = (error as? LocalizedError)?.errorDescription ?? "It could not be followed."
                self?.finished()
            }
        }
    }
}
