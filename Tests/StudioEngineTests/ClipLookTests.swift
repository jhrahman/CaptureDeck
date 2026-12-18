import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import StudioEngine

struct LookGeometryTests {
    private let video = CGSize(width: 400, height: 200)

    private func near(_ a: CGPoint?, _ x: Double, _ y: Double) -> Bool { a.map { abs($0.x - x) < 0.01 && abs($0.y - y) < 0.01 } ?? false }

    @Test func aPlainLookLeavesEveryPointWhereItWas() {
        let g = LookGeometry(display: video, canvas: video, look: ClipLook())
        #expect(near(g.canvasPoint(x: 0.25, y: 0.75, display: video), 0.25, 0.75))
        #expect(g.window == CGRect(origin: .zero, size: video))
    }

    @Test func turnsAndFlipsMoveTheCornersAsExpected() {
        var look = ClipLook(); look.turns = 1
        let turned = LookGeometry(display: video, canvas: CGSize(width: 200, height: 400), look: look)
        #expect(near(turned.canvasPoint(x: 0, y: 0, display: video), 1, 0))           // top left goes top right
        #expect(near(turned.canvasPoint(x: 0, y: 1, display: video), 0, 0))           // bottom left goes top left
        var flip = ClipLook(); flip.flipHorizontal = true
        #expect(near(LookGeometry(display: video, canvas: video, look: flip).canvasPoint(x: 0.1, y: 0.2, display: video), 0.9, 0.2))
        flip = ClipLook(); flip.flipVertical = true
        #expect(near(LookGeometry(display: video, canvas: video, look: flip).canvasPoint(x: 0.1, y: 0.2, display: video), 0.1, 0.8))
    }

    @Test func aCropFillsTheCanvasAndWhatIsCutAwayHasNoPlace() {
        var look = ClipLook(); look.crop = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let g = LookGeometry(display: video, canvas: CGSize(width: 200, height: 200), look: look)
        #expect(near(g.canvasPoint(x: 0.5, y: 0, display: video), 0, 0))
        #expect(near(g.canvasPoint(x: 1, y: 1, display: video), 1, 1))
        #expect(g.canvasPoint(x: 0.25, y: 0.5, display: video) == nil)
    }

    @Test func fitFillAndStretchPlaceAWidePictureOnASquare() {
        let square = CGSize(width: 200, height: 200)
        var look = ClipLook()
        #expect(LookGeometry(display: video, canvas: square, look: look).window == CGRect(x: 0, y: 50, width: 200, height: 100))
        look.fit = .fill
        #expect(LookGeometry(display: video, canvas: square, look: look).window == CGRect(x: -100, y: 0, width: 400, height: 200))
        look.panX = 1
        #expect(LookGeometry(display: video, canvas: square, look: look).window.minX == 0)          // as far right as it goes
        look.fit = .stretch; look.panX = 0
        #expect(LookGeometry(display: video, canvas: square, look: look).window == CGRect(x: 0, y: 0, width: 200, height: 200))
    }

    @Test func straighteningLeavesNoEmptyCorners() {
        var look = ClipLook(); look.straighten = 10
        let g = LookGeometry(display: video, canvas: video, look: look)
        // Every corner of the window comes from inside the picture.
        let back = g.place.inverted()
        for x in [0.0, 400] { for y in [0.0, 200] {
            let source = CGPoint(x: x, y: y).applying(back)
            #expect(source.x >= -0.5 && source.x <= 400.5 && source.y >= -0.5 && source.y <= 200.5)
        } }
    }

    @Test func wildValuesAreBroughtIntoRange() {
        var look = ClipLook()
        look.turns = -1; look.zoom = 99; look.straighten = 90; look.panX = -7; look.crop = CGRect(x: 0.9, y: -1, width: 0.5, height: 0)
        let t = look.tidied
        #expect(t.turns == 3 && t.zoom == 4 && t.straighten == 45 && t.panX == -1)
        #expect(t.crop == CGRect(x: 0.5, y: 0, width: 0.5, height: ClipLook.smallestCrop))
    }

    @Test func draggingTheBoxStaysInsideThePictureAndKeepsAShape() {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let small = CropDrag.apply(full, handle: .topLeft, dx: 0.2, dy: 0.1)
        #expect(abs(small.minX - 0.2) < 1e-9 && abs(small.width - 0.8) < 1e-9 && abs(small.height - 0.9) < 1e-9)
        let moved = CropDrag.apply(small, handle: .move, dx: 5, dy: 5)
        #expect(abs(moved.minX - 0.2) < 1e-9 && abs(moved.minY - 0.1) < 1e-9 && moved.size == small.size)
        let kept = CropDrag.apply(full, handle: .right, dx: -0.5, dy: 0, aspect: 1)
        #expect(abs(kept.width - 0.5) < 1e-9 && abs(kept.height - 0.5) < 1e-9 && kept.minX == 0)
        let centred = CropDrag.apply(full, handle: .bottomRight, dx: -0.25, dy: -0.25, fromCenter: true)
        #expect(centred == CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        // Past the other side, it stops at the smallest box.
        #expect(abs(CropDrag.apply(full, handle: .left, dx: 9, dy: 0).width - ClipLook.smallestCrop) < 1e-9)
        for handle in CropDrag.Handle.allCases {
            let r = CropDrag.apply(CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4), handle: handle, dx: 3, dy: -3, aspect: 1.5)
            #expect(r.minX >= -1e-9 && r.minY >= -1e-9 && r.maxX <= 1 + 1e-9 && r.maxY <= 1 + 1e-9, "\(handle)")
        }
        #expect(CropDrag.centered(aspect: 2) == CGRect(x: 0, y: 0.25, width: 1, height: 0.5))
    }

    @Test func everyPresetIsAnEvenSizeVideoPlayersTake() {
        for spec in CanvasSpec.social + CanvasSpec.shapes.map({ CanvasSpec.shape($0.name, ratio: $0.ratio, video: CGSize(width: 5120, height: 2880)) }) {
            #expect(spec.width % 2 == 0 && spec.height % 2 == 0, "\(spec.name)")
            #expect(spec.width <= CanvasSpec.largest && spec.height <= CanvasSpec.largest, "\(spec.name)")
        }
        #expect(CanvasSpec.shape("9:16", ratio: 9.0 / 16, video: CGSize(width: 1920, height: 1080)).size == CGSize(width: 1080, height: 1920))
        #expect(CanvasSpec.shape("1:1", ratio: 1, video: CGSize(width: 1280, height: 720)).size == CGSize(width: 720, height: 720))
    }

    @Test func looksOverStretchesReplaceAndJoin() {
        var list: [LookSegment] = []
        var a = ClipLook(); a.turns = 1
        list.set(a, over: TimeSpan(0, 10))
        var b = ClipLook(); b.flipVertical = true
        list.set(b, over: TimeSpan(2, 4))
        #expect(list.map(\.span) == [TimeSpan(0, 2), TimeSpan(2, 4), TimeSpan(4, 10)])
        #expect(list.look(at: 3) == b && list.look(at: 5) == a && list.look(at: 12) == ClipLook())
        list.set(a, over: TimeSpan(2, 4))
        #expect(list == [LookSegment(span: TimeSpan(0, 10), look: a)])
        list.set(ClipLook(), over: TimeSpan(0, 10))
        #expect(list.isEmpty)
    }
}

/// Real exported frames: a picture with a different colour in each quarter shows where everything went.
struct LookExportTests {
    private func quarters(in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("quarters.png")
        let c = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (x, y, r, g, b) in [(0, 180, 1.0, 0.0, 0.0), (320, 180, 0.0, 1.0, 0.0), (0, 0, 0.0, 0.0, 1.0), (320, 0, 1.0, 1.0, 1.0)] {   // TL red, TR green, BL blue, BR white
            c.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1)); c.fill(CGRect(x: x, y: y, width: 320, height: 180))
        }
        let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
        return url
    }

    private func export(_ looks: (inout ClipLook) -> Void, canvas: CanvasSpec? = nil, in folder: URL) async throws -> URL {
        let still = try await StillClip.video(for: try quarters(in: folder))
        var look = ClipLook(); looks(&look)
        let sequence = StudioSequence(clips: [SequenceClip(path: still.path, duration: 1)], canvas: canvas,
                                      looks: look.isPlain ? [] : [LookSegment(span: TimeSpan(0, 1), look: look)])
        let out = folder.appendingPathComponent("\(UUID().uuidString).mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: still), sourceURL: still, timeline: EditTimeline(sourceDuration: 1), to: out, format: .mp4,
                                        quality: .original, sequence: sequence) { _ in }
        return out
    }

    private func name(_ c: (r: Int, g: Int, b: Int)) -> String {
        switch (c.r > 150, c.g > 150, c.b > 150) {
        case (true, false, false): "red"
        case (false, true, false): "green"
        case (false, false, true): "blue"
        case (true, true, true): "white"
        case (false, false, false): "black"
        default: "\(c)"
        }
    }

    /// The colours near the four corners, top left, top right, bottom left, bottom right.
    private func corners(_ url: URL) async throws -> [String] {
        var result: [String] = []
        for (x, y) in [(0.1, 0.1), (0.9, 0.1), (0.1, 0.9), (0.9, 0.9)] { result.append(name(try await TestMedia.color(of: url, at: 0.4, x: x, y: y))) }
        return result
    }

    private func size(_ url: URL) async throws -> CGSize { try await AVURLAsset(url: url).loadTracks(withMediaType: .video)[0].load(.naturalSize) }

    @Test func turningFlippingAndCroppingAreWhatTheFileShows() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plain = try await export({ _ in }, in: folder)
        #expect(try await corners(plain) == ["red", "green", "blue", "white"])
        let right = try await export({ $0.turns = 1 }, canvas: CanvasSpec(name: "t", width: 360, height: 640), in: folder)
        #expect(try await corners(right) == ["blue", "red", "white", "green"])
        let mirrored = try await export({ $0.flipHorizontal = true }, in: folder)
        #expect(try await corners(mirrored) == ["green", "red", "white", "blue"])
        let upsideDown = try await export({ $0.flipVertical = true }, in: folder)
        #expect(try await corners(upsideDown) == ["blue", "white", "red", "green"])
        let cropped = try await export({ $0.crop = CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5) }, in: folder)
        #expect(try await corners(cropped) == ["green", "green", "green", "green"])
    }

    @Test func aWidePictureOnASquareFitsFillsOrStretches() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let square = CanvasSpec(name: "1:1", width: 360, height: 360)
        let fit = try await export({ _ in }, canvas: square, in: folder)
        #expect(try await size(fit) == CGSize(width: 360, height: 360))
        #expect(try await corners(fit) == ["black", "black", "black", "black"])
        #expect(name(try await TestMedia.color(of: fit, at: 0.4, x: 0.1, y: 0.35)) == "red")
        let fill = try await export({ $0.fit = .fill }, canvas: square, in: folder)
        #expect(try await corners(fill) == ["red", "green", "blue", "white"])
        let stretch = try await export({ $0.fit = .stretch }, canvas: square, in: folder)
        #expect(try await corners(stretch) == ["red", "green", "blue", "white"])
        let coloured = try await export({ $0.backdrop = CanvasBackdrop(kind: .color, red: 0, green: 1, blue: 0) }, canvas: square, in: folder)
        #expect(try await corners(coloured) == ["green", "green", "green", "green"])
        let blurred = try await export({ $0.backdrop = CanvasBackdrop(kind: .blur) }, canvas: square, in: folder)
        #expect(try await corners(blurred) != ["black", "black", "black", "black"])
    }

    @Test func everySocialSizeExportsAtThatSize() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for spec in Set(CanvasSpec.social.map { "\($0.width)x\($0.height)" }) {
            let parts = spec.split(separator: "x").compactMap { Int($0) }
            let out = try await export({ _ in }, canvas: CanvasSpec(name: spec, width: parts[0], height: parts[1]), in: folder)
            #expect(try await size(out) == CGSize(width: parts[0], height: parts[1]), "\(spec)")
        }
    }
}
