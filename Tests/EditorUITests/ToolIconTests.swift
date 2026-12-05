import AppKit
import SwiftUI
import CoreModels
import EditorEngine
import Testing
@testable import EditorUI

@MainActor
struct ToolIconTests {
    @Test func iconsAreGenericTemplatesTintedBySystem() throws {
        for tool in EditorToolRegistry.descriptors {
            let icon = try #require(ToolIcons.image(for: tool, pointSize: 32), "no icon for \(tool.title)")
            #expect(icon.isTemplate, "\(tool.title) icon should be a plain template icon")
        }
    }

    @Test func fallbackSymbolIsUsedWhenTheFirstIsMissing() {
        let icon = ToolIcons.image(symbols: ["this.symbol.does.not.exist", "circle"], color: .black, description: "x")
        #expect(icon != nil)
        #expect(ToolIcons.image(symbols: ["nope.nope"], color: .black, description: "x") == nil)
    }
}

@MainActor
struct ToolRibbonTests {
    @Test func everyToolIsInExactlyOneRibbonSection() {
        let grouped = EditorToolRegistry.groups.flatMap { $0 }.map(\.id)
        #expect(Set(grouped).count == grouped.count, "a tool appears twice in the ribbon")
        #expect(Set(grouped) == Set(EditorToolRegistry.descriptors.map(\.id)), "a tool is missing from the ribbon")
    }

    @Test func ribbonOrderMatchesTheToolListOrder() {
        #expect(EditorToolRegistry.groups.flatMap { $0 }.map(\.id) == EditorToolRegistry.descriptors.map(\.id))
    }

    @Test func toolInstancesFollowTheRibbonOrder() {
        #expect(EditorToolRegistry.makeTools().map { $0.descriptor.id } == EditorToolRegistry.descriptors.map(\.id))
    }

    @Test func toolKeysAreUnique() {
        let keys = EditorToolRegistry.descriptors.map(\.key).filter { !$0.isEmpty }   // Adjust and Remove Background have no shortcut
        #expect(Set(keys).count == keys.count, "two tools share a shortcut key: \(keys)")
    }
}

@MainActor
struct ToolRibbonRenderingTests {
    static func blank() -> CGImage {
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    /// Draws the real ribbon view offscreen. Set RIBBON_PNG=/path/file.png to keep a picture of it.
    private func renderRibbon(dark: Bool) throws -> NSBitmapImageRep {
        let model = ToolRibbonModel()
        model.selectedID = ""                      // the selected tool is drawn in the accent colour; the rest must be neutral
        model.showsProjectNote = false
        let document = EditorDocument(original: CapturedImage(cgImage: Self.blank(), scale: 1), title: "t")
        let host = NSHostingView(rootView: ToolRibbonView(model: model, beautify: BeautifyModel(document: document)))
        host.frame = NSRect(x: 0, y: 0, width: ToolRibbonView.rowWidth, height: ToolRibbonView.height)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    @Test func theRibbonIsMonochrome() throws {
        for dark in [true, false] {
            let rep = try renderRibbon(dark: dark)
            if let path = ProcessInfo.processInfo.environment["RIBBON_PNG"], let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: dark ? "-dark.png" : "-light.png")))
            }
            // With nothing selected, no icon is strongly coloured. (The open tab's underline and the small dots that mark new tools
            // are the only accents, so the tab strip is left out and up to four dots are allowed.)
            var colored = 0
            for y in Int(ToolRibbonView.tabStripHeight * rep.pixelsHigh.cg / ToolRibbonView.height)..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                if s > 0.55 && b > 0.5 { colored += 1 }
            } }
            #expect(colored < 400, "\(dark ? "dark" : "light") ribbon has \(colored) strongly colored pixels")
        }
    }
}

private extension Int { var cg: CGFloat { CGFloat(self) } }

@MainActor
struct RibbonTabTests {
    @Test func everyToolIsInExactlyOneTabOrPinned() {
        let pinned = EditorToolRegistry.pinned.map(\.id)
        let tabbed = EditorTab.allCases.flatMap { EditorToolRegistry.ribbon(for: $0).joined() }.compactMap { item -> String? in
            if case .tool(let tool) = item { return tool.id } else { return nil }
        }
        let all = pinned + tabbed
        #expect(Set(all).count == all.count, "a tool is in two tabs")
        #expect(Set(all) == Set(EditorToolRegistry.descriptors.map(\.id)), "a tool is missing from the tabs")
    }

    @Test func everyRibbonButtonHasADrawing() {
        for tab in EditorTab.allCases {
            for item in EditorToolRegistry.ribbon(for: tab).joined() {
                #expect(RibbonIcons.path(item.id).boundingBoxOfPath.width > 2, "no icon for \(item.id)")
            }
        }
        for tool in EditorToolRegistry.pinned { #expect(RibbonIcons.path(tool.id).boundingBoxOfPath.width > 2) }
    }

    @Test func theNewToolsAreWhereTheDesignPutsThem() {
        #expect(EditorToolRegistry.tab(containing: "stamp") == .annotate)
        #expect(EditorToolRegistry.tab(containing: "measure") == .annotate)
        #expect(EditorToolRegistry.tab(containing: "autoRedact") == .redact)
        #expect(EditorToolRegistry.tab(containing: "adjust") == .image)
        #expect(EditorToolRegistry.tab(containing: "removeBackground") == .image)
        #expect(EditorToolRegistry.tab(containing: "pointer") == nil)
    }

    @Test func theImageTabHoldsTheTransformsThatUsedToBeInTheTitleBar() {
        let ids = EditorToolRegistry.ribbon(for: .image).joined().map(\.id)
        for id in ["crop", "rotateLeft", "rotateRight", "flipHorizontal", "flipVertical", "rotateAngle", "resize", "canvasSize"] { #expect(ids.contains(id)) }
    }

    @Test func theNewShortcutsDoNotClash() {
        #expect(EditorToolRegistry.stamp.key == "z")
        #expect(EditorToolRegistry.measure.key == "⇧m")
        #expect(EditorToolRegistry.autoRedact.key == "⇧e")
        #expect(EditorToolRegistry.magnifier.key == "m")
    }

    @Test func theWindowOpensWideEnoughForTheWidestTab() {
        #expect(ToolRibbonView.rowWidth > 900 && ToolRibbonView.rowWidth < 1600)
    }
}
