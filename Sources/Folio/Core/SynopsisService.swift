import Foundation

public enum SynopsisCleaner {
    private static let namedEntities: [String: String] = [
        "&amp;": "&",
        "&quot;": "\"",
        "&apos;": "'",
        "&#39;": "'",
        "&lt;": "<",
        "&gt;": ">",
        "&nbsp;": " ",
        "&ndash;": "–",
        "&mdash;": "—",
        "&hellip;": "…",
        "&lsquo;": "‘",
        "&rsquo;": "’",
        "&ldquo;": "“",
        "&rdquo;": "”",
        "&sbquo;": "‚",
        "&bdquo;": "„",
        "&laquo;": "«",
        "&raquo;": "»",
        "&auml;": "ä",
        "&ouml;": "ö",
        "&uuml;": "ü",
        "&Auml;": "Ä",
        "&Ouml;": "Ö",
        "&Uuml;": "Ü",
        "&szlig;": "ß",
        "&eacute;": "é",
        "&egrave;": "è",
        "&aacute;": "á",
        "&agrave;": "à",
        "&copy;": "©",
        "&reg;": "®",
        "&euro;": "€"
    ]

    public static func clean(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Strip head / style / script blocks completely
        for tag in ["head", "style", "script"] {
            text = text.replacingOccurrences(
                of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>",
                with: " ",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        // Convert block/line tags into newlines before stripping remaining HTML tags
        text = text.replacingOccurrences(
            of: "<br\\s*/?>",
            with: "\n",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(
            of: "</(p|div|li|h[1-6]|blockquote)>",
            with: "\n\n",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(
            of: "<li\\b[^>]*>",
            with: "• ",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(
            of: "<[^>]+>",
            with: " ",
            options: .regularExpression
        )

        text = decodeHTMLEntities(text)

        // Normalize whitespace line by line
        let rawLines = text.components(separatedBy: "\n")
        var cleanedLines: [String] = []
        cleanedLines.reserveCapacity(rawLines.count)
        for line in rawLines {
            let collapsed = line
                .replacingOccurrences(of: "[ \\t\\u{00A0}]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            cleanedLines.append(collapsed)
        }

        var result = cleanedLines.joined(separator: "\n")
        result = result.replacingOccurrences(
            of: "\\n{3,}",
            with: "\n\n",
            options: .regularExpression
        )
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)

        return result.count >= 15 ? result : ""
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        var text = input
        for (entity, replacement) in namedEntities {
            if text.contains(entity) {
                text = text.replacingOccurrences(of: entity, with: replacement)
            }
        }

        // Decode decimal numeric entities &#NNN;
        if let decimalRegex = try? NSRegularExpression(pattern: "&#(\\d+);") {
            let ns = text as NSString
            let matches = decimalRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                if let code = UInt32(ns.substring(with: match.range(at: 1))),
                   let scalar = UnicodeScalar(code) {
                    text = (text as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }

        // Decode hex numeric entities &#xHHH;
        if let hexRegex = try? NSRegularExpression(pattern: "&#[xX]([0-9a-fA-F]+);") {
            let ns = text as NSString
            let matches = hexRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                if let code = UInt32(ns.substring(with: match.range(at: 1)), radix: 16),
                   let scalar = UnicodeScalar(code) {
                    text = (text as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }

        return text
    }
}

public final class SynopsisLookupService {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 16
        config.httpAdditionalHeaders = [
            "User-Agent": "Folio/\(AppUpdateService.currentVersion) (macOS Book Inventory)"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Searches multiple free catalogs for a clean back-cover synopsis / Klappentext:
    /// 1. DNB Inhaltstext URL (`deposit.dnb.de`) or DNB SRU (`520`/`856`)
    /// 2. Apple Books Search API (`description`)
    /// 3. Google Books API (`volumeInfo.description`)
    /// 4. Open Library (`details` / work `description`)
    public func fetchSynopsis(
        isbn: String,
        title: String,
        author: String,
        language: String,
        dnbInhaltstextURL: String = ""
    ) async -> String? {
        let cleanISBN = ISBNUtils.normalize(isbn) ?? ""

        // 1a. Direct DNB Inhaltstext URL if already extracted from MARC21 856
        if !dnbInhaltstextURL.isEmpty,
           let fromDNBURL = await fetchTextFromDNBDeposit(urlString: dnbInhaltstextURL),
           fromDNBURL.count >= 30 {
            return fromDNBURL
        }

        // 1b. Query DNB SRU by ISBN for 520 or 856 Inhaltstext
        if !cleanISBN.isEmpty, let fromDNB = await fetchFromDNBSRU(isbn: cleanISBN), fromDNB.count >= 30 {
            return fromDNB
        }

        // 1c. Query ÖVK public-library SRU by ISBN for 520 synopsis
        if !cleanISBN.isEmpty, let fromOEVK = await fetchFromOEVKSRU(isbn: cleanISBN), fromOEVK.count >= 30 {
            return fromOEVK
        }

        // 1d. Query JPC book-trade catalog for Klappentext
        if !cleanISBN.isEmpty, let fromJPC = await fetchFromJPC(isbn: cleanISBN), fromJPC.count >= 30 {
            return fromJPC
        }

        // 2. Apple Books Search API (often has rich German/English back-cover blurbs)
        if let fromApple = await fetchFromAppleBooks(title: title, author: author, language: language),
           fromApple.count >= 30 {
            return fromApple
        }

        // 3. Google Books API (ISBN first, then title + author)
        if let fromGoogle = await fetchFromGoogleBooks(isbn: cleanISBN, title: title, author: author),
           fromGoogle.count >= 30 {
            return fromGoogle
        }

        // 4. Open Library
        if !cleanISBN.isEmpty, let fromOL = await fetchFromOpenLibrary(isbn: cleanISBN), fromOL.count >= 30 {
            return fromOL
        }

        return nil
    }

    // MARK: - 1. DNB Inhaltstext / 520

    private func fetchTextFromDNBDeposit(urlString: String) async -> String? {
        let secure = urlString.replacingOccurrences(of: "http://", with: "https://")
        guard let url = URL(string: secure) else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty else {
                return nil
            }
            let raw = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""
            let cleaned = SynopsisCleaner.clean(raw)
            return cleaned.isEmpty ? nil : cleaned
        } catch {
            return nil
        }
    }

    private func fetchFromDNBSRU(isbn: String) async -> String? {
        guard let url = URL(string: "https://services.dnb.de/sru/dnb?version=1.1&operation=searchRetrieve&query=num%3D\(isbn)&recordSchema=MARC21-xml&maximumRecords=5") else {
            return nil
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            if let meta = DNBParser.parse(xmlData: data, isbn: isbn) {
                if !meta.synopsis.isEmpty {
                    return meta.synopsis
                }
                if !meta.synopsisURL.isEmpty {
                    return await fetchTextFromDNBDeposit(urlString: meta.synopsisURL)
                }
            }
            return nil
        } catch {
            return nil
        }
    }

    private func fetchFromOEVKSRU(isbn: String) async -> String? {
        guard let url = URL(string: "https://sru.k10plus.de/oevk?version=1.1&operation=searchRetrieve&query=pica.isb%3D\(isbn)&recordSchema=marcxml&maximumRecords=5") else {
            return nil
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            if let meta = DNBParser.parse(xmlData: data, isbn: isbn, sourceName: "ÖVK (ÖB)"),
               !meta.synopsis.isEmpty {
                return meta.synopsis
            }
            return nil
        } catch {
            return nil
        }
    }

    private func fetchFromJPC(isbn: String) async -> String? {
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
            if let meta = ISBNLookupService.parseJPC(html: html, isbn: isbn),
               !meta.synopsis.isEmpty {
                return meta.synopsis
            }
            return nil
        } catch {
            return nil
        }
    }

    // MARK: - 2. Apple Books Search API

    private func fetchFromAppleBooks(title: String, author: String, language: String) async -> String? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }

        let country: String
        switch language {
        case "Englisch": country = "us"
        case "Japanisch": country = "jp"
        default: country = "de"
        }

        let surname = primaryAuthorSurname(author)
        let term = surname.isEmpty ? cleanTitle : "\(cleanTitle) \(surname)"
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "media", value: "ebook"),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "term", value: term)
        ]
        guard let url = components?.url else { return nil }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["results"] as? [[String: Any]] else {
                return nil
            }

            let targetCompact = BookFilterCriteria.compactAlnum(cleanTitle)
            let targetSurname = BookFilterCriteria.compactAlnum(surname)

            var bestScore = 0
            var bestDesc: String?

            for item in items {
                guard let trackName = item["trackName"] as? String,
                      let rawDesc = item["description"] as? String else { continue }
                let cleaned = SynopsisCleaner.clean(rawDesc)
                guard cleaned.count >= 30 else { continue }

                let itemCompact = BookFilterCriteria.compactAlnum(trackName)
                let artistCompact = BookFilterCriteria.compactAlnum((item["artistName"] as? String) ?? "")

                var score = 0
                if itemCompact == targetCompact {
                    score += 60
                } else if itemCompact.contains(targetCompact) || targetCompact.contains(itemCompact) {
                    score += 35
                } else {
                    continue
                }

                if !targetSurname.isEmpty {
                    if artistCompact.contains(targetSurname) {
                        score += 30
                    } else {
                        score -= 20
                    }
                }

                if cleaned.count >= 80 { score += 10 }

                if score > bestScore {
                    bestScore = score
                    bestDesc = cleaned
                }
            }

            return bestScore >= 35 ? bestDesc : nil
        } catch {
            return nil
        }
    }

    // MARK: - 3. Google Books API

    private func fetchFromGoogleBooks(isbn: String, title: String, author: String) async -> String? {
        if !isbn.isEmpty, let byISBN = await queryGoogleBooks(query: "isbn:\(isbn)") {
            return byISBN
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }
        let surname = primaryAuthorSurname(author)
        let q = surname.isEmpty
            ? "intitle:\"\(cleanTitle)\""
            : "intitle:\"\(cleanTitle)\" inauthor:\(surname)"
        return await queryGoogleBooks(query: q)
    }

    private func queryGoogleBooks(query: String) async -> String? {
        var components = URLComponents(string: "https://www.googleapis.com/books/v1/volumes")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "maxResults", value: "5")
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
            for item in items {
                if let info = item["volumeInfo"] as? [String: Any],
                   let rawDesc = info["description"] as? String {
                    let cleaned = SynopsisCleaner.clean(rawDesc)
                    if cleaned.count >= 30 {
                        return cleaned
                    }
                }
            }
            return nil
        } catch {
            return nil
        }
    }

    // MARK: - 4. Open Library

    private func fetchFromOpenLibrary(isbn: String) async -> String? {
        guard let url = URL(string: "https://openlibrary.org/api/books?bibkeys=ISBN:\(isbn)&format=json&jscmd=details") else {
            return nil
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let entry = json["ISBN:\(isbn)"] as? [String: Any],
                  let details = entry["details"] as? [String: Any] else {
                return nil
            }

            if let desc = extractOpenLibraryText(details["description"]) {
                return desc
            }

            // Try work endpoint if referenced
            if let works = details["works"] as? [[String: Any]],
               let workKey = works.first?["key"] as? String,
               let workURL = URL(string: "https://openlibrary.org\(workKey).json") {
                let (wData, wResp) = try await session.data(from: workURL)
                if let httpW = wResp as? HTTPURLResponse, (200...299).contains(httpW.statusCode),
                   let wJson = try JSONSerialization.jsonObject(with: wData) as? [String: Any],
                   let desc = extractOpenLibraryText(wJson["description"]) {
                    return desc
                }
            }
            return nil
        } catch {
            return nil
        }
    }

    private func extractOpenLibraryText(_ raw: Any?) -> String? {
        let str: String?
        if let s = raw as? String {
            str = s
        } else if let dict = raw as? [String: Any], let v = dict["value"] as? String {
            str = v
        } else {
            str = nil
        }
        guard let str else { return nil }
        let cleaned = SynopsisCleaner.clean(str)
        return cleaned.count >= 30 ? cleaned : nil
    }

    private func primaryAuthorSurname(_ author: String) -> String {
        let primary = BookFilterCriteria.authorTokens(from: author).first ?? ""
        let parts = primary.split(separator: " ").map(String.init)
        let last = parts.last?.filter { $0.isLetter } ?? ""
        return last.count >= 3 ? last : ""
    }
}
