import AppKit
import Cloud
import CoreModels
import Platform
import Settings

/// Uploads pictures to the chosen destination and tells the user how it went. Idle until something is uploaded.
@MainActor
final class CloudUploadService {
    private let store: SettingsStore

    init(store: SettingsStore) { self.store = store }

    var isEnabled: Bool { CloudDestination(rawValue: store.string(CloudSettingKey.destination)).map { $0 != .none } ?? false }
    var autoUploads: Bool { isEnabled && store.bool(CloudSettingKey.autoUpload) }
    var copiesLink: Bool { store.bool(CloudSettingKey.copyLink) }

    var settings: CloudSettings {
        CloudSettings.make(string: { store.string($0) }, bool: { store.bool($0) }, double: { store.double($0) })
    }

    private var saveFormat: ImageFileFormat { ImageFileFormat(rawValue: store.string(SettingID.format)) ?? .png }

    /// The app and window a capture came from, for `{app}` and `{window}` in the file name. Looked up when the capture is made.
    func context(for source: CaptureTarget?, kind: String = "screenshot") -> NamingContext {
        guard case .window(let id)? = source,
              let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first else { return NamingContext(kind: kind) }
        return NamingContext(app: info[kCGWindowOwnerName as String] as? String, window: info[kCGWindowName as String] as? String, kind: kind)
    }

    /// Uploads a video or other file as it is, then reports like a picture upload does.
    func upload(file url: URL, status: ((String) -> Void)? = nil) {
        guard isEnabled else { UploadToast.show("Choose where to upload in Settings > Cloud Upload.", failed: true); return }
        let settings = self.settings.withSavedSecrets()
        let copy = copiesLink
        let name = CloudDestination(rawValue: store.string(CloudSettingKey.destination))?.title ?? "the cloud"
        status?("Uploading…")
        UploadToast.show("Uploading to \(name)…", symbol: "icloud.and.arrow.up", persistent: true)
        Task {
            do {
                let link = try await CloudUploader.upload(file: url, settings: settings)
                if copy {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
                }
                status?(copy ? "Link copied" : "Uploaded")
                UploadToast.show(copy ? "Uploaded. Link copied." : "Uploaded.", url: link.url)
            } catch let error as CloudError {
                status?("Upload failed")
                UploadToast.show(error.message, failed: true)
            } catch {
                status?("Upload failed")
                UploadToast.show("The upload failed.", failed: true)
            }
        }
    }

    /// Uploads, copies the link if asked, and shows the result. `status` also gets short progress text ("Uploading…", "Link copied").
    func upload(_ image: CapturedImage, context: NamingContext = NamingContext(), status: ((String) -> Void)? = nil) {
        guard isEnabled else { UploadToast.show("Choose where to upload in Settings > Cloud Upload.", failed: true); return }
        let settings = self.settings.withSavedSecrets()
        let format = saveFormat, quality = store.double(SettingID.jpegQuality), copy = copiesLink
        let name = CloudDestination(rawValue: store.string(CloudSettingKey.destination))?.title ?? "the cloud"
        status?("Uploading…")
        UploadToast.show("Uploading to \(name)…", symbol: "icloud.and.arrow.up", persistent: true)
        Task {
            do {
                let link = try await CloudUploader.upload(image, settings: settings, saveFormat: format, saveQuality: quality, context: context)
                if copy {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
                }
                status?(copy ? "Link copied" : "Uploaded")
                UploadToast.show(copy ? "Uploaded. Link copied." : "Uploaded.", url: link.url)
            } catch let error as CloudError {
                status?("Upload failed")
                UploadToast.show(error.message, failed: true)
            } catch {
                status?("Upload failed")
                UploadToast.show("The upload failed.", failed: true)
            }
        }
    }
}

/// A small floating message near the top of the screen, for results that have no window of their own to show them in.
@MainActor
enum UploadToast {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?

    static func show(_ text: String, symbol: String? = nil, failed: Bool = false, persistent: Bool = false, url: URL? = nil) {
        hideTask?.cancel()
        panel?.orderOut(nil)
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol ?? (failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"), accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = failed ? .systemOrange : (symbol == nil ? .systemGreen : .secondaryLabelColor)
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.maximumNumberOfLines = 3
        label.preferredMaxLayoutWidth = 340
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 16)
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: background.leadingAnchor), stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
                                     stack.topAnchor.constraint(equalTo: background.topAnchor), stack.bottomAnchor.constraint(equalTo: background.bottomAnchor)])
        let size = stack.fittingSize
        let toast = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        toast.contentView = background
        toast.isOpaque = false
        toast.backgroundColor = .clear
        toast.level = .statusBar
        toast.hasShadow = true
        toast.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        toast.ignoresMouseEvents = url == nil
        if let screen = NSScreen.main {
            toast.setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 24))
        }
        if let url {
            let click = NSClickGestureRecognizer(target: ToastOpener.shared, action: #selector(ToastOpener.open))
            ToastOpener.shared.url = url
            background.addGestureRecognizer(click)
        }
        toast.orderFrontRegardless()
        panel = toast
        NSAccessibility.post(element: toast, notification: .announcementRequested, userInfo: [.announcement: text])
        if !persistent {
            hideTask = Task {
                try? await Task.sleep(nanoseconds: failed ? 6_000_000_000 : 3_500_000_000)
                guard !Task.isCancelled else { return }
                toast.orderOut(nil)
                if panel === toast { panel = nil }
            }
        }
    }
}

@MainActor
private final class ToastOpener: NSObject {
    static let shared = ToastOpener()
    var url: URL?
    @objc func open() { if let url { NSWorkspace.shared.open(url) } }
}
