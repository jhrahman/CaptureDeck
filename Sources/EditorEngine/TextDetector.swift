import CoreGraphics
import Foundation
import Vision

/// A word found in a picture.
public struct DetectedWord: Sendable, Equatable {
    public let text: String
    /// Where the word is, in image pixels with the origin at the top-left.
    public let rect: CGRect
    /// The whole line the word belongs to.
    public let lineRect: CGRect
    /// How sure the reader was, 0...1.
    public let confidence: Float

    public init(text: String, rect: CGRect, lineRect: CGRect, confidence: Float = 1) {
        (self.text, self.rect, self.lineRect, self.confidence) = (text, rect, lineRect, confidence)
    }
}

/// Finds the text in a picture (on the Mac, with Apple's Vision framework: nothing leaves the computer), so it can be hidden
/// with a click instead of by painting over it.
public enum TextDetector {
    /// Very tall pictures (a scrolling capture) are read in slices, because Vision works best on pictures of normal size.
    private static let sliceHeight = 3600
    private static let sliceOverlap = 200

    /// Reads all the words in `image`. Slow (a moment for a screenshot): call it off the main thread.
    public static func words(in image: CGImage, options: TextReadingOptions = TextReadingOptions()) -> [DetectedWord] {
        // A language Apple's reader does not know goes to Tesseract, when it is installed.
        if let language = options.language, let name = TesseractEngine.tesseractName(for: language),
           TesseractEngine.canRead(language), shouldPreferTesseract(language) {
            let extra = TesseractEngine.installedLanguages().contains("eng") ? [name, "eng"] : [name]
            return TesseractEngine.words(in: image, languages: extra)
        }
        let apple = appleWords(in: image, options: options)
        // Automatic: if Apple's reader found little it trusts, try the other scripts too.
        if options.language == nil, looksUnreliable(apple), let fallback = otherScriptWords(in: image), !fallback.isEmpty { return fallback }
        return apple
    }

    /// Urdu is read by Tesseract when it can (exactly); the other languages only when Apple's reader has no model for them.
    private static func shouldPreferTesseract(_ language: String) -> Bool {
        language == TextReadingOptions.urduIdentifier
            || !TextReadingOptions.supportedLanguages().contains { $0.hasPrefix(String(language.prefix { $0 != "-" })) }
    }

    /// Nothing found, or what was found is doubtful (a script it does not know comes out as scattered guesses).
    private static func looksUnreliable(_ words: [DetectedWord]) -> Bool {
        guard !words.isEmpty else { return true }
        return words.reduce(0) { $0 + $1.confidence } / Float(words.count) < 0.45
    }

    /// All the extra scripts at once, accepted only when Tesseract is confident, so ordinary pictures are never "improved" into noise.
    private static func otherScriptWords(in image: CGImage) -> [DetectedWord]? {
        guard TesseractEngine.isInstalled else { return nil }
        let have = TesseractEngine.installedLanguages().subtracting(["eng", "osd"])
        guard !have.isEmpty else { return nil }
        let languages = have.sorted() + (TesseractEngine.installedLanguages().contains("eng") ? ["eng"] : [])
        let words = TesseractEngine.words(in: image, languages: languages)
        guard !words.isEmpty, words.reduce(0, { $0 + $1.confidence }) / Float(words.count) >= 0.55 else { return nil }
        return words
    }

    static func appleWords(in image: CGImage, options: TextReadingOptions) -> [DetectedWord] {
        var found: [DetectedWord] = []
        var top = 0
        while top < image.height {
            let height = min(sliceHeight, image.height - top)
            if let slice = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height)) {
                // A line cut through by the slice's edge reads as nonsense; the overlapping neighbour has it whole.
                let cutAbove = top > 0 ? CGFloat(top) + 3 : -.infinity
                let cutBelow = top + height < image.height ? CGFloat(top + height) - 3 : .infinity
                for word in read(slice, offsetY: CGFloat(top), options: options)
                where word.lineRect.minY > cutAbove && word.lineRect.maxY < cutBelow && !found.contains(where: { duplicate($0, word) }) {
                    found.append(word)
                }
            }
            if top + height >= image.height { break }
            top += height - sliceOverlap
        }
        return found.sorted { lhs, rhs in
            abs(lhs.lineRect.midY - rhs.lineRect.midY) > 4 ? lhs.lineRect.midY < rhs.lineRect.midY : lhs.rect.minX < rhs.rect.minX
        }
    }


    /// Reads one line of a picture again, magnified, for a second opinion on a misread key or number. Returns words in the picture's own pixels.
    public static func reread(_ image: CGImage, rect: CGRect) -> [DetectedWord] {
        let box = rect.insetBy(dx: -6, dy: -4).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
        guard box.width > 4, box.height > 4, let crop = image.cropping(to: box) else { return [] }
        let scale: CGFloat = 3
        let width = Int(box.width * scale), height = Int(box.height * scale)
        guard width < 12_000, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return [] }
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let big = context.makeImage() else { return [] }
        func back(_ r: CGRect) -> CGRect { CGRect(x: r.minX / scale + box.minX, y: r.minY / scale + box.minY, width: r.width / scale, height: r.height / scale) }
        return read(big, offsetY: 0, options: TextReadingOptions(language: "en-US")).map {
            DetectedWord(text: $0.text, rect: back($0.rect), lineRect: back($0.lineRect), confidence: $0.confidence)
        }
    }

    private static func duplicate(_ a: DetectedWord, _ b: DetectedWord) -> Bool {
        guard a.text == b.text else { return false }
        let overlap = a.rect.intersection(b.rect)
        return !overlap.isNull && overlap.width * overlap.height > 0.5 * min(a.rect.width * a.rect.height, b.rect.width * b.rect.height)
    }

    private static func read(_ image: CGImage, offsetY: CGFloat, options: TextReadingOptions) -> [DetectedWord] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = options.correctsSpelling      // off unless asked: screens hold names, codes and numbers
        if let languages = options.recognitionLanguages {
            request.recognitionLanguages = languages
        } else {
            request.automaticallyDetectsLanguage = true
        }
        request.minimumTextHeight = min(max(8 / Float(image.height), 0.001), 0.03)    // small interface text counts
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard VisionGate.perform({ (try? handler.perform([request])) != nil }), let observations = request.results else { return [] }

        let width = CGFloat(image.width), height = CGFloat(image.height)
        func toImage(_ box: CGRect) -> CGRect {                        // Vision: normalised, origin at the bottom-left
            CGRect(x: box.minX * width, y: (1 - box.maxY) * height + offsetY, width: box.width * width, height: box.height * height)
        }

        var words: [DetectedWord] = []
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let line = toImage(observation.boundingBox)
            let string = candidate.string
            let confidence = candidate.confidence
            var index = string.startIndex
            while index < string.endIndex {
                if string[index].isWhitespace { index = string.index(after: index); continue }
                var end = index
                while end < string.endIndex, !string[end].isWhitespace { end = string.index(after: end) }
                let range = index..<end
                if let box = try? candidate.boundingBox(for: range) {
                    words.append(DetectedWord(text: String(string[range]), rect: toImage(box.boundingBox), lineRect: line, confidence: confidence))
                }
                index = end
            }
        }
        return words
    }
}
