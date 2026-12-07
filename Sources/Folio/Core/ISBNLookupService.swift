import Foundation

public struct BookMetadataResult {
    public var title: String
    public var originalTitle: String = ""
    public var subtitle: String
    public var authors: String
    public var publisher: String
    public var publishedYear: String
    public var language: String
    public var pageCount: Int?
    public var bookType: BookType
    public var seriesName: String
    public var volumeNumber: Double?
    public var volumeEndNumber: Double?
    public var coverURL: String
    public var coverData: Data?
    public var synopsis: String = ""
    public var synopsisURL: String = ""
    public var source: String
}

public final class ISBNLookupService {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 18
        config.httpAdditionalHeaders = [
            "User-Agent": "Folio-macOS/1.0 (Personal Book Inventory)"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Runs a multi-source cascade optimized for DACH + international books & mangas:
    /// 1. Deutsche Nationalbibliothek (DNB SRU MARC21-xml)
    /// 2. Schweizerische Nationalbibliothek Helveticat (SRU MARC21-xml, e.g. KAZÉ/Swiss ISBNs)
    /// 3. K10plus Verbundkatalog (SRU MARC21-xml)
    /// 4. Österreichische Nationalbibliothek (ÖNB SRU MARC21-xml)
    /// 5. Google Books API
    /// 6. Open Library API
    /// Plus automatic cover download (DNB MVB -> Google -> Open Library).
    public func lookup(isbn: String) async -> BookMetadataResult? {
        var result: BookMetadataResult? = await lookupDNB(isbn: isbn)

        // DACH catalog fallbacks (Swiss / German-regional / Austrian) before international APIs
        if result == nil {
            result = await lookupHelveticat(isbn: isbn)
        }
        if result == nil {
            result = await lookupK10plus(isbn: isbn)
        }
        if result == nil {
            result = await lookupOENB(isbn: isbn)
        }

        // If DACH catalogs didn't find the book, try Google Books then Open Library
        if result == nil {
            result = await lookupGoogleBooks(isbn: isbn)
        }
        if result == nil {
            result = await lookupOpenLibrary(isbn: isbn)
        }

        // Enrich series & volume via Wikidata when DNB/Google/OpenLibrary didn't provide one
        // (catches novels without numbers in the title, e.g. "Harry Potter und der Stein der Weisen", "Der Name des Windes")
        if var found = result {
            if found.seriesName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let wiki = await WikidataSeriesService.shared.lookupBookSeries(
                    title: found.title,
                    originalTitle: found.originalTitle,
                    author: found.authors
                ) {
                    found.seriesName = wiki.seriesName
                    if found.volumeNumber == nil {
                        found.volumeNumber = wiki.volumeNumber
                    }
                    if !found.source.contains("Wikidata") {
                        found.source += " + Wikidata"
                    }
                }
            }

            if found.synopsis.isEmpty {
                if let fetchedSynopsis = await SynopsisLookupService().fetchSynopsis(
                    isbn: isbn,
                    title: found.title,
                    author: found.authors,
                    language: found.language,
                    dnbInhaltstextURL: found.synopsisURL
                ) {
                    found.synopsis = fetchedSynopsis
                }
            }

            let coverCandidates = buildCoverCandidates(isbn: isbn, primaryURL: found.coverURL)
            for candidate in coverCandidates {
                if let data = await downloadImageData(from: candidate) {
                    found.coverURL = candidate
                    found.coverData = data
                    break
                }
            }
            return found
        }

        return nil
    }

    /// Downloads cover image data using the best available candidate (primary URL -> DNB MVB -> Open Library).
    public func fetchCoverData(isbn: String, primaryURL: String) async -> (url: String, data: Data)? {
        let candidates = buildCoverCandidates(isbn: isbn, primaryURL: primaryURL)
        for candidate in candidates {
            if let data = await downloadImageData(from: candidate) {
                return (candidate, data)
            }
        }
        return nil
    }

    private func buildCoverCandidates(isbn: String, primaryURL: String) -> [String] {
        var list: [String] = []
        if !primaryURL.isEmpty {
            list.append(primaryURL)
        }
        if !isbn.isEmpty {
            let dnbCover = "https://portal.dnb.de/opac/mvb/cover?isbn=\(isbn)"
            if !list.contains(dnbCover) {
                list.append(dnbCover)
            }
            let olCover = "https://covers.openlibrary.org/b/isbn/\(isbn)-L.jpg?default=false"
            if !list.contains(olCover) {
                list.append(olCover)
            }
        }
        return list
    }

    private func downloadImageData(from urlString: String) async -> Data? {
        let secure = urlString.replacingOccurrences(of: "http://", with: "https://")
        guard let url = URL(string: secure) else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  data.count > 1200 else { // Filter out 1x1 spacer GIFs/PNGs
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    // MARK: - 1. Deutsche Nationalbibliothek & DACH SRU Catalogs (MARC21-xml)

    private func lookupDNB(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://services.dnb.de/sru/dnb?version=1.1&operation=searchRetrieve&query=num%3D\(isbn)&recordSchema=MARC21-xml&maximumRecords=3",
            isbn: isbn,
            sourceName: "DNB"
        )
    }

    private func lookupHelveticat(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://nb-helveticat.alma.exlibrisgroup.com/view/sru/41SNL_51_INST?version=1.2&operation=searchRetrieve&query=alma.isbn%3D\(isbn)&maximumRecords=3",
            isbn: isbn,
            sourceName: "Helveticat (CH)"
        )
    }

    private func lookupK10plus(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://sru.k10plus.de/opac-de-627?version=1.1&operation=searchRetrieve&query=pica.isb%3D\(isbn)&maximumRecords=3&recordSchema=marcxml",
            isbn: isbn,
            sourceName: "K10plus"
        )
    }

    private func lookupOENB(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://obv-at-oenb.alma.exlibrisgroup.com/view/sru/43ACC_ONB?version=1.2&operation=searchRetrieve&query=alma.isbn%3D\(isbn)&maximumRecords=3",
            isbn: isbn,
            sourceName: "ÖNB (AT)"
        )
    }

    private func lookupMARCSRU(urlString: String, isbn: String, sourceName: String) async -> BookMetadataResult? {
        guard let url = URL(string: urlString) else {
            return nil
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return DNBParser.parse(xmlData: data, isbn: isbn, sourceName: sourceName)
        } catch {
            return nil
        }
    }

    // MARK: - 2. Google Books API

    private func lookupGoogleBooks(isbn: String) async -> BookMetadataResult? {
        guard let url = URL(string: "https://www.googleapis.com/books/v1/volumes?q=isbn:\(isbn)&maxResults=3") else {
            return nil
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]],
                  let first = items.first,
                  let info = first["volumeInfo"] as? [String: Any] else {
                return nil
            }

            let rawTitle = (info["title"] as? String) ?? ""
            guard !rawTitle.isEmpty else { return nil }
            let subtitle = (info["subtitle"] as? String) ?? ""
            let authorsArr = (info["authors"] as? [String]) ?? []
            let publisher = (info["publisher"] as? String) ?? ""
            let publishedDate = (info["publishedDate"] as? String) ?? ""
            let year = String(publishedDate.prefix(4)).filter { $0.isNumber }
            let langCode = (info["language"] as? String) ?? ""
            let pageCount = info["pageCount"] as? Int
            let categories = (info["categories"] as? [String]) ?? []
            let description = (info["description"] as? String) ?? ""
            let imageLinks = info["imageLinks"] as? [String: Any]
            let coverURL = ((imageLinks?["thumbnail"] as? String)
                ?? (imageLinks?["smallThumbnail"] as? String)
                ?? "")
                .replacingOccurrences(of: "http://", with: "https://")
                .replacingOccurrences(of: "zoom=1", with: "zoom=2")

            let parsed = VolumeParser.parse(title: rawTitle, subtitle: subtitle)
            let bookType = BookTypeClassifier.classify(
                title: rawTitle,
                subtitle: subtitle,
                publisher: publisher,
                subjects: categories + [description.prefix(300).description],
                ddc: [],
                originalLanguage: ""
            )

            return BookMetadataResult(
                title: rawTitle,
                subtitle: subtitle,
                authors: authorsArr.joined(separator: ", "),
                publisher: publisher,
                publishedYear: year,
                language: Self.mapLanguageCode(langCode),
                pageCount: pageCount,
                bookType: bookType,
                seriesName: parsed.seriesName,
                volumeNumber: parsed.volumeStart,
                volumeEndNumber: parsed.volumeEnd,
                coverURL: coverURL,
                coverData: nil,
                synopsis: SynopsisCleaner.clean(description),
                source: "Google Books"
            )
        } catch {
            return nil
        }
    }

    // MARK: - 3. Open Library API

    private func lookupOpenLibrary(isbn: String) async -> BookMetadataResult? {
        guard let url = URL(string: "https://openlibrary.org/api/books?bibkeys=ISBN:\(isbn)&format=json&jscmd=data") else {
            return nil
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let entry = json["ISBN:\(isbn)"] as? [String: Any] else {
                return nil
            }

            let rawTitle = (entry["title"] as? String) ?? ""
            guard !rawTitle.isEmpty else { return nil }
            let subtitle = (entry["subtitle"] as? String) ?? ""
            let authorsList = (entry["authors"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let publishersList = (entry["publishers"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let publisher = publishersList.first ?? ""
            let publishDate = (entry["publish_date"] as? String) ?? ""
            let year = publishDate.components(separatedBy: CharacterSet.decimalDigits.inverted)
                .first(where: { $0.count == 4 }) ?? ""
            let pageCount = entry["number_of_pages"] as? Int
            let subjects = (entry["subjects"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let coverDict = entry["cover"] as? [String: String]
            let coverURL = coverDict?["large"] ?? coverDict?["medium"] ?? ""
            let notes = (entry["notes"] as? String) ?? ""
            let excerptText = (entry["excerpts"] as? [[String: Any]])?.first?["text"] as? String ?? ""
            let rawSynopsis = notes.count >= excerptText.count ? notes : excerptText

            let parsed = VolumeParser.parse(title: rawTitle, subtitle: subtitle)
            let bookType = BookTypeClassifier.classify(
                title: rawTitle,
                subtitle: subtitle,
                publisher: publisher,
                subjects: subjects,
                ddc: [],
                originalLanguage: ""
            )

            return BookMetadataResult(
                title: rawTitle,
                subtitle: subtitle,
                authors: authorsList.joined(separator: ", "),
                publisher: publisher,
                publishedYear: year,
                language: "",
                pageCount: pageCount,
                bookType: bookType,
                seriesName: parsed.seriesName,
                volumeNumber: parsed.volumeStart,
                volumeEndNumber: parsed.volumeEnd,
                coverURL: coverURL,
                coverData: nil,
                synopsis: SynopsisCleaner.clean(rawSynopsis),
                source: "Open Library"
            )
        } catch {
            return nil
        }
    }

    public static func mapLanguageCode(_ raw: String) -> String {
        switch raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "ger", "deu", "de": return "Deutsch"
        case "eng", "en": return "Englisch"
        case "jpn", "ja": return "Japanisch"
        case "fre", "fra", "fr": return "Französisch"
        case "spa", "es": return "Spanisch"
        case "ita", "it": return "Italienisch"
        case "kor", "ko": return "Koreanisch"
        case "": return ""
        default: return raw.uppercased()
        }
    }
}

// MARK: - DNB MARC21-xml Parser

public final class DNBParser: NSObject, XMLParserDelegate {
    private struct DataField {
        let tag: String
        var subfields: [(code: String, value: String)] = []

        func first(_ code: String) -> String? {
            subfields.first(where: { $0.code == code })?.value
        }

        func all(_ code: String) -> [String] {
            subfields.filter { $0.code == code }.map(\.value)
        }
    }

    private var inRecordData = false
    private var inRecord = false
    private var records: [[DataField]] = []
    private var currentRecord: [DataField] = []
    private var currentField: DataField?
    private var currentSubfieldCode: String?
    private var currentText = ""

    public static func parse(xmlData: Data, isbn: String, sourceName: String = "DNB") -> BookMetadataResult? {
        let delegate = DNBParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse(), !delegate.records.isEmpty else { return nil }

        guard let fields = delegate.records.first(where: { $0.contains(where: { $0.tag == "245" }) }) else {
            return nil
        }
        return buildMetadata(from: fields, forcedISBN: isbn, sourceName: sourceName)?.metadata
    }

    /// Parses all bibliographic records in a DNB SRU search response (used for online title search).
    public static func parseAll(xmlData: Data, sourceName: String = "DNB") -> [(isbn: String, metadata: BookMetadataResult)] {
        let delegate = DNBParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse(), !delegate.records.isEmpty else { return [] }

        var results: [(isbn: String, metadata: BookMetadataResult)] = []
        for fields in delegate.records {
            if let item = buildMetadata(from: fields, forcedISBN: nil, sourceName: sourceName) {
                results.append(item)
            }
        }
        return results
    }

    private static func buildMetadata(
        from fields: [DataField],
        forcedISBN: String?,
        sourceName: String = "DNB"
    ) -> (isbn: String, metadata: BookMetadataResult)? {
        let f245 = fields.first(where: { $0.tag == "245" })
        let titleA = cleanMARC(f245?.first("a") ?? "")
        let subtitleB = cleanMARC(f245?.first("b") ?? "")
        let partNumN = cleanMARC(f245?.first("n") ?? "")
        let partTitleP = cleanMARC(f245?.first("p") ?? "")
        let originalTitle240 = cleanMARC(fields.first(where: { $0.tag == "240" })?.first("a") ?? "")

        guard !titleA.isEmpty else { return nil }

        // Resolve ISBN from 020 $a if not forced
        var resolvedISBN = forcedISBN ?? ""
        if resolvedISBN.isEmpty {
            let candidates020 = fields.filter { $0.tag == "020" }.compactMap { $0.first("a") }
            for raw in candidates020 {
                let token = raw.split(separator: " ").first.map(String.init) ?? raw
                if let norm = ISBNUtils.normalize(token) {
                    resolvedISBN = norm
                    break
                }
            }
        }

        // Check per-ISBN volume number in matching 020 $q (e.g. Helveticat multi-volume records)
        let volumeFrom020 = extractVolumeForISBN(forcedISBN, from: fields)

        // Series fields (490, 830, 800) - prefer fields that explicitly carry $v
        let f830WithV = fields.first(where: { $0.tag == "830" && !cleanMARC($0.first("v") ?? "").isEmpty })
        let f490WithV = fields.first(where: { $0.tag == "490" && !cleanMARC($0.first("v") ?? "").isEmpty })
        let f800WithV = fields.first(where: { $0.tag == "800" && !cleanMARC($0.first("v") ?? "").isEmpty })
        let f830 = f830WithV ?? fields.first(where: { $0.tag == "830" })
        let f490 = f490WithV ?? fields.first(where: { $0.tag == "490" })
        let f800 = f800WithV ?? fields.first(where: { $0.tag == "800" })

        var explicitSeries: String?
        var explicitVolume: String?

        // 1. 245 $n (e.g. "One piece" / $n "1." / $p "Das Abenteuer beginnt")
        if !partNumN.isEmpty {
            explicitSeries = titleA
            explicitVolume = partNumN
        } else if let vol020 = volumeFrom020 {
            // 2. Per-ISBN 020 $q beats volume-less genre 490 $a (e.g. Helveticat 490 "Comedy")
            explicitSeries = titleA
            explicitVolume = vol020
        } else if let f830V = f830WithV, let s830 = f830V.first("a"), !cleanMARC(s830).isEmpty {
            explicitSeries = cleanMARC(s830)
            explicitVolume = cleanMARC(f830V.first("v") ?? f490?.first("v") ?? "")
        } else if let f490V = f490WithV, let s490 = f490V.first("a"), !cleanMARC(s490).isEmpty {
            explicitSeries = clean490Series(s490)
            explicitVolume = cleanMARC(f490V.first("v") ?? "")
        } else if let f800V = f800WithV, let s800 = f800V.first("t"), !cleanMARC(s800).isEmpty {
            explicitSeries = cleanMARC(s800)
            explicitVolume = cleanMARC(f800V.first("v") ?? "")
        } else if let s830 = f830?.first("a"), !cleanMARC(s830).isEmpty {
            explicitSeries = cleanMARC(s830)
            explicitVolume = cleanMARC(f830?.first("v") ?? f490?.first("v") ?? "")
        } else if let s490 = f490?.first("a"), !cleanMARC(s490).isEmpty {
            explicitSeries = clean490Series(s490)
            explicitVolume = cleanMARC(f490?.first("v") ?? "")
        } else if let s800 = f800?.first("t"), !cleanMARC(s800).isEmpty {
            explicitSeries = cleanMARC(s800)
            explicitVolume = cleanMARC(f800?.first("v") ?? "")
        }

        // Compose nice human-readable display title
        let displayTitle: String
        let displaySubtitle: String
        if !partTitleP.isEmpty && !partNumN.isEmpty {
            displayTitle = "\(titleA) – \(partTitleP)"
            displaySubtitle = subtitleB
        } else if !partTitleP.isEmpty {
            displayTitle = "\(titleA): \(partTitleP)"
            displaySubtitle = subtitleB
        } else {
            displayTitle = titleA
            displaySubtitle = subtitleB
        }

        // Authors (100 $a, fallback 700 $a)
        let authorFields = fields.filter { $0.tag == "100" || $0.tag == "700" }
        var authorNames: [String] = []
        for af in authorFields {
            // Skip translators / editors in 700 if we already have an author
            let role = (af.first("4") ?? "").lowercased()
            if af.tag == "700" && !authorNames.isEmpty && role != "aut" && role != "ill" && role != "art" {
                continue
            }
            if let rawAuthor = af.first("a"), !rawAuthor.isEmpty {
                let normalized = normalizeMARCAuthor(rawAuthor)
                if !authorNames.contains(normalized) {
                    authorNames.append(normalized)
                }
            }
        }

        // Publisher & Year (264 or 260) - strip brackets like "[20]23"
        let pubField = fields.first(where: { $0.tag == "264" }) ?? fields.first(where: { $0.tag == "260" })
        let publisher = cleanMARC(pubField?.first("b") ?? "")
        let rawYear = (pubField?.first("c") ?? "")
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
        var year = rawYear.components(separatedBy: CharacterSet.decimalDigits.inverted)
            .first(where: { $0.count == 4 }) ?? ""

        // Language & Original Language (041)
        let f041 = fields.first(where: { $0.tag == "041" })
        let lang = ISBNLookupService.mapLanguageCode(f041?.first("a") ?? "ger")
        let origLang = (f041?.first("h") ?? "").lowercased()

        // Page count (300 $a e.g. "205 S." or "384 Seiten")
        let f300 = fields.first(where: { $0.tag == "300" })?.first("a") ?? ""
        var pageCount: Int? = f300
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .compactMap { Int($0) }
            .first(where: { $0 >= 10 && $0 <= 5000 })

        // Per-volume 505 $a overrides for multi-volume records (e.g. Helveticat "1: [2019]. - 187 Seiten")
        if let vol020 = volumeFrom020,
           let volInt = extractLeadingInt(from: vol020) {
            let perVol = extractPerVolume505Info(volumeNumber: volInt, from: fields)
            if let volYear = perVol.year {
                year = volYear
            }
            if pageCount == nil, let volPages = perVol.pageCount {
                pageCount = volPages
            }
        }

        // DDC classification (082 $a) & Subjects (650/655/689 $a)
        let ddcCodes = fields.filter { $0.tag == "082" }.compactMap { $0.first("a") }
        let subjects = fields
            .filter { $0.tag == "650" || $0.tag == "655" || $0.tag == "689" }
            .flatMap { $0.all("a") }

        // Synopsis from MARC21 520 ($a / $b) and Inhaltstext link in 856 ($3 + $u)
        let raw520 = fields
            .filter { $0.tag == "520" }
            .map { [$0.first("a"), $0.first("b")].compactMap { $0 }.joined(separator: " ") }
            .joined(separator: "\n\n")
        let dnbSynopsis = SynopsisCleaner.clean(raw520)

        var inhaltstextURL = ""
        for f856 in fields where f856.tag == "856" {
            let label = (f856.first("3") ?? "").lowercased()
            let urlVal = (f856.first("u") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !urlVal.isEmpty else { continue }
            if label.contains("inhaltstext") || label.contains("klappentext") || label.contains("beschreibung") {
                inhaltstextURL = urlVal
                break
            }
        }

        let parsed = VolumeParser.parse(
            title: displayTitle,
            subtitle: displaySubtitle,
            explicitSeries: explicitSeries,
            explicitVolume: explicitVolume
        )

        let bookType = BookTypeClassifier.classify(
            title: displayTitle,
            subtitle: displaySubtitle,
            publisher: publisher,
            subjects: subjects,
            ddc: ddcCodes,
            originalLanguage: origLang
        )

        let coverURL = resolvedISBN.isEmpty ? "" : "https://portal.dnb.de/opac/mvb/cover?isbn=\(resolvedISBN)"
        let result = BookMetadataResult(
            title: displayTitle,
            originalTitle: originalTitle240,
            subtitle: displaySubtitle,
            authors: authorNames.joined(separator: ", "),
            publisher: publisher,
            publishedYear: year,
            language: lang,
            pageCount: pageCount,
            bookType: bookType,
            seriesName: parsed.seriesName,
            volumeNumber: parsed.volumeStart,
            volumeEndNumber: parsed.volumeEnd,
            coverURL: coverURL,
            coverData: nil,
            synopsis: dnbSynopsis,
            synopsisURL: inhaltstextURL,
            source: sourceName
        )
        return (isbn: resolvedISBN, metadata: result)
    }

    private static func clean490Series(_ raw: String) -> String {
        let cleaned = cleanMARC(raw)
        if let range = cleaned.range(of: " / ") {
            return String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned
    }

    private static func extractVolumeForISBN(_ forcedISBN: String?, from fields: [DataField]) -> String? {
        guard let target = forcedISBN, let normTarget = ISBNUtils.normalize(target) else { return nil }
        for f020 in fields where f020.tag == "020" {
            let candidatesA = f020.all("a")
            let matchesISBN = candidatesA.contains { rawA in
                let token = rawA.split(separator: " ").first.map(String.init) ?? rawA
                return ISBNUtils.normalize(token) == normTarget
            }
            guard matchesISBN else { continue }
            for q in f020.all("q") {
                if let vol = extractVolumeFrom020Q(q) {
                    return vol
                }
            }
        }
        return nil
    }

    static func extractVolumeFrom020Q(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("(") && s.hasSuffix(")") && s.count >= 2 {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !s.isEmpty else { return nil }
        let lower = s.lowercased()
        let rejectTerms = ["eur", "chf", "dm", "€", "$", "behältnis", "schuber", "kassette", "set"]
        if rejectTerms.contains(where: { lower.contains($0) }) {
            return nil
        }
        let pattern = #"^(?:(?:band|bd\.?|vol\.?|volume|teil|t\.?)\s*)?(\d{1,3}(?:\s*[-–]\s*\d{1,3})?)\.?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        let ns = s as NSString
        guard let match = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: " ", with: "")
    }

    private static func extractLeadingInt(from volumeString: String) -> Int? {
        let digits = volumeString.prefix(while: { $0.isNumber })
        return digits.isEmpty ? nil : Int(digits)
    }

    private static func extractPerVolume505Info(volumeNumber: Int, from fields: [DataField]) -> (year: String?, pageCount: Int?) {
        let prefixPattern = #"^(?:(?:band|bd\.?)\s*)?\#(volumeNumber)\s*:\s*(.+)$"#
        guard let lineRegex = try? NSRegularExpression(pattern: prefixPattern, options: .caseInsensitive) else {
            return (nil, nil)
        }
        for f505 in fields where f505.tag == "505" {
            for rawA in f505.all("a") {
                let line = rawA.trimmingCharacters(in: .whitespacesAndNewlines)
                let ns = line as NSString
                guard let match = lineRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                      match.numberOfRanges >= 2 else {
                    continue
                }
                let rest = ns.substring(with: match.range(at: 1))
                    .replacingOccurrences(of: "[", with: "")
                    .replacingOccurrences(of: "]", with: "")
                let year = rest.components(separatedBy: CharacterSet.decimalDigits.inverted)
                    .first(where: { $0.count == 4 && ($0.hasPrefix("19") || $0.hasPrefix("20")) })
                var pages: Int?
                if let pageRegex = try? NSRegularExpression(pattern: #"(\d{2,4})\s*(?:Seiten|S\.|pages|p\.)"#, options: .caseInsensitive),
                   let pMatch = pageRegex.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)),
                   pMatch.numberOfRanges >= 2 {
                    let val = Int((rest as NSString).substring(with: pMatch.range(at: 1)))
                    if let val, (10...5000).contains(val) {
                        pages = val
                    }
                }
                return (year, pages)
            }
        }
        return (nil, nil)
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

    // MARK: XMLParserDelegate

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "recordData" {
            inRecordData = true
        } else if local == "record" && (attributeDict["type"] == "Bibliographic" || inRecordData) {
            inRecord = true
            currentRecord = []
        } else if inRecord && local == "datafield", let tag = attributeDict["tag"] {
            currentField = DataField(tag: tag)
        } else if inRecord && currentField != nil && local == "subfield", let code = attributeDict["code"] {
            currentSubfieldCode = code
            currentText = ""
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentSubfieldCode != nil {
            currentText += string
        }
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "subfield", let code = currentSubfieldCode {
            currentField?.subfields.append((code: code, value: currentText))
            currentSubfieldCode = nil
            currentText = ""
        } else if local == "datafield", let field = currentField {
            currentRecord.append(field)
            currentField = nil
        } else if local == "record" && inRecord {
            records.append(currentRecord)
            currentRecord = []
            inRecord = false
        } else if local == "recordData" {
            inRecordData = false
        }
    }
}

// MARK: - Smart Book Type Classifier (8 main types + Sonstiges)

public enum BookTypeClassifier {
    public static func classify(
        title: String,
        subtitle: String,
        publisher: String,
        subjects: [String],
        ddc: [String],
        originalLanguage: String
    ) -> BookType {
        let pub = publisher.lowercased()
        let haystack = ([title, subtitle, publisher] + subjects).joined(separator: " ").lowercased()
        let isDDC741 = ddc.contains { $0.hasPrefix("741.5") }

        // 1. Light Novel (check before Manga because some manga publishers also publish Light Novels)
        if haystack.contains("light novel") || haystack.contains("light-novel") || pub.contains("jnc nina") || pub.contains("dokico") && haystack.contains("novel") {
            return .lightNovel
        }

        // 2. Manga
        let mangaPublishers = [
            "carlsen manga", "tokyopop", "egmont manga", "altraverse", "manga cult",
            "hayabusa", "crunchyroll", "kazé manga", "kaze manga", "panini manga",
            "planet manga", "viz media", "kodansha", "shonen jump", "papertoons", "manlin", "c lines"
        ]
        if mangaPublishers.contains(where: { pub.contains($0) })
            || haystack.contains("manga")
            || haystack.contains("manhwa")
            || haystack.contains("manhua")
            || (isDDC741 && (originalLanguage == "jpn" || originalLanguage == "kor")) {
            return .manga
        }

        // 3. Comic & Graphic Novel
        let comicPublishers = ["splitter", "marvel", "dc comics", "panini comics", "cross cult", "reprodukt", "ehapa", "schreiber & leser"]
        if isDDC741
            || comicPublishers.contains(where: { pub.contains($0) })
            || haystack.contains("graphic novel")
            || haystack.contains("comic")
            || haystack.contains("bildergeschichte") {
            return .comic
        }

        // 4. Krimi & Thriller
        let crimeTerms = ["krimi", "kriminalroman", "thriller", "detektiv", "kommissar", "mord", "mystery", "suspense", "crime"]
        if crimeTerms.contains(where: { haystack.contains($0) }) {
            return .krimiThriller
        }

        // 5. Fantasy & Sci-Fi
        let fantasyTerms = ["fantasy", "science-fiction", "science fiction", "sci-fi", "dystopie", "dystopia", "weltraum", "drachen", "magie", "cyberpunk", "romantasy"]
        if fantasyTerms.contains(where: { haystack.contains($0) }) {
            return .fantasySciFi
        }

        // 6. Kinderbuch
        let kidsPublishers = [
            "oetinger", "ravensburger", "thienemann", "loewe", "arsedition", "ars edition",
            "coppenrath", "schneiderbuch", "nordsüd", "nordsued", "dressler", "beltz & gelberg",
            "magellan", "arena verlag", "tulipan", "moritz verlag", "ellermann"
        ]
        let kidsTerms = [
            "kinderbuch", "kinderbücher", "bilderbuch", "pappbilderbuch", "vorlesebuch",
            "erstleser", "erstlesebuch", "kindergeschichte", "kinder- und jugendliteratur",
            "ab 2 jahren", "ab 3 jahren", "ab 4 jahren", "ab 5 jahren", "ab 6 jahren",
            "ab 7 jahren", "ab 8 jahren", "ab 9 jahren", "ab 10 jahren",
            "children's", "picture book", "juvenile fiction"
        ]
        let isKidsDDC = ddc.contains { $0.uppercased() == "K" }
        if isKidsDDC
            || kidsPublishers.contains(where: { pub.contains($0) })
            || kidsTerms.contains(where: { haystack.contains($0) }) {
            return .kinderbuch
        }

        // 7. Biografie & Geschichte
        let bioTerms = ["biografie", "biographie", "autobiografie", "memoiren", "geschichte", "history", "zeitgeschichte", "weltkrieg", "antike", "mittelalter"]
        let isHistoryDDC = ddc.contains { $0.hasPrefix("9") }
        if bioTerms.contains(where: { haystack.contains($0) }) || isHistoryDDC {
            return .biografieGeschichte
        }

        // 7. Sachbuch & Ratgeber
        let nonFictionTerms = ["sachbuch", "ratgeber", "handbuch", "lehrbuch", "programmierung", "wissenschaft", "psychologie", "wirtschaft", "finanzen", "philosophie", "medizin", "kochbuch", "guide", "non-fiction"]
        let isNonFictionDDC = ddc.contains { code in
            guard let first = code.first else { return false }
            return ["0", "1", "2", "3", "4", "5", "6"].contains(first)
        }
        if nonFictionTerms.contains(where: { haystack.contains($0) }) || isNonFictionDDC {
            return .sachbuch
        }

        // 8. Roman / Belletristik
        let novelTerms = ["roman", "belletristik", "erzählung", "fiction", "novelle", "literatur"]
        let isFictionDDC = ddc.contains { $0.hasPrefix("8") || $0.uppercased() == "B" }
        if novelTerms.contains(where: { haystack.contains($0) }) || isFictionDDC {
            return .roman
        }

        return .sonstiges
    }
}
