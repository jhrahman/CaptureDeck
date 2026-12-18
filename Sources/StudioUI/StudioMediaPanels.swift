import AppKit
import DesignSystem
import StudioEngine
import SwiftUI
import UniformTypeIdentifiers

/// The clips of the video, with a way to add more, take one out, or find a file that was moved.
struct StudioMediaPanel: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { StudioMedia.choose(for: document) } label: { Label("Add media", systemImage: "plus").frame(maxWidth: .infinity) }
                .controlSize(.large).disabled(!document.isLoaded).help("Videos, pictures, music and subtitle files (⌘I)")
            Text("Drop files anywhere. Drag clips on the timeline to change their order.")
                .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(zip(document.sequence.clips, document.sequence.offsets).enumerated()), id: \.element.0.id) { index, item in
                row(index: index, clip: item.0, offset: item.1)
            }
        }
    }

    private func row(index: Int, clip: SequenceClip, offset: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: clip.isMissing ? "exclamationmark.triangle.fill" : (clip.kind == .image ? "photo" : "film"))
                    .foregroundStyle(clip.isMissing ? Color.orange : Color(Theme.textSecondary)).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(clip.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(clip.isMissing ? "File not found" : "\(index + 1) of \(document.sequence.clips.count), \(Timecode.precise(clip.duration))")
                        .font(.system(size: 10)).foregroundStyle(Color(Theme.textSecondary))
                }
                Spacer(minLength: 4)
                if document.sequence.clips.count > 1 {
                    Button { document.removeClip(clip.id) } label: { Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24) }
                        .buttonStyle(.plain).foregroundStyle(Color(Theme.textSecondary)).help("Take this clip out. The file is not touched.")
                        .accessibilityLabel("Remove \(clip.name)")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { document.seek(toSource: offset) }
            if clip.isMissing {
                Button("Locate…") { StudioMedia.locate(clip, for: document) }.controlSize(.small)
            } else if clip.kind == .image {
                Picker("Shows for", selection: Binding(get: { clip.duration }, set: { document.setPictureDuration($0, of: clip.id) })) {
                    ForEach(Array(Set([2, 3, 5, 8, 10, 15, 30, clip.duration])).sorted(), id: \.self) { Text(String(format: "%g s", $0)).tag($0) }
                }.font(.system(size: 11))
            }
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }
}

/// Every change made since the video was opened. Clicking one goes back (or forward) to just after it.
struct StudioHistoryPanel: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if document.historyNames.isEmpty {
                Text("Your changes appear here. Nothing you do touches the original file.")
                    .font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary)).fixedSize(horizontal: false, vertical: true)
            }
            LazyVStack(alignment: .leading, spacing: 2) {
                row(0, "Opened")
                ForEach(Array(document.historyNames.enumerated()), id: \.offset) { index, name in row(index + 1, name) }
            }
        }
    }

    private func row(_ position: Int, _ name: String) -> some View {
        let current = position == document.historyPosition
        return Button { document.jumpHistory(to: position) } label: {
            HStack(spacing: 8) {
                Image(systemName: current ? "largecircle.fill.circle" : "circle").font(.system(size: 9))
                    .foregroundStyle(current ? Color(Theme.accent) : Color(Theme.textSecondary))
                Text(name).font(.system(size: 12, weight: current ? .semibold : .regular)).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8).frame(minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(current ? Color(Theme.accent).opacity(0.14) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(position > document.historyPosition ? 0.45 : 1)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// Choosing files to add, from the panel, the top bar or the keyboard.
@MainActor
enum StudioMedia {
    static var openTypes: [UTType] { [.movie, .mpeg4Movie, .quickTimeMovie, .image, .audio] + ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) } }

    static func choose(for document: StudioDocument) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = openTypes
        panel.allowsMultipleSelection = true
        panel.message = "Add videos, pictures, music or subtitles"
        if panel.runModal() == .OK { document.add(panel.urls) }
    }

    static func locate(_ clip: SequenceClip, for document: StudioDocument) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = clip.kind == .image ? [.image] : [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.message = "Where is \(clip.url.lastPathComponent) now?"
        if panel.runModal() == .OK, let url = panel.url { document.relink(clip.path, to: url) }
    }

    /// Loads the file addresses carried by a drag, in order, then hands them over.
    static func load(_ providers: [NSItemProvider], then use: @escaping @MainActor ([URL]) -> Void) {
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers {
                let url: URL? = await withCheckedContinuation { done in
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
                }
                if let url { urls.append(url) }
            }
            use(urls)
        }
    }
}
