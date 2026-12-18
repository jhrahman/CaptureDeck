import AppKit
import DesignSystem
import RecordingEngine
import StudioEngine
import SwiftUI

/// The message at the bottom of the picture: what the last action did, with a way to take it back.
struct StudioNoticeView: View {
    @ObservedObject var document: StudioDocument
    let notice: StudioNotice

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.symbol).foregroundStyle(tint)
            Text(notice.text).font(.system(size: 12, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if notice.offersUndo, document.canUndo {
                Button("Undo") { document.undo() }.controlSize(.small).help("Take this back (⌘Z)")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(Theme.raisedPanel)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.6), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
    }

    private var tint: Color {
        switch notice.tone {
        case .done: .green
        case .info: Color(Theme.textSecondary)
        case .warning: .orange
        }
    }
}

/// Saving a file, wherever the user is in the window: progress, then what to do with the result.
struct StudioExportBanner: View {
    @ObservedObject var document: StudioDocument
    var reveal: (URL) -> Void
    @State private var uploadStatus: String?

    var body: some View {
        HStack(spacing: 10) {
            switch document.exportState {
            case .idle: EmptyView()
            case .working(let value):
                Text("Exporting \(Int(value * 100))%").font(.system(size: 12, weight: .medium)).monospacedDigit()
                ProgressView(value: value).frame(width: 180)
                Button("Cancel") { document.cancelExport() }
            case .done(let url, let bytes):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Saved, \(FileSizeText.text(bytes))").font(.system(size: 12, weight: .semibold))
                    Text(uploadStatus ?? url.lastPathComponent).font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 220, alignment: .leading)
                }
                .contentShape(Rectangle())
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                .help("Drag this to Finder, a chat or an email")
                Button("Show in Finder") { reveal(url) }
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([url as NSURL])
                    document.say("Copied. Paste it into a chat, an email or a folder.", symbol: "doc.on.doc.fill")
                }
                if let uploader = StudioController.uploader, uploader.isEnabled() {
                    Button("Upload") { uploader.upload(url) { uploadStatus = $0 } }
                }
                Button { uploadStatus = nil; document.dismissExportResult() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Close").accessibilityLabel("Close")
            case .failed(let why):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(why).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 360, alignment: .leading)
                Button("OK") { document.dismissExportResult() }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(Theme.raisedPanel)))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
        .onChange(of: document.isExporting) { if $0 { uploadStatus = nil } }          // an earlier file's upload is not this one's
    }
}

/// What the saved file will be: its picture size, length and weight. Shown before exporting, in the panel and in the Save dialog.
struct ExportSummary: View {
    @ObservedObject var document: StudioDocument
    @State private var measured: (key: StudioDocument.SizeKey, bytes: Int64?)?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            row("Video size", dimensions)
            row("Length", Timecode.precise(document.editedDuration) + (abs(document.editedDuration - document.timeline.sourceDuration) > 0.05 ? "  (was \(Timecode.precise(document.timeline.sourceDuration)))" : ""))
            row("File size", fileSize)
            if document.sourceBytes > 0, !document.isDemo { row("Opened file", FileSizeText.text(document.sourceBytes)) }
        }
        .accessibilityElement(children: .combine)
        .task(id: document.sizeKey) {
            // A file that will simply be copied needs no measuring. The pause lets quick changes settle first.
            guard document.exportFormat == .gif || !document.isCopied else { return }
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            let key = document.sizeKey
            let bytes = await document.measureExportBytes()
            if !Task.isCancelled { measured = (key, bytes) }
        }
    }

    private var dimensions: String {
        let size = document.exportSize()
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    private var fileSize: String {
        if document.isTooLongForGIF { return "Too long for a GIF (\(Int(GIFOptions.maximumDuration)) s at most)" }
        // Only a video has a bitrate to fall back on; a GIF is known from its sample alone.
        let ceiling = document.estimatedExportBytes
        if document.exportFormat != .gif, document.isCopied, let ceiling { return (document.estimateIsExact ? "" : "about ") + FileSizeText.text(ceiling) }
        guard let measured, measured.key == document.sizeKey else { return "Calculating" }
        if let bytes = measured.bytes { return "about " + FileSizeText.text(bytes) }
        return ceiling.map { "up to " + FileSizeText.text($0) } ?? "Could not be worked out"
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Color(Theme.textSecondary)).frame(width: 76, alignment: .leading)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.system(size: 11))
    }
}

/// Size and quality of the saved file (or the GIF's own choices), with the summary under them.
struct ExportSettings: View {
    @ObservedObject var document: StudioDocument
    var showsSummary = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if document.exportFormat != .gif {
                Picker("Size", selection: $document.exportScale) {
                    ForEach(StudioScale.allCases, id: \.self) { Text(label($0)).tag($0) }
                }
                Picker("Quality", selection: $document.exportQuality) {
                    ForEach(StudioQuality.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if document.enlarges(document.exportScale) {
                    Label("Bigger than your video, so the file grows but the picture gets no sharper.", systemImage: "info.circle")
                        .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Picker("Frame rate", selection: $document.gifOptions.frameRate) {
                    ForEach([8, 10, 12, 15, 20, 25], id: \.self) { Text("\($0) fps").tag($0) }
                }
                Picker("Width", selection: $document.gifOptions.maximumWidth) {
                    ForEach([480, 640, 960, 1280, 1920], id: \.self) { Text("up to \($0) px").tag($0) }
                }
                Text("GIFs are best for clips under a minute.").font(.system(size: 11)).foregroundStyle(Color(Theme.textSecondary))
            }
            if showsSummary {
                Divider()
                ExportSummary(document: document)
            }
        }
    }

    private func label(_ scale: StudioScale) -> String {
        let size = document.exportSize(for: scale)
        let numbers = "\(Int(size.width)) × \(Int(size.height))"
        return "\(scale.title)  (\(numbers))" + (document.enlarges(scale) ? "  upscaled" : "")
    }
}

/// A text field that keeps what was typed when the user clicks elsewhere, not only on Return.
struct CommitField: View {
    let title: String
    let text: String
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $draft).textFieldStyle(.roundedBorder).focused($focused)
            .onAppear { draft = text }
            .onChange(of: text) { draft = $0 }
            .onSubmit { commit(draft); focused = false }
            .onChange(of: focused) { if !$0, draft != text { commit(draft) } }
            .onDisappear { if draft != text { commit(draft) } }
    }
}
