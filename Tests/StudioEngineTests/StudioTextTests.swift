import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import StudioEngine

private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
private let video = CGSize(width: 640, height: 360)
private let frame = CGRect(origin: .zero, size: video)
private var black: CIImage { CIImage(color: .black).cropped(to: frame) }

private func pixels(_ image: CIImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: Int(video.width * video.height) * 4)
    context.render(image, toBitmap: &bytes, rowBytes: Int(video.width) * 4, bounds: frame, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return bytes
}

/// How many pixels are not black, and the middle of them (fractions from the top left).
private func lit(_ image: CIImage) -> (count: Int, x: Double, y: Double) {
    let bytes = pixels(image)
    var count = 0, sx = 0, sy = 0
    for y in 0..<Int(video.height) { for x in 0..<Int(video.width) {
        let i = (y * Int(video.width) + x) * 4
        if Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2]) > 90 { count += 1; sx += x; sy += y }
    } }
    return count == 0 ? (0, 0, 0) : (count, Double(sx) / Double(count) / video.width, Double(sy) / Double(count) / video.height)
}

struct StudioTextTests {
    private func draw(_ item: StudioAnnotation, at time: Double) -> (count: Int, x: Double, y: Double) {
        lit(StudioAnnotationScene([item], video: video).draw(on: black, atSource: time))
    }

    private func text(_ preset: TextPreset) -> StudioAnnotation {
        let layout = preset.layout
        var item = StudioAnnotation(kind: .text, span: TimeSpan(0, 10), x: layout.x, y: layout.y, text: preset.sample, size: layout.size)
        item.style = layout.style
        item.animationIn = layout.animation; item.animationOut = layout.animation
        return item
    }

    @Test func everyPresetShowsWhereItSaysAndIsGoneOutsideItsTime() {
        for preset in TextPreset.allCases {
            let item = text(preset)
            let shown = draw(item, at: 5)
            #expect(shown.count > 100, "\(preset) draws nothing")
            #expect(abs(shown.x - preset.layout.x) < 0.08 && abs(shown.y - preset.layout.y) < 0.08, "\(preset) at \(shown.x), \(shown.y)")
            #expect(draw(item, at: 11).count == 0, "\(preset)")
        }
    }

    @Test func theBoundsUsedForDraggingAreWhereThePictureIs() throws {
        var item = text(.title)
        item.x = 0.3; item.y = 0.7
        let bounds = try #require(item.frame(on: video))
        #expect(abs(bounds.midX - 0.3) < 0.01 && abs(bounds.midY - 0.7) < 0.01)
        let shown = draw(item, at: 5)
        #expect(bounds.contains(CGPoint(x: shown.x, y: shown.y)))
    }

    @Test func eachAnimationArrivesAndTheSettledPictureIsTheSame() {
        var item = StudioAnnotation(kind: .text, span: TimeSpan(0, 10), text: "Moving words", size: 0.1)
        item.animationSeconds = 1
        let settled = draw(item, at: 5)
        for animation in TextAnimation.allCases {
            item.animationIn = animation; item.animationOut = animation
            let early = draw(item, at: 0.15), full = draw(item, at: 5), leaving = draw(item, at: 9.85)
            #expect(abs(full.count - settled.count) < 3, "\(animation)")
            guard animation != .none else { #expect(abs(early.count - settled.count) < 3); continue }
            let moved = abs(early.x - settled.x) > 0.005 || abs(early.y - settled.y) > 0.005
            #expect(early.count < settled.count * 9 / 10 || moved, "\(animation) does not change on the way in: \(early) against \(settled)")
            #expect(leaving.count < settled.count * 9 / 10 || abs(leaving.x - settled.x) > 0.005 || abs(leaving.y - settled.y) > 0.005, "\(animation) on the way out")
        }
    }

    @Test func styleChoicesChangeThePictureAndSurviveSaving() throws {
        var item = StudioAnnotation(kind: .text, span: TimeSpan(0, 1), text: "Style", size: 0.15)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: frame)          // a dark panel shows against it
        var seen: [[UInt8]] = [pixels(StudioAnnotationScene([item], video: video).draw(on: grey, atSource: 0.5))]
        let changes: [(inout TextStyle) -> Void] = [{ $0.color = .yellow }, { $0.backOpacity = 0 }, { $0.italic = true; $0.backOpacity = 0 }, { $0.bold = false },
                                                    { $0.outline = 0.1; $0.outlineColor = TextColor(1, 0, 0) }, { $0.family = "Courier New" }]
        for (index, change) in changes.enumerated() {
            var style = TextStyle(); change(&style); item.style = style
            let now = pixels(StudioAnnotationScene([item], video: video).draw(on: grey, atSource: 0.5))
            let same = seen.firstIndex(of: now)
            #expect(same == nil, "change \(index) draws the same as \(same ?? -1)")
            seen.append(now)
        }
        let back = try JSONDecoder().decode(StudioAnnotation.self, from: JSONEncoder().encode(item))
        #expect(back == item)
        // A label saved before there were styles.
        let old = #"{"id":"6F1D2C3A-1111-2222-3333-444455556666","kind":"text","span":{"start":0,"end":2},"x":0.5,"y":0.5,"text":"Old","size":0.05}"#
        let decoded = try JSONDecoder().decode(StudioAnnotation.self, from: Data(old.utf8))
        #expect(decoded.style == nil && decoded.animationIn == nil)
    }

    @Test func longTextWrapsInsideThePicture() throws {
        let item = StudioAnnotation(kind: .text, span: TimeSpan(0, 1), text: String(repeating: "a long line of words ", count: 8), size: 0.08)
        let bounds = try #require(item.frame(on: video))
        #expect(bounds.width <= 1.02 && bounds.height > 0.15)
    }

    @Test func aPictureLaidOnTopIsDrawnAtItsSizeAndOpacity() async throws {
        let folder = try TestMedia.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let logo = folder.appendingPathComponent("logo.png")
        try TestMedia.picture((0, 1, 0), width: 200, height: 100, at: logo)
        var item = StudioAnnotation(kind: .image, span: TimeSpan(0, 5), x: 0.25, y: 0.25, text: "logo", size: 0.25)
        item.imagePath = logo.path
        let shown = draw(item, at: 2)
        #expect(abs(shown.count - 160 * 80) < 600, "\(shown.count)")
        #expect(abs(shown.x - 0.25) < 0.01 && abs(shown.y - 0.25) < 0.01)
        // In the exported file.
        let red = try await TestMedia.video((1, 0, 0), width: 640, height: 360, seconds: 1, in: folder)
        item.span = TimeSpan(0, 1)
        let out = folder.appendingPathComponent("out.mp4")
        try await StudioExporter.export(asset: AVURLAsset(url: red), sourceURL: red, timeline: EditTimeline(sourceDuration: 1), to: out, format: .mp4,
                                        quality: .original, annotations: [item]) { _ in }
        let inside = try await TestMedia.color(of: out, at: 0.5, x: 0.25, y: 0.25), outside = try await TestMedia.color(of: out, at: 0.5, x: 0.75, y: 0.75)
        #expect(inside.g > 180 && inside.r < 80, "\(inside)")
        #expect(outside.r > 200, "\(outside)")
        item.opacityLevel = 0.5
        #expect(lit(StudioAnnotationScene([item], video: video).draw(on: black, atSource: 0.5)).count > 0)
    }

    @Test func webVTTGoesOutAndComesBackWithTheEditedTimes() {
        var timeline = EditTimeline(sourceDuration: 20)
        timeline.cut(TimeSpan(0, 2))
        timeline.setSpeed(2, over: TimeSpan(10, 20))
        let captions = [Caption(span: TimeSpan(3, 5), text: "First line"), Caption(span: TimeSpan(12, 16), text: "Second\nline two")]
        let vtt = CaptionFiles.vtt(captions, mapping: timeline.mapping)
        #expect(vtt.hasPrefix("WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nFirst line"))
        #expect(!vtt.contains(","))
        let back = CaptionFiles.parse(srt: vtt)
        #expect(back.map(\.text) == ["First line", "Second\nline two"])
        #expect(back.map(\.span) == [TimeSpan(1, 3), TimeSpan(9, 11)])
        // Short stamps without hours, with position settings.
        let short = CaptionFiles.parse(srt: "WEBVTT\n\n00:01.500 --> 00:02.000 position:50%\nHi\n")
        #expect(short.map(\.span) == [TimeSpan(1.5, 2)])
    }

    @Test func captionsAreDrawnWhereTheirLookSays() {
        var look = CaptionLook()
        look.place = .top
        let label = CaptionFiles.labels([Caption(span: TimeSpan(0, 2), text: "Up here")], look: look)[0]
        #expect(draw(label, at: 1).y < 0.2)
    }
}
