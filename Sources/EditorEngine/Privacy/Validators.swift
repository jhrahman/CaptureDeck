import CryptoKit
import Darwin
import Foundation

/// Checks that turn "looks like" into "is": a number that fails its checksum is not reported, which keeps order numbers and versions out.
enum PrivacyValidators {
    // MARK: Numbers

    static func isCardNumber(_ digits: String) -> Bool {
        let numbers = digits.compactMap { $0.wholeNumberValue }
        guard (13...19).contains(numbers.count), numbers.count == digits.count else { return false }
        var sum = 0
        for (index, digit) in numbers.reversed().enumerated() {
            if index % 2 == 1 { let doubled = digit * 2; sum += doubled > 9 ? doubled - 9 : doubled } else { sum += digit }
        }
        return sum % 10 == 0
    }

    private static let ibanLength: [String: Int] = [
        "AL": 28, "AD": 24, "AT": 20, "AZ": 28, "BH": 22, "BE": 16, "BA": 20, "BR": 29, "BG": 22, "CR": 22, "HR": 21, "CY": 28,
        "CZ": 24, "DK": 18, "DO": 28, "EE": 20, "FO": 18, "FI": 18, "FR": 27, "GE": 22, "DE": 22, "GI": 23, "GR": 27, "GL": 18,
        "GT": 28, "HU": 28, "IS": 26, "IE": 22, "IL": 23, "IT": 27, "JO": 30, "KZ": 20, "XK": 20, "KW": 30, "LV": 21, "LB": 28,
        "LI": 21, "LT": 20, "LU": 20, "MT": 31, "MR": 27, "MU": 30, "MD": 24, "MC": 27, "ME": 22, "NL": 18, "MK": 19, "NO": 15,
        "PK": 24, "PS": 29, "PL": 28, "PT": 25, "QA": 29, "RO": 24, "SM": 27, "SA": 24, "RS": 22, "SK": 24, "SI": 19, "ES": 24,
        "SE": 24, "CH": 21, "TN": 24, "TR": 26, "AE": 23, "GB": 22, "VG": 24, "UA": 29,
    ]

    /// An IBAN: the country's length, then the mod-97 check.
    static func isIBAN(_ text: String) -> Bool {
        let iban = text.filter { !$0.isWhitespace }.uppercased()
        guard iban.count >= 15, iban.count <= 34, let length = ibanLength[String(iban.prefix(2))], iban.count == length else { return false }
        var remainder = 0
        for character in iban.dropFirst(4) + iban.prefix(4) {
            guard let value = character.isNumber ? character.wholeNumberValue : (character.asciiValue.map { Int($0) - 55 }) else { return false }
            guard value >= 0, value <= 35 else { return false }
            remainder = (remainder * (value > 9 ? 100 : 10) + value) % 97
        }
        return remainder == 1
    }

    /// A US Social Security number: area, group and serial cannot be all zero, and the area is never 666 or 9xx.
    static func isSSN(_ text: String) -> Bool {
        let parts = text.split(separator: "-")
        guard parts.count == 3, parts[0].count == 3, parts[1].count == 2, parts[2].count == 4,
              let area = Int(parts[0]), let group = Int(parts[1]), let serial = Int(parts[2]) else { return false }
        return area != 0 && area != 666 && area < 900 && group != 0 && serial != 0
    }

    // MARK: Network

    static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for part in parts { guard part.count <= 3, let value = Int(part), value <= 255 else { return false } }
        return true
    }

    /// Loopback and "any" addresses say nothing about anyone.
    static func isBoringIPv4(_ text: String) -> Bool { text.hasPrefix("127.") || text == "0.0.0.0" || text == "255.255.255.255" }

    static func isIPv6(_ text: String) -> Bool {
        guard text.contains("::") || text.filter({ $0 == ":" }).count == 7 else { return false }
        var address = in6_addr()
        return text.withCString { inet_pton(AF_INET6, $0, &address) } == 1 && text != "::" && text != "::1"
    }

    // MARK: Crypto wallets

    /// A legacy Bitcoin address: base58, 25 bytes, the last four being a double-SHA-256 checksum.
    static func isBitcoinAddress(_ text: String) -> Bool {
        let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
        var bytes = [UInt8](repeating: 0, count: 25)
        for character in text {
            guard var carry = alphabet.firstIndex(of: character) else { return false }
            for index in stride(from: 24, through: 0, by: -1) {
                carry += Int(bytes[index]) * 58
                bytes[index] = UInt8(carry & 0xFF)
                carry >>= 8
            }
            if carry != 0 { return false }
        }
        guard bytes[0] == 0x00 || bytes[0] == 0x05 else { return false }
        let first = SHA256.hash(data: bytes[0..<21])
        let second = SHA256.hash(data: Data(first))
        return Array(second.prefix(4)) == Array(bytes[21..<25])
    }

    // MARK: Secrets

    static func entropy(_ text: String) -> Double {
        var counts: [Character: Int] = [:]
        for character in text { counts[character, default: 0] += 1 }
        let total = Double(text.count)
        return counts.values.reduce(0) { $0 - (Double($1) / total) * log2(Double($1) / total) }
    }

    private static func isHex(_ text: String) -> Bool { !text.isEmpty && text.allSatisfy(\.isHexDigit) }

    private static func isUUID(_ text: String) -> Bool {
        text.range(of: #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#, options: .regularExpression) != nil
    }

    /// A long, random-looking token of the kind keys are made of, as opposed to a word, an identifier, a path, a hash or an id.
    /// Strict on purpose: it must be long, mix letters with digits, and be as random as a key.
    static func looksLikeGenericSecret(_ token: String) -> Bool {
        guard (20...160).contains(token.count) else { return false }
        var upper = false, lower = false, digit = 0, slashes = 0, plusOrEquals = false
        var run = 0, longestLetters = 0
        for scalar in token.unicodeScalars {
            switch scalar.value {
            case 65...90: upper = true; run += 1
            case 97...122: lower = true; run += 1
            case 48...57: digit += 1; run = 0
            case 95, 45: run = 0
            case 43, 61: plusOrEquals = true; run = 0
            case 47: slashes += 1; run = 0
            default: return false
            }
            longestLetters = max(longestLetters, run)
        }
        guard digit > 0, upper || lower else { return false }
        if slashes > 0 && !plusOrEquals { return false }                    // a path
        if isUUID(token) { return false }
        if isHex(token) && [32, 40, 56, 64, 96, 128].contains(token.count) { return false }       // a hash
        if longestLetters >= 12 && digit <= 2 { return false }               // an identifier or a file name
        let bits = entropy(token)
        if isHex(token) { return bits >= 3.0 }
        if upper && lower { return bits >= 3.5 }
        return token.count >= 24 && bits >= 3.8
    }

    /// Text that stands for a value rather than being one: "YOUR_API_KEY", "<token>", "xxxxxxxx", "example".
    static func isPlaceholder(_ token: String) -> Bool {
        let value = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`<>[]{}()"))
        if value.isEmpty { return true }
        if value.hasPrefix("$") || value.hasPrefix("%") || value.contains("{{") || value.hasPrefix("<") { return true }
        if value.range(of: #"^[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+$"#, options: .regularExpression) != nil { return true }       // API_KEY, YOUR_TOKEN
        if Set(value.lowercased()).count <= 2 && value.count >= 4 { return true }                                          // xxxxxxxx, ........
        let lower = value.lowercased()
        return ["your", "example", "placeholder", "changeme", "password", "username", "enter", "optional", "required", "none", "null", "undefined", "token", "secret"]
            .contains { lower == $0 || lower.hasPrefix($0 + "_") || lower.hasPrefix($0 + "-") } || lower.hasSuffix("_here")
    }
}
