import Foundation

public enum ISBNRegion: String, Equatable, Sendable {
    case dach
    case francophone
    case english
    case japan
    case netherlands
    case sweden
    case norway
    case poland
    case international

    public var defaultLanguageCode: String {
        switch self {
        case .dach: return "ger"
        case .francophone: return "fre"
        case .english: return "eng"
        case .japan: return "jpn"
        case .netherlands: return "dut"
        case .sweden: return "swe"
        case .norway: return "nor"
        case .poland: return "pol"
        case .international: return ""
        }
    }

    public static func detect(isbn: String) -> ISBNRegion {
        let digits = ISBNUtils.normalize(isbn) ?? isbn.filter { $0.isNumber || $0 == "X" || $0 == "x" }.uppercased()
        guard digits.count >= 5 else { return .international }
        if digits.hasPrefix("9783") { return .dach }
        if digits.hasPrefix("9782") || digits.hasPrefix("97910") { return .francophone }
        if digits.hasPrefix("9780") || digits.hasPrefix("9781") { return .english }
        if digits.hasPrefix("9784") { return .japan }
        if digits.hasPrefix("97890") || digits.hasPrefix("97894") { return .netherlands }
        if digits.hasPrefix("97891") { return .sweden }
        if digits.hasPrefix("97882") { return .norway }
        if digits.hasPrefix("97883") { return .poland }
        return .international
    }

    public var catalogWaves: [[ISBNLookupSource]] {
        switch self {
        case .dach:
            return [[.dnb], [.oevk], [.helveticat, .swisscovery, .k10plus, .hbz, .oenb], [.jpc, .googleBooks, .openLibrary, .loc]]
        case .francophone:
            return [[.dnb], [.oevk], [.helveticat, .swisscovery, .bnf], [.k10plus, .oenb, .jpc, .googleBooks, .openLibrary, .loc]]
        case .english:
            return [[.loc, .openLibrary], [.dnb, .oevk, .k10plus, .helveticat, .swisscovery], [.jpc, .googleBooks]]
        case .japan:
            return [[.openbd], [.dnb, .oevk, .k10plus, .jpc, .openLibrary, .loc, .googleBooks]]
        case .netherlands:
            return [[.kbNL], [.dnb, .oevk, .k10plus, .openLibrary, .jpc, .googleBooks, .loc]]
        case .sweden:
            return [[.librisSE], [.dnb, .k10plus, .openLibrary, .jpc, .googleBooks, .loc]]
        case .norway:
            return [[.bibsysNO], [.dnb, .k10plus, .openLibrary, .jpc, .googleBooks, .loc]]
        case .poland:
            return [[.bnPL], [.dnb, .k10plus, .openLibrary, .jpc, .googleBooks, .loc]]
        case .international:
            return [[.dnb, .oevk, .helveticat, .swisscovery, .k10plus, .oenb], [.loc, .bnf, .jpc, .openLibrary, .googleBooks]]
        }
    }
}

public enum ISBNLookupSource: String, Equatable, Sendable {
    case dnb
    case oevk
    case helveticat
    case swisscovery
    case k10plus
    case hbz
    case oenb
    case bnf
    case loc
    case openbd
    case kbNL
    case librisSE
    case bibsysNO
    case bnPL
    case jpc
    case googleBooks
    case openLibrary
}

public struct BookMetadataResult: Sendable {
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

public final class ISBNLookupService: @unchecked Sendable {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 7
        config.timeoutIntervalForResource = 12
        config.httpAdditionalHeaders = [
            "User-Agent": "Folio-macOS/1.0 (Personal Book Inventory)"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Runs a region-aware tiered parallel-wave lookup across DACH & international national libraries:
    /// inspects the ISBN-13 registration-group prefix (`978-3`, `978-2`, `978-0/1`, `978-4`, `978-90/94`,
    /// `978-91`, `978-82`, `978-83`, etc.) and queries matching catalogs (DNB, ÖVK, Helveticat, Swisscovery,
    /// K10plus, HBZ, ÖNB, BnF, Library of Congress, openBD, KB NL, Libris SE, Bibsys NO, BN PL)
    /// plus Google Books & Open Library fallbacks and automatic cover download.
    public func lookup(isbn: String) async -> BookMetadataResult? {
        let cleanISBN = ISBNUtils.normalize(isbn) ?? isbn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanISBN.isEmpty else { return nil }

        let region = ISBNRegion.detect(isbn: cleanISBN)
        var result: BookMetadataResult?

        for wave in region.catalogWaves {
            if wave.count == 1 {
                result = await fetchFromSource(wave[0], isbn: cleanISBN)
            } else {
                result = await withTaskGroup(of: (Int, BookMetadataResult?).self) { group in
                    for (idx, source) in wave.enumerated() {
                        group.addTask {
                            let res = await self.fetchFromSource(source, isbn: cleanISBN)
                            return (idx, res)
                        }
                    }
                    var finished: Set<Int> = []
                    var hits: [Int: BookMetadataResult] = [:]
                    for await (idx, res) in group {
                        finished.insert(idx)
                        if let res {
                            hits[idx] = res
                        }
                        if let minHit = hits.keys.min(),
                           (0..<minHit).allSatisfy({ finished.contains($0) }) {
                            group.cancelAll()
                            return hits[minHit]
                        }
                    }
                    if let minHit = hits.keys.min() {
                        return hits[minHit]
                    }
                    return nil
                }
            }
            if result != nil {
                break
            }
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

    private func fetchFromSource(_ source: ISBNLookupSource, isbn: String) async -> BookMetadataResult? {
        switch source {
        case .dnb: return await lookupDNB(isbn: isbn)
        case .oevk: return await lookupOEVK(isbn: isbn)
        case .helveticat: return await lookupHelveticat(isbn: isbn)
        case .swisscovery: return await lookupSwisscovery(isbn: isbn)
        case .k10plus: return await lookupK10plus(isbn: isbn)
        case .hbz: return await lookupHBZ(isbn: isbn)
        case .oenb: return await lookupOENB(isbn: isbn)
        case .bnf: return await lookupBnF(isbn: isbn)
        case .loc: return await lookupLoC(isbn: isbn)
        case .openbd: return await lookupOpenBD(isbn: isbn)
        case .kbNL: return await lookupKBNL(isbn: isbn)
        case .librisSE: return await lookupLibrisSE(isbn: isbn)
        case .bibsysNO: return await lookupBibsysNO(isbn: isbn)
        case .bnPL: return await lookupBNPL(isbn: isbn)
        case .jpc: return await lookupJPC(isbn: isbn)
        case .googleBooks: return await lookupGoogleBooks(isbn: isbn)
        case .openLibrary: return await lookupOpenLibrary(isbn: isbn)
        }
    }

    // MARK: - 1. DACH & International SRU Catalogs (MARC21-xml)

    private func lookupDNB(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://services.dnb.de/sru/dnb?version=1.1&operation=searchRetrieve&query=num%3D\(isbn)&recordSchema=MARC21-xml&maximumRecords=5",
            isbn: isbn,
            sourceName: "DNB"
        )
    }

    private func lookupOEVK(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://sru.k10plus.de/oevk?version=1.1&operation=searchRetrieve&query=pica.isb%3D\(isbn)&maximumRecords=5&recordSchema=marcxml",
            isbn: isbn,
            sourceName: "ÖVK (ÖB)"
        )
    }

    private func lookupHelveticat(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://nb-helveticat.alma.exlibrisgroup.com/view/sru/41SNL_51_INST?version=1.2&operation=searchRetrieve&query=alma.isbn%3D\(isbn)&maximumRecords=5",
            isbn: isbn,
            sourceName: "Helveticat (CH)"
        )
    }

    private func lookupSwisscovery(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://swisscovery.slsp.ch/view/sru/41SLSP_NETWORK?version=1.2&operation=searchRetrieve&query=alma.isbn%3D\(isbn)&maximumRecords=5",
            isbn: isbn,
            sourceName: "Swisscovery (CH)"
        )
    }

    private func lookupK10plus(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://sru.k10plus.de/opac-de-627?version=1.1&operation=searchRetrieve&query=pica.isb%3D\(isbn)&maximumRecords=5&recordSchema=marcxml",
            isbn: isbn,
            sourceName: "K10plus"
        )
    }

    private func lookupHBZ(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://hbz-network.alma.exlibrisgroup.com/view/sru/49HBZ_NETWORK?version=1.2&operation=searchRetrieve&query=alma.isbn%3D\(isbn)&maximumRecords=5",
            isbn: isbn,
            sourceName: "HBZ (NRW)"
        )
    }

    private func lookupOENB(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://obv-at-oenb.alma.exlibrisgroup.com/view/sru/43ACC_ONB?version=1.2&operation=searchRetrieve&query=alma.isbn%3D\(isbn)&maximumRecords=5",
            isbn: isbn,
            sourceName: "ÖNB (AT)"
        )
    }

    private func lookupLoC(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://lx2.loc.gov/sru/LCDB?version=1.1&operation=searchRetrieve&query=bath.isbn%3D\(isbn)&recordSchema=marcxml&maximumRecords=5",
            isbn: isbn,
            sourceName: "Library of Congress (US)"
        )
    }

    private func lookupBibsysNO(isbn: String) async -> BookMetadataResult? {
        await lookupMARCSRU(
            urlString: "https://bibsys.alma.exlibrisgroup.com/view/sru/47BIBSYS_NETWORK?version=1.2&operation=searchRetrieve&query=alma.isbn%3D\(isbn)&maximumRecords=5",
            isbn: isbn,
            sourceName: "Bibsys (NO)"
        )
    }

    private func lookupBnF(isbn: String) async -> BookMetadataResult? {
        await lookupDublinCoreSRU(
            urlString: "https://catalogue.bnf.fr/api/SRU?version=1.2&operation=searchRetrieve&query=bib.isbn%20all%20%22\(isbn)%22&recordSchema=dublincore&maximumRecords=5",
            isbn: isbn,
            sourceName: "BnF (FR)"
        )
    }

    private func lookupKBNL(isbn: String) async -> BookMetadataResult? {
        await lookupDublinCoreSRU(
            urlString: "https://jsru.kb.nl/sru/sru?x-collection=GGC&version=1.2&operation=searchRetrieve&query=dc.identifier%3D\(isbn)&maximumRecords=5",
            isbn: isbn,
            sourceName: "KB (NL)"
        )
    }

    private func lookupDublinCoreSRU(urlString: String, isbn: String, sourceName: String) async -> BookMetadataResult? {
        guard let url = URL(string: urlString) else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return DublinCoreSRUParser.parse(xmlData: data, isbn: isbn, sourceName: sourceName)
        } catch {
            return nil
        }
    }

    private func lookupOpenBD(isbn: String) async -> BookMetadataResult? {
        guard let url = URL(string: "https://api.openbd.jp/v1/get?isbn=\(isbn)") else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return Self.parseOpenBD(data: data, isbn: isbn)
        } catch {
            return nil
        }
    }

    private func lookupLibrisSE(isbn: String) async -> BookMetadataResult? {
        guard let url = URL(string: "https://libris.kb.se/xsearch?query=ISBN:\(isbn)&format=json") else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return Self.parseLibrisSE(data: data, isbn: isbn)
        } catch {
            return nil
        }
    }

    private func lookupBNPL(isbn: String) async -> BookMetadataResult? {
        guard let url = URL(string: "https://data.bn.org.pl/api/institutions/bibs.json?isbnIssn=\(isbn)") else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return Self.parseBNPoland(data: data, isbn: isbn)
        } catch {
            return nil
        }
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
        case "ger", "deu", "de", "deutsch": return "Deutsch"
        case "eng", "en", "englisch": return "Englisch"
        case "jpn", "ja", "japanisch": return "Japanisch"
        case "fre", "fra", "fr", "französisch": return "Französisch"
        case "spa", "es", "spanisch": return "Spanisch"
        case "ita", "it", "italienisch": return "Italienisch"
        case "kor", "ko", "koreanisch": return "Koreanisch"
        case "dut", "nld", "nl", "nederlands", "niederländisch": return "Niederländisch"
        case "swe", "sv", "svenska", "schwedisch": return "Schwedisch"
        case "nor", "nob", "nno", "no", "norsk", "norwegisch": return "Norwegisch"
        case "pol", "pl", "polski", "polnisch": return "Polnisch"
        case "chi", "zho", "zh", "chinesisch": return "Chinesisch"
        case "por", "pt", "portugiesisch": return "Portugiesisch"
        case "rus", "ru", "russisch": return "Russisch"
        case "", "und", "zxx", "mul", "|||": return ""
        default: return raw.uppercased()
        }
    }

    // MARK: - 4. JPC German Book-Trade Catalog (Schema.org JSON-LD)

    private func lookupJPC(isbn: String) async -> BookMetadataResult? {
        // Always use /s/<isbn> (jpc.de/robots.txt allows /s/, disallows /jpcng/books/detail/-/isbn/)
        guard let url = URL(string: "https://www.jpc.de/s/\(isbn)") else {
            return nil
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                return nil
            }
            return Self.parseJPC(html: html, isbn: isbn)
        } catch {
            return nil
        }
    }

    public static func parseJPC(html: String, isbn: String) -> BookMetadataResult? {
        let targetISBN = ISBNUtils.normalize(isbn) ?? isbn.filter { $0.isNumber || $0 == "X" || $0 == "x" }.uppercased()
        guard !targetISBN.isEmpty,
              let ldRegex = try? NSRegularExpression(
                  pattern: #"<script[^>]*type=["']application/ld\+json["'][^>]*>([\s\S]*?)</script>"#,
                  options: [.caseInsensitive]
              ) else {
            return nil
        }

        let nsHTML = html as NSString
        let matches = ldRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        var product: [String: Any]?
        var subjectOf: [String: Any]?

        for match in matches {
            guard match.numberOfRanges >= 2 else { continue }
            let rawJSON = nsHTML.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let jsonData = rawJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                continue
            }
            let objType = (obj["@type"] as? String) ?? ""
            guard objType == "Product",
                  let sub = obj["subjectOf"] as? [String: Any],
                  (sub["@type"] as? String) == "Book" else {
                continue
            }
            product = obj
            subjectOf = sub
            break
        }

        guard let product, let subjectOf else { return nil }

        // Verify GTIN/ISBN matches requested ISBN to guard against fallback redirects
        if let rawGtin = (product["gtin"] as? String) ?? (subjectOf["isbn"] as? String) {
            let trimmedGtin = rawGtin.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedGtin.isEmpty {
                let normGtin = ISBNUtils.normalize(trimmedGtin) ?? trimmedGtin.filter { $0.isNumber || $0 == "X" || $0 == "x" }.uppercased()
                guard normGtin == targetISBN else { return nil }
            }
        }

        let rawAuthorsList: [[String: Any]] = {
            if let arr = subjectOf["author"] as? [[String: Any]] { return arr }
            if let single = subjectOf["author"] as? [String: Any] { return [single] }
            return []
        }()
        let authorEntries: [(name: String, givenName: String, familyName: String)] = rawAuthorsList.compactMap { dict in
            let name = ((dict["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let given = ((dict["givenName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let family = ((dict["familyName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return (name, given, family)
        }
        let authors = authorEntries.map(\.name).joined(separator: ", ")

        let rawTitle = ((subjectOf["name"] as? String) ?? (product["name"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTitle.isEmpty else { return nil }
        let title = stripJPCAuthorPrefix(rawTitle, authors: authorEntries)

        let publisher: String = {
            if let pubDict = subjectOf["publisher"] as? [String: Any] {
                return ((pubDict["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let pubStr = subjectOf["publisher"] as? String {
                return pubStr.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return ""
        }()

        let publishedYear = extractFourDigitYear(from: (subjectOf["datePublished"] as? String) ?? "")

        let originalTitle: String = {
            if let s = subjectOf["translationOfWork"] as? String {
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let dict = subjectOf["translationOfWork"] as? [String: Any],
               let s = dict["name"] as? String {
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return ""
        }()

        var pageCount: Int?
        if let pages = subjectOf["numberOfPages"] as? Int, (10...5000).contains(pages) {
            pageCount = pages
        } else if let umfangVal = extractJPCDlValue(label: "Umfang", in: html),
                  let pageRegex = try? NSRegularExpression(pattern: #"(\d{2,4})\s*(?:Seiten|S\.|pages|p\.)"#, options: [.caseInsensitive]),
                  let m = pageRegex.firstMatch(in: umfangVal, range: NSRange(location: 0, length: (umfangVal as NSString).length)),
                  let p = Int((umfangVal as NSString).substring(with: m.range(at: 1))),
                  (10...5000).contains(p) {
            pageCount = p
        }

        let language: String = {
            if let rawLang = extractJPCDlValue(label: "Sprache", in: html) {
                let mapped = mapLanguageCode(rawLang)
                if !mapped.isEmpty { return mapped }
            }
            return mapLanguageCode(ISBNRegion.detect(isbn: targetISBN).defaultLanguageCode)
        }()

        var subjects: [String] = []
        if let rawKeywords = subjectOf["keywords"] as? [Any] {
            let opaqueCodeRegex = try? NSRegularExpression(pattern: #"^[A-Z]{2,}\d{2,}$"#)
            for item in rawKeywords {
                if let str = item as? String {
                    let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { subjects.append(trimmed) }
                } else if let dict = item as? [String: Any] {
                    if let text = (dict["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !text.isEmpty {
                        subjects.append(text)
                    }
                    if let code = (dict["code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !code.isEmpty {
                        let isOpaque: Bool = {
                            guard let opaqueCodeRegex else { return false }
                            let ns = code as NSString
                            return opaqueCodeRegex.firstMatch(in: code, range: NSRange(location: 0, length: ns.length)) != nil
                        }()
                        if !isOpaque {
                            subjects.append(code)
                        }
                    }
                }
            }
        }

        let rawCover = ((subjectOf["image"] as? String) ?? (product["image"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let coverURL = rawCover.replacingOccurrences(of: "http://", with: "https://")

        let synopsis: String = {
            guard let synRegex = try? NSRegularExpression(
                pattern: #"<h3>\s*(?:Klappentext|Beschreibung)\s*</h3>([\s\S]*?)</div>"#,
                options: [.caseInsensitive]
            ),
            let m = synRegex.firstMatch(in: html, range: NSRange(location: 0, length: nsHTML.length)),
            m.numberOfRanges >= 2 else {
                return ""
            }
            let rawSyn = nsHTML.substring(with: m.range(at: 1))
            let cleaned = SynopsisCleaner.clean(rawSyn)
            return cleaned.count >= 20 ? cleaned : ""
        }()

        let parsed = VolumeParser.parse(title: title, subtitle: "")
        let bookType = BookTypeClassifier.classify(
            title: title,
            subtitle: "",
            publisher: publisher,
            subjects: subjects,
            ddc: [],
            originalLanguage: ""
        )

        return BookMetadataResult(
            title: title,
            originalTitle: originalTitle,
            subtitle: "",
            authors: authors,
            publisher: publisher,
            publishedYear: publishedYear,
            language: language,
            pageCount: pageCount,
            bookType: bookType,
            seriesName: parsed.seriesName,
            volumeNumber: parsed.volumeStart,
            volumeEndNumber: parsed.volumeEnd,
            coverURL: coverURL,
            coverData: nil,
            synopsis: synopsis,
            source: "JPC (Buchhandel)"
        )
    }

    static func stripJPCAuthorPrefix(
        _ title: String,
        authors: [(name: String, givenName: String, familyName: String)]
    ) -> String {
        guard let colonRange = title.range(of: ": ") else { return title }
        let prefix = String(title[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = String(title[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty, !rest.isEmpty, !authors.isEmpty else { return title }

        let foldedPrefix = foldForAuthorMatch(prefix)
        for author in authors {
            let foldedName = foldForAuthorMatch(author.name)
            if foldedPrefix == foldedName {
                return rest
            }

            let commaParts = prefix.split(separator: ",", maxSplits: 1)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if commaParts.count == 2 {
                let prefixLast = foldForAuthorMatch(commaParts[0])
                let prefixFirst = foldForAuthorMatch(commaParts[1])
                guard !prefixLast.isEmpty, !prefixFirst.isEmpty else { continue }

                let authorTokens = foldedName.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                let familyFolded = foldForAuthorMatch(author.familyName)
                let givenFolded = foldForAuthorMatch(author.givenName)

                let effectiveLast = !familyFolded.isEmpty ? familyFolded : (authorTokens.last ?? "")
                let effectiveGiven = !givenFolded.isEmpty
                    ? givenFolded
                    : (authorTokens.count > 1 ? authorTokens.dropLast().joined(separator: " ") : "")

                // Case 1: "Beriko, S" -> "Scarlet Beriko", "Rowling, J K" -> "Joanne K. Rowling"
                if !effectiveLast.isEmpty && prefixLast == effectiveLast && !effectiveGiven.isEmpty {
                    let pTokens = prefixFirst.split(whereSeparator: { $0.isWhitespace || $0 == "." }).map(String.init)
                    let gTokens = effectiveGiven.split(whereSeparator: { $0.isWhitespace || $0 == "." }).map(String.init)
                    if !pTokens.isEmpty && pTokens.count <= gTokens.count &&
                        zip(pTokens, gTokens).allSatisfy({ $0.1.hasPrefix($0.0) }) {
                        return rest
                    }
                }

                // Case 2: Single-word pseudonym split as "Yoshi, T" for "Toriyoshi"
                if authorTokens.count == 1 && prefixLast.count >= 3 {
                    let compactFirst = String(prefixFirst.filter(\.isLetter))
                    if (1...3).contains(compactFirst.count) &&
                        foldedName.hasPrefix(compactFirst) &&
                        foldedName.hasSuffix(prefixLast) {
                        return rest
                    }
                }
            }
        }

        return title
    }

    private static func foldForAuthorMatch(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "de_DE"))
            .replacingOccurrences(of: ".", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func extractJPCDlValue(label: String, in html: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: label)
        let pattern = "<dt[^>]*>(?:<[^>]+>|\\s)*\(escaped):?(?:</[^>]+>|\\s)*</dt>\\s*<dd[^>]*>([\\s\\S]*?)</dd>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        let raw = ns.substring(with: match.range(at: 1))
        let stripped = raw
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return stripped.isEmpty ? nil : stripped
    }

    // MARK: - International JSON Parsers (openBD JP, Libris SE, BN PL)

    public static func parseOpenBD(data: Data, isbn: String) -> BookMetadataResult? {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let entry = arr.first(where: { $0 is [String: Any] }) as? [String: Any],
              let summary = entry["summary"] as? [String: Any] else {
            return nil
        }

        let title = ((summary["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let rawAuthor = ((summary["author"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let authors: String = {
            guard !rawAuthor.isEmpty else { return "" }
            if !rawAuthor.contains(", ") && rawAuthor.contains(",") {
                return rawAuthor
                    .components(separatedBy: .whitespaces)
                    .filter { !$0.isEmpty }
                    .map { $0.replacingOccurrences(of: ",", with: " ").trimmingCharacters(in: .whitespaces) }
                    .joined(separator: ", ")
            }
            return rawAuthor
        }()

        let publisher = ((summary["publisher"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let pubdate = ((summary["pubdate"] as? String) ?? "").filter(\.isNumber)
        let year = pubdate.count >= 4 ? String(pubdate.prefix(4)) : ""
        let rawCover = ((summary["cover"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let coverURL = rawCover.replacingOccurrences(of: "http://", with: "https://")
        let seriesField = ((summary["series"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let volumeField = ((summary["volume"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var synopsis = ""
        var pageCount: Int?
        var cCodeIsManga = false

        if let onix = entry["onix"] as? [String: Any] {
            if let collateral = onix["CollateralDetail"] as? [String: Any],
               let textContents = collateral["TextContent"] as? [[String: Any]] {
                let bestText = textContents
                    .compactMap { $0["Text"] as? String }
                    .map { SynopsisCleaner.clean($0) }
                    .max(by: { $0.count < $1.count }) ?? ""
                synopsis = bestText
            }
            if let desc = onix["DescriptiveDetail"] as? [String: Any] {
                if let extents = desc["Extent"] as? [[String: Any]] {
                    for ext in extents {
                        let extType = (ext["ExtentType"] as? String) ?? ""
                        if extType == "11" {
                            if let val = ext["ExtentValue"] as? Int, (10...5000).contains(val) {
                                pageCount = val
                            } else if let str = ext["ExtentValue"] as? String,
                                      let val = Int(str.filter(\.isNumber)), (10...5000).contains(val) {
                                pageCount = val
                            }
                        }
                    }
                }
                if let subjects = desc["Subject"] as? [[String: Any]] {
                    for subj in subjects {
                        if let code = subj["SubjectCode"] as? String,
                           code.hasSuffix("79") || code.hasPrefix("9979") || code.hasPrefix("0979") {
                            cCodeIsManga = true
                        }
                    }
                }
            }
        }

        let parsed = VolumeParser.parse(
            title: title,
            subtitle: "",
            explicitSeries: nil,
            explicitVolume: volumeField.isEmpty ? nil : volumeField
        )
        let finalSeries = !parsed.seriesName.isEmpty ? parsed.seriesName : seriesField
        let mangaKeywords = ["コミックス", "コミック", "ジャンプ", "マガジン", "サンデー", "マンガ", "漫画"]
        var subjects: [String] = []
        if !seriesField.isEmpty { subjects.append(seriesField) }
        if cCodeIsManga || mangaKeywords.contains(where: { seriesField.contains($0) || title.contains($0) }) {
            subjects.append("manga")
        }

        let bookType = BookTypeClassifier.classify(
            title: title,
            subtitle: "",
            publisher: publisher,
            subjects: subjects,
            ddc: [],
            originalLanguage: "jpn"
        )

        return BookMetadataResult(
            title: title,
            subtitle: "",
            authors: authors,
            publisher: publisher,
            publishedYear: year,
            language: "Japanisch",
            pageCount: pageCount,
            bookType: bookType,
            seriesName: finalSeries,
            volumeNumber: parsed.volumeStart,
            volumeEndNumber: parsed.volumeEnd,
            coverURL: coverURL,
            coverData: nil,
            synopsis: synopsis,
            source: "openBD (JP)"
        )
    }

    public static func parseLibrisSE(data: Data, isbn: String) -> BookMetadataResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let xsearch = json["xsearch"] as? [String: Any],
              let list = xsearch["list"] as? [[String: Any]],
              let first = list.first else {
            return nil
        }

        let rawTitle = ((first["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTitle.isEmpty else { return nil }
        let title = stripTrailingResponsibility(rawTitle)

        var creatorList: [String] = []
        if let creatorStr = first["creator"] as? String, !creatorStr.isEmpty {
            creatorList = [creatorStr]
        } else if let creators = first["creator"] as? [String] {
            creatorList = creators
        }
        let authors = creatorList
            .map { cleanExternalAuthor($0) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")

        let rawPub = ((first["publisher"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let publisher = cleanExternalPublisher(rawPub)
        let dateStr = (first["date"] as? String) ?? ""
        let year = extractFourDigitYear(from: dateStr)
        let rawLang = (first["language"] as? String) ?? ""
        let mappedLang = mapLanguageCode(rawLang)
        let language = mappedLang.isEmpty ? "Schwedisch" : mappedLang

        let parsed = VolumeParser.parse(title: title, subtitle: "")
        let bookType = BookTypeClassifier.classify(
            title: title,
            subtitle: "",
            publisher: publisher,
            subjects: [],
            ddc: [],
            originalLanguage: ""
        )

        return BookMetadataResult(
            title: title,
            subtitle: "",
            authors: authors,
            publisher: publisher,
            publishedYear: year,
            language: language,
            pageCount: nil,
            bookType: bookType,
            seriesName: parsed.seriesName,
            volumeNumber: parsed.volumeStart,
            volumeEndNumber: parsed.volumeEnd,
            coverURL: "",
            coverData: nil,
            synopsis: "",
            source: "Libris (SE)"
        )
    }

    public static func parseBNPoland(data: Data, isbn: String) -> BookMetadataResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let bibs = json["bibs"] as? [[String: Any]],
              let first = bibs.first else {
            return nil
        }

        let rawTitle = ((first["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTitle.isEmpty else { return nil }
        let title = stripTrailingResponsibility(rawTitle)

        let rawAuthor = ((first["author"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let authors = cleanBNPolandAuthor(rawAuthor)

        let rawPublisher = ((first["publisher"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let publisher = cleanBNPolandPublisher(rawPublisher)

        let yearStr = (first["publicationYear"] as? String) ?? ""
        let year = extractFourDigitYear(from: yearStr)
        let rawLang = (first["language"] as? String) ?? ""
        let mappedLang = mapLanguageCode(rawLang)
        let language = mappedLang.isEmpty ? "Polnisch" : mappedLang

        let subjects = [
            first["genre"] as? String,
            first["subject"] as? String,
            first["formOfWork"] as? String
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        let parsed = VolumeParser.parse(title: title, subtitle: "")
        let bookType = BookTypeClassifier.classify(
            title: title,
            subtitle: "",
            publisher: publisher,
            subjects: subjects,
            ddc: [],
            originalLanguage: ""
        )

        return BookMetadataResult(
            title: title,
            subtitle: "",
            authors: authors,
            publisher: publisher,
            publishedYear: year,
            language: language,
            pageCount: nil,
            bookType: bookType,
            seriesName: parsed.seriesName,
            volumeNumber: parsed.volumeStart,
            volumeEndNumber: parsed.volumeEnd,
            coverURL: "",
            coverData: nil,
            synopsis: "",
            source: "BN (PL)"
        )
    }

    static func stripTrailingResponsibility(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: " / ") {
            let head = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: " /:,;"))
            if !head.isEmpty { return head }
        }
        return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: " /:,;"))
    }

    static func cleanExternalAuthor(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parenRange = s.range(of: #"\s*\((?:1[0-9]{3}|20[0-9]{2}|[^)]*?\d{4}[^)]*)\).*$"#, options: .regularExpression) {
            s = String(s[..<parenRange.lowerBound])
        }
        if let commaDateRange = s.range(of: #",\s*(?:1[0-9]{3}|20[0-9]{2})-[\d\s]*.*$"#, options: .regularExpression) {
            s = String(s[..<commaDateRange.lowerBound])
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ,:;"))
        let parts = s.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, !parts[1].isEmpty {
            return "\(parts[1]) \(parts[0])"
        }
        return s
    }

    static func cleanExternalPublisher(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .,:;"))
        if let colonRange = s.range(of: " : ") {
            s = String(s[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let cityParen = s.range(of: #"\s*\([^()]+\)\s*$"#, options: .regularExpression) {
            s = String(s[..<cityParen.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: " .,:;"))
    }

    static func extractFourDigitYear(from raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        guard let regex = try? NSRegularExpression(pattern: #"\b(19\d{2}|20\d{2})\b"#),
              let match = regex.firstMatch(in: cleaned, range: NSRange(location: 0, length: (cleaned as NSString).length)) else {
            return ""
        }
        return (cleaned as NSString).substring(with: match.range(at: 1))
    }

    private static func cleanBNPolandAuthor(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parenRegex = try? NSRegularExpression(pattern: #"^(.+?)\s*\(\d{4}\s*[-–].*$"#),
           let m = parenRegex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)),
           m.numberOfRanges >= 2 {
            s = (s as NSString).substring(with: m.range(at: 1))
        }
        return cleanExternalAuthor(s)
    }

    private static func cleanBNPolandPublisher(_ raw: String) -> String {
        let tokens = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .,:;"))
            .components(separatedBy: .whitespaces)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;")) }
            .filter { !$0.isEmpty }
        var seen: Set<String> = []
        var unique: [String] = []
        for token in tokens {
            let key = token.lowercased()
            if !seen.contains(key) {
                seen.insert(key)
                unique.append(token)
            }
        }
        return unique.joined(separator: " ")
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
    private var currentControlFieldTag: String?
    private var currentSubfieldCode: String?
    private var currentText = ""

    public static func parse(xmlData: Data, isbn: String, sourceName: String = "DNB") -> BookMetadataResult? {
        let delegate = DNBParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse(), !delegate.records.isEmpty else { return nil }

        var bestResult: BookMetadataResult?
        var bestScore = Int.min

        for fields in delegate.records where fields.contains(where: { $0.tag == "245" }) {
            guard let candidate = buildMetadata(from: fields, forcedISBN: isbn, sourceName: sourceName)?.metadata else {
                continue
            }
            let score = scoreRecord(fields: fields, metadata: candidate, targetISBN: isbn)
            if score > bestScore {
                bestScore = score
                bestResult = candidate
            }
        }
        return bestResult
    }

    private static func scoreRecord(
        fields: [DataField],
        metadata: BookMetadataResult,
        targetISBN: String
    ) -> Int {
        var score = 0
        if let normTarget = ISBNUtils.normalize(targetISBN) {
            let hasMatchingISBN = fields
                .filter { $0.tag == "020" }
                .flatMap { $0.all("a") }
                .contains { rawA in
                    let token = rawA.split(separator: " ").first.map(String.init) ?? rawA
                    return ISBNUtils.normalize(token) == normTarget
                }
            if hasMatchingISBN {
                score += 20
            }
        }
        if !metadata.authors.isEmpty { score += 12 }
        if !metadata.publisher.isEmpty { score += 10 }
        if metadata.volumeNumber != nil { score += 8 }
        if !metadata.seriesName.isEmpty { score += 6 }
        if !metadata.synopsis.isEmpty { score += 6 }
        if metadata.bookType != .sonstiges { score += 5 }
        if metadata.pageCount != nil { score += 4 }
        if !metadata.publishedYear.isEmpty { score += 4 }
        return score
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
        let rawPartTitleP = cleanMARC(f245?.first("p") ?? "")
        let partTitleP: String = {
            let normP = rawPartTitleP.trimmingCharacters(in: CharacterSet(charactersIn: " .")).lowercased()
            let normN = partNumN.trimmingCharacters(in: CharacterSet(charactersIn: " .")).lowercased()
            if !normP.isEmpty && normP == normN {
                return ""
            }
            return rawPartTitleP
        }()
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

        // Series fields (490, 830, 800) - ignore OCLC/internal placeholder strings and prefer fields with $v
        let valid830 = fields.filter { $0.tag == "830" && !isGarbageSeriesValue($0.first("a") ?? "") }
        let valid490 = fields.filter { $0.tag == "490" && !isGarbageSeriesValue($0.first("a") ?? "") }
        let valid800 = fields.filter { $0.tag == "800" && !isGarbageSeriesValue($0.first("t") ?? "") }
        let f830WithV = valid830.first(where: { !cleanMARC($0.first("v") ?? "").isEmpty })
        let f490WithV = valid490.first(where: { !cleanMARC($0.first("v") ?? "").isEmpty })
        let f800WithV = valid800.first(where: { !cleanMARC($0.first("v") ?? "").isEmpty })
        let f830 = f830WithV ?? valid830.first
        let f490 = f490WithV ?? valid490.first
        let f800 = f800WithV ?? valid800.first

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

        // Language & Original Language (041 -> 008 -> ISBN region default)
        let f041 = fields.first(where: { $0.tag == "041" })
        let raw041a = (f041?.first("a") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let raw008 = fields.first(where: { $0.tag == "008" })?.first("0") ?? ""
        let lang008: String = {
            guard raw008.count >= 38 else { return "" }
            let start = raw008.index(raw008.startIndex, offsetBy: 35)
            let end = raw008.index(raw008.startIndex, offsetBy: 38)
            return String(raw008[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        }()
        let invalidLangCodes: Set<String> = ["", "und", "zxx", "mul", "|||"]
        let germanCatalogs: Set<String> = ["DNB", "ÖVK (ÖB)", "K10plus", "HBZ (NRW)", "ÖNB (AT)"]
        let pickedLangCode: String = {
            if !invalidLangCodes.contains(raw041a.lowercased()) {
                return raw041a
            }
            if !invalidLangCodes.contains(lang008.lowercased()) {
                return lang008
            }
            if germanCatalogs.contains(sourceName) {
                return "ger"
            }
            return ISBNRegion.detect(isbn: resolvedISBN).defaultLanguageCode
        }()
        let lang = ISBNLookupService.mapLanguageCode(pickedLangCode)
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

    static func isGarbageSeriesValue(_ raw: String) -> Bool {
        let cleaned = cleanMARC(raw)
        if cleaned.isEmpty { return true }
        let lower = cleaned.lowercased()
        if lower.contains("oclc.") || lower.contains("domainlayer.") {
            return true
        }
        if cleaned.range(of: #"^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+){2,}$"#, options: .regularExpression) != nil {
            return true
        }
        return false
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
        } else if inRecord && local == "controlfield", let tag = attributeDict["tag"] {
            currentControlFieldTag = tag
            currentText = ""
        } else if inRecord && local == "datafield", let tag = attributeDict["tag"] {
            currentField = DataField(tag: tag)
        } else if inRecord && currentField != nil && local == "subfield", let code = attributeDict["code"] {
            currentSubfieldCode = code
            currentText = ""
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentSubfieldCode != nil || currentControlFieldTag != nil {
            currentText += string
        }
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "subfield", let code = currentSubfieldCode {
            currentField?.subfields.append((code: code, value: currentText))
            currentSubfieldCode = nil
            currentText = ""
        } else if local == "controlfield", let tag = currentControlFieldTag {
            currentRecord.append(DataField(tag: tag, subfields: [(code: "0", value: currentText)]))
            currentControlFieldTag = nil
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

// MARK: - Dublin Core SRU Parser (BnF FR, KB Netherlands)

public final class DublinCoreSRUParser: NSObject, XMLParserDelegate {
    private var inRecordData = false
    private var currentTag: String?
    private var currentText = ""
    private var currentFields: [String: [String]] = [:]
    private var records: [[String: [String]]] = []

    public static func parse(xmlData: Data, isbn: String, sourceName: String) -> BookMetadataResult? {
        let delegate = DublinCoreSRUParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse(), !delegate.records.isEmpty else { return nil }

        let normTarget = ISBNUtils.normalize(isbn) ?? ""
        var bestResult: BookMetadataResult?
        var bestScore = Int.min

        for dc in delegate.records {
            guard let candidate = buildMetadata(from: dc, isbn: isbn, sourceName: sourceName) else {
                continue
            }
            var score = 0
            if !normTarget.isEmpty {
                let ids = dc["identifier"] ?? []
                let matchesID = ids.contains { rawID in
                    let digits = rawID.filter(\.isNumber)
                    return digits.contains(normTarget) || ISBNUtils.normalize(rawID) == normTarget
                }
                if matchesID { score += 20 }
            }
            if !candidate.authors.isEmpty { score += 12 }
            if !candidate.publisher.isEmpty { score += 10 }
            if candidate.pageCount != nil { score += 6 }
            if !candidate.publishedYear.isEmpty { score += 4 }
            if !candidate.seriesName.isEmpty { score += 4 }
            if score > bestScore {
                bestScore = score
                bestResult = candidate
            }
        }
        return bestResult
    }

    private static func buildMetadata(
        from dc: [String: [String]],
        isbn: String,
        sourceName: String
    ) -> BookMetadataResult? {
        guard let rawTitle = dc["title"]?.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            return nil
        }
        let title = ISBNLookupService.stripTrailingResponsibility(rawTitle)
        guard !title.isEmpty else { return nil }

        var authorsList: [String] = []
        for rawCreator in dc["creator"] ?? [] {
            let cleaned = ISBNLookupService.cleanExternalAuthor(rawCreator)
            if !cleaned.isEmpty && !authorsList.contains(cleaned) {
                authorsList.append(cleaned)
            }
        }

        let publisher = ISBNLookupService.cleanExternalPublisher(dc["publisher"]?.first ?? "")

        var year = ""
        for rawDate in dc["date"] ?? [] {
            let extracted = ISBNLookupService.extractFourDigitYear(from: rawDate)
            if !extracted.isEmpty {
                year = extracted
                break
            }
        }

        var pageCount: Int?
        if let formatRegex = try? NSRegularExpression(
            pattern: #"(\d{2,4})\s*(?:p\.|pp\.|S\.|Seiten|blz\.|pages)"#,
            options: .caseInsensitive
        ) {
            for fmt in dc["format"] ?? [] {
                let ns = fmt as NSString
                if let match = formatRegex.firstMatch(in: fmt, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 2,
                   let val = Int(ns.substring(with: match.range(at: 1))),
                   (10...5000).contains(val) {
                    pageCount = val
                    break
                }
            }
        }

        var language = ""
        for rawLang in dc["language"] ?? [] {
            let mapped = ISBNLookupService.mapLanguageCode(rawLang)
            if !mapped.isEmpty {
                language = mapped
                break
            }
        }
        if language.isEmpty {
            let defaultCode = ISBNRegion.detect(isbn: isbn).defaultLanguageCode
            language = ISBNLookupService.mapLanguageCode(defaultCode)
        }

        var explicitSeries: String?
        var explicitVolume: String?
        var synopsisParts: [String] = []

        if let collectionRegex = try? NSRegularExpression(
            pattern: #"^collection\s*:\s*([^;\n]+?)(?:\s*;\s*([^\n]+))?$"#,
            options: .caseInsensitive
        ) {
            for desc in dc["description"] ?? [] {
                let trimmed = desc.trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = trimmed.lowercased()
                if lower.hasPrefix("code à barres") { continue }
                let ns = trimmed as NSString
                if let match = collectionRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 2 {
                    explicitSeries = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if match.range(at: 2).location != NSNotFound {
                        explicitVolume = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    continue
                }
                synopsisParts.append(trimmed)
            }
        }

        let synopsisCandidate = SynopsisCleaner.clean(synopsisParts.joined(separator: "\n\n"))
        let synopsis = synopsisCandidate.count >= 30 ? synopsisCandidate : ""
        let subjects = dc["subject"] ?? []

        let parsed = VolumeParser.parse(
            title: title,
            subtitle: "",
            explicitSeries: explicitSeries,
            explicitVolume: explicitVolume
        )
        let bookType = BookTypeClassifier.classify(
            title: title,
            subtitle: "",
            publisher: publisher,
            subjects: subjects,
            ddc: [],
            originalLanguage: ""
        )

        return BookMetadataResult(
            title: title,
            subtitle: "",
            authors: authorsList.joined(separator: ", "),
            publisher: publisher,
            publishedYear: year,
            language: language,
            pageCount: pageCount,
            bookType: bookType,
            seriesName: parsed.seriesName,
            volumeNumber: parsed.volumeStart,
            volumeEndNumber: parsed.volumeEnd,
            coverURL: "",
            coverData: nil,
            synopsis: synopsis,
            source: sourceName
        )
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "recordData" {
            inRecordData = true
            currentFields = [:]
            currentTag = nil
            currentText = ""
        } else if inRecordData {
            let lowerElement = elementName.lowercased()
            if lowerElement.hasPrefix("dc:") || lowerElement.hasPrefix("dcterms:") {
                currentTag = local.lowercased()
                currentText = ""
            }
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentTag != nil {
            currentText += string
        }
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "recordData" {
            if !currentFields.isEmpty {
                records.append(currentFields)
            }
            inRecordData = false
            currentFields = [:]
            currentTag = nil
            currentText = ""
        } else if inRecordData, let tag = currentTag, local.lowercased() == tag {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                currentFields[tag, default: []].append(trimmed)
            }
            currentTag = nil
            currentText = ""
        }
    }
}
