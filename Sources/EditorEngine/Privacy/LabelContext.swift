import CoreGraphics
import Foundation

/// Finds values by the words around them: "Password: hunter2", `DB_PASSWORD=hunter2`, `"token": "…"`, and forms where the label sits
/// above or beside its field ("Your API key", then the key on the next line). Values found this way are held to a looser shape than
/// free text, because the label already says what they are.
enum LabelContext {
    enum Shape { case key, password, username, identity, birth, cvv, expiry, account }

    struct Label {
        let category: PrivacyCategory
        let title: String
        let shape: Shape
        /// Matches the label's words, with a delimiter allowed between them (space, underscore, dash, dot).
        let phrase: String
        let inline: NSRegularExpression
        let alone: NSRegularExpression

        init(_ category: PrivacyCategory, _ title: String, _ shape: Shape, _ phrase: String) {
            (self.category, self.title, self.shape, self.phrase) = (category, title, shape, phrase)
            inline = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])(?:"# + phrase + #")[A-Za-z0-9_\-.]*["']?\s*(?:[:=]|\bis\b)\s*["']?"#, options: [.caseInsensitive])
            alone = try! NSRegularExpression(pattern: #"^\W*(?:[A-Za-z']+\s+){0,3}(?:"# + phrase + #")\W*(?:\([^)]*\))?\W*$"#, options: [.caseInsensitive])
        }
    }

    private static let sep = #"[ _\-.]?"#

    static let labels: [Label] = [
        Label(.key, "API key", .key, "api\(sep)(?:key|token|secret)s?|(?:secret|access|private|signing|encryption|license|auth|app|client|consumer|master|admin)\(sep)(?:key|secret|token)s?|secret|token|bearer|credentials?|webhook\(sep)secret|connection\(sep)string|\\bdsn"),
        Label(.password, "Password", .password, "pass(?:word|code|phrase|wd)s?|pwd|pin\(sep)(?:code|number)|otp|(?:one[ \\-]time|verification|security|2fa|recovery|backup|auth(?:entication)?)\(sep)(?:code|password|pin)"),
        Label(.username, "Username", .username, "user\(sep)(?:name|id)|login\(sep)(?:name|id)|account\(sep)(?:name|id)|screen\(sep)name|nick\(sep)name|handle|usr|uname"),
        Label(.identity, "ID number", .identity, "ssn|social\\s+security(?:\\s+(?:number|no\\.?))?|passport(?:\\s+(?:number|no\\.?))?|national\\s+(?:id|insurance)(?:\\s+number)?|tax\(sep)id|driver'?s?\(sep)licen[cs]e(?:\\s+(?:number|no\\.?))?|id\\s+number|nric|aadhaar"),
        Label(.identity, "Date of birth", .birth, "date\\s+of\\s+birth|birth\(sep)date|dob"),
        Label(.card, "CVV", .cvv, "cvv2?|cvc2?|card\\s+verification(?:\\s+(?:value|code))?"),
        Label(.card, "Expiry", .expiry, "(?:expiry|expiration|exp\\.?)(?:\\s+date)?|valid\\s+(?:thru|until)"),
        Label(.card, "Account number", .account, "card\(sep)(?:number|no\\.?)|iban|(?:bank\\s+)?account\(sep)(?:number|no\\.?)|routing\(sep)number|sort\(sep)code|swift(?:/bic)?|\\bbic"),
    ]

    private static let uiWords: Set<String> = [
        "forgot", "show", "hide", "reset", "change", "required", "optional", "remember", "login", "sign", "submit", "cancel", "next", "back",
        "continue", "create", "save", "copy", "close", "restrict", "key", "generate", "manage", "view", "edit", "delete", "update", "learn",
    ]

    static func detect(_ run: PrivacyRun) {
        // A label with its value after a delimiter, on one row.
        for line in run.lines {
            let whole = NSRange(location: 0, length: line.ns.length)
            for label in labels where run.categories.contains(label.category) {
                for match in label.inline.matches(in: line.text, range: whole) {
                    guard let token = valueToken(in: line, from: match.range.location + match.range.length),
                          accepts(token.text, label.shape, explicit: true) else { continue }
                    run.emit(label.category, in: line, token.range, reason: "Next to '\(label.title)'")
                }
            }
        }
        // A label that stands alone: its field is beside it or under it.
        for (index, line) in run.fields.enumerated() where line.tokens.count <= 7 {
            let whole = NSRange(location: 0, length: line.ns.length)
            for label in labels where run.categories.contains(label.category) && label.alone.firstMatch(in: line.text, range: whole) != nil {
                if let (target, token) = neighbour(of: line, at: index, in: run.fields, label: label), accepts(token.text, label.shape, explicit: false) {
                    run.emit(label.category, in: target, token.range, reason: "Next to '\(label.title)'")
                }
            }
        }
    }

    /// The value written straight after a label's delimiter: up to the next space, quote, comma or semicolon.
    private static func valueToken(in line: PrivacyLine, from start: Int) -> (range: NSRange, text: String)? {
        var begin = start
        while begin < line.ns.length, line.ns.character(at: begin) == 32 { begin += 1 }
        var end = begin
        while end < line.ns.length, !" \"',;".contains(Character(Unicode.Scalar(line.ns.character(at: end)) ?? " ")) { end += 1 }
        guard end > begin else { return nil }
        let range = NSRange(location: begin, length: end - begin)
        return (range, line.ns.substring(with: range))
    }

    /// The field belonging to a label that stands alone: the text just to its right on the same row, else the line just below it.
    private static func neighbour(of line: PrivacyLine, at index: Int, in lines: [PrivacyLine], label: Label) -> (PrivacyLine, (range: NSRange, text: String))? {
        let h = line.height
        func firstValue(_ candidate: PrivacyLine) -> (range: NSRange, text: String)? {
            let tokens = candidate.tokens
            guard !tokens.isEmpty, tokens.count <= 5, !isLabelText(candidate.text) else { return nil }
            return tokens.first { accepts($0.text, label.shape, explicit: false) }
        }
        let others = lines.enumerated().filter { $0.offset != index }.map(\.element)
        let right = others
            .filter { abs($0.rect.midY - line.rect.midY) < h * 0.6 && $0.rect.minX >= line.rect.maxX - h && $0.rect.minX - line.rect.maxX < h * 40 }
            .sorted { $0.rect.minX < $1.rect.minX }
        if let candidate = right.first, let token = firstValue(candidate) { return (candidate, token) }
        let below = others
            .filter { $0.rect.minY - line.rect.maxY > -h * 0.4 && $0.rect.minY - line.rect.maxY < h * 3 && $0.rect.midY > line.rect.midY
                && abs($0.rect.minX - line.rect.minX) < h * 5 }
            .sorted { $0.rect.minY < $1.rect.minY }
        if let candidate = below.first, let token = firstValue(candidate) { return (candidate, token) }
        return nil
    }

    private static func isLabelText(_ text: String) -> Bool {
        labels.contains { $0.alone.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil }
    }

    /// Whether `raw` has the shape of the value a label of this kind asks for.
    static func accepts(_ raw: String, _ shape: Shape, explicit: Bool) -> Bool {
        let token = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`,;()[]{}<>"))
        guard !token.isEmpty, !token.contains("://"), !PrivacyValidators.isPlaceholder(token) else { return false }
        let hasDigit = token.contains(where: \.isNumber)
        let hasUpper = token.contains(where: \.isUppercase), hasLower = token.contains(where: \.isLowercase)
        let hasSymbol = token.contains { !$0.isLetter && !$0.isNumber }
        switch shape {
        case .key:
            return token.count >= 8 && token.range(of: #"^[A-Za-z0-9_\-+/=.~]+$"#, options: .regularExpression) != nil
                && (hasDigit || (hasUpper && hasLower)) && PrivacyValidators.entropy(token) >= 2.5
        case .password:
            if token.range(of: #"^[•●*·∙.]{5,}$"#, options: .regularExpression) != nil { return !explicit }      // a masked field
            guard !uiWords.contains(token.lowercased()), token.count <= 64 else { return false }
            return explicit ? token.count >= 3 : token.count >= 4 && (hasDigit || hasSymbol)
        case .username:
            return (2...40).contains(token.count) && token.range(of: #"^[A-Za-z0-9_.\-@+]+$"#, options: .regularExpression) != nil
                && !uiWords.contains(token.lowercased()) && (explicit || hasDigit || token.contains("_") || token.contains(".") || (hasLower && !hasUpper && token.count >= 3))
        case .identity:
            return token.count >= 5 && hasDigit && token.range(of: #"^[A-Za-z0-9\-/ ]+$"#, options: .regularExpression) != nil
        case .birth:
            return token.range(of: #"^\d{1,4}[./\-]\d{1,2}[./\-]\d{1,4}$"#, options: .regularExpression) != nil
        case .cvv:
            return token.range(of: #"^\d{3,4}$"#, options: .regularExpression) != nil
        case .expiry:
            return token.range(of: #"^\d{1,2}/\d{2,4}$"#, options: .regularExpression) != nil
        case .account:
            return token.filter(\.isNumber).count >= 6 && token.range(of: #"^[A-Za-z0-9\- ]{6,34}$"#, options: .regularExpression) != nil
        }
    }
}
