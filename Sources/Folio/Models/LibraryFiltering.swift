import Foundation
import SwiftUI

public enum SeriesFilterOption: Hashable {
    case all
    case onlySeries
    case onlyStandalone
    case specific(key: String, name: String)

    public var displayLabel: String {
        switch self {
        case .all: return "Alle"
        case .onlySeries: return "Nur Reihen"
        case .onlyStandalone: return "Einzelbände"
        case .specific(_, let name): return name
        }
    }
}

public enum SynopsisFilterOption: String, CaseIterable, Identifiable {
    case all = "all"
    case withSynopsis = "with"
    case withoutSynopsis = "without"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "Alle"
        case .withSynopsis: return "Mit Klappentext"
        case .withoutSynopsis: return "Ohne Klappentext"
        }
    }
}

public struct BookFilterCriteria: Equatable {
    public var titleQuery: String = ""
    public var selectedAuthor: String = ""
    public var seriesFilter: SeriesFilterOption = .all
    public var selectedPublisher: String = ""
    public var selectedLanguage: String = ""
    public var selectedYear: String = ""
    public var onlyLockedCategory: Bool = false
    public var onlyMultipleCopies: Bool = false
    public var onlyFavorites: Bool = false
    public var synopsisFilter: SynopsisFilterOption = .all

    public init(
        titleQuery: String = "",
        selectedAuthor: String = "",
        seriesFilter: SeriesFilterOption = .all,
        selectedPublisher: String = "",
        selectedLanguage: String = "",
        selectedYear: String = "",
        onlyLockedCategory: Bool = false,
        onlyMultipleCopies: Bool = false,
        onlyFavorites: Bool = false,
        synopsisFilter: SynopsisFilterOption = .all
    ) {
        self.titleQuery = titleQuery
        self.selectedAuthor = selectedAuthor
        self.seriesFilter = seriesFilter
        self.selectedPublisher = selectedPublisher
        self.selectedLanguage = selectedLanguage
        self.selectedYear = selectedYear
        self.onlyLockedCategory = onlyLockedCategory
        self.onlyMultipleCopies = onlyMultipleCopies
        self.onlyFavorites = onlyFavorites
        self.synopsisFilter = synopsisFilter
    }

    public var extraFilterCount: Int {
        var count = 0
        if !selectedPublisher.isEmpty { count += 1 }
        if !selectedLanguage.isEmpty { count += 1 }
        if !selectedYear.isEmpty { count += 1 }
        if onlyLockedCategory { count += 1 }
        if onlyMultipleCopies { count += 1 }
        if onlyFavorites { count += 1 }
        if synopsisFilter != .all { count += 1 }
        return count
    }

    public var activeFilterCount: Int {
        var count = extraFilterCount
        if !titleQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
        if !selectedAuthor.isEmpty { count += 1 }
        if seriesFilter != .all { count += 1 }
        return count
    }

    public var isActive: Bool {
        activeFilterCount > 0
    }

    public func matches(_ book: Book) -> Bool {
        let trimmedTitle = titleQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            let lower = trimmedTitle.lowercased()
            let compactQuery = Self.compactAlnum(trimmedTitle)
            let directMatch = book.title.lowercased().contains(lower)
                || book.subtitle.lowercased().contains(lower)
                || book.trimmedSeriesName.lowercased().contains(lower)
            let fuzzyMatch = !compactQuery.isEmpty && (
                Self.compactAlnum(book.title).contains(compactQuery)
                || Self.compactAlnum(book.subtitle).contains(compactQuery)
                || Self.compactAlnum(book.trimmedSeriesName).contains(compactQuery)
            )
            if !directMatch && !fuzzyMatch {
                return false
            }
        }

        if !selectedAuthor.isEmpty {
            let tokens = Self.authorTokens(from: book.authors)
            let target = selectedAuthor.lowercased()
            let matchesAuthor = tokens.contains { $0.lowercased() == target }
                || book.authors.lowercased().contains(target)
            if !matchesAuthor {
                return false
            }
        }

        switch seriesFilter {
        case .all:
            break
        case .onlySeries:
            if !book.isPartOfSeries { return false }
        case .onlyStandalone:
            if book.isPartOfSeries { return false }
        case .specific(let key, _):
            if VolumeParser.seriesKey(for: book.trimmedSeriesName) != key { return false }
        }

        if !selectedPublisher.isEmpty {
            if book.publisher.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(selectedPublisher) != .orderedSame {
                return false
            }
        }

        if !selectedLanguage.isEmpty {
            if book.language.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(selectedLanguage) != .orderedSame {
                return false
            }
        }

        if !selectedYear.isEmpty {
            if book.publishedYear.trimmingCharacters(in: .whitespacesAndNewlines) != selectedYear {
                return false
            }
        }

        if onlyLockedCategory && !book.isCategoryLocked {
            return false
        }

        if onlyMultipleCopies && book.quantity <= 1 {
            return false
        }

        if onlyFavorites && !book.isFavorite {
            return false
        }

        switch synopsisFilter {
        case .all:
            break
        case .withSynopsis:
            if book.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        case .withoutSynopsis:
            if !book.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        }

        return true
    }

    public static func authorTokens(from raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",;&"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func compactAlnum(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }
}

public struct LocalSearchSuggestion: Identifiable, Hashable {
    public enum Kind: Hashable {
        case book(UUID)
        case series(String)
    }

    public let id: String
    public let kind: Kind
    public let title: String
    public let subtitle: String
    public let badgeText: String?
    public let categoryName: String
    public let categorySymbol: String
    public let categoryColor: Color
    public let completionText: String
    public let score: Int

    public static func suggest(
        query rawQuery: String,
        books: [Book],
        categoryLookup: [String: BookCategory],
        preferredCategoryID: String? = nil,
        limit: Int = 10
    ) -> [LocalSearchSuggestion] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        let lowerQuery = query.lowercased()
        let compactQuery = BookFilterCriteria.compactAlnum(query)
        let isbnQuery = lowerQuery.filter { $0.isNumber || $0 == "x" }

        var bookSuggestions: [LocalSearchSuggestion] = []
        bookSuggestions.reserveCapacity(min(books.count, 32))

        for book in books {
            let lowerTitle = book.title.lowercased()
            let lowerSubtitle = book.subtitle.lowercased()
            let lowerAuthor = book.authors.lowercased()
            let lowerSeries = book.trimmedSeriesName.lowercased()
            let lowerPublisher = book.publisher.lowercased()
            let compactTitle = BookFilterCriteria.compactAlnum(book.title)
            let compactSeries = BookFilterCriteria.compactAlnum(book.trimmedSeriesName)
            let compactAuthor = BookFilterCriteria.compactAlnum(book.authors)

            var score = 0
            if lowerTitle.hasPrefix(lowerQuery) {
                score = 100
            } else if hasWordPrefix(lowerTitle, prefix: lowerQuery) {
                score = 85
            } else if !compactQuery.isEmpty && compactTitle.hasPrefix(compactQuery) {
                score = 84
            } else if !compactQuery.isEmpty && compactTitle.contains(compactQuery) {
                score = 78
            } else if lowerTitle.contains(lowerQuery) {
                score = 74
            } else if !lowerSeries.isEmpty && (lowerSeries.hasPrefix(lowerQuery) || (!compactQuery.isEmpty && compactSeries.contains(compactQuery))) {
                score = 65
            } else if !lowerAuthor.isEmpty && (lowerAuthor.contains(lowerQuery) || (!compactQuery.isEmpty && compactAuthor.contains(compactQuery))) {
                score = 50
            } else if lowerSubtitle.contains(lowerQuery)
                || lowerPublisher.contains(lowerQuery)
                || (!isbnQuery.isEmpty && book.isbn.contains(isbnQuery)) {
                score = 35
            }

            guard score > 0 else { continue }

            // Avoid showing an identical suggestion if user already completed the full title cleanly
            if let preferred = preferredCategoryID, book.categoryID == preferred {
                score += 8
            }

            let cat = categoryLookup[book.categoryID]
                ?? BookCategory.builtIn(for: book.bookType)

            var subParts: [String] = []
            if !book.authors.isEmpty { subParts.append(book.authors) }
            if book.isPartOfSeries {
                let volSuffix = book.compactVolumeLabel.map { " · \($0)" } ?? ""
                subParts.append("\(book.trimmedSeriesName)\(volSuffix)")
            } else if !book.publishedYear.isEmpty {
                subParts.append(book.publishedYear)
            }

            bookSuggestions.append(
                LocalSearchSuggestion(
                    id: "book:\(book.id.uuidString)",
                    kind: .book(book.id),
                    title: book.title,
                    subtitle: subParts.joined(separator: " · "),
                    badgeText: book.compactVolumeLabel,
                    categoryName: cat.effectiveShortName,
                    categorySymbol: cat.symbolName,
                    categoryColor: cat.accentColor,
                    completionText: book.title,
                    score: score
                )
            )
        }

        // Series suggestions for multi-book series
        var seriesBuckets: [String: [Book]] = [:]
        for book in books where book.isPartOfSeries {
            let key = VolumeParser.seriesKey(for: book.trimmedSeriesName)
            guard !key.isEmpty else { continue }
            seriesBuckets[key, default: []].append(book)
        }

        var seriesSuggestions: [LocalSearchSuggestion] = []
        for (_, groupBooks) in seriesBuckets where groupBooks.count >= 2 {
            let seriesName = groupBooks.first?.trimmedSeriesName ?? ""
            let lowerSeries = seriesName.lowercased()
            let compactSeries = BookFilterCriteria.compactAlnum(seriesName)
            var score = 0
            if lowerSeries.hasPrefix(lowerQuery) {
                score = 104
            } else if hasWordPrefix(lowerSeries, prefix: lowerQuery) || (!compactQuery.isEmpty && compactSeries.hasPrefix(compactQuery)) {
                score = 90
            } else if lowerSeries.contains(lowerQuery) || (!compactQuery.isEmpty && compactSeries.contains(compactQuery)) {
                score = 80
            }
            guard score > 0 else { continue }

            let dominantID = Dictionary(grouping: groupBooks, by: \.categoryID)
                .max(by: { $0.value.count < $1.value.count })?.key ?? BookCategory.fallbackID
            let cat = categoryLookup[dominantID]
                ?? BookCategory.builtIn(for: BookType(rawValue: dominantID) ?? .sonstiges)
            let author = groupBooks.map { $0.authors.trimmingCharacters(in: .whitespacesAndNewlines) }.first(where: { !$0.isEmpty }) ?? ""

            seriesSuggestions.append(
                LocalSearchSuggestion(
                    id: "series:\(VolumeParser.seriesKey(for: seriesName))",
                    kind: .series(seriesName),
                    title: seriesName,
                    subtitle: author.isEmpty ? "Reihe · \(groupBooks.count) Bände" : "Reihe · \(groupBooks.count) Bände · \(author)",
                    badgeText: "\(groupBooks.count) Bd.",
                    categoryName: cat.effectiveShortName,
                    categorySymbol: "square.stack.3d.up",
                    categoryColor: cat.accentColor,
                    completionText: seriesName,
                    score: score
                )
            )
        }

        seriesSuggestions.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
        bookSuggestions.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }

        let topSeries = Array(seriesSuggestions.prefix(2))
        let remainingSlots = max(0, limit - topSeries.count)
        let combined = topSeries + Array(bookSuggestions.prefix(remainingSlots))
        return combined.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    private static func hasWordPrefix(_ text: String, prefix: String) -> Bool {
        let words = text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return words.contains { $0.hasPrefix(prefix) }
    }
}
