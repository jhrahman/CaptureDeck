import AppKit
import SwiftUI

/// The window of the menu bar panel: under the icon, closed by Esc, a click elsewhere or any choice. Nothing of it exists while closed.
@MainActor
final class MenuPanelController {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        var onKey: (NSEvent) -> Bool = { _ in false }
        override func keyDown(with event: NSEvent) { if !onKey(event) { super.keyDown(with: event) } }
        override func performKeyEquivalent(with event: NSEvent) -> Bool { onKey(event) || super.performKeyEquivalent(with: event) }
        override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    }

    private var panel: Panel?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    /// Told when the panel closes, however it was closed.
    var onClose: () -> Void = {}
    var isOpen: Bool { panel != nil }

    func show(_ model: MenuPanelModel, below anchor: NSRect, on screen: NSScreen) {
        close()
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        // Opened in the middle of a recording, the panel must not appear in the video.
        if model.recording.phase != .idle { panel.sharingType = .none }
        panel.setAccessibilityLabel("CaptureDeck menu")
        panel.onKey = { [weak self] event in self?.handle(event, model) == true }

        let room = anchor.minY - screen.visibleFrame.minY - 12
        let host = NSHostingView(rootView: MenuPanelContainer(model: model, room: room, resized: { [weak self] in self?.resize($0) }))
        panel.contentView = host
        self.panel = panel
        let size = host.fittingSize
        let visible = screen.visibleFrame
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: anchor.minY - 6 - size.height, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        watch()
    }

    /// Keeps the top edge under the icon when the content grows or shrinks (a recording starting, say).
    private func resize(_ size: CGSize) {
        guard let panel, size.height > 0, abs(size.height - panel.frame.height) > 0.5 else { return }
        let frame = panel.frame
        panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: frame.width, height: size.height), display: true)
    }

    private func handle(_ event: NSEvent, _ model: MenuPanelModel) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers ?? ""
        if event.keyCode == 53 { close(); return true }
        if flags == .command {
            if key == "," { model.perform(.settings); return true }
            if key == "q" { model.perform(.quit); return true }
            if key == "w" { close(); return true }
            return false
        }
        guard flags.isEmpty, let action = model.action(forKey: key) else { return false }
        model.perform(action)
        return true
    }

    private func watch() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // A click in another app, or in another of this app's windows (the menu bar icon handles its own).
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in MainActor.assumeIsolated { self?.close() } }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            nonisolated(unsafe) let clicked = event
            MainActor.assumeIsolated {
                if let self, let window = clicked.window, window !== self.panel, window.level != .statusBar, window.level != .popUpMenu { self.close() }
            }
            return event
        }) { monitors.append(local) }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            // Not at once: a menu or tooltip of the panel's own can take key for a moment.
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.panel?.isKeyWindow == false { self.close() } } }
        })
    }

    func close() {
        guard let panel else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        for observer in observers { NotificationCenter.default.removeObserver(observer); NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        panel.orderOut(nil)
        panel.contentView = nil
        self.panel = nil
        onClose()
    }
}

/// Rounds the panel's corners, adds its hairline edge, scrolls if the screen is too short, and reports its height.
private struct MenuPanelContainer: View {
    @ObservedObject var model: MenuPanelModel
    let room: CGFloat
    let resized: (CGSize) -> Void
    @State private var natural: CGFloat = 0

    var body: some View {
        Group {
            if room > 200, natural > room {
                ScrollView(showsIndicators: false) { content }.frame(height: room)
            } else {
                content
            }
        }
        .frame(width: MenuPanelView.width)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(MenuPalette.border))
        .fixedSize()
        .background(GeometryReader { proxy in
            Color.clear.onAppear { resized(proxy.size) }.onChange(of: proxy.size) { resized($0) }
        })
    }

    private var content: some View {
        MenuPanelView(model: model)
            .background(GeometryReader { proxy in
                Color.clear.onAppear { natural = proxy.size.height }.onChange(of: proxy.size.height) { natural = $0 }
            })
    }
}
