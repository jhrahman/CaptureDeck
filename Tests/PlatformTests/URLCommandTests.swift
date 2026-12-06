import Foundation
import Testing
@testable import Platform

struct URLCommandTests {
    private func parse(_ text: String) -> URLCommand? { URL(string: text).flatMap(URLCommand.parse) }

    @Test func eachDocumentedLinkMeansWhatItSays() {
        #expect(parse("capturedeck://capture") == .capture(modeID: "region"))
        #expect(parse("capturedeck://capture?mode=fullScreen") == .capture(modeID: "fullScreen"))
        #expect(parse("capturedeck://ocr") == .capture(modeID: "captureText"))
        #expect(parse("capturedeck://capture-last") == .capture(modeID: "repeatLast"))
        #expect(parse("capturedeck://record") == .recordToggle)
        #expect(parse("capturedeck://record?source=window") == .record(source: "window"))
        #expect(parse("capturedeck://open?path=/Users/me/a%20b.png") == .open(URL(fileURLWithPath: "/Users/me/a b.png")))
        #expect(parse("capturedeck://history") == .history && parse("capturedeck://studio") == .studio && parse("capturedeck://settings") == .settings)
        #expect(parse("CaptureDeck://Capture") == .capture(modeID: "region"))
        #expect(parse("capturedeck:///capture") == .capture(modeID: "region"))
    }

    @Test func anythingElseIsRefusedSoALinkCannotReachMoreThanTheDocumentedThings() {
        #expect(parse("capturedeck://capture?mode=rm") == nil)
        #expect(parse("capturedeck://capture?mode=repeatLast") == nil)         // only the listed capture modes
        #expect(parse("capturedeck://record?source=camera") == nil)
        #expect(parse("capturedeck://open?path=relative/file.png") == nil && parse("capturedeck://open") == nil)
        #expect(parse("capturedeck://unknown") == nil && parse("capturedeck://") == nil)
        #expect(parse("https://example.com/capture") == nil && parse("file:///etc/passwd") == nil)
    }
}
