import AppKit
import Cloud
import CoreModels
import DesignSystem
import EditorEngine
import Foundation
import Platform
import Security
import SwiftUI

// MARK: - imgbb

struct UploadResult: Equatable { let url: URL; let deleteURL: URL? }

enum UploadError: Error, Equatable {
    case noKey, rejected(String), network, badResponse
    var message: String {
        switch self {
        case .noKey: "Add your imgbb API key first."
        case .rejected(let why): why.isEmpty ? "imgbb refused the upload." : "imgbb said: \(why)"
        case .network: "Could not reach imgbb. Check your connection."
        case .badResponse: "imgbb sent an answer that could not be read."
        }
    }
}

/// Uploads a picture to imgbb (https://imgbb.com). Only runs when the user presses Upload, with their own API key.
enum ImgbbUploader {
    static let keyAccount = "imgbb-api-key"

    /// `expiration` in seconds (60...15552000), or nil to keep the picture.
    static func request(png: Data, key: String, expiration: Int?) -> URLRequest? {
        var components = URLComponents(string: "https://api.imgbb.com/1/upload")
        components?.queryItems = [URLQueryItem(name: "key", value: key)] + (expiration.map { [URLQueryItem(name: "expiration", value: String($0))] } ?? [])
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        let boundary = "capturedeck-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"capture.png\"\r\nContent-Type: image/png\r\n\r\n".utf8))
        body.append(png)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        return request
    }

    static func parse(_ data: Data) throws -> UploadResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw UploadError.badResponse }
        if json["success"] as? Bool != true {
            throw UploadError.rejected((json["error"] as? [String: Any])?["message"] as? String ?? "")
        }
        guard let payload = json["data"] as? [String: Any], let text = payload["url"] as? String, let url = URL(string: text) else { throw UploadError.badResponse }
        return UploadResult(url: url, deleteURL: (payload["delete_url"] as? String).flatMap(URL.init(string:)))
    }

    static func upload(png: Data, expiration: Int?) async throws -> UploadResult {
        guard let key = Keychain.read(keyAccount), !key.isEmpty else { throw UploadError.noKey }
        guard let request = request(png: png, key: key, expiration: expiration) else { throw UploadError.badResponse }
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            return try parse(data)
        } catch let error as UploadError { throw error } catch { throw UploadError.network }
    }
}

// MARK: - Pin to screen

/// Pinning from outside the editor.
@MainActor
public enum PinBoard {
    /// Floats `image` above every window. `frame` (screen coordinates, origin bottom left) puts it where it was captured.
    public static func pin(_ image: CapturedImage, at frame: CGRect? = nil) { PinnedPicture.pin(image, at: frame) }

    /// Pins the picture on the clipboard. False when there is none.
    @discardableResult
    public static func pinClipboard() -> Bool {
        guard let image = ImageImport.image() else { return false }
        PinnedPicture.pin(image)
        return true
    }
}

/// A picture that floats above every window until closed: drag it anywhere, scroll to resize, double-click or Esc to close.
@MainActor
final class PinnedPicture: NSPanel {
    private static var open: [PinnedPicture] = []

    /// Where a pinned picture goes: exactly where the picture was taken from when that is known (kept on screen), else the middle of the
    /// screen, shrunk to fit. `original` and `screen` are in screen coordinates (origin bottom left).
    static func frame(forPointSize point: CGSize, original: CGRect?, screen: CGRect) -> CGRect {
        if let original, original.width >= 20, original.height >= 20 {
            var frame = original
            frame.origin.x = min(max(frame.minX, screen.minX), max(screen.minX, screen.maxX - frame.width))
            frame.origin.y = min(max(frame.minY, screen.minY), max(screen.minY, screen.maxY - frame.height))
            return frame
        }
        let fit = min(1, (screen.width * 0.6) / max(point.width, 1), (screen.height * 0.6) / max(point.height, 1))
        let size = CGSize(width: max(80, point.width * fit), height: max(60, point.height * fit))
        return CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
    }

    static func pin(_ image: CapturedImage, at original: CGRect? = nil) {
        let point = CGSize(width: image.pointSize.width, height: image.pointSize.height)
        let screen = NSScreen.screens.first { original.map($0.frame.intersects) ?? false }?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = PinnedPicture(contentRect: frame(forPointSize: point, original: original, screen: screen),
                                  styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.show(image)
        open.append(panel)
        panel.orderFrontRegardless()
    }

    private var ratio: CGFloat = 1

    private func show(_ image: CapturedImage) {
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        ratio = CGFloat(image.cgImage.width) / CGFloat(max(image.cgImage.height, 1))
        aspectRatio = NSSize(width: ratio, height: 1)
        let view = PinnedView(frame: NSRect(origin: .zero, size: frame.size))
        view.image = NSImage(cgImage: image.cgImage, size: frame.size)
        view.pinned = self
        view.setAccessibilityLabel("Pinned picture")
        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override func close() { PinnedPicture.open.removeAll { $0 === self }; super.close() }
    override func cancelOperation(_ sender: Any?) { close() }
}

private final class PinnedView: NSImageView {
    weak var pinned: PinnedPicture?
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { pinned?.close() } else { super.mouseDown(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let window = pinned else { return }
        let factor = 1 + max(min(event.scrollingDeltaY, 20), -20) * 0.01
        var frame = window.frame
        let size = NSSize(width: max(80, frame.width * factor), height: max(60, frame.height * factor))
        frame.origin.x -= (size.width - frame.width) / 2
        frame.origin.y -= (size.height - frame.height) / 2
        frame.size = size
        window.setFrame(frame, display: true)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (title, alpha) in [("Opacity 100%", 1.0), ("Opacity 75%", 0.75), ("Opacity 50%", 0.5)] {
            let item = NSMenuItem(title: title, action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self; item.tag = Int(alpha * 100); menu.addItem(item)
        }
        menu.addItem(.separator())
        let close = NSMenuItem(title: "Close", action: #selector(closePin), keyEquivalent: "")
        close.target = self; menu.addItem(close)
        return menu
    }
    @objc private func setOpacity(_ sender: NSMenuItem) { pinned?.alphaValue = CGFloat(sender.tag) / 100 }
    @objc private func closePin() { pinned?.close() }
}

// MARK: - Drag the picture out

/// A button-like handle: drag it into Finder, Mail, a chat or any app that takes a picture.
struct DragOutHandle: NSViewRepresentable {
    let provider: () -> URL?

    func makeNSView(context: Context) -> DragOutNSView { DragOutNSView(provider: provider) }
    func updateNSView(_ view: DragOutNSView, context: Context) { view.provider = provider }
}

final class DragOutNSView: NSView, NSDraggingSource {
    var provider: () -> URL?
    init(provider: @escaping () -> URL?) { self.provider = provider; super.init(frame: .zero); toolTip = "Drag this into Finder, Mail or any app" }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        guard let url = provider() else { NSSound.beep(); return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        item.setDraggingFrame(NSRect(x: 0, y: 0, width: 48, height: 48), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    override func setAccessibilityLabel(_ label: String?) { super.setAccessibilityLabel(label) }
}

// MARK: - Save and Share popovers

/// What the Save menu is about to write.
enum SaveChoice: Hashable {
    case image(ImageFileFormat)
    /// An editable project (.deck): every annotation is still an object when it is opened again.
    case project
    case pdf

    var title: String {
        switch self {
        case .image(let format): format.displayName
        case .project: "Project"
        case .pdf: "PDF"
        }
    }

    var summary: String {
        switch self {
        case .image(let format): format.summary
        case .project: "Editable later: every annotation stays an object (.deck)"
        case .pdf: "A page with text you can search and select"
        }
    }
}

@MainActor
final class ExportModel: ObservableObject {
    @Published var choice = SaveChoice.image(.png)
    /// The picture format, when an image is chosen (the quality and size apply to it).
    var format: ImageFileFormat { if case .image(let f) = choice { f } else { .png } }
    static var choices: [SaveChoice] { ImageFileFormat.available.map(SaveChoice.image) + [.project, .pdf] }
    @Published var quality: [ImageFileFormat: Double] = [.jpeg: 0.9, .heic: 0.8, .avif: 0.6]
    @Published var alsoSaveProject = false
    @Published private(set) var sizes: [ImageFileFormat: Int] = [:]
    @Published var uploadState = UploadState.idle
    @Published var hasKey = Keychain.read(ImgbbUploader.keyAccount) != nil
    @Published var keyText = ""
    @Published var expiration = 0
    @Published var showImgbb = false
    @Published var showCloud = false
    /// The Cloud Upload settings as they are right now. Set by the window.
    var cloud: () -> CloudSettings = { CloudSettings() }
    var copyLinkAfterUpload: () -> Bool = { true }
    var onOpenSettings: (() -> Void)?

    enum UploadState: Equatable { case idle, working, done(UploadResult), failed(String) }

    var onSave: ((SaveChoice, Double, Bool) -> Void)?
    var onSaveAs: ((SaveChoice, Double, Bool) -> Void)?
    var onShareSheet: ((NSView) -> Void)?
    var onReveal: (() -> Void)?
    var onCopyPath: (() -> Void)?
    var onCopyLink: ((URL) -> Void)?
    var currentFileURL: () -> URL?
    /// Whether the picture hides anything (a project would still hold what is hidden).
    var hasRedactions: () -> Bool = { false }
    var snapshot: () -> CapturedImage
    var path: () -> String

    init(snapshot: @escaping () -> CapturedImage, currentFileURL: @escaping () -> URL?, path: @escaping () -> String) {
        self.snapshot = snapshot; self.currentFileURL = currentFileURL; self.path = path
    }

    /// A project is about to be written and the picture hides details: say that the project keeps the original.
    var showsProjectWarning: Bool {
        let writesProject: Bool
        switch choice {
        case .project: writesProject = true
        case .image: writesProject = alsoSaveProject
        case .pdf: writesProject = false
        }
        return writesProject && hasRedactions()
    }

    func quality(for format: ImageFileFormat) -> Double { quality[format] ?? format.defaultQuality }

    /// Encodes in the background to show what the file will really weigh.
    func measure() {
        guard case .image = choice else { return }
        let image = snapshot()
        let format = self.format, q = quality(for: format)
        Task.detached(priority: .utility) {
            let bytes = (try? FileSaver().encodedData(image, format: format, quality: q).count) ?? 0
            await MainActor.run { [weak self] in self?.sizes[format] = bytes }
        }
    }

    static func describe(_ bytes: Int) -> String {
        bytes >= 1_000_000 ? String(format: "%.1f MB", Double(bytes) / 1_000_000) : "\(max(1, bytes / 1000)) KB"
    }

    func saveKey() {
        let trimmed = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Keychain.write(trimmed, account: ImgbbUploader.keyAccount) else { return }
        keyText = ""; hasKey = true
    }

    func forgetKey() { Keychain.delete(ImgbbUploader.keyAccount); hasKey = false; uploadState = .idle }

    /// The destination chosen in Settings > Cloud Upload, or nil when none is.
    var cloudDestination: CloudDestination? { let d = cloud().destination; return d == .none ? nil : d }

    /// What will be sent, in words: "PNG" or "JPEG at 80%".
    var cloudFormatText: String {
        let (f, q) = CloudUploader.resolvedFormat(settings: cloud(), saveFormat: format, saveQuality: quality(for: format))
        return f.isLossy ? "\(f.displayName) at \(Int(q * 100))%" : f.displayName
    }

    /// Uploads to the chosen destination in the chosen format. Encoding and sending happen off the main thread.
    func uploadToCloud() {
        guard uploadState != .working else { return }
        uploadState = .working
        let image = snapshot()
        let settings = cloud().withSavedSecrets()
        let saveFormat = format, saveQuality = quality(for: format)
        Task {
            do {
                let link = try await CloudUploader.upload(image, settings: settings, saveFormat: saveFormat, saveQuality: saveQuality)
                uploadState = .done(UploadResult(url: link.url, deleteURL: link.deleteURL))
                if copyLinkAfterUpload() { onCopyLink?(link.url) }
            } catch let error as CloudError { uploadState = .failed(error.message) } catch { uploadState = .failed("The upload failed.") }
        }
    }

    func upload() {
        guard uploadState != .working else { return }
        uploadState = .working
        let image = snapshot()
        let seconds = [nil, 3600, 86400, 604800][min(max(expiration, 0), 3)]
        Task {
            do {
                let png = try FileSaver().encodedData(image, format: .png)
                let result = try await ImgbbUploader.upload(png: png, expiration: seconds)
                uploadState = .done(result)
            } catch let error as UploadError { uploadState = .failed(error.message) } catch { uploadState = .failed("The upload failed.") }
        }
    }
}

/// The Save menu, kept small: a row of format buttons, one line on the chosen one, a quality slider only where it matters, and two
/// buttons: Save As… (choose where) and Save (into the Save folder, or back to the project).
struct SaveMenuView: View {
    @ObservedObject var model: ExportModel
    var close: () -> Void

    private var sizeText: String? {
        guard case .image(let format) = model.choice, let bytes = model.sizes[format] else { return nil }
        return "about " + ExportModel.describe(bytes)
    }

    private var saveTitle: String {
        switch model.choice {
        case .image(let f): "Save \(f.displayName)"
        case .project: "Save Project"
        case .pdf: "Save PDF"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(Color(editor: EditorTheme.muted))
                Text(model.path()).font(.system(size: 11)).foregroundStyle(Color(editor: EditorTheme.muted)).lineLimit(1).truncationMode(.head)
            }
            FlowRow(spacing: 6) {
                ForEach(ExportModel.choices, id: \.self) { choice in
                    ChipButton(title: choice.title, selected: model.choice == choice) { model.choice = choice; model.measure() }
                        .help(choice.summary)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(model.choice.summary).font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let sizeText { Text(sizeText).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Color(editor: EditorTheme.text)).fixedSize() }
            }
            if case .image(let format) = model.choice {
                if format.isLossy {
                    HStack(spacing: 10) {
                        Text("Quality").font(.system(size: 12))
                        Slider(value: Binding(get: { model.quality(for: format) }, set: { model.quality[format] = $0 }), in: 0.1...1,
                               onEditingChanged: { if !$0 { model.measure() } }).accessibilityLabel("Quality")
                        Text("\(Int(model.quality(for: format) * 100))%").font(.system(size: 12)).monospacedDigit().foregroundStyle(Color(editor: EditorTheme.muted))
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                Toggle(isOn: $model.alsoSaveProject) { Text("Also keep an editable project (.deck)").font(.system(size: 12)) }
                    .toggleStyle(.checkbox)
            }
            if model.showsProjectWarning {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(red: 0.96, green: 0.62, blue: 0.1)).font(.system(size: 12))
                    Text("This picture hides details. A project keeps the original, so they can be recovered from the .deck file. Share the picture, not the project.")
                        .font(.system(size: 11)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                SecondaryButton(title: "Save As…") { close(); model.onSaveAs?(model.choice, model.quality(for: model.format), model.alsoSaveProject) }
                    .frame(width: 112)
                PrimaryButton(title: saveTitle, height: 36) { close(); model.onSave?(model.choice, model.quality(for: model.format), model.alsoSaveProject) }
            }
        }
        .padding(14).frame(width: 316).tint(Color(editor: EditorTheme.accent))
        .onAppear { model.measure() }
    }
}

struct ShareMenuView: View {
    @ObservedObject var model: ExportModel
    var close: () -> Void
    @State private var anchor: NSView?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.showImgbb { imgbb } else if model.showCloud { cloudView } else { menu }
        }
        .padding(8).frame(width: 300).tint(Color(editor: EditorTheme.accent))
    }

    private func row(_ title: String, _ detail: String? = nil, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(title).font(.system(size: 13)); Spacer(); if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(Color(editor: EditorTheme.muted)) } }
                .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled).foregroundStyle(Color(editor: EditorTheme.text)).opacity(enabled ? 1 : 0.45)
    }

    @ViewBuilder private var menu: some View {
        row("Share…", "macOS share sheet") { close(); model.onShareSheet?(NSApp.keyWindow?.contentView ?? NSView()) }
        Divider().padding(.vertical, 2)
        row("Show in Finder", enabled: model.currentFileURL() != nil) { close(); model.onReveal?() }
        row("Copy file path", enabled: model.currentFileURL() != nil) { close(); model.onCopyPath?() }
        Divider().padding(.vertical, 2)
        if let destination = model.cloudDestination {
            row("Upload to \(destination.title)…") { model.uploadState = .idle; model.showCloud = true }
        } else {
            row("Set up cloud upload…", "Drive or S3") { close(); model.onOpenSettings?() }
        }
        row("Upload to imgbb…", model.hasKey ? nil : "Needs your key") { model.showImgbb = true }
        Text("Uploads only happen when you press Upload. Save the picture first to use Finder actions.").font(.system(size: 11))
            .foregroundStyle(Color(editor: EditorTheme.muted)).padding(.horizontal, 10).padding(.vertical, 4)
    }

    @ViewBuilder private var cloudView: some View {
        Button { model.showCloud = false; model.uploadState = .idle } label: { Label("Back", systemImage: "chevron.left").font(.system(size: 12)) }.buttonStyle(.link).padding(.horizontal, 6)
        VStack(alignment: .leading, spacing: 10) {
            Text("Upload to \(model.cloudDestination?.title ?? "the cloud")").font(.system(size: 14, weight: .semibold))
            Text("Sent as \(model.cloudFormatText). Change the format and file name in Settings > Cloud Upload.").font(.system(size: 12))
                .foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
            switch model.uploadState {
            case .idle: Button("Upload") { model.uploadToCloud() }.buttonStyle(.borderedProminent)
            case .working: HStack { ProgressView().controlSize(.small); Text("Uploading…").font(.system(size: 12)) }
            case .failed(let why): Text(why).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                Button("Try again") { model.uploadToCloud() }
            case .done(let result):
                Text(result.url.absoluteString).font(.system(size: 12)).textSelection(.enabled).lineLimit(2)
                HStack { Button("Copy link") { model.onCopyLink?(result.url) }.buttonStyle(.borderedProminent)
                         Button("Open") { NSWorkspace.shared.open(result.url) } }
            }
        }.padding(10)
    }

    @ViewBuilder private var imgbb: some View {
        Button { model.showImgbb = false; model.uploadState = .idle } label: { Label("Back", systemImage: "chevron.left").font(.system(size: 12)) }.buttonStyle(.link).padding(.horizontal, 6)
        VStack(alignment: .leading, spacing: 10) {
            Text(model.hasKey ? "Upload to imgbb" : "Connect imgbb").font(.system(size: 14, weight: .semibold))
            if !model.hasKey {
                Text("Paste your imgbb API key (from api.imgbb.com). It is kept in your Keychain and only sent to imgbb.").font(.system(size: 12)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
                SecureField("API key", text: $model.keyText).textFieldStyle(.roundedBorder)
                Button("Save key") { model.saveKey() }.buttonStyle(.borderedProminent).disabled(model.keyText.isEmpty)
            } else {
                Picker("Delete after", selection: $model.expiration) {
                    Text("Never").tag(0); Text("1 hour").tag(1); Text("1 day").tag(2); Text("1 week").tag(3)
                }.pickerStyle(.segmented)
                switch model.uploadState {
                case .idle: Button("Upload") { model.upload() }.buttonStyle(.borderedProminent)
                case .working: HStack { ProgressView().controlSize(.small); Text("Uploading…").font(.system(size: 12)) }
                case .failed(let why): Text(why).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    Button("Try again") { model.upload() }
                case .done(let result):
                    Text(result.url.absoluteString).font(.system(size: 12)).textSelection(.enabled).lineLimit(2)
                    HStack { Button("Copy link") { model.onCopyLink?(result.url) }.buttonStyle(.borderedProminent)
                             Button("Open") { NSWorkspace.shared.open(result.url) } }
                }
                Button("Remove saved key") { model.forgetKey() }.buttonStyle(.link).font(.system(size: 11))
            }
        }.padding(10)
    }
}

/// "Drag image out": a small pill at the bottom of the picture that is a drag handle for the finished picture.
struct DragOutChip: View {
    let provider: () -> URL?
    var body: some View {
        HStack(spacing: 6) {
            RibbonIcon(id: "drag", size: 14)
            Text("Drag image out").font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Color(editor: EditorTheme.text))
        .padding(.horizontal, 10).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(editor: EditorTheme.panel)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
        .overlay(DragOutHandle(provider: provider))
        .accessibilityLabel("Drag image out").accessibilityHint("Drag into Finder, Mail or any app")
    }
}
