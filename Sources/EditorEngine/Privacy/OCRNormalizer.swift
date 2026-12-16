import Foundation

/// Reading text from a picture is never perfect: a `q` comes back as `ą`, an `o` as a Cyrillic `о`, a quote turns curly. Secrets are
/// matched on text folded back to plain ASCII, so one wrong letter does not hide a key. The map lets a match be traced back to the
/// text as it was read.
enum OCRNormalizer {
    struct Folded {
        let text: String
        /// For each UTF-16 unit of `text`: where it came from in the original (in UTF-16 units). One extra entry at the end holds the original's length.
        let map: [Int]
    }

    static func fold(_ original: String) -> Folded {
        var out = String.UnicodeScalarView()
        var map: [Int] = []
        var offset = 0
        for scalar in original.unicodeScalars {
            let width = scalar.utf16.count
            if scalar.value < 0x80 {
                out.append(scalar); map.append(offset)
            } else {
                for folded in foldScalar(scalar) {
                    out.append(folded)
                    for _ in 0..<folded.utf16.count { map.append(offset) }
                }
            }
            offset += width
        }
        map.append(offset)
        return Folded(text: String(out), map: map)
    }

    private static func foldScalar(_ scalar: Unicode.Scalar) -> [Unicode.Scalar] {
        let value = scalar.value
        switch value {
        case 0x200B...0x200F, 0x2060, 0xFEFF, 0x00AD: return []                       // zero-width and soft hyphens
        case 0xFF01...0xFF5E: return Unicode.Scalar(value - 0xFEE0).map { [$0] } ?? [scalar]    // full-width forms
        case 0x2018, 0x2019, 0x201B, 0x02BC: return ["'"]
        case 0x201C, 0x201D: return ["\""]
        case 0x2010...0x2015, 0x2212: return ["-"]
        case 0x00A0, 0x2000...0x200A, 0x202F, 0x3000: return [" "]
        default: break
        }
        if let plain = lookalikes[scalar] { return plain.unicodeScalars.map { $0 } }
        if scalar.properties.generalCategory == .nonspacingMark { return [] }
        // "ą" is "a" plus an ogonek: keep the letter.
        let parts = String(scalar).decomposedStringWithCanonicalMapping.unicodeScalars
        if let first = parts.first, first.value < 0x80, parts.dropFirst().allSatisfy({ $0.properties.generalCategory == .nonspacingMark }) {
            return [first]
        }
        return [scalar]
    }

    /// Letters from other scripts that look like a Latin one, and Latin letters that do not decompose.
    private static let lookalikes: [Unicode.Scalar: String] = {
        let pairs = "АA ВB ЕE КK МM НH ОO РP СC ТT ХX ІI ЈJ ЅS аa еe оo рp сc хx уy іi јj ѕs һh " +
            "ΑA ΒB ΕE ΖZ ΗH ΙI ΚK ΜM ΝN ΟO ΡP ΤT ΥY ΧX οo νv " +
            "łl ŁL øo ØO đd ĐD ıi ðd ×x"
        var table: [Unicode.Scalar: String] = [:]
        for pair in pairs.split(separator: " ") {
            let scalars = Array(pair.unicodeScalars)
            if scalars.count == 2 { table[scalars[0]] = String(scalars[1]) }
        }
        table["ß"] = "ss"; table["æ"] = "ae"; table["Æ"] = "AE"; table["œ"] = "oe"; table["Œ"] = "OE"
        return table
    }()
}
