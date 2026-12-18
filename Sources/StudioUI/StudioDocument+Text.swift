import AppKit
import Foundation
import StudioEngine

/// Titles, labels, pictures on top, and captions.
extension StudioDocument {
    var pickedLabel: StudioAnnotation? { annotations.first { $0.id == selectedLabel } }

    /// Where something new starts and how long it stays: a few seconds from the playhead.
    private func newSpan(_ seconds: Double) -> TimeSpan {
        let start = min(playhead, max(0, timeline.sourceDuration - 1))
        return TimeSpan(start, min(timeline.sourceDuration, start + seconds))
    }

    private func place(_ item: StudioAnnotation, saying: String, symbol: String) {
        if commit("Add \(saying.lowercased())", { $0.annotations.append(item) }) {
            selectedLabel = item.id
            panel = .text
            say("\(saying) added from \(Timecode.precise(item.span.start)) to \(Timecode.precise(item.span.end)).", symbol: symbol, offersUndo: true)
            pause()
            seek(toSource: min(item.span.start + 0.5, (item.span.start + item.span.end) / 2))          // where it has fully arrived
        }
    }

    func addText(_ preset: TextPreset) {
        guard isLoaded else { return }
        let layout = preset.layout
        var item = StudioAnnotation(kind: .text, span: newSpan(4), x: layout.x, y: layout.y, text: preset.sample, size: layout.size)
        item.style = layout.style == TextStyle() ? nil : layout.style
        item.animationIn = layout.animation == .fade ? nil : layout.animation
        place(item, saying: preset.title, symbol: "textformat")
    }

    /// A logo or sticker over the video. The picture file is only read.
    func addPictureOverlay(_ url: URL) {
        guard isLoaded else { return }
        guard StillClip.size(of: url) != nil else { say("\(url.lastPathComponent) is not a picture.", symbol: "exclamationmark.circle.fill", tone: .warning); return }
        var item = StudioAnnotation(kind: .image, span: TimeSpan(0, timeline.sourceDuration), x: 0.85, y: 0.15, text: url.deletingPathExtension().lastPathComponent, size: 0.18)
        item.imagePath = url.standardizedFileURL.path
        place(item, saying: "Picture", symbol: "photo")
    }

    func changeLabel(_ id: UUID, _ name: String = "Change text", _ change: (inout StudioAnnotation) -> Void) {
        guard var item = annotations.first(where: { $0.id == id }) else { return }
        change(&item)
        item.x = min(max(item.x, 0), 1); item.y = min(max(item.y, 0), 1)
        item.size = min(max(item.size, 0.002), 0.9)
        commit(name) { if let index = $0.annotations.firstIndex(where: { $0.id == id }) { $0.annotations[index] = item } }
    }

    func changeStyle(_ id: UUID, _ change: (inout TextStyle) -> Void) {
        changeLabel(id, "Text style") { item in
            var style = item.style ?? TextStyle()
            change(&style)
            item.style = style == TextStyle() ? nil : style
        }
    }

    func duplicateLabel(_ id: UUID) {
        guard var item = annotations.first(where: { $0.id == id }) else { return }
        item.id = UUID(); item.x = min(1, item.x + 0.04); item.y = min(1, item.y + 0.04)
        if commit("Duplicate", { $0.annotations.append(item) }) { selectedLabel = item.id }
    }

    /// Changes when a label or a caption shows, from the timeline.
    func setSpan(_ span: TimeSpan, ofText id: UUID) {
        guard span.duration >= 0.2 else { return }
        commit("Retime text") { edits in
            if let index = edits.annotations.firstIndex(where: { $0.id == id }) { edits.annotations[index].span = span }
            if let index = edits.captions.firstIndex(where: { $0.id == id }) {
                edits.captions[index].span = span
                edits.captions.sort { $0.span.start < $1.span.start }
            }
        }
    }

    // MARK: Captions

    func setCaptionLook(_ change: (inout CaptionLook) -> Void) {
        var look = captionLook
        change(&look)
        commit("Caption style") { $0.captionLook = look }
    }

    private var captionUnderPlayhead: Int? { captions.firstIndex { playhead >= $0.span.start && playhead < $0.span.end } }

    /// Divides the caption at the playhead; its words are shared out by where the playhead is.
    func splitCaption() {
        guard let index = captionUnderPlayhead else { say("Move the playhead onto a caption first.", symbol: "exclamationmark.circle.fill", tone: .warning); return }
        let caption = captions[index]
        let words = caption.text.split(separator: " ").map(String.init)
        guard words.count > 1, playhead - caption.span.start > 0.2, caption.span.end - playhead > 0.2 else {
            say("This caption is too short to divide here.", symbol: "exclamationmark.circle.fill", tone: .warning); return
        }
        let share = (playhead - caption.span.start) / caption.span.duration
        let cut = min(words.count - 1, max(1, Int((Double(words.count) * share).rounded())))
        let first = Caption(span: TimeSpan(caption.span.start, playhead), text: words[..<cut].joined(separator: " "))
        let second = Caption(span: TimeSpan(playhead, caption.span.end), text: words[cut...].joined(separator: " "))
        if commit("Split caption", { $0.captions.replaceSubrange(index...index, with: [first, second]) }) { say("Caption divided.", symbol: "captions.bubble", offersUndo: true) }
    }

    func joinCaption() {
        guard let index = captionUnderPlayhead, index + 1 < captions.count else {
            say("Move the playhead onto a caption that has one after it.", symbol: "exclamationmark.circle.fill", tone: .warning); return
        }
        let first = captions[index], second = captions[index + 1]
        let joined = Caption(span: TimeSpan(first.span.start, second.span.end), text: first.text + " " + second.text)
        if commit("Join captions", { $0.captions.replaceSubrange(index...(index + 1), with: [joined]) }) { say("Captions joined.", symbol: "captions.bubble", offersUndo: true) }
    }

    func exportVTT(to url: URL) {
        do {
            try CaptionFiles.vtt(captions, mapping: mapping).write(to: url, atomically: true, encoding: .utf8)
            say("Saved \(url.lastPathComponent).")
        } catch { say("The captions could not be saved: \(error.localizedDescription)", symbol: "exclamationmark.circle.fill", tone: .warning) }
    }
}
