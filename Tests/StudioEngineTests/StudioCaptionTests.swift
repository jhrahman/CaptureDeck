import Foundation
import Testing
@testable import StudioEngine

struct StudioCaptionTests {
    @Test func theSRTFollowsCutsAndSpeedChangesAndSkipsWhatWasCutOut() {
        var timeline = EditTimeline(sourceDuration: 20)
        timeline.cut(TimeSpan(4, 6))                              // 2 s removed
        timeline.setSpeed(2, over: TimeSpan(10, 14))              // 4 s becomes 2 s
        let captions = [Caption(span: TimeSpan(1, 3), text: "First"), Caption(span: TimeSpan(4.5, 5.5), text: "Gone"),
                        Caption(span: TimeSpan(8, 9), text: "Third"), Caption(span: TimeSpan(10, 12), text: "Fast"), Caption(span: TimeSpan(16, 18), text: "  ")]
        let srt = CaptionFiles.srt(captions, mapping: timeline.mapping)
        #expect(srt == """
        1
        00:00:01,000 --> 00:00:03,000
        First

        2
        00:00:06,000 --> 00:00:07,000
        Third

        3
        00:00:08,000 --> 00:00:09,000
        Fast


        """)
    }

    @Test func aCaptionHalfCutOutKeepsOnlyWhatRemains() {
        var timeline = EditTimeline(sourceDuration: 10)
        timeline.cut(TimeSpan(2, 4))
        let shown = CaptionFiles.shownSpan(TimeSpan(1, 5), mapping: timeline.mapping)
        #expect(shown == TimeSpan(1, 3))                                  // 1 s before the cut, 1 s after it
    }

    @Test func anSRTFileIsReadBackIncludingWindowsLineEndingsAndManyLines() {
        let text = "1\r\n00:00:01,500 --> 00:00:03,000\r\nHello\r\nthere\r\n\r\n2\r\n00:01:02,250 --> 00:01:04,000\r\nBye\r\n\r\nnot a caption\r\n\r\n3\r\n00:00:09,000 --> 00:00:08,000\r\nBackwards\r\n"
        let parsed = CaptionFiles.parse(srt: text)
        #expect(parsed.count == 2)
        #expect(parsed[0].span == TimeSpan(1.5, 3) && parsed[0].text == "Hello\nthere")
        #expect(parsed[1].span == TimeSpan(62.25, 64) && parsed[1].text == "Bye")
        #expect(CaptionFiles.parse(srt: "").isEmpty)
        let mapping = EditTimeline(sourceDuration: 100).mapping
        #expect(CaptionFiles.parse(srt: CaptionFiles.srt(parsed, mapping: mapping)).map(\.text) == parsed.map(\.text))
    }

    @Test func wordsAreGroupedIntoLinesAtPausesAndLengthLimits() {
        var words: [(text: String, start: Double, end: Double)] = []
        for i in 0..<10 { words.append(("w\(i)", Double(i) * 0.3, Double(i) * 0.3 + 0.25)) }                  // a run of ten words
        words.append(("after", 6.0, 6.3))                                                                   // after a pause
        let lines = CaptionTranscriber.lines(from: words)
        #expect(lines.count == 3 && lines[0].text.split(separator: " ").count == 8 && lines[1].text == "w8 w9" && lines[2].text == "after")
        #expect(lines.allSatisfy { $0.span.duration >= 0.5 })
        #expect(CaptionTranscriber.lines(from: []).isEmpty)
    }

    @Test func captionsBecomeLabelsAlongTheBottomAndEmptyOnesAreLeftOut() {
        let labels = CaptionFiles.labels([Caption(span: TimeSpan(0, 1), text: "Hi"), Caption(span: TimeSpan(1, 2), text: " ")])
        #expect(labels.count == 1 && labels[0].y == 0.9 && labels[0].kind == .text)
    }
}

struct StudioSilentCaptionTests {
    /// This crashed the app: the sample clip has no sound track.
    @Test func makingCaptionsForAVideoWithoutSoundSaysSoInsteadOfCrashing() async throws {
        let silent = temporaryURL("mp4")
        defer { try? FileManager.default.removeItem(at: silent) }
        try await DemoClip.generate(to: silent, seconds: 2)
        do {
            _ = try await CaptionTranscriber.transcribe(silent)
            Issue.record("a video without sound cannot have captions")
        } catch CaptionTranscriber.Failure.noSound {}
    }
}
