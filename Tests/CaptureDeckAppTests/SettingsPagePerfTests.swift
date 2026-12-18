import AppKit
import CoreModels
import Settings
import SwiftUI
import Testing
@testable import CaptureDeck
@testable import SettingsUI

@MainActor
struct SettingsPagePerfTests {
    private func count(_ view: NSView) -> Int { 1 + view.subviews.reduce(0) { $0 + count($1) } }
    private func scroll(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap { scroll(in: $0) } }
    private func ms(_ work: () -> Void) -> Double { let start = Date(); work(); return Date().timeIntervalSince(start) * 1000 }

    /// Opening a long page, scrolling it and changing a value on it, timed.
    @Test func theDrawToolsPageOpensAndScrollsWithoutStalls() async throws {
        let defaults = UserDefaults(suiteName: "perf-\(UUID().uuidString)")!
        let store = SettingsStore(registry: AppSettings.registry(modes: []), defaults: defaults)
        defaults.set("drawing", forKey: "settings.selectedTab")
        UserDefaults.standard.set("drawing", forKey: "settings.selectedTab")
        defer { UserDefaults.standard.removeObject(forKey: "settings.selectedTab") }
        let rows = store.registry.definitions.filter { $0.section == .drawing }.count

        var host: NSHostingView<SettingsView>!
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        let open = ms {
            host = NSHostingView(rootView: SettingsView(store: store))
            host.frame = window.contentLayoutRect
            window.contentView = host
            window.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        let scroller = try #require(scroll(in: host).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
        let height = scroller.documentView?.frame.height ?? 0
        var worst = 0.0, total = 0.0, steps = 0
        var y: CGFloat = 0
        while y < min(height, 6000) {
            let spent = ms {
                scroller.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroller.reflectScrolledClipView(scroller.contentView)
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                RunLoop.current.run(until: Date())
            }
            worst = max(worst, spent); total += spent; steps += 1
            y += 60
        }
        let definition = try #require(store.registry.definitions.first { item in
            guard item.section == .drawing, case .toggle = item.control else { return false }
            return true
        })
        let change = ms {
            store.setDraft(!store.draftBool(definition.id), for: definition.id)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.001))
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        print("DRAWPAGE rows \(rows), views \(count(host)), open \(Int(open)) ms, scroll avg \(String(format: "%.1f", total / Double(max(1, steps)))) worst \(Int(worst)) ms over \(steps), one change \(Int(change)) ms, height \(Int(height))")
        // Generous for a debug build on a busy machine; before the page was made lazy these were 640 ms and 110 ms.
        #expect(open < 450, "opening took \(Int(open)) ms")
        #expect(change < 75, "one change took \(Int(change)) ms")
        #expect(worst < 120, "a scroll step took \(Int(worst)) ms")
        window.orderOut(nil)
    }
}
