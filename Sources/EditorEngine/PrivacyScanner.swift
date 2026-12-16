import CoreGraphics
import Foundation
import NaturalLanguage
import Vision

/// The kinds of private detail Auto-redact looks for.
public enum PrivacyCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case email, phone, card, key, password, username, network, identity, address, face, name

    public var id: String { rawValue }

    /// Plural, as on the filter chips: "Emails".
    public var title: String {
        switch self {
        case .email: "Emails"
        case .phone: "Phone numbers"
        case .card: "Cards & bank"
        case .key: "Keys & secrets"
        case .password: "Passwords"
        case .username: "Usernames"
        case .network: "IP & MAC"
        case .identity: "ID numbers"
        case .address: "Addresses"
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
        case .password: "Password"
        case .username: "Username"
        case .network: "Network"
        case .identity: "ID"
        case .address: "Address"
        case .face: "Face"
        case .name: "Name"
        }
    }

    /// Names and street addresses are the least certain findings (any capitalised words can look like one), so they start switched off.
    public var onByDefault: Bool { self != .name && self != .address }
}

/// One private detail found in a picture.
public struct PrivacyFinding: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let category: PrivacyCategory
    /// The text that was found (a short label such as "Face" for a face).
    public let text: String
    /// Where it is, in image pixels from the top-left. Covers every word the match spans, on one line.
    public let rects: [CGRect]
    /// Why it was flagged: "Google API key", "Next to 'Password'". Nil for plain patterns.
    public let reason: String?

    public init(id: UUID = UUID(), category: PrivacyCategory, text: String, rects: [CGRect], reason: String? = nil) {
        (self.id, self.category, self.text, self.rects, self.reason) = (id, category, text, rects, reason)
    }

    public var bounds: CGRect { rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) } }
}

/// One line of text read from a picture (one reading of the text reader), with everything the detectors need: the words, the line
/// folded to plain ASCII for matching, and the way back from a match to words and rectangles.
struct PrivacyLine {
    struct Span {
        let range: Range<Int>            // in the folded text, UTF-16 units
        let original: String
        let word: DetectedWord
        let map: [Int]
    }

    let spans: [Span]
    let text: String
    let ns: NSString
    let originalText: String
    let rect: CGRect
    var height: CGFloat { max(rect.height, 4) }

    init(words: [DetectedWord]) {
        let ordered = words.sorted { $0.rect.minX < $1.rect.minX }
        var text = "", original = ""
        var spans: [Span] = []
        for word in ordered {
            if !text.isEmpty { text += " "; original += " " }
            let folded = OCRNormalizer.fold(word.text)
            let start = text.utf16.count
            text += folded.text
            original += word.text
            spans.append(Span(range: start..<text.utf16.count, original: word.text, word: word, map: folded.map))
        }
        self.spans = spans
        self.text = text
        self.ns = text as NSString
        self.originalText = original
        self.rect = ordered.dropFirst().reduce(ordered.first?.rect ?? .zero) { $0.union($1.rect) }
    }

    func covering(_ range: NSRange) -> [Span] {
        spans.filter { $0.range.lowerBound < range.location + range.length && $0.range.upperBound > range.location }
    }

    /// The matched text as it was read (before folding), for showing to the user.
    func originalText(for range: NSRange) -> String {
        covering(range).map { span in
            let from = max(range.location, span.range.lowerBound) - span.range.lowerBound
            let to = min(range.location + range.length, span.range.upperBound) - span.range.lowerBound
            let source = span.original as NSString
            let start = span.map[from], end = span.map[min(to, span.map.count - 1)]
            return source.substring(with: NSRange(location: start, length: max(0, end - start)))
        }.joined(separator: " ")
    }

    /// The words, split on spaces, with their places in the folded text.
    var tokens: [(range: NSRange, text: String)] {
        var found: [(NSRange, String)] = []
        var start: Int?
        for index in 0...ns.length {
            let space = index == ns.length || ns.character(at: index) == 32
            if space, let begin = start { found.append((NSRange(location: begin, length: index - begin), ns.substring(with: NSRange(location: begin, length: index - begin)))); start = nil }
            else if !space, start == nil { start = index }
        }
        return found
    }
}

/// What a scan has found so far, and what is already claimed, so a card number is not also reported as a phone number.
final class PrivacyRun {
    /// Rows of text, for patterns: the pieces the reader found on one row, joined, so a number it split in two is whole again.
    let lines: [PrivacyLine]
    /// What the reader found, one line each, for labels and the fields beside or under them.
    let fields: [PrivacyLine]
    let categories: Set<PrivacyCategory>
    private(set) var found: [PrivacyFinding] = []
    private var taken: [CGRect] = []

    init(lines: [PrivacyLine], fields: [PrivacyLine], categories: Set<PrivacyCategory>) { (self.lines, self.fields, self.categories) = (lines, fields, categories) }

    func isClaimed(_ rect: CGRect) -> Bool {
        taken.contains { let i = $0.intersection(rect); return !i.isNull && i.width * i.height > 0.4 * rect.width * rect.height }
    }

    @discardableResult
    func emit(_ category: PrivacyCategory, in line: PrivacyLine, _ range: NSRange, reason: String?) -> Bool {
        guard categories.contains(category), range.length > 0 else { return false }
        let spans = line.covering(range)
        guard !spans.isEmpty else { return false }
        return emit(category, text: line.originalText(for: range), rects: spans.map(\.word.rect), reason: reason)
    }

    @discardableResult
    func emit(_ category: PrivacyCategory, text: String, rects: [CGRect], reason: String?) -> Bool {
        guard categories.contains(category), let first = rects.first else { return false }
        let box = rects.dropFirst().reduce(first) { $0.union($1) }
        guard !isClaimed(box) else { return false }
        taken.append(box)
        found.append(PrivacyFinding(category: category, text: text, rects: rects, reason: reason))
        return true
    }
}

/// Finds private details in a picture, entirely on this Mac: text is read with Vision, folded to plain letters, matched with patterns,
/// labels and checksums (and the system's name recognition), and faces are found with Vision's face detector. Nothing leaves the computer.
public enum PrivacyScanner {
    /// Reads `image` and returns everything found, top to bottom. Slow (a moment): call it off the main thread.
    public static func scan(_ image: CGImage, options: TextReadingOptions = TextReadingOptions(), categories: Set<PrivacyCategory> = Set(PrivacyCategory.allCases)) -> [PrivacyFinding] {
        var findings: [PrivacyFinding] = []
        if categories.contains(where: { $0 != .face }) {
            let words = TextDetector.words(in: image, options: options)
            var text = matches(in: words, categories: categories)
            text += rereadFindings(image, words: words, existing: text, categories: categories)
            findings += text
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
    private static let iban = try! NSRegularExpression(pattern: #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,3})?\b"#)
    private static let ssn = try! NSRegularExpression(pattern: #"(?<![\d\-])\d{3}-\d{2}-\d{4}(?![\d\-])"#)
    private static let ipv4 = try! NSRegularExpression(pattern: #"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?!\d|\.\d)"#)
    private static let ipv6 = try! NSRegularExpression(pattern: #"(?<![\w:])(?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}(?![\w:])"#)
    private static let mac = try! NSRegularExpression(pattern: #"\b(?:[0-9A-Fa-f]{2}[:\-]){5}[0-9A-Fa-f]{2}\b"#)
    private static let ethereum = try! NSRegularExpression(pattern: #"\b0x[a-fA-F0-9]{40}\b"#)
    private static let bitcoin = try! NSRegularExpression(pattern: #"\b(?:bc1[a-z0-9]{25,62}|[13][a-km-zA-HJ-NP-Z1-9]{25,34})\b"#)
    private static let handle = try! NSRegularExpression(pattern: #"(?<![\w.@/])@[A-Za-z0-9_]{3,30}\b"#)
    private static let shellPrompt = try! NSRegularExpression(pattern: #"\b[a-z_][a-z0-9_\-.]{1,31}@[A-Za-z0-9][A-Za-z0-9\-]*(?=[\s:~%$#>]|$)"#)
    private static let homeFolder = try! NSRegularExpression(pattern: #"(?:/Users/|/home/|[A-Za-z]:\\Users\\)([A-Za-z0-9._\-]+)"#)
    private static let phoneDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
    private static let addressDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue)

    /// Code words that start with "@" but are not people.
    private static let notHandles: Set<String> = [
        "media", "import", "font", "keyframes", "charset", "supports", "page", "published", "state", "objc", "available", "main", "escaping",
        "property", "interface", "implementation", "end", "param", "return", "override", "ibaction", "iboutlet", "mainactor", "environment",
        "observedobject", "stateobject", "binding", "inline", "testable", "test", "see", "author", "since", "deprecated", "throws", "example",
        "version", "class", "mixin", "include", "apply", "tailwind", "layer", "ngmodule", "component", "injectable", "input", "output",
        "override", "autoclosure", "sendable", "unknown", "default", "synthesize", "dynamic", "required", "optional", "nonobjc", "usableFromInline",
    ]

    /// Whether `digits` pass the Luhn check that every real card number does (so an order number is not mistaken for one).
    static func isCardNumber(_ digits: String) -> Bool { PrivacyValidators.isCardNumber(digits) }

    /// One line per reading of the text reader.
    static func fields(from words: [DetectedWord]) -> [PrivacyLine] {
        var order: [String] = []
        var groups: [String: [DetectedWord]] = [:]
        for word in words {
            let r = word.lineRect
            let key = "\(r.minX),\(r.minY),\(r.width),\(r.height)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(word)
        }
        return order.map { PrivacyLine(words: groups[$0]!) }
            .sorted { $0.rect.minY == $1.rect.minY ? $0.rect.minX < $1.rect.minX : $0.rect.minY < $1.rect.minY }
    }

    /// Words level with each other make one row (the reader may split a row in two); a wide gap starts a new line, as between columns.
    static func lines(from words: [DetectedWord]) -> [PrivacyLine] {
        var rows: [[DetectedWord]] = []
        for word in words.sorted(by: { $0.rect.midY < $1.rect.midY }) {
            if let anchor = rows.last?.first, abs(anchor.rect.midY - word.rect.midY) < max(anchor.rect.height, 4) / 2 {
                rows[rows.count - 1].append(word)
            } else {
                rows.append([word])
            }
        }
        var lines: [PrivacyLine] = []
        for row in rows {
            var piece: [DetectedWord] = []
            for word in row.sorted(by: { $0.rect.minX < $1.rect.minX }) {
                if let last = piece.last, word.rect.minX - last.rect.maxX > max(word.rect.height, 4) * 3, last.lineRect != word.lineRect {
                    lines.append(PrivacyLine(words: piece)); piece = []
                }
                piece.append(word)
            }
            if !piece.isEmpty { lines.append(PrivacyLine(words: piece)) }
        }
        return lines.sorted { $0.rect.minY == $1.rect.minY ? $0.rect.minX < $1.rect.minX : $0.rect.minY < $1.rect.minY }
    }

    /// Finds the details in the words of a picture. Matching runs line by line, so a phone number read as four words is one finding.
    static func matches(in words: [DetectedWord], categories: Set<PrivacyCategory>) -> [PrivacyFinding] {
        let run = PrivacyRun(lines: lines(from: words), fields: fields(from: words), categories: categories)
        // Most certain first, so a card number is not also reported as a phone number.
        providerKeys(run)
        privateKeyBlocks(run)
        pattern(run, .email, email, reason: nil)
        cards(run)
        banking(run)
        pattern(run, .identity, ssn, reason: "US Social Security number") { PrivacyValidators.isSSN($0) }
        LabelContext.detect(run)
        network(run)
        phones(run)
        usernames(run)
        genericSecrets(run)
        names(run)
        addresses(run)
        return run.found
    }

    private static func pattern(_ run: PrivacyRun, _ category: PrivacyCategory, _ regex: NSRegularExpression, reason: String?,
                                accept: (String) -> Bool = { _ in true }) {
        guard run.categories.contains(category) else { return }
        for line in run.lines {
            for match in regex.matches(in: line.text, range: NSRange(location: 0, length: line.ns.length)) where accept(line.ns.substring(with: match.range)) {
                run.emit(category, in: line, match.range, reason: reason)
            }
        }
    }

    private static func providerKeys(_ run: PrivacyRun) {
        guard run.categories.contains(.key) else { return }
        for line in run.lines {
            let lower = line.text.lowercased()
            let whole = NSRange(location: 0, length: line.ns.length)
            for rule in SecretRule.all where rule.hints.isEmpty || rule.hints.contains(where: lower.contains) {
                for match in rule.regex.matches(in: line.text, range: whole) { run.emit(.key, in: line, match.range, reason: rule.name) }
            }
        }
    }

    /// A private key block runs over many lines: cover it from its header to its footer.
    private static func privateKeyBlocks(_ run: PrivacyRun) {
        guard run.categories.contains(.key) else { return }
        let header = try! NSRegularExpression(pattern: #"-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----"#)
        for (index, line) in run.lines.enumerated()
        where header.firstMatch(in: line.text, range: NSRange(location: 0, length: line.ns.length)) != nil {
            var rects = line.spans.map(\.word.rect)
            for next in run.lines[(index + 1)...].prefix(80) {
                if abs(next.rect.minX - line.rect.minX) > next.height * 6 && !next.text.hasPrefix("-----") { continue }
                rects += next.spans.map(\.word.rect)
                if next.text.contains("-----END") { break }
                if next.text.count < 24 && !next.text.hasPrefix("-----") && rects.count > 8 { break }
            }
            run.emit(.key, text: "Private key", rects: rects, reason: "Private key block")
        }
    }

    private static func cards(_ run: PrivacyRun) {
        pattern(run, .card, card, reason: "Card number") { isCardNumber($0.filter(\.isNumber)) }
    }

    private static func banking(_ run: PrivacyRun) {
        pattern(run, .card, iban, reason: "IBAN") { PrivacyValidators.isIBAN($0) }
        pattern(run, .card, ethereum, reason: "Crypto wallet address")
        pattern(run, .card, bitcoin, reason: "Crypto wallet address") { $0.hasPrefix("bc1") || PrivacyValidators.isBitcoinAddress($0) }
    }

    private static func network(_ run: PrivacyRun) {
        pattern(run, .network, mac, reason: "MAC address")
        pattern(run, .network, ipv4, reason: "IP address") { PrivacyValidators.isIPv4($0) && !PrivacyValidators.isBoringIPv4($0) }
        pattern(run, .network, ipv6, reason: "IP address") { PrivacyValidators.isIPv6($0) }
    }

    private static func phones(_ run: PrivacyRun) {
        guard run.categories.contains(.phone) else { return }
        func plausible(_ value: String) -> Bool {
            let digits = value.filter(\.isNumber)
            return (7...15).contains(digits.count) && !isCardNumber(digits) && !looksLikeDate(value)
        }
        pattern(run, .phone, phone, reason: nil, accept: plausible)
        // The system's own phone finder knows more international formats; only numbers written with separators count.
        guard let detector = phoneDetector else { return }
        for line in run.lines {
            for match in detector.matches(in: line.text, range: NSRange(location: 0, length: line.ns.length)) {
                let value = line.ns.substring(with: match.range)
                if value.contains(where: { " ()+-.".contains($0) }), plausible(value) { run.emit(.phone, in: line, match.range, reason: nil) }
            }
        }
    }

    private static func usernames(_ run: PrivacyRun) {
        guard run.categories.contains(.username) else { return }
        for line in run.lines {
            let whole = NSRange(location: 0, length: line.ns.length)
            for match in shellPrompt.matches(in: line.text, range: whole) { run.emit(.username, in: line, match.range, reason: "Name in a shell prompt or address") }
            for match in homeFolder.matches(in: line.text, range: whole) {
                let user = line.ns.substring(with: match.range(at: 1))
                if !["shared", "guest", "public", "default", "user"].contains(user.lowercased()) { run.emit(.username, in: line, match.range, reason: "Name in a folder path") }
            }
            for match in handle.matches(in: line.text, range: whole) {
                let name = line.ns.substring(with: match.range).dropFirst().lowercased()
                if !notHandles.contains(String(name)) { run.emit(.username, in: line, match.range, reason: "@handle") }
            }
        }
    }

    /// Long random-looking tokens that no rule knows: keys from providers we have never heard of.
    private static func genericSecrets(_ run: PrivacyRun) {
        guard run.categories.contains(.key) else { return }
        let edge = CharacterSet(charactersIn: "\"'`()[]{}<>,;:.")
        for line in run.lines {
            for (range, text) in line.tokens where text.count >= 20 {
                let token = text.trimmingCharacters(in: edge)
                guard PrivacyValidators.looksLikeGenericSecret(token) else { continue }
                let inner = (text as NSString).range(of: token)
                run.emit(.key, in: line, NSRange(location: range.location + max(inner.location, 0), length: token.count), reason: "Random-looking secret")
            }
        }
    }

    private static let notNames: Set<String> = [
        "close", "cancel", "restrict", "key", "save", "open", "copy", "paste", "delete", "edit", "done", "next", "back", "help", "settings", "search",
        "sign", "log", "login", "logout", "create", "created", "api", "ok", "yes", "no", "share", "export", "import", "new", "view", "file", "window",
        "terms", "privacy", "policy", "account", "profile", "home", "menu", "send", "reply", "forward", "inbox", "sent", "drafts", "trash", "junk",
    ]

    private static func names(_ run: PrivacyRun) {
        guard run.categories.contains(.name) else { return }
        let tagger = NLTagger(tagSchemes: [.nameType])
        for line in run.lines {
            // Names are read from the text as it was written: folding would spoil them.
            let text = line.originalText
            tagger.string = text
            tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                                 options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
                guard tag == .personalName else { return true }
                let value = String(text[range])
                let parts = value.split(separator: " ")
                // A real name is two or more capitalised words, none of them a button label or shouted in capitals.
                guard parts.count >= 2, parts.allSatisfy({ $0.first?.isUppercase == true && $0.contains(where: \.isLowercase) }),
                      !parts.contains(where: { notNames.contains($0.lowercased()) }) else { return true }
                let ns = NSRange(range, in: text)
                let rects = line.spans.filter { span in
                    // The folded text and the original differ in length when letters were folded, so find words by their text.
                    parts.contains { span.original.contains($0) }
                }.map(\.word.rect)
                if !rects.isEmpty, value.count > 1 { run.emit(.name, text: value, rects: rects, reason: nil); _ = ns }
                return true
            }
        }
    }

    private static func addresses(_ run: PrivacyRun) {
        guard run.categories.contains(.address), let detector = addressDetector else { return }
        for line in run.lines {
            for match in detector.matches(in: line.text, range: NSRange(location: 0, length: line.ns.length)) where match.range.length >= 12 {
                run.emit(.address, in: line, match.range, reason: nil)
            }
        }
    }

    /// "2026-12-03" and "03.12.2026" are digits with separators too.
    static func looksLikeDate(_ text: String) -> Bool {
        text.range(of: #"^\d{1,4}[./\-]\d{1,2}[./\-]\d{1,4}$"#, options: .regularExpression) != nil
    }

    // MARK: Second look

    /// A long key-like token that nothing claimed may have been misread; read those lines again, magnified, and keep what the second
    /// reading finds that the first missed. Bounded: only suspicious lines, and no more than a dozen.
    private static func rereadFindings(_ image: CGImage, words: [DetectedWord], existing: [PrivacyFinding], categories: Set<PrivacyCategory>) -> [PrivacyFinding] {
        guard categories.contains(.key) || categories.contains(.card) || categories.contains(.password) else { return [] }
        let claimed = existing.map(\.bounds)
        var targets: [CGRect] = []
        for word in words where word.text.count >= 16 && !targets.contains(word.lineRect) {
            let folded = OCRNormalizer.fold(word.text).text
            guard folded.contains(where: \.isNumber), folded.contains(where: \.isLetter),
                  !claimed.contains(where: { $0.intersects(word.rect) }) else { continue }
            targets.append(word.lineRect)
            if targets.count >= 12 { break }
        }
        guard !targets.isEmpty else { return [] }
        var replaced = words
        for target in targets {
            let fresh = TextDetector.reread(image, rect: target)
            guard !fresh.isEmpty else { continue }
            replaced.removeAll { $0.lineRect == target }
            replaced += fresh.map { DetectedWord(text: $0.text, rect: $0.rect, lineRect: target, confidence: $0.confidence) }
        }
        return matches(in: replaced, categories: categories).filter { finding in
            !claimed.contains { let i = $0.intersection(finding.bounds); return !i.isNull && i.width * i.height > 0.4 * finding.bounds.width * finding.bounds.height }
        }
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
