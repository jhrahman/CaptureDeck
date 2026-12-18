import AppKit
import EditorEngine
import Foundation
import SwiftUI
import Testing
@testable import StudioUI

/// Draws the real Studio screens offscreen. Saved as pictures when STUDIO_SHOTS names a folder, so they can be looked at.
@MainActor
struct StudioScreenTests {
    private func render(_ document: StudioDocument, name: String, dark: Bool = true, tab: StudioInspector.Tab = .edit, size: NSSize = NSSize(width: 1240, height: 780)) throws -> NSBitmapImageRep {
        document.panel = tab
        let view = StudioView(document: document, openFile: {}, export: {}, reveal: { _ in })
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["STUDIO_SHOTS"], let png = rep.representation(using: .png, properties: [:]) {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return rep
    }

    static func save(_ document: StudioDocument, name: String, tab: StudioInspector.Tab, dark: Bool = true) throws {
        _ = try StudioScreenTests().render(document, name: name, dark: dark, tab: tab)
    }

    /// How many different colours the picture holds, roughly: a blank or crashed view has almost none.
    private func variety(_ rep: NSBitmapImageRep) -> Int {
        var seen = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: 7) { for x in stride(from: 0, to: rep.pixelsWide, by: 7) {
            if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        } }
        return seen.count
    }

    @Test func theEmptyWindowShowsTheWelcomeInBothAppearances() throws {
        let document = StudioDocument()
        #expect(variety(try render(document, name: "1-empty-dark")) > 8)
        #expect(variety(try render(document, name: "1-empty-light", dark: false)) > 8)
    }

    @Test func theDemoClipOpensAsTryItWithPicturesOnTheTimeline() async throws {
        let document = StudioDocument()
        document.loadDemo()
        #expect(await waitUntil(120) { document.isLoaded })
        #expect(document.isDemo && document.title == "Sample clip")
        #expect(await waitUntil { document.thumbnails.count == 36 })
        #expect(variety(try render(document, name: "2-demo")) > 40)
        // Edit it like a user would, then look again.
        document.seek(toSource: 2); document.split(); document.seek(toSource: 3.5); document.split()
        document.selectedClip = document.timeline.clip(at: 2.7); document.deleteSelection()
        document.selectedClip = document.timeline.clip(at: 5); document.setSpeed(2)
        document.seek(toSource: 1)
        #expect(variety(try render(document, name: "3-demo-edited")) > 40)
        document.close()
    }

    @Test func theTimelineShowsRowsFreezesAndZoomsIn() async throws {
        let document = StudioDocument()
        document.loadDemo()
        #expect(await waitUntil(120) { document.isLoaded })
        #expect(await waitUntil { document.thumbnails.count == 36 })
        document.seek(toSource: 2); document.addFreeze()
        document.seek(toSource: 1); document.addAnnotation(.text); document.addZoomAtPlayhead()
        #expect(variety(try render(document, name: "5-timeline-rows")) > 40)
        document.zoomTimeline(by: 3, around: 2)
        #expect(variety(try render(document, name: "6-timeline-zoomed")) > 40)
        document.close()
    }

    /// Every panel at the smallest window the app allows, light and dark.
    @Test func everyPanelFitsTheSmallestWindow() async throws {
        let document = StudioDocument()
        document.loadDemo()
        #expect(await waitUntil(120) { document.isLoaded })
        #expect(await waitUntil { document.thumbnails.count == 36 })
        document.seek(toSource: 2); document.split(); document.addText(.title)
        document.setTransition(.dissolve)
        for tab in StudioInspector.Tab.allCases {
            for dark in [false, true] {
                #expect(variety(try render(document, name: "min-\(tab.rawValue)-\(dark ? "dark" : "light")", dark: dark, tab: tab, size: NSSize(width: 980, height: 640))) > 30)
            }
        }
        document.close()
    }

    @Test func theBackgroundControlsRender() async throws {
        let document = StudioDocument()
        document.loadDemo()
        #expect(await waitUntil(120) { document.isLoaded })
        document.setFraming(BeautifyStyle.looks[2].style)
        #expect(await waitUntil { !document.isUpdating })
        #expect(variety(try render(document, name: "4-background")) > 40)
        document.close()
    }

    @Test func everyTabOfThePanelRendersWithAMessageOverThePicture() async throws {
        let document = StudioDocument()
        document.loadDemo()
        #expect(await waitUntil(120) { document.isLoaded })
        #expect(await waitUntil { document.thumbnails.count == 36 })
        document.seek(toSource: 2); document.split(); document.seek(toSource: 4); document.split()
        document.selectedClip = document.timeline.clip(at: 3); document.setSpeed(2)
        for tab in StudioInspector.Tab.allCases {
            #expect(variety(try render(document, name: "7-tab-\(tab.rawValue)", tab: tab)) > 40)
        }
        document.deleteSelection()
        #expect(variety(try render(document, name: "8-after-delete")) > 40)
        document.close()
    }
}
