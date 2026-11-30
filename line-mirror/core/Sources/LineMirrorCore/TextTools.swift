import Foundation

public enum DetectedLanguage: String, Codable, Sendable {
    case japanese = "ja"
    /// Latin script. Assumed English. The iOS app can refine this with
    /// NLLanguageRecognizer, but the script check is enough to route ja↔en.
    case english = "en"
    case other
    /// Emoji, numbers or punctuation only: nothing to translate.
    case undetermined
}

public enum TextTools {
    /// Normalises text for comparison: NFKC (full-width → half-width),
    /// lower-cased, all whitespace removed.
    public static func comparisonKey(_ text: String) -> String {
        let nfkc = text.precomposedStringWithCompatibilityMapping.lowercased()
        var kept = String.UnicodeScalarView()
        for scalar in nfkc.unicodeScalars where !CharacterSet.whitespacesAndNewlines.contains(scalar) {
            kept.append(scalar)
        }
        return String(kept)
    }

    /// Script-based language detection. Kana is decisive for Japanese.
    public static func detectLanguage(_ text: String) -> DetectedLanguage {
        var kana = 0, kanji = 0, latin = 0, otherLetters = 0
        for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars {
            let v = scalar.value
            switch v {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9D:
                kana += 1
            case 0x4E00...0x9FFF, 0x3400...0x4DBF:
                kanji += 1
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F:
                latin += 1
            default:
                if scalar.properties.isAlphabetic { otherLetters += 1 }
            }
        }
        if kana > 0 { return .japanese }
        if kanji > 0 && kanji >= latin { return .japanese }
        if latin > 0 && latin >= otherLetters { return .english }
        if otherLetters > 0 { return .other }
        return .undetermined
    }

    /// Parses LINE time labels: "9:15", "09:15", "午前9:15", "午後 3:20",
    /// "3:20 PM", "PM3:20". Full-width digits are accepted.
    public static func parseTime(_ raw: String) -> (hour: Int, minute: Int)? {
        var s = raw.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
        var isPM: Bool?
        let markers: [(String, Bool)] = [
            ("午前", false), ("午後", true),
            ("a.m.", false), ("p.m.", true),
            ("AM", false), ("PM", true), ("am", false), ("pm", true),
        ]
        for (marker, pm) in markers {
            if s.hasPrefix(marker) {
                isPM = pm
                s = String(s.dropFirst(marker.count))
                break
            }
            if s.hasSuffix(marker) {
                isPM = pm
                s = String(s.dropLast(marker.count))
                break
            }
        }
        s = s.trimmingCharacters(in: .whitespaces)
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              (1...2).contains(parts[0].count), parts[1].count == 2,
              parts[0].allSatisfy(\.isASCIIDigit), parts[1].allSatisfy(\.isASCIIDigit),
              var hour = Int(parts[0]), let minute = Int(parts[1]),
              minute < 60
        else { return nil }
        if let isPM {
            guard (1...12).contains(hour) || hour == 0 else { return nil }
            if isPM && hour < 12 { hour += 12 }
            if !isPM && hour == 12 { hour = 0 }
        }
        guard hour < 24 else { return nil }
        return (hour, minute)
    }

    /// 1.0 = identical, 0.0 = nothing in common. Uses `comparisonKey`.
    public static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(comparisonKey(a)), y = Array(comparisonKey(b))
        if x.isEmpty && y.isEmpty { return 1 }
        if x.isEmpty || y.isEmpty { return 0 }
        var previous = Array(0...y.count)
        var current = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            current[0] = i
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return 1 - Double(previous[y.count]) / Double(max(x.count, y.count))
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
