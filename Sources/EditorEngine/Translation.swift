import CoreGraphics
import CoreModels
import Foundation
import NaturalLanguage

/// A language the translation menus offer. `code` is a BCP 47 identifier ("fr", "zh-Hans").
public struct TranslationLanguage: Identifiable, Hashable, Sendable {
    public let code: String
    public var id: String { code }
    /// The name in the user's own language ("French" or "Français").
    public var name: String { Locale.current.localizedString(forIdentifier: code) ?? code }

    public init(_ code: String) { self.code = code }

    /// The languages the Apple translator handles, plus a few more it has added. The menu shows only those this Mac supports.
    public static let curated: [TranslationLanguage] = [
        "ar", "zh-Hans", "zh-Hant", "cs", "da", "nl", "en", "fi", "fr", "de", "el", "he", "hi", "hu", "id", "it", "ja", "ko", "nb",
        "pl", "pt", "ro", "ru", "es", "sv", "th", "tr", "uk", "vi",
    ].map(TranslationLanguage.init)

    /// The base language of a code: "zh-Hans" → "zh", "pt-BR" → "pt".
    public var primary: String { String(code.prefix { $0 != "-" }) }

    /// The curated language closest to the language the Mac is set to (English when there is none).
    public static func forSystem(preferred: [String] = Locale.preferredLanguages) -> TranslationLanguage {
        for identifier in preferred {
            let language = Locale(identifier: identifier).language
            let primary = language.languageCode?.identifier ?? ""
            if primary == "zh" {
                let hant = language.script?.identifier == "Hant" || ["TW", "HK", "MO"].contains(language.region?.identifier ?? "")
                return TranslationLanguage(hant ? "zh-Hant" : "zh-Hans")
            }
            if primary == "no" { return TranslationLanguage("nb") }
            if let match = curated.first(where: { $0.code == primary }) { return match }
        }
        return TranslationLanguage("en")
    }

    /// Whether two codes are the same language for the purpose of "already in that language".
    public static func sameLanguage(_ a: String, _ b: String) -> Bool {
        let x = TranslationLanguage(a), y = TranslationLanguage(b)
        if x.primary == "zh" || y.primary == "zh" { return a == b || (x.primary == y.primary && (a == "zh" || b == "zh")) }
        return x.primary == y.primary
    }
}

/// Works out which language a text is written in (on the Mac, with Apple's language recognizer).
public enum LanguageGuess {
    /// The language code, or nil when the text is too short or too mixed to tell.
    public static func detect(_ text: String, minimumConfidence: Double = 0.55) -> String? {
        let sample = String(text.prefix(2000))
        guard sample.contains(where: \.isLetter) else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= minimumConfidence else { return nil }
        let code = best.key.rawValue
        return code == "no" ? "nb" : code
    }
}

/// A text cut into pieces for translation, and put back together afterwards with its blank lines and untranslatable lines intact.
public struct TranslationSegments: Equatable, Sendable {
    enum Piece: Equatable, Sendable { case text(String), keep(String) }
    private let pieces: [Piece]

    /// Paragraphs (separated by blank lines) with letters in them. Everything else is kept exactly as it was.
    public static func split(_ text: String) -> TranslationSegments {
        var pieces: [Piece] = []
        var paragraph: [String] = []
        func flush() {
            guard !paragraph.isEmpty else { return }
            let joined = paragraph.joined(separator: "\n")
            pieces.append(joined.contains(where: \.isLetter) ? .text(joined) : .keep(joined))
            paragraph = []
        }
        for line in text.components(separatedBy: "\n") {
            if line.allSatisfy(\.isWhitespace) { flush(); pieces.append(.keep(line)) } else { paragraph.append(line) }
        }
        flush()
        return TranslationSegments(pieces: pieces)
    }

    private init(pieces: [Piece]) { self.pieces = pieces }

    /// What has to be translated, in order.
    public var texts: [String] { pieces.compactMap { if case .text(let t) = $0 { t } else { nil } } }

    /// The whole text again, with `translations` in place of `texts`. A missing translation leaves that piece as it was.
    public func joined(with translations: [String]) -> String {
        var next = translations.makeIterator()
        return pieces.map { piece -> String in
            switch piece {
            case .keep(let kept): return kept
            case .text(let original): return next.next() ?? original
            }
        }.joined(separator: "\n")
    }
}

/// Replaces the text in a picture with its translation: each line of text is erased (filled with the background around it) and the
/// translated line is written in its place. Everything is a normal annotation, so one Undo puts the original back.
public enum TranslationOverlay {
    /// One line of text found in the picture.
    public struct Line: Equatable, Sendable {
        public let text: String
        public let rect: CGRect
    }

    /// The lines of `words`, in the order they were found, each with its words read left to right.
    public static func lines(from words: [DetectedWord]) -> [Line] {
        var grouped: [(rect: CGRect, words: [DetectedWord])] = []
        for word in words {
            if let index = grouped.lastIndex(where: { $0.rect == word.lineRect }) { grouped[index].words.append(word) }
            else { grouped.append((word.lineRect, [word])) }
        }
        return grouped.compactMap { group in
            let text = group.words.sorted { $0.rect.minX < $1.rect.minX }.map(\.text).joined(separator: " ")
            return text.contains(where: \.isLetter) ? Line(text: text, rect: group.rect) : nil       // numbers and symbols need no translating
        }
    }

    /// The annotations that do it. `backdrop` (the picture) is used to choose a readable text color.
    public static func annotations(lines: [Line], translations: [String], backdrop: CGImage?, fontName: String = AnnotationStyle.defaultFontName) -> [Annotation] {
        var result: [Annotation] = []
        for (line, translated) in zip(lines, translations) {
            let text = translated.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text != line.text else { continue }
            let area = line.rect.insetBy(dx: -3, dy: -2)
            result.append(Annotation(shape: SmartEraseShape(rect: area), style: .default))

            var style = AnnotationStyle(strokeColor: textColor(over: area, in: backdrop), fontName: fontName)
            // Shrunk to fit the line, but never below half its height: a text that is still too long is wrapped onto more lines.
            let layoutWidth = max(area.width * 1.25, 20)
            style.fontSize = fittedFontSize(for: text, in: area, style: style)
            let size = TextRenderer.suggestedSize(of: text, style: style, width: layoutWidth)
            let box = CGRect(x: area.minX - TextRenderer.padding, y: area.midY - (size.height + 2 * TextRenderer.padding) / 2,
                             width: layoutWidth + 2 * TextRenderer.padding, height: size.height + 2 * TextRenderer.padding)
            result.append(Annotation(shape: TextShape(rect: box, text: text), style: style))
        }
        return result
    }

    /// The largest size at which `text` fits on one line of the box's height and does not run far past its width, but not
    /// smaller than half that height (and never below 8).
    static func fittedFontSize(for text: String, in area: CGRect, style: AnnotationStyle) -> Double {
        var size = max(8, min(Double(area.height) * 0.78, 96))
        let floor = max(8, Double(area.height) * 0.4)
        var probe = style
        while size > floor {
            probe.fontSize = size
            let measured = TextRenderer.suggestedSize(of: text, style: probe, width: 10_000)
            if measured.width <= area.width * 1.25 && measured.height <= area.height * 1.15 { break }
            size -= 1
        }
        return size
    }

    /// Dark text on a light spot, white on a dark one, judged from what the erased spot will look like.
    static func textColor(over area: CGRect, in backdrop: CGImage?) -> RGBAColor {
        guard let backdrop, let filled = SmartFill.fill(backdrop, rect: area) else { return RGBAColor(red: 0.1, green: 0.1, blue: 0.1) }
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return RGBAColor(red: 0.1, green: 0.1, blue: 0.1) }
        context.interpolationQuality = .medium
        context.draw(filled, in: CGRect(x: 0, y: 0, width: 1, height: 1))          // squeezing it to one pixel averages it
        let luminance = (0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])) / 255
        return luminance > 0.5 ? RGBAColor(red: 0.1, green: 0.1, blue: 0.1) : RGBAColor(red: 1, green: 1, blue: 1)
    }
}
