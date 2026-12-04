import CoreGraphics
import Foundation
import NaturalLanguage
import Vision

/// The kinds of private detail Auto-redact looks for.
public enum PrivacyCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case email, phone, card, key, face, name

    public var id: String { rawValue }

    /// Plural, as on the filter chips: "Emails".
    public var title: String {
        switch self {
        case .email: "Emails"
        case .phone: "Phone numbers"
        case .card: "Card numbers"
        case .key: "API keys"
        case .face: "Faces"
        case .name: "Names"
        }
    }

    /// Singular tag shown beside each finding.
    public var tag: String {
        switch self {
        case .email: "Email"
        case .phone: "Phone"
        case .card: "Card"
        case .key: "Key"
        case .face: "Face"
        case .name: "Name"
        }
    }

    /// Names are the least certain finding (any capitalised word can look like one), so they start switched off.
    public var onByDefault: Bool { self != .name }
}

/// One private detail found in a picture.
public struct PrivacyFinding: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let category: PrivacyCategory
    /// The text that was found (a short label such as "Face" for a face).
    public let text: String
    /// Where it is, in image pixels from the top-left. Covers every word the match spans, on one line.
    public let rects: [CGRect]

    public init(id: UUID = UUID(), category: PrivacyCategory, text: String, rects: [CGRect]) {
        (self.id, self.category, self.text, self.rects) = (id, category, text, rects)
    }

    public var bounds: CGRect { rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) } }
}

/// Finds private details in a picture, entirely on this Mac: text is read with Vision, matched with patterns (and the system's
/// name recognition), and faces are found with Vision's face detector. Nothing leaves the computer.
public enum PrivacyScanner {
    /// Reads `image` and returns everything found, top to bottom. Slow (a moment): call it off the main thread.
    public static func scan(_ image: CGImage, options: TextReadingOptions = TextReadingOptions(), categories: Set<PrivacyCategory> = Set(PrivacyCategory.allCases)) -> [PrivacyFinding] {
        var findings: [PrivacyFinding] = []
        if categories.contains(where: { $0 != .face }) {
            findings += matches(in: TextDetector.words(in: image, options: options), categories: categories)
        }
        if categories.contains(.face) { findings += faces(in: image) }
        return findings.sorted { a, b in
            abs(a.bounds.minY - b.bounds.minY) > 6 ? a.bounds.minY < b.bounds.minY : a.bounds.minX < b.bounds.minX
        }
    }

    // MARK: Text

    private static let email = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#)
    /// An optional country code, then 7-15 digits with the usual spaces, dots, dashes and brackets between them.
    private static let phone = try! NSRegularExpression(pattern: #"(?<![\w@])(?:\+\d{1,3}[\s.\-]?)?(?:\(\d{1,4}\)[\s.\-]?)?\d{2,4}(?:[\s.\-]\d{2,4}){1,4}(?![\w@])"#)
    private static let card = try! NSRegularExpression(pattern: #"(?<!\d)(?:\d[ \-]?){12,18}\d(?!\d)"#)
    private static let keys: [NSRegularExpression] = [
        #"\b(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{8,}\b"#,
        #"\b[a-z]{2,10}_(?:live|test|prod|secret)_[A-Za-z0-9]{12,}\b"#,            // a provider's own prefix: nw_live_…, acme_test_…
        #"\bwhsec_[A-Za-z0-9]{16,}\b"#,                                              // a webhook signing secret
        #"\bAKIA[0-9A-Z]{16}\b"#,
        #"\bgh[pousr]_[A-Za-z0-9]{20,}\b"#,
        #"\bxox[abprs]-[A-Za-z0-9\-]{10,}\b"#,
        #"\bAIza[0-9A-Za-z_\-]{30,}\b"#,
        #"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\b"#,       // a JSON web token
        #"\b(?:api|secret|token|key)[_\-]?[A-Za-z0-9]{0,8}[=:]\s?[A-Za-z0-9_\-]{16,}\b"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// Whether `digits` pass the Luhn check that every real card number does (so an order number is not mistaken for one).
    static func isCardNumber(_ digits: String) -> Bool {
        let numbers = digits.compactMap { $0.wholeNumberValue }
        guard (13...19).contains(numbers.count), numbers.count == digits.count else { return false }
        var sum = 0
        for (index, digit) in numbers.reversed().enumerated() {
            if index % 2 == 1 { let doubled = digit * 2; sum += doubled > 9 ? doubled - 9 : doubled } else { sum += digit }
        }
        return sum % 10 == 0
    }

    /// Finds the details in the words of a picture. Matching runs line by line, so a phone number read as four words is one finding.
    static func matches(in words: [DetectedWord], categories: Set<PrivacyCategory>) -> [PrivacyFinding] {
        // Group the words into their lines, keeping each word's place in the line's text.
        var lines: [[DetectedWord]] = []
        for word in words {
            if let last = lines.last?.last, abs(last.lineRect.midY - word.lineRect.midY) < max(last.lineRect.height, 4) / 2 {
                lines[lines.count - 1].append(word)
            } else {
                lines.append([word])
            }
        }
        var found: [PrivacyFinding] = []
        var taken: [CGRect] = []                       // what an earlier, more certain kind already claimed
        func claim(_ category: PrivacyCategory, _ text: String, _ rects: [CGRect]) {
            let box = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
            let overlap = taken.contains { let i = $0.intersection(box); return !i.isNull && i.width * i.height > 0.4 * box.width * box.height }
            guard !overlap else { return }
            taken.append(box)
            found.append(PrivacyFinding(category: category, text: text, rects: rects))
        }

        // Most certain first, so a card number is not also reported as a phone number.
        let order: [PrivacyCategory] = [.key, .email, .card, .phone, .name]
        for category in order where categories.contains(category) {
            for line in lines {
                var text = ""
                var spans: [(range: Range<Int>, word: DetectedWord)] = []        // character offsets, in UTF-16 units
                for word in line {
                    if !text.isEmpty { text += " " }
                    let start = text.utf16.count
                    text += word.text
                    spans.append((start..<text.utf16.count, word))
                }
                let nsText = text as NSString
                let whole = NSRange(location: 0, length: nsText.length)

                func covered(_ range: NSRange) -> [CGRect] {
                    spans.filter { $0.range.lowerBound < range.location + range.length && $0.range.upperBound > range.location }.map(\.word.rect)
                }
                func add(_ regexes: [NSRegularExpression], accept: (String) -> Bool = { _ in true }) {
                    for regex in regexes {
                        for match in regex.matches(in: text, range: whole) {
                            let value = nsText.substring(with: match.range)
                            let rects = covered(match.range)
                            if !rects.isEmpty, accept(value) { claim(category, value, rects) }
                        }
                    }
                }
                switch category {
                case .key: add(keys)
                case .email: add([email])
                case .card: add([card]) { isCardNumber($0.filter(\.isNumber)) }
                case .phone: add([phone]) { value in
                    let digits = value.filter(\.isNumber).count
                    return (7...15).contains(digits) && !isCardNumber(value.filter(\.isNumber)) && !looksLikeDate(value)
                }
                case .name:
                    let tagger = NLTagger(tagSchemes: [.nameType])
                    tagger.string = text
                    tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                                         options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
                        guard tag == .personalName else { return true }
                        let value = String(text[range])
                        let ns = NSRange(range, in: text)
                        let rects = covered(ns)
                        if !rects.isEmpty, value.count > 1 { claim(.name, value, rects) }
                        return true
                    }
                case .face: break
                }
            }
        }
        return found
    }

    /// "2026-12-03" and "03.12.2026" are digits with separators too.
    private static func looksLikeDate(_ text: String) -> Bool {
        text.range(of: #"^\d{1,4}[./\-]\d{1,2}[./\-]\d{1,4}$"#, options: .regularExpression) != nil
    }

    // MARK: Faces

    static func faces(in image: CGImage) -> [PrivacyFinding] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard VisionGate.perform({ (try? handler.perform([request])) != nil }), let results = request.results else { return [] }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        return results.map { face in
            let box = CGRect(x: face.boundingBox.minX * width, y: (1 - face.boundingBox.maxY) * height,
                             width: face.boundingBox.width * width, height: face.boundingBox.height * height)
            // The detector's box is tight around the features; widen it so hair and chin are covered too.
            let grown = box.insetBy(dx: -box.width * 0.12, dy: -box.height * 0.18)
                .intersection(CGRect(x: 0, y: 0, width: width, height: height))
            return PrivacyFinding(category: .face, text: "Face", rects: [grown])
        }
    }
}
