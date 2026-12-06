import Foundation
import AppKit

public enum BookOrderStore: String, CaseIterable, Identifiable, Codable, Sendable {
    case amazon = "amazon"
    case thalia = "thalia"
    case hugendubel = "hugendubel"
    case medimops = "medimops"
    case genialokal = "genialokal"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .amazon: return "Amazon.de"
        case .thalia: return "Thalia.de"
        case .hugendubel: return "Hugendubel.de"
        case .medimops: return "Medimops (Gebraucht)"
        case .genialokal: return "Genialokal (Buchladen)"
        }
    }

    public var shortName: String {
        switch self {
        case .amazon: return "Amazon"
        case .thalia: return "Thalia"
        case .hugendubel: return "Hugendubel"
        case .medimops: return "Medimops"
        case .genialokal: return "Buchladen"
        }
    }

    public var symbolName: String {
        switch self {
        case .amazon: return "cart.fill"
        case .thalia: return "books.vertical.fill"
        case .hugendubel: return "book.fill"
        case .medimops: return "arrow.3.trianglepath"
        case .genialokal: return "building.2.fill"
        }
    }

    public var subtitle: String {
        switch self {
        case .amazon: return "Schnelle Suche (Bücher), Neu & Gebraucht"
        case .thalia: return "Deutscher Buchhandel & Filialabholung"
        case .hugendubel: return "Deutscher Buchhandel"
        case .medimops: return "Ideal für vergriffene & günstige Bände"
        case .genialokal: return "Lokale Buchhandlungen unterstützen"
        }
    }
}

public struct PrintVolumeCandidate: Sendable, Hashable {
    public let isbn: String
    public let rawTitle: String
    public let seriesName: String
    public let volumeNumber: Double?
    public let volumeEndNumber: Double?
    public let authors: String
    public let publisher: String
    public let language: String
}

public actor MissingVolumeISBNResolver {
    private var resolvedCache: [String: String] = [:]
    private var scannedSeriesKeys: Set<String> = []
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = [
            "User-Agent": "Folio/\(AppUpdateService.currentVersion) (macOS Book Inventory)"
        ]
        self.session = URLSession(configuration: config)
    }

    public func resolvePrintISBN(
        seriesName: String,
        volumeNumber: Int,
        preferredPublisher: String,
        preferredAuthor: String,
        preferredLanguage: String
    ) async -> String? {
        let seriesKey = VolumeParser.seriesKey(for: seriesName)
        guard !seriesKey.isEmpty, volumeNumber >= 0 else { return nil }

        let cacheKey = "\(seriesKey)#\(volumeNumber)"
        if let cached = resolvedCache[cacheKey] {
            return cached
        }

        let escapedSeries = escapeCQL(seriesName)
        let dnbLang = dnbLanguageCode(for: preferredLanguage)
        let langClause = dnbLang.map { " and spr=\($0)" } ?? ""

        // Pass 1: Targeted single-volume query on DNB SRU
        let targetedQuery = "tit=\"\(escapedSeries)\" and (tit=\"\(volumeNumber)\" or tit=\"Band \(volumeNumber)\") and mat=books\(langClause)"
        if let xmlData = await fetchSRU(query: targetedQuery, maximumRecords: 15) {
            let candidates = BookOrderService.extractPrintCandidates(from: xmlData)
            cacheExactCandidates(
                candidates,
                seriesName: seriesName,
                preferredPublisher: preferredPublisher,
                preferredAuthor: preferredAuthor,
                preferredLanguage: preferredLanguage
            )
            if let hit = BookOrderService.selectBestISBN(
                from: candidates,
                seriesName: seriesName,
                volumeNumber: volumeNumber,
                preferredPublisher: preferredPublisher,
                preferredAuthor: preferredAuthor,
                preferredLanguage: preferredLanguage
            ) {
                resolvedCache[cacheKey] = hit
                return hit
            }
        }

        // Pass 2: Broader series catalog scan (cached per series+sort direction)
        let sortAsc = volumeNumber <= 30
        let scanKey = "\(seriesKey)#\(sortAsc ? "asc" : "rel")"
        if !scannedSeriesKeys.contains(scanKey) {
            scannedSeriesKeys.insert(scanKey)
            let sortClause = sortAsc ? " sortBy jhr/sort.ascending" : ""
            let authorSurname = BookOrderService.extractPrimarySurname(from: preferredAuthor)

            var broadQueries: [String] = []
            if let surname = authorSurname, surname.count >= 3 {
                broadQueries.append("tit=\"\(escapedSeries)\" and per=\"\(escapeCQL(surname))\" and mat=books\(langClause)\(sortClause)")
            }
            broadQueries.append("tit=\"\(escapedSeries)\" and mat=books\(langClause)\(sortClause)")

            for broadQuery in broadQueries {
                guard let xmlData = await fetchSRU(query: broadQuery, maximumRecords: 50) else { continue }
                let candidates = BookOrderService.extractPrintCandidates(from: xmlData)
                if candidates.isEmpty { continue }

                cacheExactCandidates(
                    candidates,
                    seriesName: seriesName,
                    preferredPublisher: preferredPublisher,
                    preferredAuthor: preferredAuthor,
                    preferredLanguage: preferredLanguage
                )
                if let hit = BookOrderService.selectBestISBN(
                    from: candidates,
                    seriesName: seriesName,
                    volumeNumber: volumeNumber,
                    preferredPublisher: preferredPublisher,
                    preferredAuthor: preferredAuthor,
                    preferredLanguage: preferredLanguage
                ) {
                    resolvedCache[cacheKey] = hit
                    return hit
                }
                break
            }
        }

        return resolvedCache[cacheKey]
    }

    private func cacheExactCandidates(
        _ candidates: [PrintVolumeCandidate],
        seriesName: String,
        preferredPublisher: String,
        preferredAuthor: String,
        preferredLanguage: String
    ) {
        let groupedByVol = Dictionary(grouping: candidates.compactMap { c -> (Int, PrintVolumeCandidate)? in
            guard let v = c.volumeNumber, c.volumeEndNumber == nil else { return nil }
            let rounded = Int(v.rounded())
            guard abs(v - Double(rounded)) < 0.001, rounded >= 1 else { return nil }
            return (rounded, c)
        }, by: \.0)

        let seriesKey = VolumeParser.seriesKey(for: seriesName)
        for (vol, items) in groupedByVol {
            let key = "\(seriesKey)#\(vol)"
            if resolvedCache[key] != nil { continue }
            if let best = BookOrderService.selectBestISBN(
                from: items.map(\.1),
                seriesName: seriesName,
                volumeNumber: vol,
                preferredPublisher: preferredPublisher,
                preferredAuthor: preferredAuthor,
                preferredLanguage: preferredLanguage
            ) {
                resolvedCache[key] = best
            }
        }
    }

    private func fetchSRU(query: String, maximumRecords: Int) async -> Data? {
        var comps = URLComponents(string: "https://services.dnb.de/sru/dnb")
        comps?.queryItems = [
            URLQueryItem(name: "version", value: "1.1"),
            URLQueryItem(name: "operation", value: "searchRetrieve"),
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "recordSchema", value: "MARC21-xml"),
            URLQueryItem(name: "maximumRecords", value: String(maximumRecords))
        ]
        guard let url = comps?.url else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    private func escapeCQL(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func dnbLanguageCode(for language: String) -> String? {
        let lower = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("deutsch") || lower == "de" || lower == "ger" {
            return "ger"
        }
        if lower.contains("englisch") || lower == "en" || lower == "eng" {
            return "eng"
        }
        if lower.contains("japanisch") || lower == "ja" || lower == "jpn" {
            return "jpn"
        }
        return nil
    }
}

public enum BookOrderService {
    public static let isbnResolver = MissingVolumeISBNResolver()

    private static let nonPrintMarkers: [String] = [
        "online", "e-book", "ebook", "epub", "pdf", "hörbuch", "audiobook",
        "audio-cd", "cd-rom", "mp3", "videodisk", "dvd", "blu-ray",
        "gegenstand", "puzzle", "tonkassette", "streaming", "tonträger",
        "hörspiel", "elektronische ressource"
    ]

    private static let noiseMarkers: [String] = [
        "kalender", "sammelschuber", "leerschuber", "schuber",
        "unnützes wissen", "quiz", "diorama", "color walk",
        "fanbook", "artbook", "party", "before the fall", "heroines"
    ]

    /// Resolves the print ISBN-13 for a single missing volume of a series via DNB SRU (with session cache).
    public static func resolvePrintISBN(for group: SeriesGroup, volumeNumber: Int) async -> String? {
        let preferredPublisher = dominantValue(from: group.books.map(\.publisher))
        let preferredLanguage = dominantValue(from: group.books.map(\.language))
        return await isbnResolver.resolvePrintISBN(
            seriesName: group.name,
            volumeNumber: volumeNumber,
            preferredPublisher: preferredPublisher,
            preferredAuthor: group.primaryAuthor,
            preferredLanguage: preferredLanguage
        )
    }

    /// Clean fallback search query for a single volume when no exact ISBN-13 could be resolved.
    public static func fallbackSearchQuery(
        seriesName: String,
        volumeNumber: Int,
        author: String = "",
        bookType: BookType = .sonstiges
    ) -> String {
        let cleanSeries = seriesName.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !cleanSeries.isEmpty {
            parts.append(cleanSeries)
        }
        parts.append("Band \(volumeNumber)")

        var appendedSurname = false
        if let surname = extractPrimarySurname(from: author),
           surname.count >= 3,
           surname.rangeOfCharacter(from: .letters) != nil,
           !cleanSeries.localizedCaseInsensitiveContains(surname) {
            parts.append(surname)
            appendedSurname = true
        }

        if !appendedSurname && bookType == .manga && !cleanSeries.localizedCaseInsensitiveContains("manga") {
            parts.append("Manga")
        }

        return parts.joined(separator: " ")
    }

    /// Builds a direct shop URL for a single ISBN-13 without any affiliate/tracking parameters.
    public static func orderURL(for store: BookOrderStore, isbn: String) -> URL? {
        guard let normalized = ISBNUtils.normalize(isbn) else { return nil }
        return orderURL(for: store, query: normalized)
    }

    /// Builds a direct shop search URL without any affiliate/tracking parameters.
    public static func orderURL(for store: BookOrderStore, query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        switch store {
        case .amazon:
            var comps = URLComponents(string: "https://www.amazon.de/s")
            comps?.queryItems = [
                URLQueryItem(name: "k", value: trimmed),
                URLQueryItem(name: "i", value: "stripbooks")
            ]
            return comps?.url

        case .thalia:
            var comps = URLComponents(string: "https://www.thalia.de/suche")
            comps?.queryItems = [
                URLQueryItem(name: "sq", value: trimmed)
            ]
            return comps?.url

        case .hugendubel:
            var comps = URLComponents(string: "https://www.hugendubel.de/de/quickSearch")
            comps?.queryItems = [
                URLQueryItem(name: "searchString", value: trimmed)
            ]
            return comps?.url

        case .medimops:
            var comps = URLComponents(string: "https://www.medimops.de/produkte-C0/")
            comps?.queryItems = [
                URLQueryItem(name: "fcIsSearch", value: "1"),
                URLQueryItem(name: "searchparam", value: trimmed)
            ]
            return comps?.url

        case .genialokal:
            var comps = URLComponents(string: "https://www.genialokal.de/Suche/")
            comps?.queryItems = [
                URLQueryItem(name: "q", value: trimmed)
            ]
            return comps?.url
        }
    }

    @MainActor
    public static func openInBrowser(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    // MARK: - DNB MARC21 Print Candidate Extraction & Scoring

    public static func extractPrintCandidates(from xmlData: Data) -> [PrintVolumeCandidate] {
        let parserDelegate = OrderMARCXMLParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = parserDelegate
        guard parser.parse() else { return [] }

        var results: [PrintVolumeCandidate] = []
        for fields in parserDelegate.records {
            let mediaText = fields
                .filter { $0.tag == "338" || $0.tag == "300" }
                .flatMap { $0.subfields.map(\.value) }
                .joined(separator: " ")
                .lowercased()
            let title245H = (fields.first(where: { $0.tag == "245" })?.first("h") ?? "").lowercased()
            let combinedMedia = "\(mediaText) \(title245H)"
            if nonPrintMarkers.contains(where: { combinedMedia.contains($0) }) {
                continue
            }

            // Extract valid print ISBN-13 from 020 $a (skipping entries whose $q is non-print)
            var resolvedISBN: String?
            for f020 in fields where f020.tag == "020" {
                let qText = f020.all("q").joined(separator: " ").lowercased()
                if nonPrintMarkers.contains(where: { qText.contains($0) }) {
                    continue
                }
                for rawA in f020.all("a") {
                    let token = rawA.split(separator: " ").first.map(String.init) ?? rawA
                    if let norm = ISBNUtils.normalize(token) {
                        resolvedISBN = norm
                        break
                    }
                }
                if resolvedISBN != nil { break }
            }
            guard let isbn = resolvedISBN else { continue }

            let f245 = fields.first(where: { $0.tag == "245" })
            let titleA = cleanMARC(f245?.first("a") ?? "")
            guard !titleA.isEmpty else { continue }
            let subtitleB = cleanMARC(f245?.first("b") ?? "")
            let partNumN = cleanMARC(f245?.first("n") ?? "")
            let partTitleP = cleanMARC(f245?.first("p") ?? "")

            let f830 = fields.first(where: { $0.tag == "830" })
            let f490 = fields.first(where: { $0.tag == "490" })
            let f800 = fields.first(where: { $0.tag == "800" })

            var explicitSeries: String?
            var explicitVolume: String?
            if !partNumN.isEmpty {
                explicitSeries = titleA
                explicitVolume = partNumN
            } else if let s830 = f830?.first("a"), !cleanMARC(s830).isEmpty {
                explicitSeries = cleanMARC(s830)
                explicitVolume = cleanMARC(f830?.first("v") ?? f490?.first("v") ?? "")
            } else if let s490 = f490?.first("a"), !cleanMARC(s490).isEmpty {
                explicitSeries = cleanMARC(s490)
                explicitVolume = cleanMARC(f490?.first("v") ?? "")
            } else if let s800 = f800?.first("t"), !cleanMARC(s800).isEmpty {
                explicitSeries = cleanMARC(s800)
                explicitVolume = cleanMARC(f800?.first("v") ?? "")
            }

            let displayTitle: String
            if !partTitleP.isEmpty && !partNumN.isEmpty {
                displayTitle = "\(titleA) – \(partTitleP)"
            } else if !partTitleP.isEmpty {
                displayTitle = "\(titleA): \(partTitleP)"
            } else {
                displayTitle = titleA
            }

            let parsed = VolumeParser.parse(
                title: displayTitle,
                subtitle: subtitleB,
                explicitSeries: explicitSeries,
                explicitVolume: explicitVolume
            )

            let authors = fields
                .filter { $0.tag == "100" || $0.tag == "700" }
                .compactMap { $0.first("a") }
                .map(normalizeMARCAuthor)
                .joined(separator: ", ")

            let pubField = fields.first(where: { $0.tag == "264" }) ?? fields.first(where: { $0.tag == "260" })
            let publisher = cleanMARC(pubField?.first("b") ?? "")
            let langCode = (fields.first(where: { $0.tag == "041" })?.first("a") ?? "").lowercased()

            results.append(
                PrintVolumeCandidate(
                    isbn: isbn,
                    rawTitle: [titleA, subtitleB, partTitleP].filter { !$0.isEmpty }.joined(separator: " "),
                    seriesName: parsed.seriesName,
                    volumeNumber: parsed.volumeStart,
                    volumeEndNumber: parsed.volumeEnd,
                    authors: authors,
                    publisher: publisher,
                    language: mapLang(langCode)
                )
            )
        }

        return results
    }

    public static func selectBestISBN(
        from candidates: [PrintVolumeCandidate],
        seriesName: String,
        volumeNumber: Int,
        preferredPublisher: String = "",
        preferredAuthor: String = "",
        preferredLanguage: String = ""
    ) -> String? {
        let targetKey = VolumeParser.seriesKey(for: seriesName)
        guard !targetKey.isEmpty else { return nil }

        let targetLower = seriesName.lowercased()
        let authorSurname = extractPrimarySurname(from: preferredAuthor)?.lowercased()
        let pubTokens = significantTokens(from: preferredPublisher)
        let prefLangLower = preferredLanguage.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var bestISBN: String?
        var bestScore = Int.min

        for candidate in candidates {
            guard !candidate.isbn.isEmpty,
                  let vol = candidate.volumeNumber else {
                continue
            }
            let volInt = Int(vol.rounded())
            guard abs(vol - Double(volInt)) < 0.001, volInt == volumeNumber else {
                continue
            }

            var score = 0
            let candSeriesKey = VolumeParser.seriesKey(for: candidate.seriesName)
            let rawLower = candidate.rawTitle.lowercased()

            if candSeriesKey == targetKey {
                score += 100
            } else {
                score -= 100
            }

            for marker in noiseMarkers where rawLower.contains(marker) && !targetLower.contains(marker) {
                score -= 120
            }

            if candidate.volumeEndNumber == nil {
                score += 50
            } else {
                score -= 45
            }

            if !pubTokens.isEmpty {
                let candPubTokens = significantTokens(from: candidate.publisher)
                if !pubTokens.isDisjoint(with: candPubTokens) {
                    score += 30
                }
            }

            if let surname = authorSurname,
               surname.count >= 3,
               candidate.authors.lowercased().contains(surname) {
                score += 25
            }

            if !prefLangLower.isEmpty && candidate.language.lowercased() == prefLangLower {
                score += 15
            }

            if score > bestScore {
                bestScore = score
                bestISBN = candidate.isbn
            }
        }

        guard bestScore >= 100 else { return nil }
        return bestISBN
    }

    static func extractPrimarySurname(from rawAuthor: String) -> String? {
        let trimmed = rawAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let firstAuthor = trimmed
            .components(separatedBy: CharacterSet(charactersIn: ";&/"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !firstAuthor.isEmpty else { return nil }

        let candidate: String
        if let commaIdx = firstAuthor.firstIndex(of: ",") {
            candidate = String(firstAuthor[..<commaIdx])
        } else {
            candidate = firstAuthor.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        }

        let cleaned = candidate.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func dominantValue(from values: [String]) -> String {
        var counts: [String: Int] = [:]
        var canonical: [String: String] = [:]
        for raw in values {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            counts[key, default: 0] += 1
            if canonical[key] == nil {
                canonical[key] = trimmed
            }
        }
        guard let topKey = counts.max(by: { $0.value < $1.value })?.key else { return "" }
        return canonical[topKey] ?? ""
    }

    private static func significantTokens(from text: String) -> Set<String> {
        let stopwords: Set<String> = ["verlag", "gmbh", "edition", "books", "media", "press"]
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !stopwords.contains($0) }
        return Set(words)
    }

    private static func cleanMARC(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{0098}", with: "")
            .replacingOccurrences(of: "\u{009C}", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " /:,;[]"))
    }

    private static func normalizeMARCAuthor(_ raw: String) -> String {
        let cleaned = cleanMARC(raw)
        let parts = cleaned.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, !parts[1].isEmpty {
            return "\(parts[1]) \(parts[0])"
        }
        return cleaned
    }

    private static func mapLang(_ code: String) -> String {
        switch code {
        case "ger", "deu": return "Deutsch"
        case "eng": return "Englisch"
        case "jpn": return "Japanisch"
        case "fre", "fra": return "Französisch"
        default: return code.isEmpty ? "Deutsch" : code
        }
    }
}

private final class OrderMARCXMLParser: NSObject, XMLParserDelegate {
    struct DataField {
        let tag: String
        var subfields: [(code: String, value: String)] = []

        func first(_ code: String) -> String? {
            subfields.first(where: { $0.code == code })?.value
        }

        func all(_ code: String) -> [String] {
            subfields.filter { $0.code == code }.map(\.value)
        }
    }

    private var inRecord = false
    var records: [[DataField]] = []
    private var currentRecord: [DataField] = []
    private var currentField: DataField?
    private var currentSubfieldCode: String?
    private var currentText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "record" && attributeDict["type"] != "Authority" {
            inRecord = true
            currentRecord = []
        } else if inRecord && local == "datafield", let tag = attributeDict["tag"] {
            currentField = DataField(tag: tag)
        } else if inRecord && currentField != nil && local == "subfield", let code = attributeDict["code"] {
            currentSubfieldCode = code
            currentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentSubfieldCode != nil {
            currentText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "subfield", let code = currentSubfieldCode {
            currentField?.subfields.append((code: code, value: currentText))
            currentSubfieldCode = nil
            currentText = ""
        } else if local == "datafield", let field = currentField {
            currentRecord.append(field)
            currentField = nil
        } else if local == "record" && inRecord {
            if !currentRecord.isEmpty {
                records.append(currentRecord)
            }
            currentRecord = []
            inRecord = false
        }
    }
}
