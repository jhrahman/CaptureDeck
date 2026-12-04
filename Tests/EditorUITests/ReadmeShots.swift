import AppKit
import CoreModels
import EditorEngine
import SwiftUI
import DesignSystem
import Testing
@testable import EditorUI

/// Draws the README pictures from the real editor, on made-up data. Only runs when README_SHOTS_DIR is set.
@MainActor
struct ReadmeShots {
    static var outputDir: String? { ProcessInfo.processInfo.environment["README_SHOTS_DIR"] }

    // MARK: A made-up web app to annotate (nothing real on it)

    private static func color(_ hex: String) -> NSColor {
        let c = RGBAColor(hex: hex) ?? .black
        return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }

    private static func text(_ s: String, at p: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor, mono: Bool = false) {
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        (s as NSString).draw(at: p, withAttributes: [.font: font, .foregroundColor: color])
    }

    /// Top-left origin, so these coordinates match the annotation coordinates.
    private static func canvas(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> CapturedImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        body(ctx)
        NSGraphicsContext.restoreGraphicsState()
        return CapturedImage(cgImage: ctx.makeImage()!, scale: 1)
    }

    private static func card(_ ctx: CGContext, _ r: CGRect) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: CGColor(gray: 0, alpha: 0.10))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 12, cornerHeight: 12, transform: nil)); ctx.fillPath()
        ctx.restoreGState()
    }

    static func dashboard() -> CapturedImage {
        canvas(1360, 820) { ctx in
            ctx.setFillColor(color("#F3F5F9").cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 1360, height: 820))
            // sidebar
            ctx.setFillColor(color("#111827").cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 220, height: 820))
            text("Northwind", at: CGPoint(x: 28, y: 28), size: 20, weight: .bold, color: .white)
            for (i, item) in ["Overview", "Revenue", "Customers", "Reports", "Settings"].enumerated() {
                if i == 1 { ctx.setFillColor(color("#2563EB").cgColor); ctx.addPath(CGPath(roundedRect: CGRect(x: 14, y: 96 + CGFloat(i) * 46, width: 192, height: 38), cornerWidth: 9, cornerHeight: 9, transform: nil)); ctx.fillPath() }
                text(item, at: CGPoint(x: 34, y: 105 + CGFloat(i) * 46), size: 15, weight: .medium, color: i == 1 ? .white : color("#9CA3AF"))
            }
            // header
            text("Revenue", at: CGPoint(x: 260, y: 36), size: 30, weight: .bold, color: color("#111827"))
            text("Last 30 days", at: CGPoint(x: 262, y: 78), size: 15, color: color("#6B7280"))
            // stat cards
            let stats = [("Total revenue", "$48,290", "+12.4%", "#16A34A"), ("Orders", "1,284", "+3.1%", "#16A34A"), ("Refunds", "$1,920", "+38%", "#DC2626")]
            for (i, s) in stats.enumerated() {
                let r = CGRect(x: 260 + CGFloat(i) * 364, y: 124, width: 340, height: 120)
                card(ctx, r)
                text(s.0, at: CGPoint(x: r.minX + 24, y: r.minY + 20), size: 14, color: color("#6B7280"))
                text(s.1, at: CGPoint(x: r.minX + 24, y: r.minY + 46), size: 36, weight: .bold, color: color("#111827"))
                text(s.2, at: CGPoint(x: r.minX + 24, y: r.minY + 92), size: 14, weight: .semibold, color: color(s.3))
            }
            // chart
            let chart = CGRect(x: 260, y: 272, width: 704, height: 500)
            card(ctx, chart)
            text("Daily revenue", at: CGPoint(x: chart.minX + 28, y: chart.minY + 24), size: 17, weight: .semibold, color: color("#111827"))
            let pts: [CGFloat] = [0.40, 0.46, 0.44, 0.52, 0.58, 0.55, 0.63, 0.70, 0.66, 0.74, 0.30, 0.38, 0.52, 0.61, 0.68, 0.72, 0.79, 0.76, 0.84, 0.88]
            let plot = CGRect(x: chart.minX + 36, y: chart.minY + 80, width: chart.width - 72, height: chart.height - 130)
            ctx.setStrokeColor(color("#E5E7EB").cgColor); ctx.setLineWidth(1)
            for g in 0...4 { let y = plot.minY + plot.height * CGFloat(g) / 4; ctx.move(to: CGPoint(x: plot.minX, y: y)); ctx.addLine(to: CGPoint(x: plot.maxX, y: y)); ctx.strokePath() }
            let line = CGMutablePath()
            for (i, v) in pts.enumerated() {
                let p = CGPoint(x: plot.minX + plot.width * CGFloat(i) / CGFloat(pts.count - 1), y: plot.maxY - plot.height * v)
                i == 0 ? line.move(to: p) : line.addLine(to: p)
            }
            let area = line.mutableCopy()!
            area.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY)); area.addLine(to: CGPoint(x: plot.minX, y: plot.maxY)); area.closeSubpath()
            ctx.setFillColor(color("#2563EB").withAlphaComponent(0.10).cgColor); ctx.addPath(area); ctx.fillPath()
            ctx.setStrokeColor(color("#2563EB").cgColor); ctx.setLineWidth(3.5); ctx.setLineJoin(.round); ctx.addPath(line); ctx.strokePath()
            // team card
            let team = CGRect(x: 988, y: 272, width: 336, height: 500)
            card(ctx, team)
            text("Top customers", at: CGPoint(x: team.minX + 24, y: team.minY + 24), size: 17, weight: .semibold, color: color("#111827"))
            let rows = [("Acme Labs", "$9,420"), ("Globex", "$7,880"), ("Initech", "$6,310"), ("Umbrella", "$5,095"), ("Hooli", "$4,760")]
            for (i, r) in rows.enumerated() {
                let y = team.minY + 84 + CGFloat(i) * 64
                ctx.setFillColor(color(["#DBEAFE", "#DCFCE7", "#FEF3C7", "#FCE7F3", "#EDE9FE"][i]).cgColor)
                ctx.fillEllipse(in: CGRect(x: team.minX + 24, y: y, width: 40, height: 40))
                text(r.0, at: CGPoint(x: team.minX + 78, y: y + 10), size: 15, weight: .medium, color: color("#111827"))
                text(r.1, at: CGPoint(x: team.maxX - 92, y: y + 10), size: 15, weight: .semibold, color: color("#374151"))
            }
        }
    }

    static func settingsPage() -> CapturedImage {
        canvas(1240, 700) { ctx in
            ctx.setFillColor(color("#F3F5F9").cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 1240, height: 700))
            text("Developer settings", at: CGPoint(x: 60, y: 44), size: 30, weight: .bold, color: color("#111827"))
            text("Keys and contact details for this workspace", at: CGPoint(x: 62, y: 88), size: 15, color: color("#6B7280"))
            let panel = CGRect(x: 60, y: 140, width: 1120, height: 500)
            card(ctx, panel)
            let fields = [("Account email", "maya.lindqvist@northwind.example"), ("Production API key", "nw_live_8fK2mQ9xTz41LcVb7sRaYp03"),
                          ("Webhook secret", "whsec_4Jd9Pq27XnT0cVuB6eMk"), ("Billing phone", "+1 (415) 555-0137")]
            for (i, f) in fields.enumerated() {
                let y = panel.minY + 40 + CGFloat(i) * 110
                text(f.0, at: CGPoint(x: panel.minX + 40, y: y), size: 14, weight: .medium, color: color("#6B7280"))
                ctx.setFillColor(color("#F9FAFB").cgColor); ctx.setStrokeColor(color("#D1D5DB").cgColor); ctx.setLineWidth(1.5)
                let box = CGRect(x: panel.minX + 40, y: y + 28, width: 760, height: 50)
                ctx.addPath(CGPath(roundedRect: box, cornerWidth: 9, cornerHeight: 9, transform: nil)); ctx.drawPath(using: .fillStroke)
                text(f.1, at: CGPoint(x: box.minX + 18, y: box.minY + 13), size: 20, weight: .regular, color: color("#111827"), mono: true)
            }
        }
    }

    // MARK: Rendering

    private static func shoot(_ doc: EditorDocument, width: CGFloat, height: CGFloat, name: String, prepare: (EditorViewController) -> Void = { _ in }) throws {
        let controller = EditorViewController(document: doc, settings: nil)
        _ = controller.view
        prepare(controller)
        controller.view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        try UXSnapshotTests.render(controller, width: width, height: height, dark: true, name: name)
    }

    private func add(_ doc: EditorDocument, _ tool: EditorToolDescriptor, _ shape: any AnnotationShape, tweak: (inout AnnotationStyle) -> Void = { _ in }) {
        var style = tool.defaultStyle
        tweak(&style)
        doc.addAnnotation(Annotation(shape: shape, style: style), select: false)
    }

    @Test func annotateShot() throws {
        guard let dir = Self.outputDir else { return }
        setenv("UX_PNG_DIR", dir, 1)
        let doc = EditorDocument(original: Self.dashboard(), title: "revenue")
        doc.startsWithFullSelection = false
        let red = RGBAColor(hex: "#FF3B30FF")!
        // flag the refunds spike, then point at the dip in the chart
        add(doc, EditorToolRegistry.highlighter, HighlighterShape(rect: CGRect(x: 1008, y: 170, width: 124, height: 46)))
        add(doc, EditorToolRegistry.rectangle, RectangleShape(rect: CGRect(x: 982, y: 128, width: 336, height: 112))) { $0.strokeColor = red; $0.lineWidth = 5; $0.cornerRadius = 14 }
        add(doc, EditorToolRegistry.arrow, LineShape(start: CGPoint(x: 560, y: 690), end: CGPoint(x: 606, y: 590))) { $0.strokeColor = red; $0.lineWidth = 6; $0.endHead = .filled }
        add(doc, EditorToolRegistry.callout, CalloutShape(rect: CGRect(x: 330, y: 680, width: 340, height: 124), text: "Dip right after the April 12 deploy", tip: CGPoint(x: 560, y: 700)))
        add(doc, EditorToolRegistry.step, StepShape(center: CGPoint(x: 982, y: 128), radius: 20, number: 1))
        add(doc, EditorToolRegistry.step, StepShape(center: CGPoint(x: 606, y: 574), radius: 20, number: 2))
        doc.clearAnnotationSelection()
        try Self.shoot(doc, width: ToolRibbonView.rowWidth, height: 720, name: "annotate") { $0.selectTool(id: EditorToolRegistry.pointer.id) }
    }

    @Test func hideShot() throws {
        guard let dir = Self.outputDir else { return }
        setenv("UX_PNG_DIR", dir, 1)
        let doc = EditorDocument(original: Self.settingsPage(), title: "keys")
        doc.startsWithFullSelection = false
        // email: blur, API key: solid, webhook secret: pixelate; the phone number stays visible on purpose
        add(doc, EditorToolRegistry.redactBrush, RedactBrushShape(points: [CGPoint(x: 128, y: 233), CGPoint(x: 500, y: 233)])) { $0.redaction = .blur; $0.lineWidth = 38; $0.strength = 14 }
        add(doc, EditorToolRegistry.redactBrush, RedactBrushShape(points: [CGPoint(x: 128, y: 343), CGPoint(x: 500, y: 343)])) { $0.redaction = .solid; $0.lineWidth = 38; $0.strokeColor = RGBAColor(hex: "#111827FF")! }
        add(doc, EditorToolRegistry.redactBrush, RedactBrushShape(points: [CGPoint(x: 128, y: 453), CGPoint(x: 420, y: 453)])) { $0.redaction = .pixelate; $0.lineWidth = 38; $0.strength = 12 }
        add(doc, EditorToolRegistry.callout, CalloutShape(rect: CGRect(x: 900, y: 300, width: 250, height: 84), text: "Hidden before I share it", tip: CGPoint(x: 700, y: 343)))
        doc.clearAnnotationSelection()
        try Self.shoot(doc, width: ToolRibbonView.rowWidth, height: 700, name: "hide") { $0.selectTool(id: EditorToolRegistry.redactBrush.id) }
    }
}

// MARK: - Feature pictures for Features.md, the README and the User Guide

extension ReadmeShots {
    // A made-up landscape, bright and colourful, so Adjust has something to change.
    static func landscape() -> CapturedImage {
        canvas(1360, 820) { ctx in
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let sky = CGGradient(colorsSpace: space, colors: [color("#7CC4F2").cgColor, color("#F8D9B0").cgColor] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 520), options: [])
            ctx.setFillColor(color("#FFE08A").cgColor); ctx.fillEllipse(in: CGRect(x: 930, y: 110, width: 150, height: 150))
            ctx.setFillColor(color("#FFFFFF").cgColor.copy(alpha: 0.85)!)
            for (x, y, w) in [(160.0, 130.0, 260.0), (470.0, 210.0, 200.0), (700.0, 90.0, 220.0)] {
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: w, height: 60)); ctx.fillEllipse(in: CGRect(x: x + 40, y: y - 26, width: w * 0.55, height: 60))
            }
            @MainActor func hills(_ hex: String, _ base: CGFloat, _ peaks: [(CGFloat, CGFloat)]) {
                ctx.setFillColor(color(hex).cgColor)
                ctx.move(to: CGPoint(x: 0, y: 820)); ctx.addLine(to: CGPoint(x: 0, y: base))
                for p in peaks { ctx.addLine(to: CGPoint(x: p.0, y: p.1)) }
                ctx.addLine(to: CGPoint(x: 1360, y: base)); ctx.addLine(to: CGPoint(x: 1360, y: 820)); ctx.closePath(); ctx.fillPath()
            }
            hills("#8FA6C9", 470, [(240, 300), (480, 440), (760, 250), (1050, 420), (1260, 330)])
            hills("#5E9C76", 560, [(180, 470), (520, 560), (860, 440), (1180, 540)])
            hills("#2F7A55", 660, [(300, 600), (700, 680), (1100, 590)])
            ctx.setFillColor(color("#3F9ACB").cgColor); ctx.fill(CGRect(x: 0, y: 690, width: 1360, height: 130))
            ctx.setFillColor(color("#FFD76A").cgColor.copy(alpha: 0.5)!); ctx.fill(CGRect(x: 960, y: 700, width: 120, height: 8))
        }
    }

    /// A made-up product photo: a busy pastel backdrop and a pair of headphones, with the mask that cuts them out.
    static func productPhoto() -> (image: CapturedImage, mask: Data) {
        @MainActor func headphones(_ ctx: CGContext, band: NSColor, cup: NSColor, pad: NSColor) {
            ctx.setStrokeColor(band.cgColor); ctx.setLineWidth(46); ctx.setLineCap(.round)
            ctx.addArc(center: CGPoint(x: 680, y: 430), radius: 250, startAngle: .pi * 1.06, endAngle: .pi * 1.94, clockwise: false); ctx.strokePath()
            for x in [400.0, 840.0] {
                ctx.setFillColor(cup.cgColor); ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: 380, width: 120, height: 240), cornerWidth: 54, cornerHeight: 54, transform: nil)); ctx.fillPath()
                ctx.setFillColor(pad.cgColor); ctx.addPath(CGPath(roundedRect: CGRect(x: x + (x < 600 ? 84 : -10), y: 410, width: 46, height: 180), cornerWidth: 22, cornerHeight: 22, transform: nil)); ctx.fillPath()
            }
        }
        let photo = canvas(1360, 820) { ctx in
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let bg = CGGradient(colorsSpace: space, colors: [color("#FBD3E0").cgColor, color("#CDE3FA").cgColor] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(bg, start: .zero, end: CGPoint(x: 1360, y: 820), options: [])
            for (x, y, r, hex) in [(180.0, 180.0, 150.0, "#FFFFFF"), (1120.0, 210.0, 200.0, "#F6E2FF"), (260.0, 640.0, 220.0, "#E4F6EC"), (1100.0, 650.0, 160.0, "#FFF1C9")] as [(Double, Double, Double, String)] {
                ctx.setFillColor(color(hex).cgColor.copy(alpha: 0.7)!); ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            headphones(ctx, band: color("#1F2A44"), cup: color("#2E3F66"), pad: color("#5BC4C0"))
        }
        let maskContext = CGContext(data: nil, width: 1360, height: 820, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        maskContext.translateBy(x: 0, y: 820); maskContext.scaleBy(x: 1, y: -1)
        maskContext.setFillColor(gray: 0, alpha: 1); maskContext.fill(CGRect(x: 0, y: 0, width: 1360, height: 820))
        headphones(maskContext, band: .white, cup: .white, pad: .white)
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, maskContext.makeImage()!, nil); CGImageDestinationFinalize(dest)
        return (photo, data as Data)
    }

    private func annotatedDashboard() -> EditorDocument {
        let doc = EditorDocument(original: Self.dashboard(), title: "revenue")
        doc.startsWithFullSelection = false
        let red = RGBAColor(hex: "#FF3B30FF")!
        add(doc, EditorToolRegistry.highlighter, HighlighterShape(rect: CGRect(x: 1008, y: 170, width: 124, height: 46)))
        add(doc, EditorToolRegistry.rectangle, RectangleShape(rect: CGRect(x: 982, y: 128, width: 336, height: 112))) { $0.strokeColor = red; $0.lineWidth = 5; $0.cornerRadius = 14 }
        add(doc, EditorToolRegistry.arrow, LineShape(start: CGPoint(x: 560, y: 690), end: CGPoint(x: 606, y: 590))) { $0.strokeColor = red; $0.lineWidth = 6; $0.endHead = .filled }
        add(doc, EditorToolRegistry.callout, CalloutShape(rect: CGRect(x: 330, y: 680, width: 340, height: 124), text: "Dip right after the April 12 deploy", tip: CGPoint(x: 560, y: 700)))
        add(doc, EditorToolRegistry.step, StepShape(center: CGPoint(x: 982, y: 128), radius: 20, number: 1))
        add(doc, EditorToolRegistry.step, StepShape(center: CGPoint(x: 606, y: 574), radius: 20, number: 2))
        doc.clearAnnotationSelection()
        return doc
    }

    private static func waitFor(_ seconds: Double = 40, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private static func controller(_ doc: EditorDocument, tab: EditorTab, tool: String) -> EditorViewController {
        let vc = EditorViewController(document: doc, settings: nil)
        _ = vc.view
        vc.selectTab(tab)
        vc.selectTool(id: tool)
        return vc
    }

    private static func writePNG(_ rep: NSBitmapImageRep, _ dir: String, _ name: String) throws {
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    // MARK: Editor shots

    @Test func autoRedactShot() async throws {
        guard let dir = Self.outputDir else { return }
        setenv("UX_PNG_DIR", dir, 1)
        let doc = EditorDocument(original: Self.settingsPage(), title: "keys")
        doc.startsWithFullSelection = false
        let vc = Self.controller(doc, tab: .redact, tool: EditorToolRegistry.autoRedact.id)
        await Self.waitFor { vc.inspector.autoRedact.phase == .done }
        vc.view.frame = NSRect(x: 0, y: 0, width: ToolRibbonView.rowWidth, height: 840)
        try UXSnapshotTests.render(vc, width: ToolRibbonView.rowWidth, height: 840, dark: true, name: "auto-redact")
    }

    @Test func beautifyShot() async throws {
        guard let dir = Self.outputDir else { return }
        setenv("UX_PNG_DIR", dir, 1)
        let doc = annotatedDashboard()
        let vc = Self.controller(doc, tab: .annotate, tool: EditorToolRegistry.pointer.id)
        var style = BeautifyStyle.looks[3].style                                   // Sunset
        style.frame = .mac; style.windowTitle = "Revenue · Northwind"
        style = BeautifyUseCase.all[0].apply(style)                                 // Social post: wide 16:9
        style.padding = 64
        doc.setBeautify(style)
        vc.selectTab(.beautify)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        try UXSnapshotTests.render(vc, width: ToolRibbonView.rowWidth, height: 860, dark: true, name: "beautify")
    }

    @Test func adjustShot() async throws {
        guard let dir = Self.outputDir else { return }
        setenv("UX_PNG_DIR", dir, 1)
        let doc = EditorDocument(original: Self.landscape(), title: "lake")
        doc.startsWithFullSelection = false
        let vc = Self.controller(doc, tab: .image, tool: EditorToolRegistry.adjust.id)
        doc.setAdjustments(ImageAdjustments(brightness: 6, contrast: 18, saturation: 42, sharpness: 24))
        try await Task.sleep(nanoseconds: 2_000_000_000)
        try UXSnapshotTests.render(vc, width: ToolRibbonView.rowWidth, height: 700, dark: true, name: "adjust")
    }

    @Test func removeBackgroundShot() async throws {
        guard let dir = Self.outputDir else { return }
        setenv("UX_PNG_DIR", dir, 1)
        let photo = Self.productPhoto()
        let doc = EditorDocument(original: photo.image, title: "headphones")
        doc.startsWithFullSelection = false
        let vc = Self.controller(doc, tab: .image, tool: EditorToolRegistry.removeBackground.id)
        let mask = CutoutMask(png: photo.mask, width: 1360, height: 820)!
        vc.inspector.removeBackground.startSession(mask: mask, photo: doc.workingImage.cgImage)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        try UXSnapshotTests.render(vc, width: ToolRibbonView.rowWidth, height: 880, dark: true, name: "remove-background")
    }

    @Test func measureShot() async throws {
        guard let dir = Self.outputDir else { return }
        setenv("UX_PNG_DIR", dir, 1)
        let doc = EditorDocument(original: Self.dashboard(), title: "revenue")
        doc.startsWithFullSelection = false
        // The first stat card is a 340 px wide card that is really 90 mm: the scale follows from that.
        doc.setMeasurementScale(MeasurementScale.calibrated(pixels: 340, length: 90, unit: .mm)!)
        let teal = RGBAColor(hex: "#1D87A9FF")!
        add(doc, EditorToolRegistry.measure, MeasureShape(start: CGPoint(x: 260, y: 112), end: CGPoint(x: 600, y: 112), scale: doc.measurementScale, labelOffset: CGPoint(x: 0, y: 4))) { $0.strokeColor = teal }
        add(doc, EditorToolRegistry.measure, MeasureShape(start: CGPoint(x: 260, y: 790), end: CGPoint(x: 964, y: 790), scale: doc.measurementScale, labelOffset: CGPoint(x: 160, y: -34))) { $0.strokeColor = teal }
        add(doc, EditorToolRegistry.stamp, StampShape(rect: CGRect(x: 530, y: 150, width: 56, height: 56), content: .symbol("check"))) { $0.strokeColor = RGBAColor(hex: "#2FBF71FF")!; $0.lineWidth = 6 }
        add(doc, EditorToolRegistry.stamp, StampShape(rect: CGRect(x: 1250, y: 134, width: 56, height: 56), content: .symbol("warning"))) { $0.strokeColor = RGBAColor(hex: "#FFB020FF")!; $0.lineWidth = 6 }
        add(doc, EditorToolRegistry.stamp, StampShape(rect: CGRect(x: 1010, y: 300, width: 84, height: 84), content: .emoji("🔥")))
        doc.addAnnotation(Annotation(shape: RectangleShape(rect: CGRect(x: 640, y: 520, width: 210, height: 70)),
                                     style: { var s = EditorToolRegistry.rectangle.defaultStyle; s.strokeColor = RGBAColor(hex: "#FF3B30FF")!; s.lineWidth = 5; return s }(), rotation: -0.26), select: false)
        let vc = Self.controller(doc, tab: .annotate, tool: EditorToolRegistry.measure.id)
        try await Task.sleep(nanoseconds: 800_000_000)
        try UXSnapshotTests.render(vc, width: ToolRibbonView.rowWidth, height: 740, dark: true, name: "measure")
    }

    // MARK: Composite pictures

    @Test func saveMenuShot() async throws {
        guard let dir = Self.outputDir else { return }
        let model = ExportModel(snapshot: { Self.dashboard() }, currentFileURL: { nil }, path: { "~/Pictures/CaptureDeck" })
        model.choice = .image(.jpeg)
        model.measure()
        await Self.waitFor(30) { model.sizes[.jpeg] != nil }
        let view = ZStack(alignment: .topTrailing) {
            Color(nsColor: EditorTheme.background)
            VStack(alignment: .trailing, spacing: 10) {
                TitleBarActions(anchors: TitleBarAnchors(), copy: {}, pin: {}, share: {}, save: {}, saveMore: {})
                SaveMenuView(model: model, close: {})
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(editor: EditorTheme.panel)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(editor: EditorTheme.border)))
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
            }
            .padding(28)
        }
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
        host.appearance = NSAppearance(named: .darkAqua)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try Self.writePNG(rep, dir, "save-menu")
    }

    @Test func windowFramesShot() throws {
        guard let dir = Self.outputDir else { return }
        let source = Self.dashboard()
        let crop = source.cgImage.cropping(to: CGRect(x: 220, y: 0, width: 1140, height: 640))!
        let frames: [(String, BeautifyFrame, Int)] = [("macOS", .mac, 3), ("Windows 11", .windows, 1), ("Linux (Ubuntu)", .linux, 2), ("Terminal", .terminal, 4), ("Browser", .browser, 5), ("macOS dark", .macDark, 6)]
        let tile = CGSize(width: 700, height: 470)
        let cols = 3, rows = 2, gap: CGFloat = 28
        let w = Int(CGFloat(cols) * tile.width + CGFloat(cols + 1) * gap), h = Int(CGFloat(rows) * (tile.height + 34) + CGFloat(rows + 1) * gap)
        let board = Self.canvas(w, h) { ctx in
            ctx.setFillColor(NSColor(srgbRed: 0.067, green: 0.078, blue: 0.094, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for (index, entry) in frames.enumerated() {
                var style = BeautifyStyle.looks[entry.2 % BeautifyStyle.looks.count].style
                style.frame = entry.1; style.padding = 34; style.windowTitle = "Revenue"; style.windowURL = "northwind.example/revenue"
                guard let made = BeautifyRenderer.render(crop, scale: 1, style: style) else { continue }
                let col = index % cols, row = index / cols
                let x = gap + CGFloat(col) * (tile.width + gap), y = gap + CGFloat(row) * (tile.height + 34 + gap)
                let ratio = min(tile.width / CGFloat(made.width), tile.height / CGFloat(made.height))
                let drawn = CGSize(width: CGFloat(made.width) * ratio, height: CGFloat(made.height) * ratio)
                let origin = CGPoint(x: x + (tile.width - drawn.width) / 2, y: y + 34 + (tile.height - drawn.height) / 2)
                ctx.saveGState(); ctx.translateBy(x: origin.x, y: origin.y + drawn.height); ctx.scaleBy(x: 1, y: -1)
                ctx.interpolationQuality = .high; ctx.draw(made, in: CGRect(origin: .zero, size: drawn)); ctx.restoreGState()
                Self.text(entry.0, at: CGPoint(x: x + 4, y: y + 4), size: 20, weight: .semibold, color: NSColor(white: 0.92, alpha: 1))
            }
        }
        try Self.writePNG(NSBitmapImageRep(cgImage: board.cgImage), dir, "window-frames")
    }

    @Test func languagesShot() throws {
        guard let dir = Self.outputDir else { return }
        // (language, sample text, font, language to choose or nil for Automatic, who reads it)
        let rows: [(String, String, String, String?, String)] = [
            ("Thai", "ฉันพูดภาษาไทยได้", "Thonburi", nil, "macOS"),
            ("Arabic", "أنا أتحدث اللغة العربية", "Geeza Pro", nil, "macOS"),
            ("Malay", "Saya boleh bercakap bahasa Melayu", "Helvetica Neue", nil, "macOS"),
            ("Bengali", "আমি বাংলায় কথা বলি", "Kohinoor Bangla", nil, "Tesseract"),
            ("Hindi", "मैं हिंदी में बात करता हूँ", "Devanagari Sangam MN", nil, "Tesseract"),
            ("Urdu", "میں اردو بولتا ہوں", "Geeza Pro", "ur", "Tesseract"),
            ("Sinhala", "මම සිංහල කතා කරමි", "Sinhala Sangam MN", nil, "Tesseract"),
            ("Tamil", "நான் தமிழ் பேசுகிறேன்", "Tamil Sangam MN", nil, "Tesseract"),
        ]
        func sample(_ text: String, _ fontName: String) -> CGImage {
            let font = NSFont(name: fontName, size: 56) ?? .systemFont(ofSize: 56)
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
            let box = attributed.size()
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width) + 60, pixelsHigh: Int(box.height) + 40, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.white.setFill(); NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh).fill(); attributed.draw(at: NSPoint(x: 30, y: 20))
            NSGraphicsContext.restoreGraphicsState()
            return rep.cgImage!
        }
        let rowHeight: CGFloat = 128, width = 1560, height = Int(CGFloat(rows.count) * rowHeight) + 150
        let board = Self.canvas(width, height) { ctx in
            ctx.setFillColor(NSColor(srgbRed: 0.067, green: 0.078, blue: 0.094, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            Self.text("In the picture", at: CGPoint(x: 230, y: 40), size: 18, weight: .semibold, color: NSColor(white: 0.6, alpha: 1))
            Self.text("What CaptureDeck reads", at: CGPoint(x: 800, y: 40), size: 18, weight: .semibold, color: NSColor(white: 0.6, alpha: 1))
            for (index, row) in rows.enumerated() {
                let y = 90 + CGFloat(index) * rowHeight
                ctx.setFillColor(NSColor(white: 1, alpha: index % 2 == 0 ? 0.04 : 0.0).cgColor); ctx.fill(CGRect(x: 30, y: y, width: CGFloat(width) - 60, height: rowHeight - 8))
                Self.text(row.0, at: CGPoint(x: 56, y: y + 40), size: 24, weight: .semibold, color: .white)
                let image = sample(row.1, row.2)
                let ratio = min(480 / CGFloat(image.width), 96 / CGFloat(image.height))
                ctx.saveGState(); ctx.translateBy(x: 230, y: y + 4 + CGFloat(image.height) * ratio); ctx.scaleBy(x: 1, y: -1)
                ctx.interpolationQuality = .high; ctx.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width) * ratio, height: CGFloat(image.height) * ratio)); ctx.restoreGState()
                let read = TextLayout.text(from: TextDetector.words(in: image, options: TextReadingOptions(language: row.3)))
                let rtl = ["Arabic", "Urdu"].contains(row.0)
                let font = NSFont(name: row.2, size: row.0 == "Malay" ? 30 : 38) ?? .systemFont(ofSize: 38)
                let style = NSMutableParagraphStyle(); style.alignment = rtl ? .right : .left
                (read as NSString).draw(in: NSRect(x: 800, y: y + (row.0 == "Malay" ? 40 : 30), width: 560, height: 70), withAttributes: [.font: font, .foregroundColor: NSColor(srgbRed: 0.42, green: 0.78, blue: 0.89, alpha: 1), .paragraphStyle: style])
                Self.text(row.4 == "macOS" ? "built in" : "optional reader", at: CGPoint(x: 1390, y: y + 46), size: 17, weight: .medium, color: NSColor(white: 0.62, alpha: 1))
            }
        }
        try Self.writePNG(NSBitmapImageRep(cgImage: board.cgImage), dir, "languages")
    }
}
