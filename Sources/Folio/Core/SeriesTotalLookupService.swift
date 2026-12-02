import Foundation

public struct SeriesTotalLookupResult: Equatable {
    public let totalVolumes: Int
    public let isCompleted: Bool
    public let source: String
}

/// Automatically determines how many volumes a series/manga has in total (and whether it is finished),
/// using AniList GraphQL (matching exact MANGA vs NOVEL format) and Deutsche Nationalbibliothek SRU
/// (with proper URLQueryItem encoding so titles containing '&' like "Spice & Wolf" work cleanly).
public final class SeriesTotalLookupService {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = [
            "User-Agent": "Folio-macOS/1.1 (Personal Book Inventory)"
        ]
        self.session = URLSession(configuration: config)
    }

    public func lookupTotalVolumes(
        seriesName: String,
        author: String,
        bookType: BookType
    ) async -> SeriesTotalLookupResult? {
        let cleanName = VolumeParser.cleanSeriesName(seriesName)
        guard !cleanName.isEmpty else { return nil }

        // 1. For Manga & Light Novel: query AniList with strict format preference (MANGA vs NOVEL)
        if bookType == .manga || bookType == .lightNovel {
            if let ani = await lookupAniList(seriesName: cleanName, preferNovel: bookType == .lightNovel) {
                if let vols = ani.volumes, vols > 0 {
                    return SeriesTotalLookupResult(
                        totalVolumes: vols,
                        isCompleted: ani.isCompleted,
                        source: "AniList"
                    )
                }
                // Ongoing series on AniList (volumes == nil): ask DNB for highest published German volume
                if let dnbMax = await lookupDNBMaxVolume(seriesName: cleanName, author: author) {
                    return SeriesTotalLookupResult(
                        totalVolumes: dnbMax,
                        isCompleted: ani.isCompleted,
                        source: "DNB (DE-Stand)"
                    )
                }
            }
        }

        // 2. For all book types (or AniList fallback): query DNB SRU for highest published German volume
        if let dnbMax = await lookupDNBMaxVolume(seriesName: cleanName, author: author) {
            return SeriesTotalLookupResult(
                totalVolumes: dnbMax,
                isCompleted: false,
                source: "DNB"
            )
        }

        // 3. Fallback: try Wikidata series part count (especially strong for novel/fantasy trilogies & series)
        if let wikiTotal = await WikidataSeriesService.shared.lookupSeriesTotalCount(seriesName: cleanName) {
            return SeriesTotalLookupResult(
                totalVolumes: wikiTotal,
                isCompleted: false,
                source: "Wikidata"
            )
        }

        // 4. Fallback: try Google Books series volume scan (great for English novels / international series)
        if let gbMax = await lookupGoogleBooksMaxVolume(seriesName: cleanName, author: author) {
            return SeriesTotalLookupResult(
                totalVolumes: gbMax,
                isCompleted: false,
                source: "Google Books"
            )
        }

        // 4. Last fallback for uncategorized manga/light novel
        if bookType != .manga && bookType != .lightNovel {
            if let ani = await lookupAniList(seriesName: cleanName, preferNovel: false),
               let vols = ani.volumes, vols > 0 {
                return SeriesTotalLookupResult(
                    totalVolumes: vols,
                    isCompleted: ani.isCompleted,
                    source: "AniList"
                )
            }
        }

        return nil
    }

    // MARK: - AniList GraphQL (format-aware)

    private struct AniListEntry {
        let volumes: Int?
        let isCompleted: Bool
        let format: String
    }

    private func lookupAniList(seriesName: String, preferNovel: Bool) async -> AniListEntry? {
        guard let url = URL(string: "https://graphql.anilist.co") else { return nil }

        let targetFormat = preferNovel ? "NOVEL" : "MANGA"
        let query = """
        query ($s: String, $fmt: [MediaFormat]) {
          Page(perPage: 8) {
            media(search: $s, type: MANGA, format_in: $fmt, sort: POPULARITY_DESC) {
              title { romaji english native }
              synonyms
              volumes
              status
              format
            }
          }
        }
        """

        // First query strictly for the matching format (MANGA vs NOVEL) so "Spice & Wolf" Manga (16 vols, FINISHED)
        // is never shadowed by the ongoing Light Novel (volumes: null)!
        if let strict = await runAniListQuery(url: url, query: query, seriesName: seriesName, formats: [targetFormat]) {
            return strict
        }
        // Fallback: allow both formats if strict returned no match
        return await runAniListQuery(url: url, query: query, seriesName: seriesName, formats: ["MANGA", "NOVEL"])
    }

    private func runAniListQuery(
        url: URL,
        query: String,
        seriesName: String,
        formats: [String]
    ) async -> AniListEntry? {
        let bodyDict: [String: Any] = [
            "query": query,
            "variables": [
                "s": seriesName,
                "fmt": formats
            ]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict) else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = bodyData

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataObj = json["data"] as? [String: Any],
                  let page = dataObj["Page"] as? [String: Any],
                  let mediaList = page["media"] as? [[String: Any]] else {
                return nil
            }

            let targetKey = Self.normalizedCompareKey(seriesName)
            var fallbackOngoingMatch: AniListEntry?

            for item in mediaList {
                let titles = item["title"] as? [String: Any]
                let candidates: [String] = [
                    titles?["romaji"] as? String,
                    titles?["english"] as? String
                ].compactMap { $0 } + ((item["synonyms"] as? [String]) ?? [])

                let matches = candidates.contains { cand in
                    let candKey = Self.normalizedCompareKey(cand)
                    guard !candKey.isEmpty else { return false }
                    return candKey == targetKey
                        || candKey.hasPrefix(targetKey + " ")
                        || targetKey.hasPrefix(candKey + " ")
                }

                if matches {
                    let volumes = item["volumes"] as? Int
                    let status = (item["status"] as? String)?.uppercased() ?? ""
                    let fmt = (item["format"] as? String)?.uppercased() ?? ""
                    let entry = AniListEntry(volumes: volumes, isCompleted: status == "FINISHED", format: fmt)
                    // Prefer an exact match that actually has a known volume count
                    if volumes != nil {
                        return entry
                    }
                    if fallbackOngoingMatch == nil {
                        fallbackOngoingMatch = entry
                    }
                }
            }
            return fallbackOngoingMatch
        } catch {
            return nil
        }
    }

    // MARK: - DNB SRU Max Volume Scanner (proper URLComponents encoding!)

    private func lookupDNBMaxVolume(seriesName: String, author: String) async -> Int? {
        let escapedTitle = seriesName.replacingOccurrences(of: "\"", with: "")

        // 1. Try Title + Author Last Name first (sharpest match)
        if let lastName = extractAuthorLastName(author), lastName.count >= 3 {
            let cleanAuthor = lastName.replacingOccurrences(of: "\"", with: "")
            let cql = "tit=\"\(escapedTitle)\" and per=\"\(cleanAuthor)\""
            if let maxVol = await queryDNB(cql: cql, seriesName: seriesName) {
                return maxVol
            }
        }

        // 2. Fallback: Title only (in case DNB catalogs under another author/translator)
        let titleOnlyCQL = "tit=\"\(escapedTitle)\""
        return await queryDNB(cql: titleOnlyCQL, seriesName: seriesName)
    }

    private func queryDNB(cql: String, seriesName: String) async -> Int? {
        var components = URLComponents(string: "https://services.dnb.de/sru/dnb")
        components?.queryItems = [
            URLQueryItem(name: "version", value: "1.1"),
            URLQueryItem(name: "operation", value: "searchRetrieve"),
            URLQueryItem(name: "query", value: cql),
            URLQueryItem(name: "recordSchema", value: "MARC21-xml"),
            URLQueryItem(name: "maximumRecords", value: "100")
        ]
        // Ensure '&' inside query value is strictly percent-encoded
        if let existingQuery = components?.percentEncodedQuery {
            components?.percentEncodedQuery = existingQuery
        }
        guard let url = components?.url else { return nil }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return DNBSeriesMaxVolumeParser.parseMaxVolume(xmlData: data, seriesName: seriesName)
        } catch {
            return nil
        }
    }

    // MARK: - Google Books Max Volume Fallback

    private func lookupGoogleBooksMaxVolume(seriesName: String, author: String) async -> Int? {
        var components = URLComponents(string: "https://www.googleapis.com/books/v1/volumes")
        var q = "intitle:\"\(seriesName)\""
        if let last = extractAuthorLastName(author), last.count >= 3 {
            q += " inauthor:\(last)"
        }
        components?.queryItems = [
            URLQueryItem(name: "q", value: q),
            URLQueryItem(name: "maxResults", value: "40")
        ]
        guard let url = components?.url else { return nil }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["items"] as? [[String: Any]] else {
                return nil
            }

            let targetKey = Self.normalizedCompareKey(seriesName)
            var found: [Int] = []
            for item in items {
                guard let info = item["volumeInfo"] as? [String: Any],
                      let title = info["title"] as? String else { continue }
                let subtitle = (info["subtitle"] as? String) ?? ""
                let parsed = VolumeParser.parse(title: title, subtitle: subtitle)
                let key = Self.normalizedCompareKey(parsed.seriesName)
                if !key.isEmpty && (key == targetKey || key.hasPrefix(targetKey) || targetKey.hasPrefix(key)) {
                    if let v = parsed.volumeEnd ?? parsed.volumeStart {
                        let rounded = Int(v.rounded(.down))
                        if rounded >= 1 && rounded <= 250 && abs(v - Double(rounded)) < 0.001 {
                            found.append(rounded)
                        }
                    }
                }
            }
            return found.max()
        } catch {
            return nil
        }
    }

    private func extractAuthorLastName(_ author: String) -> String? {
        let firstAuthor = author.components(separatedBy: CharacterSet(charactersIn: ",;"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !firstAuthor.isEmpty else { return nil }
        let words = firstAuthor.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        return words.last
    }

    /// Treats "&", "and", "und" equivalently when comparing series names across German/English catalogs.
    public static func normalizedCompareKey(_ raw: String) -> String {
        let unified = raw
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: " und ", with: " and ", options: .caseInsensitive)
        return VolumeParser.seriesKey(for: unified)
    }
}

/// Parses multiple DNB MARC21 records and extracts the highest plausible German volume number for the given series.
public final class DNBSeriesMaxVolumeParser: NSObject, XMLParserDelegate {
    private struct Field {
        let tag: String
        var subfields: [(code: String, value: String)] = []

        func first(_ code: String) -> String? {
            subfields.first(where: { $0.code == code })?.value
        }
    }

    private var inRecord = false
    private var records: [[Field]] = []
    private var currentRecord: [Field] = []
    private var currentField: Field?
    private var currentCode: String?
    private var currentText = ""

    public static func parseMaxVolume(xmlData: Data, seriesName: String) -> Int? {
        let delegate = DNBSeriesMaxVolumeParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse(), !delegate.records.isEmpty else { return nil }

        let targetKey = SeriesTotalLookupService.normalizedCompareKey(seriesName)
        guard !targetKey.isEmpty else { return nil }

        var foundVolumes: [Int] = []

        for fields in delegate.records {
            // Check 490 / 830 series fields first
            for tag in ["830", "490"] {
                for f in fields where f.tag == tag {
                    let sName = clean(f.first("a") ?? "")
                    let vRaw = clean(f.first("v") ?? "")
                    guard !vRaw.isEmpty else { continue }
                    let sKey = SeriesTotalLookupService.normalizedCompareKey(sName)
                    if !sKey.isEmpty && (sKey == targetKey || sKey.hasPrefix(targetKey) || targetKey.hasPrefix(sKey)) {
                        if let parsed = parsePureVolumeInt(vRaw) {
                            foundVolumes.append(parsed)
                        }
                    }
                }
            }

            // Check 245 $a + $n (super common in DNB for Manga like Spice & Wolf, One Piece, etc.)
            if let f245 = fields.first(where: { $0.tag == "245" }) {
                let titleA = clean(f245.first("a") ?? "")
                let numN = clean(f245.first("n") ?? "")
                let titleKey = SeriesTotalLookupService.normalizedCompareKey(titleA)
                if !numN.isEmpty && (titleKey == targetKey || titleKey.hasPrefix(targetKey)) {
                    if let parsed = parsePureVolumeInt(numN) {
                        foundVolumes.append(parsed)
                    }
                } else if numN.isEmpty && !titleA.isEmpty {
                    // Sometimes DNB puts the volume right in 245 $a (e.g. "Spice & Wolf 16")
                    let parsedTitle = VolumeParser.parse(title: titleA)
                    let pKey = SeriesTotalLookupService.normalizedCompareKey(parsedTitle.seriesName)
                    if !pKey.isEmpty && (pKey == targetKey || pKey.hasPrefix(targetKey)),
                       let v = parsedTitle.volumeEnd ?? parsedTitle.volumeStart {
                        let rounded = Int(v.rounded(.down))
                        if rounded >= 1 && rounded <= 250 && abs(v - Double(rounded)) < 0.001 {
                            foundVolumes.append(rounded)
                        }
                    }
                }
            }
        }

        let plausible = foundVolumes.filter { $0 >= 1 && $0 <= 250 }
        return plausible.max()
    }

    private static func parsePureVolumeInt(_ raw: String) -> Int? {
        let lower = raw.lowercased()
        if lower.contains("episode") || lower.contains("ausgabe") || lower.contains("staffel") {
            return nil
        }
        if raw.range(of: #"^\d+\.\d+"#, options: .regularExpression) != nil {
            return nil
        }
        if let parsed = VolumeParser.parseVolumeString(raw) {
            let candidate = parsed.end ?? parsed.start
            let rounded = Int(candidate.rounded(.down))
            if abs(candidate - Double(rounded)) < 0.001 {
                return rounded
            }
        }
        return nil
    }

    private static func clean(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{0098}", with: "")
            .replacingOccurrences(of: "\u{009C}", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " /:,;[]"))
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "record" && attributeDict["type"] == "Bibliographic" {
            inRecord = true
            currentRecord = []
        } else if inRecord && local == "datafield", let tag = attributeDict["tag"] {
            if tag == "245" || tag == "490" || tag == "830" {
                currentField = Field(tag: tag)
            }
        } else if inRecord && currentField != nil && local == "subfield", let code = attributeDict["code"] {
            currentCode = code
            currentText = ""
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentCode != nil {
            currentText += string
        }
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "subfield", let code = currentCode {
            currentField?.subfields.append((code: code, value: currentText))
            currentCode = nil
            currentText = ""
        } else if local == "datafield", let f = currentField {
            currentRecord.append(f)
            currentField = nil
        } else if local == "record" && inRecord {
            records.append(currentRecord)
            currentRecord = []
            inRecord = false
        }
    }
}
