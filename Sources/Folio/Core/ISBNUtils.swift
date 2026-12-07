import Foundation

public enum ISBNUtils {
    /// Normalizes a raw barcode scan or user input to a clean ISBN-13 (when possible) or ISBN-10/EAN.
    /// Handles:
    /// - Leading `ISBN` / `EAN` / `ISBN-13:` / `ISBN-10:` prefixes
    /// - Hyphens, Unicode dashes, spaces, slashes, German HID scanner quirks (`ß` when scanner sends US `-`)
    /// - 18-digit Bookland EAN + 5-digit price add-on (strips trailing 5 digits)
    /// - 15-digit EAN + 2-digit add-on
    /// - ISBN-10 to ISBN-13 conversion
    public static func normalize(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Strip leading ISBN/EAN prefixes (including -10 / -13) so digits "10"/"13" aren't kept
        trimmed = trimmed.replacingOccurrences(
            of: #"^(?:ISBN|EAN)(?:[-\sß–—−]*1[03])?\s*:?\s*"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )

        // Keep only ASCII digits and X/x (strip hyphens, spaces, ß, Unicode dashes, etc.)
        var cleaned = trimmed.uppercased().filter { ($0.isASCII && $0.isNumber) || $0 == "X" }

        // Handle ISBN-13 with 5-digit or 2-digit EAN price add-on
        if cleaned.count == 18 && (cleaned.hasPrefix("978") || cleaned.hasPrefix("979")) {
            let prefix13 = String(cleaned.prefix(13))
            if isValidISBN13(prefix13) {
                cleaned = prefix13
            }
        } else if cleaned.count == 15 && (cleaned.hasPrefix("978") || cleaned.hasPrefix("979")) {
            let prefix13 = String(cleaned.prefix(13))
            if isValidISBN13(prefix13) {
                cleaned = prefix13
            }
        }

        if cleaned.count == 13, cleaned.allSatisfy({ $0.isNumber }) {
            if isValidISBN13(cleaned) {
                return cleaned
            }
            // Allow valid EAN-13 (e.g., magazine/manga special barcode) even if non-978
            if isValidEAN13(cleaned) {
                return cleaned
            }
            return nil
        }

        if cleaned.count == 10, isValidISBN10(cleaned) {
            return isbn10To13(cleaned) ?? cleaned
        }

        return nil
    }

    /// Fallback extractor when input might contain extra text (e.g. pasting a line with ISBN + title).
    public static func extractAllISBNs(from text: String) -> [String] {
        var results: [String] = []
        var seen: Set<String> = []

        // First split by lines / commas / semicolons / tabs
        let tokens = text.components(separatedBy: CharacterSet(charactersIn: "\n\r\t,;"))
        for token in tokens {
            if let direct = normalize(token), !seen.contains(direct) {
                seen.insert(direct)
                results.append(direct)
                continue
            }
            // Regex fallback for embedded ISBNs inside longer text
            let pattern = #"(?:ISBN(?:[-\sß–—−]*1[03])?\s*:?\s*)?(?:97[89][-\sß–—−/_]?)?(?:\d[-\sß–—−/_]?){9}[\dXx]"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let ns = token as NSString
                let matches = regex.matches(in: token, range: NSRange(location: 0, length: ns.length))
                for match in matches {
                    let candidate = ns.substring(with: match.range)
                    if let normalized = normalize(candidate), !seen.contains(normalized) {
                        seen.insert(normalized)
                        results.append(normalized)
                    }
                }
            }
        }
        return results
    }

    public static func isValidISBN13(_ code: String) -> Bool {
        guard code.count == 13, code.hasPrefix("978") || code.hasPrefix("979") else { return false }
        return isValidEAN13(code)
    }

    public static func isValidEAN13(_ code: String) -> Bool {
        guard code.count == 13 else { return false }
        let digits = code.compactMap { $0.wholeNumberValue }
        guard digits.count == 13 else { return false }
        var sum = 0
        for (i, d) in digits.prefix(12).enumerated() {
            sum += (i % 2 == 0) ? d : (d * 3)
        }
        let check = (10 - (sum % 10)) % 10
        return check == digits[12]
    }

    public static func isValidISBN10(_ code: String) -> Bool {
        guard code.count == 10 else { return false }
        var sum = 0
        for (i, ch) in code.enumerated() {
            let value: Int
            if ch == "X" && i == 9 {
                value = 10
            } else if let d = ch.wholeNumberValue {
                value = d
            } else {
                return false
            }
            sum += value * (10 - i)
        }
        return sum % 11 == 0
    }

    public static func isbn10To13(_ isbn10: String) -> String? {
        guard isbn10.count == 10 else { return nil }
        let core = "978" + isbn10.prefix(9)
        let digits = core.compactMap { $0.wholeNumberValue }
        guard digits.count == 12 else { return nil }
        var sum = 0
        for (i, d) in digits.enumerated() {
            sum += (i % 2 == 0) ? d : (d * 3)
        }
        let check = (10 - (sum % 10)) % 10
        return core + String(check)
    }

    /// Formats an ISBN-13 cleanly for display (e.g. 978-3-551-74581-1 for DACH/simple grouping).
    public static func formatted(_ isbn: String) -> String {
        guard isbn.count == 13, isbn.allSatisfy({ $0.isNumber }) else { return isbn }
        let p1 = isbn.prefix(3)
        let p2 = isbn.dropFirst(3).prefix(1)
        let p3 = isbn.dropFirst(4).prefix(4)
        let p4 = isbn.dropFirst(8).prefix(4)
        let p5 = isbn.suffix(1)
        return "\(p1)-\(p2)-\(p3)-\(p4)-\(p5)"
    }
}
