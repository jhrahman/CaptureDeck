import AppKit
import Cloud
import CoreModels
import ImageIO
import Settings
import SwiftUI
import UniformTypeIdentifiers

/// How the preview looks and behaves, read from Settings at the moment a capture finishes (so a change applies to the very next one).
struct CapturePreviewSettings {
    enum Corner: String, CaseIterable { case bottomRight, bottomLeft, topRight, topLeft
        var title: String { ["Bottom right", "Bottom left", "Top right", "Top left"][Self.allCases.firstIndex(of: self)!] }
        var isRight: Bool { self == .bottomRight || self == .topRight }
        var isBottom: Bool { self == .bottomRight || self == .bottomLeft }
    }
    enum Style: String, CaseIterable { case fly, slide, pop, fade
        var title: String { ["Fly in from the screen", "Slide in", "Pop", "Fade"][Self.allCases.firstIndex(of: self)!] }
    }
    enum Size: String, CaseIterable { case small, medium, large
        var title: String { rawValue.capitalized }
        var longEdge: CGFloat { switch self { case .small: 190; case .medium: 270; case .large: 380 } }
    }

    var enabled: Bool
    var corner: Corner
    var style: Style
    var size: Size
    var flash: Bool
    var seconds: Double          // 0 = stays until closed
    var pauseOnHover: Bool
    var showButtons: Bool
    var showInfo: Bool
    /// Whether an upload destination is chosen, so the preview offers an Upload button.
    var canUpload: Bool

    @MainActor init(store: SettingsStore) {
        enabled = store.bool(SettingID.previewEnabled)
        corner = Corner(rawValue: store.string(SettingID.previewCorner)) ?? .bottomRight
        style = Style(rawValue: store.string(SettingID.previewStyle)) ?? .fly
        size = Size(rawValue: store.string(SettingID.previewSize)) ?? .medium
        flash = store.bool(SettingID.previewFlash)
        seconds = Double(store.string(SettingID.previewSeconds)) ?? 5
        pauseOnHover = store.bool(SettingID.previewPauseOnHover)
        showButtons = store.bool(SettingID.previewButtons)
        showInfo = store.bool(SettingID.previewInfo)
        canUpload = store.string(CloudSettingKey.destination) != CloudDestination.none.rawValue
    }
}

/// What the preview's buttons do.
struct CapturePreviewActions {
    var edit: (CapturedImage) -> Void
    var copy: (CapturedImage) -> Void
    var save: (CapturedImage) -> Void
    /// Uploads the picture; the second argument is told short progress text ("Uploading…", "Link copied").
    var upload: (CapturedImage, @escaping (String) -> Void) -> Void
    /// Floats the picture where it was taken from.
    var pin: (CapturedImage) -> Void = { _ in }
}

/// The small floating preview that appears in a corner of the screen after each capture: a flash, the picture flying into the corner,
/// then a thumbnail with Edit / Copy / Save that closes itself after a few seconds (and waits while the pointer is over it).
@MainActor
final class CapturePreviewController {
    private let store: SettingsStore
    private let actions: CapturePreviewActions
    private var panel: NSPanel?
    private var overlay: NSWindow?
    private var model: PreviewModel?
    private var timer: Task<Void, Never>?
    private var generation = 0

    init(store: SettingsStore, actions: CapturePreviewActions) {
        self.store = store
        self.actions = actions
    }

    func show(_ image: CapturedImage) {
        let settings = CapturePreviewSettings(store: store)
        guard settings.enabled else { return }
        dismiss(animated: false)
        generation += 1
        let mine = generation

        let screen = Self.screen()
        let pad: CGFloat = 26
        let aspect = CGFloat(image.cgImage.width) / max(CGFloat(image.cgImage.height), 1)
        var thumb = aspect >= 1 ? CGSize(width: settings.size.longEdge, height: settings.size.longEdge / aspect)
                                : CGSize(width: settings.size.longEdge * aspect, height: settings.size.longEdge)
        thumb = CGSize(width: max(thumb.width, 120), height: max(thumb.height, 80))
        let margin: CGFloat = 14
        let area = screen.visibleFrame
        let panelSize = CGSize(width: thumb.width + pad * 2, height: thumb.height + pad * 2)
        let origin = CGPoint(x: settings.corner.isRight ? area.maxX - panelSize.width - margin + pad : area.minX + margin - pad,
                             y: settings.corner.isBottom ? area.minY + margin - pad : area.maxY - panelSize.height - margin + pad)
        let panelFrame = CGRect(origin: origin, size: panelSize)
        let thumbFrame = panelFrame.insetBy(dx: pad, dy: pad)

        let model = PreviewModel(image: image, thumbSize: thumb, pad: pad, settings: settings)
        model.onEdit = { [weak self] in guard let self else { return }; self.actions.edit(image); self.dismiss(animated: true) }
        model.onCopy = { [weak self] in self?.actions.copy(image) }
        model.onSave = { [weak self] in self?.actions.save(image) }
        model.onPin = { [weak self] in self?.actions.pin(image) }
        model.onUpload = { [weak self, weak model] in self?.actions.upload(image) { text in model?.confirm(text) } }
        model.onClose = { [weak self] in self?.dismiss(animated: true) }
        self.model = model

        let panel = NSPanel(contentRect: panelFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: PreviewCard(model: model))
        host.frame = CGRect(origin: .zero, size: panelSize)
        panel.contentView = host
        self.panel = panel

        // The file used when the thumbnail is dragged into another app.
        Task.detached(priority: .utility) { [weak model] in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("CaptureDeck Preview \(UUID().uuidString.prefix(6)).png")
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(destination, image.cgImage, nil)
            if CGImageDestinationFinalize(destination) { await MainActor.run { model?.dragFile = url } }
        }

        let begin: @MainActor () -> Void = { [weak self] in
            guard let self, self.generation == mine, let panel = self.panel else { return }
            panel.orderFrontRegardless()
            model.appear(style: settings.style, flash: settings.flash, instantly: settings.style == .fly)
            self.startTimer(settings: settings, generation: mine)
        }
        if settings.style == .fly {
            fly(image, from: screen, to: thumbFrame, flash: settings.flash, done: begin)
        } else {
            begin()
        }
    }

    func dismiss(animated: Bool) {
        timer?.cancel(); timer = nil
        generation += 1
        overlay?.orderOut(nil); overlay = nil
        guard let panel else { return }
        self.panel = nil
        let model = self.model
        self.model = nil
        if animated, let model {
            model.leave()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { panel.orderOut(nil); panel.contentView = nil }
        } else {
            panel.orderOut(nil); panel.contentView = nil
        }
    }

    private func startTimer(settings: CapturePreviewSettings, generation mine: Int) {
        guard settings.seconds > 0 else { return }
        timer = Task { [weak self] in
            var elapsed = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self, self.generation == mine, let model = self.model else { return }
                if !(settings.pauseOnHover && model.hovering) { elapsed += 0.05 }
                model.progress = min(elapsed / settings.seconds, 1)
                if elapsed >= settings.seconds { self.dismiss(animated: true); return }
            }
        }
    }

    /// The screen the pointer is on (where the capture was just made), else the main one.
    private static func screen() -> NSScreen {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// The camera moment: a white flash, then the whole picture shrinks into the corner where the thumbnail sits.
    private func fly(_ image: CapturedImage, from screen: NSScreen, to target: CGRect, flash: Bool, done: @escaping @MainActor () -> Void) {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let root = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        root.wantsLayer = true
        window.contentView = root

        let local = target.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let layer = CALayer()
        layer.contents = image.cgImage
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.shadowOpacity = 0
        layer.frame = root.bounds
        root.layer?.addSublayer(layer)
        window.orderFrontRegardless()
        overlay = window

        let whiteout = CALayer()
        whiteout.backgroundColor = NSColor.white.cgColor
        whiteout.frame = root.bounds
        whiteout.opacity = 0
        root.layer?.addSublayer(whiteout)

        let duration = 0.5
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                guard let self, self.overlay === window else { return }
                done()
                // The real thumbnail is already in place underneath; take the flying copy away a moment later, so there is no blink.
                try? await Task.sleep(nanoseconds: 60_000_000)
                if self.overlay === window { window.orderOut(nil); self.overlay = nil }
            }
        }
        layer.frame = local
        layer.cornerRadius = 12
        let move = CAAnimationGroup()
        let frame = CABasicAnimation(keyPath: "bounds")
        frame.fromValue = CGRect(origin: .zero, size: root.bounds.size)
        frame.toValue = CGRect(origin: .zero, size: local.size)
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
        position.toValue = CGPoint(x: local.midX, y: local.midY)
        let corners = CABasicAnimation(keyPath: "cornerRadius")
        corners.fromValue = 0
        corners.toValue = 12
        move.animations = [frame, position, corners]
        move.duration = duration
        move.beginTime = CACurrentMediaTime() + (flash ? 0.14 : 0.05)
        move.fillMode = .backwards
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.0, 0.2, 1.0)
        layer.add(move, forKey: "fly")
        if flash {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 0.85, 0]
            fade.keyTimes = [0, 0.25, 1]
            fade.duration = 0.32
            whiteout.add(fade, forKey: "flash")
        }
        CATransaction.commit()
    }
}

// MARK: - The thumbnail

@MainActor
final class PreviewModel: ObservableObject {
    let image: CapturedImage
    let thumbSize: CGSize
    let pad: CGFloat
    let settings: CapturePreviewSettings
    @Published var shown = false
    @Published var flashing = false
    @Published var hovering = false
    @Published var progress = 0.0
    @Published var leaving = false
    var dragFile: URL?
    var onEdit: () -> Void = {}
    var onCopy: () -> Void = {}
    var onSave: () -> Void = {}
    var onUpload: () -> Void = {}
    var onPin: () -> Void = {}
    var onClose: () -> Void = {}
    @Published var confirmation: String?

    init(image: CapturedImage, thumbSize: CGSize, pad: CGFloat, settings: CapturePreviewSettings) {
        (self.image, self.thumbSize, self.pad, self.settings) = (image, thumbSize, pad, settings)
    }

    func appear(style: CapturePreviewSettings.Style, flash: Bool, instantly: Bool) {
        if instantly { shown = true; return }
        withAnimation(style == .pop ? .spring(response: 0.38, dampingFraction: 0.62) : .easeOut(duration: 0.34)) { shown = true }
        if flash {
            flashing = true
            withAnimation(.easeOut(duration: 0.45).delay(0.05)) { flashing = false }
        }
    }

    func leave() { withAnimation(.easeIn(duration: 0.26)) { leaving = true } }

    func confirm(_ text: String) {
        confirmation = text
        Task { try? await Task.sleep(nanoseconds: 1_200_000_000); await MainActor.run { if self.confirmation == text { self.confirmation = nil } } }
    }
}

private struct PreviewCard: View {
    @ObservedObject var model: PreviewModel

    private var style: CapturePreviewSettings.Style { model.settings.style }
    private var fromRight: CGFloat { model.settings.corner.isRight ? 1 : -1 }

    var body: some View {
        ZStack {
            Image(nsImage: NSImage(cgImage: model.image.cgImage, size: model.thumbSize))
                .resizable().scaledToFill()
                .frame(width: model.thumbSize.width, height: model.thumbSize.height).clipped()
                .overlay(Color.white.opacity(model.flashing ? 0.9 : 0))
                .overlay(alignment: .bottom) { progressBar }
                .overlay { if model.hovering { Color.black.opacity(0.28).transition(.opacity) } }
                .overlay { controls }
                .overlay(alignment: .topTrailing) { closeButton }
                .overlay(alignment: .bottomLeading) { info }
                .overlay(alignment: .top) { confirmation }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                .shadow(color: .black.opacity(0.38), radius: 14, y: 6)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onTapGesture { model.onEdit() }
                .onDrag { model.dragFile.map { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider() }
                .help("Click to edit, or drag to use the picture elsewhere")
        }
        .frame(width: model.thumbSize.width + model.pad * 2, height: model.thumbSize.height + model.pad * 2)
        .scaleEffect(scale)
        .offset(x: offsetX)
        .opacity(opacity)
        .onHover { hovering in withAnimation(.easeOut(duration: 0.15)) { model.hovering = hovering } }
    }

    private var scale: CGFloat {
        if model.leaving { return 0.94 }
        guard !model.shown else { return 1 }
        return style == .pop ? 0.5 : 0.96
    }
    private var offsetX: CGFloat {
        if model.leaving { return fromRight * (style == .fade ? 0 : 60) }
        guard !model.shown else { return 0 }
        return style == .slide ? fromRight * (model.thumbSize.width + 60) : 0
    }
    private var opacity: Double { model.leaving ? 0 : (model.shown ? 1 : 0) }

    @ViewBuilder private var progressBar: some View {
        if model.settings.seconds > 0 {
            GeometryReader { geometry in
                Rectangle().fill(Color.white.opacity(0.85))
                    .frame(width: geometry.size.width * (1 - model.progress), height: 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .allowsHitTesting(false)
            .opacity(model.hovering ? 0.4 : 1)
        }
    }

    @ViewBuilder private var controls: some View {
        if model.hovering && model.settings.showButtons {
            HStack(spacing: 8) {
                chip("Edit", "pencil.and.outline") { model.onEdit() }
                chip("Copy", "doc.on.doc") { model.onCopy(); model.confirm("Copied") }
                chip("Save", "square.and.arrow.down") { model.onSave(); model.confirm("Saved") }
                chip("Pin", "pin") { model.onPin(); model.confirm("Pinned") }
                if model.settings.canUpload { chip("Upload", "icloud.and.arrow.up") { model.onUpload() } }
            }
            .transition(.opacity)
        }
    }

    private func chip(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.white).frame(width: 46, height: 42)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
        }
        .buttonStyle(.plain).accessibilityLabel(title)
    }

    @ViewBuilder private var closeButton: some View {
        if model.hovering {
            Button { model.onClose() } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 20, height: 20).background(Circle().fill(Color.black.opacity(0.55)))
            }
            .buttonStyle(.plain).padding(6).accessibilityLabel("Close preview")
            .transition(.opacity)
        }
    }

    @ViewBuilder private var info: some View {
        if model.hovering && model.settings.showInfo {
            Text("\(model.image.cgImage.width) × \(model.image.cgImage.height)")
                .font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(7).transition(.opacity)
        }
    }

    @ViewBuilder private var confirmation: some View {
        if let text = model.confirmation {
            Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(Color.green.opacity(0.85)))
                .padding(.top, 8).transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}
