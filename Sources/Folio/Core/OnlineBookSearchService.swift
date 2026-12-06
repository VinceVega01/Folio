import Foundation
import NaturalLanguage

public enum OnlineSearchLanguageFilter: String, CaseIterable, Identifiable {
    case german = "de"
    case english = "en"
    case japanese = "ja"
    case all = "all"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .german: return "Deutsch"
        case .english: return "Englisch"
        case .japanese: return "Japanisch"
        case .all: return "Alle"
        }
    }

    public var appleStoreCountry: String {
        switch self {
        case .german: return "de"
        case .english: return "us"
        case .japanese: return "jp"
        case .all: return "de"
        }
    }

    public var dnbLanguageCode: String? {
        switch self {
        case .german: return "ger"
        case .english: return "eng"
        case .japanese: return "jpn"
        case .all: return nil
        }
    }

    public var openLibraryLanguageCode: String? {
        switch self {
        case .german: return "ger"
        case .english: return "eng"
        case .japanese: return "jpn"
        case .all: return nil
        }
    }

    public var mappedLanguageName: String? {
        switch self {
        case .german: return "Deutsch"
        case .english: return "Englisch"
        case .japanese: return "Japanisch"
        case .all: return nil
        }
    }
}

public struct OnlineBookSearchResult: Identifiable, Hashable {
    public let id: String
    public let isbn: String
    public let title: String
    public let originalTitle: String
    public let subtitle: String
    public let authors: String
    public let publisher: String
    public let publishedYear: String
    public let language: String
    public let pageCount: Int?
    public let bookType: BookType
    public let seriesName: String
    public let volumeNumber: Double?
    public let volumeEndNumber: Double?
    public let coverURL: String
    public let synopsis: String
    public let source: String

    public init(
        id: String,
        isbn: String,
        title: String,
        originalTitle: String,
        subtitle: String,
        authors: String,
        publisher: String,
        publishedYear: String,
        language: String,
        pageCount: Int?,
        bookType: BookType,
        seriesName: String,
        volumeNumber: Double?,
        volumeEndNumber: Double?,
        coverURL: String,
        synopsis: String = "",
        source: String
    ) {
        self.id = id
        self.isbn = isbn
        self.title = title
        self.originalTitle = originalTitle
        self.subtitle = subtitle
        self.authors = authors
        self.publisher = publisher
        self.publishedYear = publishedYear
        self.language = language
        self.pageCount = pageCount
        self.bookType = bookType
        self.seriesName = seriesName
        self.volumeNumber = volumeNumber
        self.volumeEndNumber = volumeEndNumber
        self.coverURL = coverURL
        self.synopsis = synopsis
        self.source = source
    }

    public var formattedVolume: String? {
        guard let start = volumeNumber else { return nil }
        let startStr = Book.formatNumber(start)
        if let end = volumeEndNumber, end > start {
            return "Band \(startStr)–\(Book.formatNumber(end))"
        }
        return "Band \(startStr)"
    }
}

/// Searches German & international book catalogs in parallel without requiring any API key:
/// - Apple Books Search API (great fuzzy matching e.g. "harrypotter", crisp covers)
/// - Deutsche Nationalbibliothek (DNB SRU MARC21-xml, exact German print editions & ISBNs)
/// - Open Library Search API (international fallback)
public final class OnlineBookSearchService {
    private let session: URLSession
    private let isbnLookup = ISBNLookupService()

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = [
            "User-Agent": "Folio/\(AppUpdateService.currentVersion) (macOS Book Inventory)"
        ]
        self.session = URLSession(configuration: config)
    }

    public func search(
        query rawQuery: String,
        languageFilter: OnlineSearchLanguageFilter = .german
    ) async -> [OnlineBookSearchResult] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return [] }

        // If user typed/pasted an ISBN directly, resolve it via the full ISBN cascade.
        if let isbn = ISBNUtils.normalize(query) {
            if let meta = await isbnLookup.lookup(isbn: isbn) {
                return [
                    OnlineBookSearchResult(
                        id: "isbn:\(isbn)",
                        isbn: isbn,
                        title: meta.title,
                        originalTitle: meta.originalTitle,
                        subtitle: meta.subtitle,
                        authors: meta.authors,
                        publisher: meta.publisher,
                        publishedYear: meta.publishedYear,
                        language: meta.language,
                        pageCount: meta.pageCount,
                        bookType: meta.bookType,
                        seriesName: meta.seriesName,
                        volumeNumber: meta.volumeNumber,
                        volumeEndNumber: meta.volumeEndNumber,
                        coverURL: meta.coverURL,
                        synopsis: meta.synopsis,
                        source: meta.source
                    )
                ]
            }
            return []
        }

        async let appleResults = searchAppleBooks(query: query, languageFilter: languageFilter)
        async let dnbResults = searchDNB(query: query, languageFilter: languageFilter)
        async let olResults = searchOpenLibrary(query: query, languageFilter: languageFilter)

        var (apple, dnb, openLib) = await (appleResults, dnbResults, olResults)

        // Fuzzy bridge: if user typed a joined query like "harrypotter" (no space), DNB returns 0 hits
        // while Apple Books resolves the spaced title ("Harry Potter und der Stein der Weisen").
        if dnb.isEmpty && (languageFilter == .german || languageFilter == .all), let firstApple = apple.first {
            let words = firstApple.title
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            if words.count >= 2 {
                let bridgedQuery = words.prefix(2).joined(separator: " ")
                if Self.compactAlnum(bridgedQuery) != Self.compactAlnum(query) || bridgedQuery.contains(" ") {
                    dnb = await searchDNB(query: bridgedQuery, languageFilter: languageFilter)
                }
            }
        }

        return Self.mergeAndRank(
            query: query,
            languageFilter: languageFilter,
            dnb: dnb,
            apple: apple,
            openLibrary: openLib
        )
    }

    /// Looks up the best matching print edition in DNB by title (+ optional author surname)
    /// so books selected from Apple Books / Open Library automatically receive a real ISBN-13,
    /// publisher, page count, original title, series/volume, and cover!
    public func enrichWithDNB(
        title: String,
        author: String,
        preferredLanguage: String = "Deutsch"
    ) async -> (isbn: String, metadata: BookMetadataResult)? {
        let cleanTitle = title
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }

        let primaryAuthor = author
            .components(separatedBy: CharacterSet(charactersIn: "&,;/"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let authorSurname = primaryAuthor
            .split(separator: " ")
            .last
            .map(String.init)?
            .filter { $0.isLetter } ?? ""

        let sprClause: String
        switch preferredLanguage {
        case "Deutsch": sprClause = " and spr=ger"
        case "Englisch": sprClause = " and spr=eng"
        case "Japanisch": sprClause = " and spr=jpn"
        default: sprClause = ""
        }

        if authorSurname.count >= 3 {
            let records = await fetchDNBRecords(cql: "tit=\"\(cleanTitle)\" and per=\(authorSurname)\(sprClause)", maxRecords: 8)
            if let best = Self.pickBestPrintEdition(from: records, targetTitle: cleanTitle) {
                return best
            }
        }

        let records = await fetchDNBRecords(cql: "tit=\"\(cleanTitle)\"\(sprClause)", maxRecords: 8)
        if let best = Self.pickBestPrintEdition(from: records, targetTitle: cleanTitle) {
            return best
        }

        if !sprClause.isEmpty {
            let anyLangRecords = await fetchDNBRecords(cql: "tit=\"\(cleanTitle)\"", maxRecords: 8)
            return Self.pickBestPrintEdition(from: anyLangRecords, targetTitle: cleanTitle)
        }
        return nil
    }

    private func fetchDNBRecords(cql: String, maxRecords: Int) async -> [(isbn: String, metadata: BookMetadataResult)] {
        var components = URLComponents(string: "https://services.dnb.de/sru/dnb")
        components?.queryItems = [
            URLQueryItem(name: "version", value: "1.1"),
            URLQueryItem(name: "operation", value: "searchRetrieve"),
            URLQueryItem(name: "query", value: cql),
            URLQueryItem(name: "recordSchema", value: "MARC21-xml"),
            URLQueryItem(name: "maximumRecords", value: "\(maxRecords)")
        ]
        guard let url = components?.url else { return [] }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            return DNBParser.parseAll(xmlData: data)
        } catch {
            return []
        }
    }

    private static func pickBestPrintEdition(
        from records: [(isbn: String, metadata: BookMetadataResult)],
        targetTitle: String
    ) -> (isbn: String, metadata: BookMetadataResult)? {
        let targetCompact = compactAlnum(targetTitle)
        let candidates = records.filter { item in
            let sub = item.metadata.subtitle.lowercased()
            let titleLow = item.metadata.title.lowercased()
            if sub.contains("hörbuch") || sub.contains("tonträger") || sub.contains("audio-cd") || titleLow.contains("mp3") {
                return false
            }
            return !item.isbn.isEmpty
        }
        guard !candidates.isEmpty else { return nil }

        return candidates.max { a, b in
            scorePrintEdition(a, targetCompact: targetCompact) < scorePrintEdition(b, targetCompact: targetCompact)
        }
    }

    private static func scorePrintEdition(
        _ item: (isbn: String, metadata: BookMetadataResult),
        targetCompact: String
    ) -> Int {
        var score = 0
        let m = item.metadata
        let c = compactAlnum(m.title)
        if c == targetCompact { score += 40 }
        else if c.contains(targetCompact) { score += 25 }
        if !item.isbn.isEmpty { score += 20 }
        if !m.publisher.isEmpty && !m.publisher.lowercased().contains("deutsche nationalbibliothek") { score += 15 }
        if let pages = m.pageCount {
            if pages >= 40 && pages <= 1600 { score += 15 }
            else if pages > 2500 { score -= 15 }
        }
        if !m.seriesName.isEmpty { score += 10 }
        if m.volumeNumber != nil { score += 10 }
        if !m.originalTitle.isEmpty { score += 5 }
        if !m.publishedYear.isEmpty { score += 5 }
        return score
    }

    // MARK: - 1. Apple Books Search API

    private func searchAppleBooks(
        query: String,
        languageFilter: OnlineSearchLanguageFilter
    ) async -> [OnlineBookSearchResult] {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "media", value: "ebook"),
            URLQueryItem(name: "country", value: languageFilter.appleStoreCountry),
            URLQueryItem(name: "limit", value: "25"),
            URLQueryItem(name: "term", value: query)
        ]
        guard let url = components?.url else { return [] }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            return Self.parseAppleBooksJSON(data: data, defaultStoreLanguage: languageFilter.mappedLanguageName ?? "Deutsch")
        } catch {
            return []
        }
    }

    public static func parseAppleBooksJSON(
        data: Data,
        defaultStoreLanguage: String = "Deutsch"
    ) -> [OnlineBookSearchResult] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["results"] as? [[String: Any]] else {
            return []
        }

        var results: [OnlineBookSearchResult] = []
        for item in items {
            guard let rawTitle = item["trackName"] as? String, !rawTitle.isEmpty else { continue }
            let cleanTitle = cleanAppleTitle(rawTitle)
            let author = ((item["artistName"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let releaseDate = (item["releaseDate"] as? String) ?? ""
            let year = String(releaseDate.prefix(4)).filter { $0.isNumber }
            let genres = (item["genres"] as? [String]) ?? []
            let description = (item["description"] as? String) ?? ""
            let rawArtwork = (item["artworkUrl100"] as? String)
                ?? (item["artworkUrl60"] as? String)
                ?? ""
            let coverURL = rawArtwork
                .replacingOccurrences(of: "http://", with: "https://")
                .replacingOccurrences(of: "100x100bb", with: "400x400bb")
                .replacingOccurrences(of: "60x60bb", with: "400x400bb")

            let trackID: String
            if let num = item["trackId"] as? NSNumber {
                trackID = num.stringValue
            } else {
                trackID = UUID().uuidString
            }

            let detectedLang = detectLanguage(
                title: cleanTitle,
                description: description,
                fallback: defaultStoreLanguage
            )

            let parsed = VolumeParser.parse(title: cleanTitle)
            let bookType = BookTypeClassifier.classify(
                title: cleanTitle,
                subtitle: "",
                publisher: "",
                subjects: genres + [String(description.prefix(300))],
                ddc: [],
                originalLanguage: ""
            )

            results.append(OnlineBookSearchResult(
                id: "apple:\(trackID)",
                isbn: "",
                title: cleanTitle,
                originalTitle: "",
                subtitle: "",
                authors: author,
                publisher: "",
                publishedYear: year,
                language: detectedLang,
                pageCount: nil,
                bookType: bookType,
                seriesName: parsed.seriesName,
                volumeNumber: parsed.volumeStart,
                volumeEndNumber: parsed.volumeEnd,
                coverURL: coverURL,
                synopsis: SynopsisCleaner.clean(description),
                source: "Apple Books"
            ))
        }
        return results
    }

    /// Detects the book language using NaturalLanguage + lightweight heuristics for short titles.
    public static func detectLanguage(title: String, description: String, fallback: String) -> String {
        // 1. Japanese script check (Hiragana / Katakana)
        if title.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) {
            return "Japanisch"
        }

        let strippedDesc = description
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 2. NaturalLanguage classifier (high accuracy on descriptions & multi-word titles)
        let sample = strippedDesc.count >= 40
            ? "\(title). \(strippedDesc.prefix(260))"
            : title

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        if let dominant = recognizer.dominantLanguage {
            let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
            let confidence = hypotheses[dominant] ?? 0
            if confidence >= 0.38 {
                switch dominant {
                case .german: return "Deutsch"
                case .english: return "Englisch"
                case .japanese: return "Japanisch"
                case .french: return "Französisch"
                case .spanish: return "Spanisch"
                case .italian: return "Italienisch"
                case .korean: return "Koreanisch"
                default: break
                }
            }
        }

        // 3. Heuristic fallback for very short titles without descriptions
        let padded = " \(title.lowercased()) "
        let hasGermanChars = title.rangeOfCharacter(from: CharacterSet(charactersIn: "äöüÄÖÜß")) != nil
        let germanWords = [" und ", " der ", " die ", " das ", " des ", " dem ", " den ", " ein ", " eine ", " band ", " von ", " mit ", " für ", " im ", " am ", " zum ", " zur "]
        let englishWords = [" the ", " and ", " of ", " with ", " for ", " from ", " into ", " unofficial ", " cookbook ", " coloring ", " knitting ", " complete ", " collection ", " guide ", " volume ", " book "]

        let germanHits = (hasGermanChars ? 2 : 0) + germanWords.filter { padded.contains($0) }.count
        let englishHits = englishWords.filter { padded.contains($0) }.count
        if englishHits > germanHits && englishHits >= 1 {
            return "Englisch"
        }
        if germanHits > englishHits && germanHits >= 1 {
            return "Deutsch"
        }

        return fallback
    }

    private static func cleanAppleTitle(_ raw: String) -> String {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let noisySuffixes = [
            " (Enhanced Edition)",
            " (Unabridged)",
            " (German Edition)",
            " (Kindle Edition)"
        ]
        for suffix in noisySuffixes {
            if title.lowercased().hasSuffix(suffix.lowercased()) {
                title = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return title
    }

    // MARK: - 2. Deutsche Nationalbibliothek (DNB SRU)

    private func searchDNB(
        query: String,
        languageFilter: OnlineSearchLanguageFilter
    ) async -> [OnlineBookSearchResult] {
        // DNB focuses on German-speaking catalog; skip for Japanese-only searches
        if languageFilter == .japanese { return [] }

        let escaped = query.replacingOccurrences(of: "\"", with: "")
        var cql = "tit=\"\(escaped)\""
        if let dnbLang = languageFilter.dnbLanguageCode {
            cql += " and spr=\(dnbLang)"
        }

        let parsedRecords = await fetchDNBRecords(cql: cql, maxRecords: 16)
        var out: [OnlineBookSearchResult] = []
        for (idx, item) in parsedRecords.enumerated() {
            let m = item.metadata
            let subLower = m.subtitle.lowercased()
            if subLower.contains("hörbuch") || subLower.contains("tonträger") || subLower.contains("audio-cd") {
                continue
            }
            let uniqueID = item.isbn.isEmpty ? "dnb:\(idx):\(m.title.lowercased())" : "dnb:\(item.isbn)"
            out.append(OnlineBookSearchResult(
                id: uniqueID,
                isbn: item.isbn,
                title: m.title,
                originalTitle: m.originalTitle,
                subtitle: m.subtitle,
                authors: m.authors,
                publisher: m.publisher,
                publishedYear: m.publishedYear,
                language: m.language,
                pageCount: m.pageCount,
                bookType: m.bookType,
                seriesName: m.seriesName,
                volumeNumber: m.volumeNumber,
                volumeEndNumber: m.volumeEndNumber,
                coverURL: m.coverURL,
                synopsis: m.synopsis,
                source: "DNB"
            ))
        }
        return out
    }

    // MARK: - 3. Open Library Search API

    private func searchOpenLibrary(
        query: String,
        languageFilter: OnlineSearchLanguageFilter
    ) async -> [OnlineBookSearchResult] {
        var components = URLComponents(string: "https://openlibrary.org/search.json")
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "12"),
            URLQueryItem(name: "fields", value: "key,title,subtitle,author_name,publisher,first_publish_year,isbn,cover_i,number_of_pages_median,language,subject")
        ]
        if let olLang = languageFilter.openLibraryLanguageCode {
            items.append(URLQueryItem(name: "language", value: olLang))
        }
        components?.queryItems = items
        guard let url = components?.url else { return [] }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            return Self.parseOpenLibraryJSON(data: data, requestedLanguage: languageFilter.mappedLanguageName)
        } catch {
            return []
        }
    }

    public static func parseOpenLibraryJSON(
        data: Data,
        requestedLanguage: String? = nil
    ) -> [OnlineBookSearchResult] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let docs = json["docs"] as? [[String: Any]] else {
            return []
        }

        var results: [OnlineBookSearchResult] = []
        for doc in docs {
            guard let title = doc["title"] as? String, !title.isEmpty else { continue }
            let subtitle = (doc["subtitle"] as? String) ?? ""
            let authors = ((doc["author_name"] as? [String]) ?? []).prefix(2).joined(separator: ", ")
            let publisher = ((doc["publisher"] as? [String]) ?? []).first ?? ""
            let year = (doc["first_publish_year"] as? Int).map(String.init) ?? ""
            let pageCount = doc["number_of_pages_median"] as? Int
            let subjects = Array(((doc["subject"] as? [String]) ?? []).prefix(8))
            let langs = (doc["language"] as? [String]) ?? []

            let language: String
            if let req = requestedLanguage {
                // Only keep Open Library works whose title/edition matches requested language
                let hasCode = (req == "Deutsch" && langs.contains("ger"))
                    || (req == "Englisch" && langs.contains("eng"))
                    || (req == "Japanisch" && langs.contains("jpn"))
                language = hasCode ? detectLanguage(title: title, description: subtitle, fallback: req) : ISBNLookupService.mapLanguageCode(langs.first ?? "")
            } else {
                language = langs.contains("ger") ? "Deutsch" : ISBNLookupService.mapLanguageCode(langs.first ?? "")
            }

            var isbn = ""
            if let isbns = doc["isbn"] as? [String] {
                for candidate in isbns {
                    if let norm = ISBNUtils.normalize(candidate) {
                        isbn = norm
                        if requestedLanguage == "Deutsch", norm.hasPrefix("9783") {
                            break
                        }
                        if requestedLanguage != "Deutsch" {
                            break
                        }
                    }
                }
            }

            let coverURL: String
            if let coverID = doc["cover_i"] as? Int {
                coverURL = "https://covers.openlibrary.org/b/id/\(coverID)-M.jpg"
            } else if !isbn.isEmpty {
                coverURL = "https://covers.openlibrary.org/b/isbn/\(isbn)-M.jpg?default=false"
            } else {
                coverURL = ""
            }

            let key = (doc["key"] as? String) ?? UUID().uuidString
            let parsed = VolumeParser.parse(title: title, subtitle: subtitle)
            let bookType = BookTypeClassifier.classify(
                title: title,
                subtitle: subtitle,
                publisher: publisher,
                subjects: subjects,
                ddc: [],
                originalLanguage: ""
            )

            results.append(OnlineBookSearchResult(
                id: "ol:\(key)",
                isbn: isbn,
                title: title,
                originalTitle: "",
                subtitle: subtitle,
                authors: authors,
                publisher: publisher,
                publishedYear: year,
                language: language,
                pageCount: pageCount,
                bookType: bookType,
                seriesName: parsed.seriesName,
                volumeNumber: parsed.volumeStart,
                volumeEndNumber: parsed.volumeEnd,
                coverURL: coverURL,
                source: "Open Library"
            ))
        }
        return results
    }

    // MARK: - Merge, Filter, Deduplicate & Rank

    public static func mergeAndRank(
        query: String,
        languageFilter: OnlineSearchLanguageFilter = .all,
        dnb: [OnlineBookSearchResult],
        apple: [OnlineBookSearchResult],
        openLibrary: [OnlineBookSearchResult]
    ) -> [OnlineBookSearchResult] {
        var combined = dnb + apple + openLibrary

        // Apply selected language filter cleanly
        if let targetLanguage = languageFilter.mappedLanguageName {
            combined = combined.filter { item in
                item.language == targetLanguage || item.language.isEmpty
            }
        }

        var seenISBNs: Set<String> = []
        var seenTitleAuthorKeys: Set<String> = []
        var deduped: [OnlineBookSearchResult] = []

        for item in combined {
            if !item.isbn.isEmpty {
                if seenISBNs.contains(item.isbn) { continue }
                seenISBNs.insert(item.isbn)
            }
            let normKey = normalizedDedupKey(title: item.title, author: item.authors)
            if seenTitleAuthorKeys.contains(normKey) { continue }
            seenTitleAuthorKeys.insert(normKey)
            deduped.append(item)
        }

        let compactQuery = compactAlnum(query)
        let queryTokens = query.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }

        let scored = deduped.map { item -> (item: OnlineBookSearchResult, score: Int) in
            var score = 0
            let compactTitle = compactAlnum(item.title)
            let lowerTitle = item.title.lowercased()
            let lowerAuthor = item.authors.lowercased()

            if !compactQuery.isEmpty && compactTitle.contains(compactQuery) {
                score += 60
                if compactTitle.hasPrefix(compactQuery) {
                    score += 20
                }
            }
            for token in queryTokens {
                if lowerTitle.contains(token) { score += 15 }
                if lowerAuthor.contains(token) { score += 10 }
            }
            if !item.coverURL.isEmpty { score += 18 }
            if !item.isbn.isEmpty { score += 14 }
            if let wanted = languageFilter.mappedLanguageName {
                if item.language == wanted { score += 16 }
            } else if item.language == "Deutsch" {
                score += 10
            }
            if !item.authors.isEmpty { score += 8 }
            if item.source == "DNB" && !item.isbn.isEmpty { score += 10 }
            let secondaryHints = ["vergleich", "betrachtung", "analyse", "cookbook", "coloring", "knitting", "quiz", "inoffiziell", "unofficial"]
            if secondaryHints.contains(where: { lowerTitle.contains($0) }) {
                score -= 30
            }
            return (item, score)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.title.localizedCaseInsensitiveCompare(rhs.item.title) == .orderedAscending
            }
            .prefix(25)
            .map(\.item)
    }

    private static func normalizedDedupKey(title: String, author: String) -> String {
        let t = compactAlnum(title)
        let a = compactAlnum(author.components(separatedBy: ",").first ?? author)
        return "\(t)|\(a.prefix(12))"
    }

    private static func compactAlnum(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }
}
