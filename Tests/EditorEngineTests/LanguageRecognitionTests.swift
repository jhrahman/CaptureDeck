import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import EditorEngine

/// Reads real text in several scripts: each sample is drawn with a system font and then read back with the same OCR the editor uses.
/// This is how the claims about languages are checked, not assumed.
@Suite(.serialized) struct LanguageRecognitionTests {
    private static func render(_ text: String, font fontName: String, size: CGFloat = 64) -> CGImage {
        let font = NSFont(name: fontName, size: size) ?? NSFont.systemFont(ofSize: size)
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
        let box = attributed.size()
        let w = Int(box.width) + 80, h = Int(box.height) + 80
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        attributed.draw(at: NSPoint(x: 40, y: 40))
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    /// What the editor copies for a picture: its words, put back in reading order.
    private func text(of image: CGImage, language: String? = nil) -> String {
        TextLayout.text(from: TextDetector.words(in: image, options: TextReadingOptions(language: language)))
    }

    private func compact(_ s: String) -> String { s.filter { !$0.isWhitespace } }

    @Test func thaiIsReadExactlyAutomaticallyAndWhenChosen() {
        let image = Self.render("ฉันพูดภาษาไทยได้", font: "Thonburi")
        #expect(compact(text(of: image)) == compact("ฉันพูดภาษาไทยได้"))
        #expect(compact(text(of: image, language: "th-TH")) == compact("ฉันพูดภาษาไทยได้"))
    }

    @Test func malayIsReadExactly() {
        let image = Self.render("Saya boleh bercakap bahasa Melayu", font: "Helvetica Neue")
        #expect(text(of: image) == "Saya boleh bercakap bahasa Melayu")
        #expect(text(of: image, language: "ms-MY") == "Saya boleh bercakap bahasa Melayu")
    }

    @Test func arabicIsReadExactlyAndInTheRightOrder() {
        let image = Self.render("أنا أتحدث اللغة العربية", font: "Geeza Pro")
        #expect(text(of: image) == "أنا أتحدث اللغة العربية")
        #expect(text(of: image, language: "ar-SA") == "أنا أتحدث اللغة العربية")
    }

    @Test func arabicOnSeveralLinesKeepsEachLineInOrder() {
        let image = Self.render("السلام عليكم ورحمة الله\nأنا أتحدث اللغة العربية", font: "Geeza Pro")
        let result = text(of: image, language: "ar-SA").split(separator: "\n").map(String.init)
        #expect(result.count == 2)
        // The font draws "الله" with its decorative marks, so compare the letters without combining marks.
        func letters(_ s: String) -> String { String(s.unicodeScalars.filter { !CharacterSet.nonBaseCharacters.contains($0) }) }
        #expect(letters(result.first ?? "") == "السلام عليكم ورحمة الله" && result.last == "أنا أتحدث اللغة العربية")
    }

    @Test func urduWordsAreFoundThoughSomeLettersAreReadAsTheirArabicNeighbours() {
        let image = Self.render("میں اردو بولتا ہوں", font: "Geeza Pro")
        let read = text(of: image, language: "ar-SA")                       // Apple's reader, which has no Urdu model of its own
        #expect(read.contains("اردو"), "the word 'Urdu' is read correctly, got: \(read)")
        #expect(read.split(separator: " ").count == 4, "four words in, four words out: \(read)")
        // Honest about the limit: it is an approximation, not an exact reading.
        #expect(compact(read) != compact("میں اردو بولتا ہوں"))
    }

    @Test func withoutTesseractUrduIsReadAsArabicWordForWord() {
        // Where the optional reader is not there, choosing Urdu still gives the words.
        let apple = TextReadingOptions(language: "ur").recognitionLanguages
        #expect(apple == ["ar-SA"])
        let image = Self.render("میں اردو بولتا ہوں", font: "Geeza Pro")
        let words = TextDetector.appleWords(in: image, options: TextReadingOptions(language: "ur"))
        #expect(words.count == 4)
    }

    @Test func languagesAreHandedToTheRecognizerAsChosen() {
        #expect(TextReadingOptions(language: "th-TH").recognitionLanguages == ["th-TH"])
        #expect(TextReadingOptions(language: nil).recognitionLanguages == nil)
    }

    @Test func theLanguagesThisMacCannotReadAreListedTruthfully() throws {
        let supported = TextReadingOptions.supportedLanguages()
        for language in ["th-TH", "ar-SA", "ms-MY"] { #expect(supported.contains(language), "\(language) must be offered") }
        let missing = Set(TextReadingOptions.unsupportedWishes(supported: supported).map(\.code))
        for code in ["bn", "hi", "si", "ta"] {
            let readable = supported.contains { $0.hasPrefix(code + "-") || $0 == code }
            #expect(missing.contains(code) == !readable, "\(code): the list and the recognizer disagree")
        }
    }

    @Test func hindiBengaliAndSinhalaAreReadAsNothingNotAsGarbageByTheEditor() {
        // Confirmed on this Mac: its recognizer has no model for these scripts. The check follows the system, so it starts to read
        // them (and this test begins asserting that) the day macOS gains support.
        let supported = TextReadingOptions.supportedLanguages()
        let samples: [(String, String, String, ClosedRange<UInt32>)] = [
            ("hi", "मैं हिंदी में बात करता हूँ", "Devanagari Sangam MN", 0x0900...0x097F),
            ("bn", "আমি বাংলায় কথা বলি", "Kohinoor Bangla", 0x0980...0x09FF),
        ]
        for (code, sample, font, range) in samples where !supported.contains(where: { $0.hasPrefix(code) }) && !TesseractEngine.canRead(code) {
            let read = text(of: Self.render(sample, font: font))
            #expect(!read.unicodeScalars.contains { range.contains($0.value) }, "\(code) was read as \(read)")
        }
    }
}

/// The optional Tesseract reader: Bengali, Hindi, Urdu (exactly), Sinhala and Tamil. These run only where Tesseract and the language
/// files are installed (scripts/install-ocr-languages.sh), and are skipped elsewhere.
@Suite(.serialized) struct TesseractLanguageTests {
    private static func render(_ text: String, font: String) -> CGImage {
        let f = NSFont(name: font, size: 64) ?? NSFont.systemFont(ofSize: 64)
        let attributed = NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: NSColor.black])
        let box = attributed.size()
        let w = Int(box.width) + 80, h = Int(box.height) + 80
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        attributed.draw(at: NSPoint(x: 40, y: 40))
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    private func read(_ image: CGImage, _ language: String?) -> String {
        TextLayout.text(from: TextDetector.words(in: image, options: TextReadingOptions(language: language)))
    }

    /// Without the zero-width joiners some scripts carry, and the spaces.
    private func plain(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { !$0.properties.isWhitespace && $0.value != 0x200C && $0.value != 0x200D }))
    }

    @Test(.enabled(if: TesseractEngine.canRead("bn"))) func bengaliIsReadExactly() {
        let image = Self.render("আমি বাংলায় কথা বলি", font: "Kohinoor Bangla")
        #expect(plain(read(image, "bn")) == plain("আমি বাংলায় কথা বলি"))
        #expect(plain(read(image, nil)) == plain("আমি বাংলায় কথা বলি"), "Automatic finds it too")
    }

    @Test(.enabled(if: TesseractEngine.canRead("hi"))) func hindiWordsAreFound() {
        let image = Self.render("मैं हिंदी में बात करता हूँ", font: "Devanagari Sangam MN")
        for mode in ["hi", nil] as [String?] {
            let text = read(image, mode)
            for word in ["हिंदी", "में", "बात", "करता"] { #expect(text.contains(word), "\(mode ?? "automatic"): \(text)") }
        }
    }

    @Test(.enabled(if: TesseractEngine.canRead("ur"))) func urduIsReadExactlyOnceTheReaderIsInstalled() {
        let image = Self.render("میں اردو بولتا ہوں", font: "Geeza Pro")
        #expect(plain(read(image, "ur")) == plain("میں اردو بولتا ہوں"))
    }

    @Test(.enabled(if: TesseractEngine.canRead("si"))) func sinhalaIsReadExactly() {
        let image = Self.render("මම සිංහල කතා කරමි", font: "Sinhala Sangam MN")
        #expect(plain(read(image, "si")) == plain("මම සිංහල කතා කරමි"))
        #expect(plain(read(image, nil)) == plain("මම සිංහල කතා කරමි"), "Automatic finds it too")
    }

    @Test(.enabled(if: TesseractEngine.canRead("ta"))) func tamilIsReadExactly() {
        let image = Self.render("நான் தமிழ் பேசுகிறேன்", font: "Tamil Sangam MN")
        #expect(plain(read(image, "ta")) == plain("நான் தமிழ் பேசுகிறேன்"))
        #expect(plain(read(image, nil)) == plain("நான் தமிழ் பேசுகிறேன்"), "Automatic finds it too")
    }

    @Test(.enabled(if: TesseractEngine.isInstalled && !TesseractEngine.installedLanguages().subtracting(["eng", "osd"]).isEmpty))
    func ordinaryLatinTextIsNeverHandedToTheOtherReader() {
        let image = Self.render("Hello world, this is a test", font: "Helvetica Neue")
        #expect(read(image, nil) == "Hello world, this is a test")
    }

    @Test func tesseractTableOutputBecomesWordsWithTheirPlaces() {
        let tsv = """
        level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext
        1\t1\t0\t0\t0\t0\t0\t0\t500\t200\t-1\t
        5\t1\t1\t1\t1\t1\t10\t20\t80\t30\t91.5\tनमस्ते
        5\t1\t1\t1\t1\t2\t100\t22\t60\t28\t88.0\tदुनिया
        5\t1\t2\t1\t1\t1\t10\t100\t50\t30\t12.0\t   
        """
        let words = TesseractEngine.parse(tsv: tsv)
        #expect(words.map(\.text) == ["नमस्ते", "दुनिया"])
        #expect(words[0].rect == CGRect(x: 10, y: 20, width: 80, height: 30))
        #expect(words[0].lineRect == words[1].lineRect && words[0].lineRect.width == 150, "words of one line share its box")
        #expect(abs(words[0].confidence - 0.915) < 0.001)
    }

    @Test func aMissingReaderOrLanguageFileIsExplainedNotSilent() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("tess-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(!TesseractEngine.canRead("hi", directory: empty), "no language file: it cannot read")
        #expect(TesseractEngine.installedLanguages(in: empty).isEmpty)
        try Data(count: 10).write(to: empty.appendingPathComponent("hin.traineddata"))
        #expect(TesseractEngine.installedLanguages(in: empty) == ["hin"])
        // The message names the fix whichever part is missing; Apple's own languages never get one.
        let apple = ["en-US", "th-TH", "ar-SA"]
        #expect(TesseractEngine.missingMessage(for: "th-TH", supportedByApple: apple) == nil)
        #expect(TesseractEngine.missingMessage(for: "ur", supportedByApple: apple) == nil)
        #expect(TesseractEngine.missingMessage(for: "fr-FR", supportedByApple: apple) == nil)
        if !TesseractEngine.isInstalled { #expect(TesseractEngine.missingMessage(for: "hi", supportedByApple: apple)?.contains("install-ocr-languages") == true) }
    }

    @Test func theAppAndTesseractAgreeOnTheNames() {
        #expect(TesseractEngine.tesseractName(for: "hi-IN") == "hin" && TesseractEngine.tesseractName(for: "bn") == "ben")
        #expect(TesseractEngine.tesseractName(for: "si-LK") == "sin" && TesseractEngine.tesseractName(for: "ta") == "tam")
        #expect(TesseractEngine.tesseractName(for: "ur") == "urd" && TesseractEngine.tesseractName(for: "th-TH") == nil)
    }
}

struct RightToLeftOrderTests {
    private func word(_ text: String, x: CGFloat, y: CGFloat = 10, line: CGRect) -> DetectedWord {
        DetectedWord(text: text, rect: CGRect(x: x, y: y, width: 40, height: 20), lineRect: line)
    }

    @Test func aRightToLeftLineIsReadFromItsRightEnd() {
        let line = CGRect(x: 0, y: 10, width: 300, height: 20)
        // "one two three" in Arabic, laid out the way it shows: the first word is at the right.
        let words = [word("ثلاثة", x: 20, line: line), word("اثنان", x: 120, line: line), word("واحد", x: 220, line: line)]
        #expect(TextLayout.text(from: words) == "واحد اثنان ثلاثة")
    }

    @Test func aLeftToRightLineIsStillReadFromTheLeft() {
        let line = CGRect(x: 0, y: 10, width: 300, height: 20)
        let words = [word("three", x: 220, line: line), word("one", x: 20, line: line), word("two", x: 120, line: line)]
        #expect(TextLayout.text(from: words) == "one two three")
    }

    @Test func theDirectionIsWorkedOutFromTheLettersAndDigitsDoNotFlipIt() {
        #expect(ScriptDirection.isRightToLeft("مرحبا بالعالم 2026"))
        #expect(!ScriptDirection.isRightToLeft("Hello 2026"))
        #expect(!ScriptDirection.isRightToLeft("ฉันพูดภาษาไทยได้"))
        #expect(ScriptDirection.isRightToLeft("שלום עולם"))
    }

    @Test func twoArabicColumnsSideBySideStartAtTheRight() {
        let l1 = CGRect(x: 200, y: 10, width: 100, height: 20), l2 = CGRect(x: 20, y: 10, width: 100, height: 20)
        let words = [word("يسار", x: 40, line: l2), word("يمين", x: 220, line: l1)]
        #expect(TextLayout.text(from: words).hasPrefix("يمين"))
    }
}
