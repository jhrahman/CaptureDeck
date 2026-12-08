import AppKit
import DesignSystem
import Settings
import SwiftUI
import UniformTypeIdentifiers

/// Saving the settings to a file and loading them again: what it is for, how to do it, and what happened. Lives on the General page.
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

    private let steps = [
        "Click Export and save the settings file.",
        "Copy that file to the other Mac, for example with AirDrop or iCloud Drive.",
        "There, open Settings > General, click Import and choose the file.",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(editor: EditorTheme.text))
                .padding(.leading, 2).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14) {
                info
                Rectangle().fill(Color(editor: EditorTheme.border)).frame(height: 1)
                VStack(alignment: .leading, spacing: 6) {
                    Text("How to use it").font(.system(size: 14, weight: .medium)).foregroundStyle(Color(editor: EditorTheme.text))
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).").monospacedDigit().frame(width: 16, alignment: .trailing)
                            Text(step).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted))
                    }
                }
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

    private var info: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "info.circle.fill").font(.system(size: 18)).foregroundStyle(Color(editor: EditorTheme.accentText)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Keep your setup safe, or use it on another Mac").font(.system(size: 14, weight: .medium)).foregroundStyle(Color(editor: EditorTheme.text))
                Text("The file holds the settings you have changed from their defaults. It never holds passwords or upload keys, capture history or video edits. Importing changes only the settings in the file, and takes effect right away.")
                    .font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted)).lineSpacing(2)
            }
            .fixedSize(horizontal: false, vertical: true)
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
