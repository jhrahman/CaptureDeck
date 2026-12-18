import AppKit
import CoreModels
import Settings
import SwiftUI
import Testing
@testable import CaptureDeck
@testable import SettingsUI

/// Draws every page of the Settings window, at its smallest and at a usual size. Set SETTINGS_SHOTS to a folder to look at them.
@MainActor
struct SettingsScreenTests {
    @Test func everyPageDrawsAtTheSmallestAndAUsualSize() async throws {
        let store = SettingsStore(registry: AppSettings.registry(modes: []), defaults: UserDefaults(suiteName: "shots-\(UUID().uuidString)")!)
        defer { UserDefaults.standard.removeObject(forKey: "settings.selectedTab") }
        let folder = ProcessInfo.processInfo.environment["SETTINGS_SHOTS"]
        if let folder { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        for section in store.registry.sections {
            UserDefaults.standard.set(section.id, forKey: "settings.selectedTab")
            for (label, size) in [("min", NSSize(width: 820, height: 580)), ("full", NSSize(width: 860, height: section.id == "drawing" ? 3400 : 2600))] {
                let host = NSHostingView(rootView: SettingsView(store: store))
                host.frame = NSRect(origin: .zero, size: size)
                host.appearance = NSAppearance(named: .darkAqua)
                let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(nanoseconds: 150_000_000)
                host.layoutSubtreeIfNeeded()
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                if let folder, let png = rep.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(section.id)-\(label).png"))
                }
                #expect(rep.pixelsWide > 0)
            }
        }
    }

    /// A description is a line or two, not a paragraph.
    @Test func settingDescriptionsStayShort() {
        let registry = AppSettings.registry(modes: [])
        let long = registry.definitions.filter { ($0.help?.count ?? 0) > 120 }.map { "\($0.title) (\($0.help!.count))" }
        #expect(long.isEmpty, "\(long)")
    }
}
