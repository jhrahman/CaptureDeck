import AppKit
import DesignSystem
import Settings
import SwiftUI
import UniformTypeIdentifiers

/// Saving the settings to a file and loading them again. Lives on the General page.
struct SettingsTransferCard: View {
    @ObservedObject var store: SettingsStore
    var title = "Backup and transfer"
    @State private var result: (text: String, good: Bool)?

    /// Words that bring this card up in the settings search.
    static func matches(_ query: String) -> Bool {
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        let words = ["export", "import", "backup", "back up", "transfer", "restore", "another mac", "settings file"]
        return wanted.count >= 3 && words.contains { $0.hasPrefix(wanted) || wanted.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                .padding(.leading, 2).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14) {
                Text("Move your settings to another Mac. Passwords, upload keys and history are never included.")
                    .font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { exportSettings() } label: { Label("Export", systemImage: "square.and.arrow.up") }
                        .help("Save your settings to a file")
                    Button { importSettings() } label: { Label("Import", systemImage: "square.and.arrow.down") }
                        .help("Load settings from a file. They take effect right away.")
                }
                .tint(Color(nsColor: .labelColor)).controlSize(.large)
                if let result {
                    Label(result.text, systemImage: result.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 13)).foregroundStyle(result.good ? Color.green : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(editor: EditorTheme.panel))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CaptureDeck settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportJSON().write(to: url, options: .atomic)
            // Only applied settings are written, so say so when some are still waiting for Apply.
            show("Saved \(url.lastPathComponent)." + (store.hasPending ? " Changes you have not applied are not in it." : ""), good: true)
        } catch {
            show("The file could not be saved: \(error.localizedDescription)", good: false)
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else { return show("\(url.lastPathComponent) could not be read.", good: false) }
        let count = store.importJSON(data)
        if count == 0 { show("Nothing was imported: \(url.lastPathComponent) holds no CaptureDeck settings.", good: false) }
        else { show("Imported \(count) setting\(count == 1 ? "" : "s") from \(url.lastPathComponent).", good: true) }
    }

    private func show(_ text: String, good: Bool) {
        result = (text, good)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
