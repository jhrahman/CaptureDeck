import AppKit
import Combine
import DesignSystem
import Foundation
import Settings
import SwiftUI
import Updates

/// Connects the updater to the app: its schedule follows the "Update CaptureDeck automatically" setting, it installs a prepared update
/// when the app quits, and it supplies the status row of the Settings window.
@MainActor
final class UpdateController {
    static let repository = "jhrahman/CaptureDeck"

    let manager: UpdateManager
    private let store: SettingsStore
    private var subscriptions = Set<AnyCancellable>()
    /// Whether this is an installed app bundle that can replace itself (a development build run from the build folder cannot).
    let canSelfUpdate: Bool

    init?(store: SettingsStore, canRestartNow: @escaping @MainActor @Sendable () -> Bool) {
        guard let versionText = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let version = SemanticVersion(versionText), let identifier = Bundle.main.bundleIdentifier else { return nil }
        self.store = store
        canSelfUpdate = Bundle.main.bundleURL.pathExtension == "app"
        let work = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("CaptureDeck/Updates", isDirectory: true)
        let environment = UpdateEnvironment.github(
            repository: Self.repository, installURL: Bundle.main.bundleURL, processID: ProcessInfo.processInfo.processIdentifier,
            canRestartNow: canRestartNow, terminate: { NSApp.terminate(nil) })
        let last = store.double(SettingID.updatesLastChecked)
        manager = UpdateManager(currentVersion: version, environment: environment, workFolder: work, bundleIdentifier: identifier,
                                lastChecked: last > 0 ? Date(timeIntervalSince1970: last) : nil)
        manager.isAutomatic = { [weak store] in store?.bool(SettingID.updatesAutomatic) ?? false }
        manager.persistLastChecked = { [weak store] date in store?.set(date.timeIntervalSince1970, for: SettingID.updatesLastChecked) }
    }

    /// Starts watching for the setting to change, and checking in the background while it is on.
    func start() {
        guard canSelfUpdate else { return }
        apply()
        store.changes.filter { $0 == SettingID.updatesAutomatic }.sink { [weak self] _ in self?.apply() }.store(in: &subscriptions)
    }

    private func apply() {
        if store.bool(SettingID.updatesAutomatic) {
            manager.startSchedule(firstDelay: 5)           // turning it on checks soon
        } else {
            manager.stopSchedule()
        }
    }

    /// A downloaded update is put in place after the app has quit.
    func willTerminate() { manager.installOnQuit() }

    /// The Settings row: what version this is, how the last check went, and the buttons that matter right now.
    func settingsRow() -> AnyView { AnyView(UpdateStatusRow(manager: manager, canSelfUpdate: canSelfUpdate)) }
}

private struct UpdateStatusRow: View {
    @ObservedObject var manager: UpdateManager
    let canSelfUpdate: Bool

    private var busy: Bool {
        switch manager.state { case .checking, .downloading, .installing: true; default: false }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(canSelfUpdate ? manager.statusText : "Version \(manager.currentVersion) · updates apply to the installed app, not a development build")
                .font(.system(size: 13)).foregroundStyle(Color(editor: EditorTheme.muted))
                .multilineTextAlignment(.trailing).frame(maxWidth: 300, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
            if case .ready = manager.state {
                Button("Restart to Update") { try? manager.restartToUpdate() }.buttonStyle(.borderedProminent).tint(Color(editor: EditorTheme.primary))
            } else {
                Button(busy ? "Working…" : "Check Now") { Task { await manager.check(userInitiated: true) } }
                    .disabled(busy || !canSelfUpdate)
            }
        }
        .controlSize(.regular)
    }
}
