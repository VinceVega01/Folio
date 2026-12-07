import Foundation

public struct ParsedSeriesVolume: Equatable {
    public var seriesName: String
    public var volumeStart: Double?
    public var volumeEnd: Double?
    public var cleanedTitle: String

    public init(seriesName: String, volumeStart: Double?, volumeEnd: Double? = nil, cleanedTitle: String) {
        self.seriesName = seriesName
        self.volumeStart = volumeStart
        self.volumeEnd = volumeEnd
        self.cleanedTitle = cleanedTitle
    }
}

public enum VolumeParser {
    /// Normalizes a series name to a canonical grouping key so "One piece" and "One Piece!" match.
    public static func seriesKey(for name: String) -> String {
        let folded = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "de_DE"))
        let allowed = folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }
        let collapsed = String(String.UnicodeScalarView(allowed))
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed
    }

    /// Parses a standalone volume indicator string such as "1.", "Band 04", "Bd. 1-3", "Vol. 13.5", "Teil II".
    public static func parseVolumeString(_ raw: String) -> (start: Double, end: Double?)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // 1. Range pattern: e.g. "1-3", "01–02", "Band 1 - 3", "1/2"
        if let rangeMatch = firstMatch(
            pattern: #"(?:^|[\s,(:\-])(?:band|bd\.?|vol\.?|volume|teil|t\.?|buch|staffel|sammelband|doppelband|nr\.?|no\.?|#)?\s*0*(\d{1,3})\s*(?:[-–—/]|bis)\s*0*(\d{1,3})\b"#,
            in: text
        ) {
            if let s = Double(rangeMatch[1]), let e = Double(rangeMatch[2]), e > s, (e - s) <= 20 {
                return (s, e)
            }
        }

        // 2. Single decimal or integer number: e.g. "1.", "Band 12", "13.5", "04", "Vol. 3"
        if let singleMatch = firstMatch(
            pattern: #"(?:^|[\s,(:\-])(?:band|bd\.?|vol\.?|volume|teil|t\.?|buch|nr\.?|no\.?|#)?\s*0*(\d{1,3}(?:[.,]5)?)(?:\.|\b)"#,
            in: text
        ) {
            let numStr = singleMatch[1].replacingOccurrences(of: ",", with: ".")
            if let num = Double(numStr), num <= 500 {
                return (num, nil)
            }
        }

        // 3. Roman numerals (only if explicitly labeled or short standalone I..XX)
        if let romanMatch = firstMatch(
            pattern: #"(?:^|\s)(?:band|bd\.?|vol\.?|teil|buch)\s+([IVX]{1,5})\b"#,
            in: text
        ) {
            if let val = romanToInt(romanMatch[1]) {
                return (Double(val), nil)
            }
        }

        return nil
    }

    /// Extracts series name and volume number(s) from a full book title and optional API-supplied series/volume hints.
    public static func parse(
        title: String,
        subtitle: String = "",
        explicitSeries: String? = nil,
        explicitVolume: String? = nil
    ) -> ParsedSeriesVolume {
        let cleanTitle = cleanWhitespace(title)
        let cleanSub = cleanWhitespace(subtitle)

        // Case A: Explicit series & volume provided by DNB MARC21 (e.g. 245 $a + $n, or 490/830 $a + $v)
        if let rawSeries = explicitSeries?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSeries.isEmpty {
            let cleanedSeries = cleanSeriesName(rawSeries)
            if let rawVol = explicitVolume, let parsed = parseVolumeString(rawVol) {
                return ParsedSeriesVolume(
                    seriesName: cleanedSeries,
                    volumeStart: parsed.start,
                    volumeEnd: parsed.end,
                    cleanedTitle: cleanTitle
                )
            }
            // Sometimes explicit series has no explicit volume, try extracting volume from title/subtitle
            if let parsedFromTitle = parseVolumeFromTitle(cleanTitle), !parsedFromTitle.seriesName.isEmpty {
                return ParsedSeriesVolume(
                    seriesName: cleanedSeries,
                    volumeStart: parsedFromTitle.volumeStart,
                    volumeEnd: parsedFromTitle.volumeEnd,
                    cleanedTitle: cleanTitle
                )
            }
            if !cleanSub.isEmpty, let subVol = parseVolumeString(cleanSub) {
                return ParsedSeriesVolume(
                    seriesName: cleanedSeries,
                    volumeStart: subVol.start,
                    volumeEnd: subVol.end,
                    cleanedTitle: cleanTitle
                )
            }
            return ParsedSeriesVolume(seriesName: cleanedSeries, volumeStart: nil, volumeEnd: nil, cleanedTitle: cleanTitle)
        }

        // Case B: Parse directly from title (and subtitle)
        if let fromTitle = parseVolumeFromTitle(cleanTitle) {
            return fromTitle
        }

        if !cleanSub.isEmpty, let fromCombined = parseVolumeFromTitle("\(cleanTitle) : \(cleanSub)") {
            return ParsedSeriesVolume(
                seriesName: fromCombined.seriesName,
                volumeStart: fromCombined.volumeStart,
                volumeEnd: fromCombined.volumeEnd,
                cleanedTitle: cleanTitle
            )
        }

        return ParsedSeriesVolume(seriesName: "", volumeStart: nil, volumeEnd: nil, cleanedTitle: cleanTitle)
    }

    private static func parseVolumeFromTitle(_ title: String) -> ParsedSeriesVolume? {
        // Ignore year-like 4-digit numbers (e.g. "1984", "2001: Odyssee")
        // Pattern 1: Explicit keyword + range (e.g. "Berserk Max - Band 1-3", "Chainsaw Man, Bd. 01-02")
        if let m = firstMatch(
            pattern: #"^(.+?)\s*[-–—:,/(]?\s*(?:band|bd\.?|vol\.?|volume|teil|buch|sammelband|doppelband|massiv|max|nr\.?|no\.?|#)\s*0*(\d{1,3})\s*(?:[-–—/]|bis)\s*0*(\d{1,3})\b"#,
            in: title
        ) {
            let series = cleanSeriesName(m[1])
            if !series.isEmpty, let s = Double(m[2]), let e = Double(m[3]), e > s, (e - s) <= 20 {
                return ParsedSeriesVolume(seriesName: series, volumeStart: s, volumeEnd: e, cleanedTitle: title)
            }
        }

        // Pattern 2: Explicit keyword + single number (e.g. "One Piece - Band 12", "Harry Potter, Bd. 3", "Jujutsu Kaisen Vol. 0")
        if let m = firstMatch(
            pattern: #"^(.+?)\s*[-–—:,/(]?\s*(?:band|bd\.?|vol\.?|volume|teil|buch|nr\.?|no\.?|#)\s*0*(\d{1,3}(?:[.,]5)?)\b"#,
            in: title
        ) {
            let series = cleanSeriesName(m[1])
            let numStr = m[2].replacingOccurrences(of: ",", with: ".")
            if !series.isEmpty, let num = Double(numStr), num <= 500 {
                return ParsedSeriesVolume(seriesName: series, volumeStart: num, volumeEnd: nil, cleanedTitle: title)
            }
        }

        // Pattern 3: Parenthetical series + number at end (e.g. "Der Stein der Weisen (Harry Potter 1)")
        if let m = firstMatch(
            pattern: #"\(([^()]{2,60}?)\s+(?:band|bd\.?|vol\.?|teil|#)?\s*0*(\d{1,3}(?:[.,]5)?)\s*\)$"#,
            in: title
        ) {
            let series = cleanSeriesName(m[1])
            let numStr = m[2].replacingOccurrences(of: ",", with: ".")
            let volPrefixes = ["band", "bd", "bd.", "vol", "vol.", "volume", "teil", "nr", "nr.", "no", "no.", "#"]
            if !series.isEmpty,
               !volPrefixes.contains(series.lowercased()),
               let num = Double(numStr),
               num <= 500 {
                return ParsedSeriesVolume(seriesName: series, volumeStart: num, volumeEnd: nil, cleanedTitle: title)
            }
        }

        // Pattern 3b: Parenthetical trailing range (e.g. "Naruto (1-3)")
        if let m = firstMatch(
            pattern: #"^(.{2,}?)\s*\(\s*(?:(?:band|bd\.?|vol\.?|volume|teil|nr\.?|#)\s*)?0*(\d{1,3})\s*[-–—/]\s*0*(\d{1,3})\s*\)$"#,
            in: title
        ) {
            let series = cleanSeriesName(m[1])
            if !series.isEmpty, let s = Double(m[2]), let e = Double(m[3]), e > s, (e - s) <= 20, s <= 200 {
                return ParsedSeriesVolume(seriesName: series, volumeStart: s, volumeEnd: e, cleanedTitle: title)
            }
        }

        // Pattern 3c: Parenthetical trailing single volume (e.g. "Horimiya (14)", "Horimiya (Band 14)")
        if let m = firstMatch(
            pattern: #"^(.{2,}?)\s*\(\s*(?:(?:band|bd\.?|vol\.?|volume|teil|nr\.?|#)\s*)?0*(\d{1,3}(?:[.,]5)?)\s*\)$"#,
            in: title
        ) {
            let candidateSeries = cleanSeriesName(m[1])
            let numStr = m[2].replacingOccurrences(of: ",", with: ".")
            if !candidateSeries.isEmpty,
               !candidateSeries.allSatisfy({ $0.isNumber }),
               let num = Double(numStr),
               num >= 0 && num <= 250 {
                let lower = candidateSeries.lowercased()
                let blacklistPrefixes = ["top", "die ", "der ", "das ", "ein ", "eine ", "jahr", "tag", "kapitel"]
                let looksBlacklisted = blacklistPrefixes.contains(where: { lower == $0.trimmingCharacters(in: .whitespaces) })
                if !looksBlacklisted {
                    return ParsedSeriesVolume(seriesName: candidateSeries, volumeStart: num, volumeEnd: nil, cleanedTitle: title)
                }
            }
        }

        // Pattern 4: Manga-style trailing range (e.g. "Naruto Massiv 1-3" or "Dragon Ball 01–02")
        if let m = firstMatch(
            pattern: #"^(.{2,}?)\s+0*(\d{1,3})\s*[-–—]\s*0*(\d{1,3})(?:\s*[:\-–—].*)?$"#,
            in: title
        ) {
            let series = cleanSeriesName(m[1])
            if !series.isEmpty, let s = Double(m[2]), let e = Double(m[3]), e > s, (e - s) <= 10, s <= 200 {
                return ParsedSeriesVolume(seriesName: series, volumeStart: s, volumeEnd: e, cleanedTitle: title)
            }
        }

        // Pattern 5: Manga-style trailing number (e.g. "Chainsaw Man 04", "One Piece 12: Die Legende", "We Never Learn: 01")
        // Avoid false positives on standalone years (>300) or single-word numbers.
        if let m = firstMatch(
            pattern: #"^([\p{L}\p{N}'’!?.&;,\-\s/]{2,}?)(?:\s*[:,]\s*|\s+)0*(\d{1,3}(?:[.,]5)?)(?:\s*[:\-–—]\s*.+|\s*$)"#,
            in: title
        ) {
            let candidateSeries = cleanSeriesName(m[1])
            let numStr = m[2].replacingOccurrences(of: ",", with: ".")
            if !candidateSeries.isEmpty,
               !candidateSeries.allSatisfy({ $0.isNumber }),
               let num = Double(numStr),
               num >= 0 && num <= 250 {
                // Exclude obvious non-series phrases ending in a number like "Jahr 2024" or "Top 10"
                let lower = candidateSeries.lowercased()
                let blacklistPrefixes = ["top", "die ", "der ", "das ", "ein ", "eine ", "jahr", "tag", "kapitel"]
                let looksBlacklisted = blacklistPrefixes.contains(where: { lower == $0.trimmingCharacters(in: .whitespaces) })
                if !looksBlacklisted {
                    return ParsedSeriesVolume(seriesName: candidateSeries, volumeStart: num, volumeEnd: nil, cleanedTitle: title)
                }
            }
        }

        return nil
    }

    public static func cleanSeriesName(_ raw: String) -> String {
        var s = cleanWhitespace(raw)
        // Remove trailing punctuation left over after stripping volume number
        let trimChars = CharacterSet(charactersIn: " -–—:,;/([")
        s = s.trimmingCharacters(in: trimChars)
        // Strip leading/trailing quotes
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"'„“»«"))
        return s
    }

    private static func cleanWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func firstMatch(pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        var groups: [String] = []
        for idx in 0..<match.numberOfRanges {
            let range = match.range(at: idx)
            if range.location != NSNotFound {
                groups.append(ns.substring(with: range))
            } else {
                groups.append("")
            }
        }
        return groups
    }

    private static func romanToInt(_ raw: String) -> Int? {
        let map: [Character: Int] = ["I": 1, "V": 5, "X": 10]
        let chars = Array(raw.uppercased())
        guard !chars.isEmpty else { return nil }
        var total = 0
        for i in 0..<chars.count {
            guard let cur = map[chars[i]] else { return nil }
            if i + 1 < chars.count, let next = map[chars[i + 1]], cur < next {
                total -= cur
            } else {
                total += cur
            }
        }
        return total > 0 && total <= 30 ? total : nil
    }
}
