import CoreGraphics
import CoreModels
import Foundation
import Testing
@testable import EditorEngine

@Suite struct TranslationSegmentsTests {
    @Test func paragraphsAreTranslatedAndBlankLinesKept() {
        let text = "Hello there.\nHow are you?\n\nSecond paragraph.\n"
        let segments = TranslationSegments.split(text)
        #expect(segments.texts == ["Hello there.\nHow are you?", "Second paragraph."])
        #expect(segments.joined(with: ["Bonjour.\nÇa va ?", "Deuxième paragraphe."]) == "Bonjour.\nÇa va ?\n\nDeuxième paragraphe.\n")
    }

    @Test func numbersAndSymbolsAreNotSentForTranslation() {
        let segments = TranslationSegments.split("Total\n\n1,234.56 €\n\n---\n\nThank you")
        #expect(segments.texts == ["Total", "Thank you"])
        #expect(segments.joined(with: ["Gesamt", "Danke"]) == "Gesamt\n\n1,234.56 €\n\n---\n\nDanke")
    }

    @Test func untranslatedPiecesStayAsTheyWereIfTheResultIsShort() {
        let segments = TranslationSegments.split("One\n\nTwo\n\nThree")
        #expect(segments.joined(with: ["Un"]) == "Un\n\nTwo\n\nThree")
        #expect(segments.joined(with: []) == "One\n\nTwo\n\nThree")
    }

    @Test func emptyAndOddTextsDoNotBreak() {
        #expect(TranslationSegments.split("").texts.isEmpty)
        #expect(TranslationSegments.split("   \n  ").texts.isEmpty)
        #expect(TranslationSegments.split("\n\n\n").joined(with: []) == "\n\n\n")
        #expect(TranslationSegments.split("日本語のテキスト").texts == ["日本語のテキスト"])
        #expect(TranslationSegments.split("a\tb  c").joined(with: ["x"]) == "x")
    }

    @Test func splittingThenJoiningWithTheSameTextIsTheIdentity() {
        for text in ["", "a", "a\nb", "a\n\nb", "\n a \n", "x\n\n\n\ny", "tab\there\n\n42"] {
            let segments = TranslationSegments.split(text)
            #expect(segments.joined(with: segments.texts) == text, "\(text.debugDescription)")
        }
    }
}

@Suite struct LanguageGuessTests {
    @Test func recognisesCommonLanguages() {
        #expect(LanguageGuess.detect("The quick brown fox jumps over the lazy dog and runs away.") == "en")
        #expect(LanguageGuess.detect("Je voudrais réserver une table pour deux personnes ce soir, s'il vous plaît.") == "fr")
        #expect(LanguageGuess.detect("Das ist ein kurzer Satz, der eindeutig auf Deutsch geschrieben wurde.") == "de")
        #expect(LanguageGuess.detect("これは日本語で書かれた短い文章です。") == "ja")
    }

    @Test func tooLittleToTellGivesNothing() {
        #expect(LanguageGuess.detect("") == nil)
        #expect(LanguageGuess.detect("12345 67890") == nil)
        #expect(LanguageGuess.detect("   ") == nil)
    }
}

@Suite struct TranslationLanguageTests {
    @Test func namesAreReadable() {
        #expect(TranslationLanguage("fr").name.lowercased().contains("fr"))
        #expect(!TranslationLanguage.curated.isEmpty)
        #expect(Set(TranslationLanguage.curated.map(\.code)).count == TranslationLanguage.curated.count)
        #expect(TranslationLanguage.curated.allSatisfy { !$0.name.isEmpty })
    }

    @Test func theSystemLanguageMapsToAMenuEntry() {
        #expect(TranslationLanguage.forSystem(preferred: ["fr-FR"]).code == "fr")
        #expect(TranslationLanguage.forSystem(preferred: ["zh-Hant-TW"]).code == "zh-Hant")
        #expect(TranslationLanguage.forSystem(preferred: ["zh-Hans-CN"]).code == "zh-Hans")
        #expect(TranslationLanguage.forSystem(preferred: ["en-GB"]).code == "en")
        #expect(TranslationLanguage.forSystem(preferred: ["no-NO"]).code == "nb")
        #expect(TranslationLanguage.forSystem(preferred: ["xx-YY"]).code == "en", "an unknown language falls back to English")
        #expect(TranslationLanguage.forSystem(preferred: []).code == "en")
        #expect(TranslationLanguage.forSystem(preferred: ["xx", "de"]).code == "de", "the next preference is tried")
    }

    @Test func sameLanguageIgnoresRegions() {
        #expect(TranslationLanguage.sameLanguage("en", "en-GB"))
        #expect(TranslationLanguage.sameLanguage("pt", "pt-BR"))
        #expect(!TranslationLanguage.sameLanguage("en", "fr"))
        #expect(!TranslationLanguage.sameLanguage("zh-Hans", "zh-Hant"))
        #expect(TranslationLanguage.sameLanguage("zh-Hans", "zh-Hans"))
    }
}

@Suite struct TranslationOverlayTests {
    private func word(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat, line: CGRect) -> DetectedWord {
        DetectedWord(text: text, rect: CGRect(x: x, y: y, width: w, height: line.height), lineRect: line)
    }

    private let lineA = CGRect(x: 20, y: 20, width: 120, height: 24)
    private let lineB = CGRect(x: 20, y: 70, width: 160, height: 24)
    private var words: [DetectedWord] {
        [word("World", x: 70, y: 20, w: 70, line: lineA), word("Hello", x: 20, y: 20, w: 45, line: lineA),
         word("Price", x: 20, y: 70, w: 50, line: lineB), word("42", x: 80, y: 70, w: 20, line: lineB)]
    }

    @Test func linesAreReadLeftToRightInTheOrderFound() {
        let lines = TranslationOverlay.lines(from: words)
        #expect(lines.map(\.text) == ["Hello World", "Price 42"])
        #expect(lines.map(\.rect) == [lineA, lineB])
    }

    @Test func linesWithoutLettersAreSkipped() {
        let numbers = [word("12", x: 5, y: 5, w: 10, line: CGRect(x: 5, y: 5, width: 40, height: 20)), word("+", x: 20, y: 5, w: 10, line: CGRect(x: 5, y: 5, width: 40, height: 20))]
        #expect(TranslationOverlay.lines(from: numbers).isEmpty)
    }

    private func backdrop(_ gray: UInt8) -> CGImage {
        var data = [UInt8](repeating: gray, count: 300 * 200 * 4)
        for i in stride(from: 3, to: data.count, by: 4) { data[i] = 255 }
        return CGContext(data: &data, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }

    @Test func eachTranslatedLineIsErasedAndWrittenOver() throws {
        let lines = TranslationOverlay.lines(from: words)
        let made = TranslationOverlay.annotations(lines: lines, translations: ["Bonjour le monde", "Prix 42"], backdrop: backdrop(240))
        #expect(made.count == 4)
        #expect(made[0].shape is SmartEraseShape && made[1].shape is TextShape && made[2].shape is SmartEraseShape && made[3].shape is TextShape)
        let erase = try #require(made[0].shape as? SmartEraseShape)
        #expect(erase.rect.contains(lineA), "the old text is covered")
        let text = try #require(made[1].shape as? TextShape)
        #expect(text.text == "Bonjour le monde")
        #expect(abs(text.rect.midY - lineA.midY) < 3, "written on the line the old text was on")
        #expect(made[1].style.fontSize >= 8 && made[1].style.fontSize <= Double(lineA.height))
    }

    @Test func textIsDarkOnALightBackgroundAndLightOnADarkOne() throws {
        let lines = TranslationOverlay.lines(from: words)
        let onLight = TranslationOverlay.annotations(lines: lines, translations: ["a", "b"], backdrop: backdrop(240))
        let onDark = TranslationOverlay.annotations(lines: lines, translations: ["a", "b"], backdrop: backdrop(20))
        #expect(onLight[1].style.strokeColor.red < 0.3)
        #expect(onDark[1].style.strokeColor.red > 0.7)
    }

    @Test func aLongTranslationIsShrunkToStayNearTheLine() throws {
        let lines = TranslationOverlay.lines(from: words)
        let long = "Une traduction beaucoup plus longue que le texte d'origine de cette ligne"
        let made = TranslationOverlay.annotations(lines: lines, translations: [long, "Prix"], backdrop: backdrop(240))
        let shortSize = made[3].style.fontSize, longSize = made[1].style.fontSize
        #expect(longSize < shortSize, "the long text is set smaller")
        let box = try #require(made[1].shape as? TextShape).rect
        #expect(box.width <= lines[0].rect.width * 1.4 + 2 * TextRenderer.padding, "it does not run far past the line, it wraps instead")
        #expect(made[1].style.fontSize >= lines[0].rect.height * 0.4 - 0.5, "and is still readable")
        #expect(box.height > made[3].shape.geometryBounds.height, "so it takes more lines")
    }

    @Test func unchangedEmptyOrMissingTranslationsAreLeftAlone() {
        let lines = TranslationOverlay.lines(from: words)
        #expect(TranslationOverlay.annotations(lines: lines, translations: ["Hello World", "  "], backdrop: nil).isEmpty)
        #expect(TranslationOverlay.annotations(lines: lines, translations: ["Hola mundo"], backdrop: nil).count == 2, "fewer translations than lines")
        #expect(TranslationOverlay.annotations(lines: [], translations: ["x"], backdrop: nil).isEmpty)
    }

    @MainActor @Test func theResultIsAnEditableOneStepChange() throws {
        let doc = EditorDocument(original: CapturedImage(cgImage: backdrop(240), scale: 2), title: "t")
        let lines = TranslationOverlay.lines(from: words)
        let made = TranslationOverlay.annotations(lines: lines, translations: ["Bonjour le monde", "Prix 42"], backdrop: doc.original.cgImage)
        #expect(doc.addAnnotations(made, name: "Translate Text"))
        #expect(doc.annotations.count == 4)
        doc.undo()
        #expect(doc.annotations.isEmpty, "one Undo puts the original back")
    }
}
