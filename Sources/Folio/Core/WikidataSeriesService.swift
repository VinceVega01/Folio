import Foundation

public struct WikidataSeriesMatch: Equatable {
    public let seriesName: String
    public let volumeNumber: Double?
    public let totalVolumesHint: Int?
}

/// Polite, rate-limited Wikidata client (P179 = part of the series, P1545 = series ordinal, P527/P1114 = total parts)
/// used when DNB / Google Books / Open Library return a book without an explicit series tag
/// (e.g. "Harry Potter und der Stein der Weisen", "Der Name des Windes", "Die Gefährten").
public actor WikidataSeriesService {
    public static let shared = WikidataSeriesService()

    private let session: URLSession
    private var lastRequestTime: Date = .distantPast

    // Wikidata Q-IDs that represent films, TV shows, video games, music — NEVER match those for books!
    private static let nonBookInstanceIDs: Set<String> = [
        "Q11424",    // film
        "Q5398426",  // television series
        "Q21191270", // television series episode
        "Q7889",     // video game
        "Q482994",   // album
        "Q7366",     // song
        "Q1107",     // anime
        "Q20650540", // anime film
        "Q63952888"  // anime television series
    ]

    // Wikidata Q-IDs confirming a written/literary work
    private static let bookInstanceIDs: Set<String> = [
        "Q7725634",  // literary work
        "Q8261",     // novel
        "Q47461344", // written work
        "Q571",      // book
        "Q21198342", // manga series
        "Q8274",     // manga
        "Q747381",   // light novel
        "Q1004",     // comics
        "Q2831984",  // comic book album
        "Q725377",   // graphic novel
        "Q49084",    // short story
        "Q149537",   // novella
        "Q3331189"   // edition / version
    ]

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 14
        config.httpAdditionalHeaders = [
            "User-Agent": "FolioBookInventory/1.2 (macOS personal library app; Swift URLSession)"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Looks up whether a book (by title + optional original title + author) belongs to a series on Wikidata.
    public func lookupBookSeries(
        title: String,
        originalTitle: String = "",
        author: String = ""
    ) async -> WikidataSeriesMatch? {
        let queries = [title, originalTitle]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 3 }

        for queryTitle in queries {
            if let match = await searchBookEntity(title: queryTitle, language: "de", author: author) {
                return match
            }
            if queryTitle == originalTitle && !originalTitle.isEmpty {
                if let match = await searchBookEntity(title: queryTitle, language: "en", author: author) {
                    return match
                }
            }
        }
        return nil
    }

    /// Looks up the total volume/book count of a series by series name on Wikidata.
    public func lookupSeriesTotalCount(seriesName: String) async -> Int? {
        let clean = VolumeParser.cleanSeriesName(seriesName)
        guard clean.count >= 3 else { return nil }

        guard let ids = await wbSearchEntities(query: clean, language: "de", limit: 5), !ids.isEmpty else {
            return nil
        }
        guard let entities = await wbGetEntities(ids: ids) else { return nil }

        for qid in ids {
            guard let entity = entities[qid] as? [String: Any],
                  let claims = entity["claims"] as? [String: Any] else { continue }

            let p31 = extractEntityIDs(from: claims["P31"])
            if !p31.isDisjoint(with: Self.nonBookInstanceIDs) { continue }

            // Check P1114 (quantity) first
            if let qty = extractQuantityInt(from: claims["P1114"]), qty >= 2 && qty <= 250 {
                return qty
            }
            // Fallback: count P527 (has parts) if it's a reasonable book series size
            if let parts = claims["P527"] as? [[String: Any]], parts.count >= 2 && parts.count <= 100 {
                return parts.count
            }
        }
        return nil
    }

    // MARK: - Internal API Steps

    private func searchBookEntity(title: String, language: String, author: String) async -> WikidataSeriesMatch? {
        guard let ids = await wbSearchEntities(query: title, language: language, limit: 6), !ids.isEmpty else {
            return nil
        }
        guard let entities = await wbGetEntities(ids: ids) else { return nil }

        for qid in ids {
            guard let entity = entities[qid] as? [String: Any],
                  let claims = entity["claims"] as? [String: Any] else { continue }

            // Must have P179 (part of the series)
            guard let p179List = claims["P179"] as? [[String: Any]], !p179List.isEmpty else { continue }

            // Reject films, TV series, video games, albums, songs
            let p31 = extractEntityIDs(from: claims["P31"])
            if !p31.isDisjoint(with: Self.nonBookInstanceIDs) { continue }

            // Confirm it looks like a book/literary work (either P31 is book-like OR has P50 author)
            let isBookLike = !p31.isDisjoint(with: Self.bookInstanceIDs) || claims["P50"] != nil
            guard isBookLike else { continue }

            // Extract series QID + optional P1545 (series ordinal / Bandnummer)
            guard let firstSeriesClaim = p179List.first,
                  let mainsnak = firstSeriesClaim["mainsnak"] as? [String: Any],
                  let datavalue = mainsnak["datavalue"] as? [String: Any],
                  let valueObj = datavalue["value"] as? [String: Any],
                  let seriesQID = valueObj["id"] as? String else { continue }

            var volumeNumber: Double?
            if let qualifiers = firstSeriesClaim["qualifiers"] as? [String: Any],
               let p1545List = qualifiers["P1545"] as? [[String: Any]],
               let firstOrd = p1545List.first,
               let ordDV = firstOrd["datavalue"] as? [String: Any],
               let ordStr = ordDV["value"] as? String {
                volumeNumber = Double(ordStr.replacingOccurrences(of: ",", with: "."))
            }

            // Fetch series entity label (German preferred, English fallback) + optional part count
            if let seriesEntities = await wbGetEntities(ids: [seriesQID]),
               let seriesEntity = seriesEntities[seriesQID] as? [String: Any] {
                let labels = seriesEntity["labels"] as? [String: Any]
                let deLabel = (labels?["de"] as? [String: Any])?["value"] as? String
                let enLabel = (labels?["en"] as? [String: Any])?["value"] as? String
                let seriesName = VolumeParser.cleanSeriesName(deLabel ?? enLabel ?? "")
                guard !seriesName.isEmpty else { continue }

                var totalHint: Int?
                if let sClaims = seriesEntity["claims"] as? [String: Any] {
                    if let qty = extractQuantityInt(from: sClaims["P1114"]), qty >= 2 && qty <= 250 {
                        totalHint = qty
                    } else if let parts = sClaims["P527"] as? [[String: Any]], parts.count >= 2 && parts.count <= 60 {
                        totalHint = parts.count
                    }
                }

                return WikidataSeriesMatch(
                    seriesName: seriesName,
                    volumeNumber: volumeNumber,
                    totalVolumesHint: totalHint
                )
            }
        }

        return nil
    }

    private func wbSearchEntities(query: String, language: String, limit: Int) async -> [String]? {
        var components = URLComponents(string: "https://www.wikidata.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "wbsearchentities"),
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        guard let url = components?.url else { return nil }
        guard let json = await fetchJSON(url: url),
              let search = json["search"] as? [[String: Any]] else { return nil }
        return search.compactMap { $0["id"] as? String }
    }

    private func wbGetEntities(ids: [String]) async -> [String: Any]? {
        var components = URLComponents(string: "https://www.wikidata.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "wbgetentities"),
            URLQueryItem(name: "ids", value: ids.joined(separator: "|")),
            URLQueryItem(name: "props", value: "claims|labels"),
            URLQueryItem(name: "languages", value: "de|en"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { return nil }
        guard let json = await fetchJSON(url: url) else { return nil }
        return json["entities"] as? [String: Any]
    }

    private func fetchJSON(url: URL) async -> [String: Any]? {
        await respectRateLimit()
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            return nil
        }
    }

    private func respectRateLimit() async {
        let minInterval: TimeInterval = 0.45
        let elapsed = Date().timeIntervalSince(lastRequestTime)
        if elapsed < minInterval {
            let sleepNs = UInt64((minInterval - elapsed) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: sleepNs)
        }
        lastRequestTime = Date()
    }

    private func extractEntityIDs(from rawClaim: Any?) -> Set<String> {
        guard let list = rawClaim as? [[String: Any]] else { return [] }
        var ids: Set<String> = []
        for item in list {
            if let mainsnak = item["mainsnak"] as? [String: Any],
               let dv = mainsnak["datavalue"] as? [String: Any],
               let val = dv["value"] as? [String: Any],
               let id = val["id"] as? String {
                ids.insert(id)
            }
        }
        return ids
    }

    private func extractQuantityInt(from rawClaim: Any?) -> Int? {
        guard let list = rawClaim as? [[String: Any]],
              let first = list.first,
              let mainsnak = first["mainsnak"] as? [String: Any],
              let dv = mainsnak["datavalue"] as? [String: Any],
              let val = dv["value"] as? [String: Any],
              let amountStr = val["amount"] as? String else { return nil }
        let cleaned = amountStr.replacingOccurrences(of: "+", with: "")
        return Int(cleaned)
    }
}
