import Foundation

/// What a name can be built from besides the date: the app or window being captured, what kind of file it is, and so on.
/// Everything is optional, and a missing value falls back to a neutral word, so a template never produces an empty name.
public struct NamingContext: Sendable {
    public var app: String?
    public var window: String?
    /// `screenshot` or `recording`.
    public var kind: String
    /// The file extension, such as `png`.
    public var format: String
    public var uuid: String?
    /// Produces the text for `{random}`. Replaceable so tests are deterministic.
    public var random: @Sendable () -> String

    public init(app: String? = nil, window: String? = nil, kind: String = "screenshot", format: String = "png",
                uuid: String? = nil, random: @escaping @Sendable () -> String = NamingContext.randomBase36) {
        self.app = app
        self.window = window
        self.kind = kind
        self.format = format
        self.uuid = uuid
        self.random = random
    }

    /// Eight lowercase letters and digits.
    public static let randomBase36: @Sendable () -> String = {
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        var generator = SystemRandomNumberGenerator()
        return String((0..<8).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] })
    }
}

/// Builds file names from a template such as `Screenshot $Y-$M-$D at $h.$m.$s`.
///
/// Classic tokens: `$Y` year, `$M` month, `$D` day, `$h` hour (24h), `$m` minute, `$s` second.
/// A run of `#` is replaced by a sequence number padded to that many digits (`####` -> 0007).
///
/// Named tokens in braces work in the same template: `{yyyy} {MM} {dd} {HH} {mm} {ss} {ms}`, `{date}`, `{time}`, `{timestamp}`,
/// `{unix}`, `{app}`, `{window}`, `{kind}`, `{format}`, `{index}`, `{random}` and `{uuid}`. An unknown `{word}` is left as typed.
public enum FilenameTemplate {
    public static let defaultTemplate = "Screenshot $Y-$M-$D at $h.$m.$s"

    /// Longest name, in UTF-8 bytes, that cloud services and file systems all accept comfortably.
    public static let maxNameBytes = 200

    public static func hasSequence(_ template: String) -> Bool { template.contains("#") || template.contains("{index}") }

    /// A flat file name: `/` and `:` become `-`.
    public static func render(_ template: String, date: Date, sequence: Int = 1, context: NamingContext = NamingContext(),
                              calendar: Calendar = .current) -> String {
        sanitize(expand(template, date: date, sequence: sequence, context: context, calendar: calendar))
    }

    /// A path whose `/` separators are kept, for a folder structure such as `{yyyy}/{MM}/{dd}/{app}-{random}`.
    /// Every part is cleaned on its own, and `.` and `..` are dropped so a template can never climb out of its folder.
    public static func renderPath(_ template: String, date: Date, sequence: Int = 1, context: NamingContext = NamingContext(),
                                  calendar: Calendar = .current) -> String {
        let raw = expand(template, date: date, sequence: sequence, context: context, calendar: calendar)
        let parts = raw.split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { $0 != "." && $0 != ".." && !$0.isEmpty }
            .map { sanitize($0) }
        return parts.isEmpty ? sanitize("") : parts.joined(separator: "/")
    }

    /// The name for a new capture: the template filled in for `date`. If the template has a counter (`####`), it is the first number
    /// whose file does not exist yet (`exists` is asked about each candidate name, without an extension).
    public static func suggestedName(template: String, date: Date = Date(), exists: (String) -> Bool = { _ in false }) -> String {
        let template = template.isEmpty ? defaultTemplate : template
        guard hasSequence(template) else { return render(template, date: date) }
        var number = 1
        while number < 100_000, exists(render(template, date: date, sequence: number)) { number += 1 }
        return render(template, date: date, sequence: number)
    }

    /// File names cannot contain `/`, `:` or `|`, control characters, or end in a dot; and should not be empty or start with a dot.
    /// A name longer than `maxNameBytes` is shortened without splitting a character.
    static func sanitize(_ name: String) -> String {
        var s = name
        for bad in ["/", ":", "|"] { s = s.replacingOccurrences(of: bad, with: "-") }
        s = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .control }))
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix(".") { s.removeFirst() }
        while s.hasSuffix(".") || s.hasSuffix(" ") { s.removeLast() }
        if s.utf8.count > maxNameBytes {
            var cut = ""
            for character in s {
                if cut.utf8.count + String(character).utf8.count > maxNameBytes { break }
                cut.append(character)
            }
            s = cut.trimmingCharacters(in: .whitespaces)
        }
        return s.isEmpty ? "Screenshot" : s
    }

    // MARK: - Expansion

    private static func expand(_ template: String, date: Date, sequence: Int, context: NamingContext, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ v: Int?) -> String { String(format: "%02d", v ?? 0) }
        func four(_ v: Int?) -> String { String(format: "%04d", v ?? 0) }
        let millis = min(999, Int(((date.timeIntervalSince1970 - date.timeIntervalSince1970.rounded(.down)) * 1000).rounded()))

        func named(_ token: String) -> String? {
            switch token {
            case "yyyy": four(c.year)
            case "MM": two(c.month)
            case "dd": two(c.day)
            case "HH": two(c.hour)
            case "mm": two(c.minute)
            case "ss": two(c.second)
            case "ms": String(format: "%03d", millis)
            case "date": "\(four(c.year))-\(two(c.month))-\(two(c.day))"
            case "time": "\(two(c.hour)).\(two(c.minute)).\(two(c.second))"
            case "timestamp": "\(four(c.year))\(two(c.month))\(two(c.day))-\(two(c.hour))\(two(c.minute))\(two(c.second))"
            case "unix": String(Int(date.timeIntervalSince1970))
            case "app": part(context.app) ?? "Screen"
            case "window": part(context.window) ?? part(context.app) ?? "Screen"
            case "kind": context.kind
            case "format": context.format
            case "index": String(sequence)
            case "random": context.random()
            case "uuid": (part(context.uuid) ?? UUID().uuidString).lowercased()
            default: nil
            }
        }

        var out = ""
        var chars = Array(template)[...]
        while let ch = chars.first {
            if ch == "$", chars.count >= 2 {
                let token = chars[chars.startIndex + 1]
                switch token {
                case "Y": out += four(c.year)
                case "M": out += two(c.month)
                case "D": out += two(c.day)
                case "h": out += two(c.hour)
                case "m": out += two(c.minute)
                case "s": out += two(c.second)
                default: out += "$" + String(token)
                }
                chars = chars.dropFirst(2)
            } else if ch == "{", let close = chars.firstIndex(of: "}"),
                      chars[(chars.startIndex + 1)..<close].allSatisfy({ $0.isLetter }) {
                let token = String(chars[(chars.startIndex + 1)..<close])
                out += named(token) ?? "{" + token + "}"
                chars = chars[(close + 1)...]
            } else if ch == "#" {
                let run = chars.prefix { $0 == "#" }.count
                out += String(format: "%0\(run)d", sequence)
                chars = chars.dropFirst(run)
            } else {
                out.append(ch)
                chars = chars.dropFirst()
            }
        }
        return out
    }

    /// A piece of text from outside the template (an app or window title). It can never contain `/`, so it cannot start a new folder.
    private static func part(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s.replacingOccurrences(of: "/", with: "-")
    }
}
