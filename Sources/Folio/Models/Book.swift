import Foundation
import SwiftUI

public enum BookType: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case manga = "manga"
    case roman = "roman"
    case fantasySciFi = "fantasy_scifi"
    case krimiThriller = "krimi_thriller"
    case comic = "comic"
    case lightNovel = "light_novel"
    case kinderbuch = "kinderbuch"
    case sachbuch = "sachbuch"
    case biografieGeschichte = "biografie_geschichte"
    case sonstiges = "sonstiges"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .manga: return "Manga"
        case .roman: return "Roman"
        case .fantasySciFi: return "Fantasy & Sci-Fi"
        case .krimiThriller: return "Krimi & Thriller"
        case .comic: return "Comic & Graphic Novel"
        case .lightNovel: return "Light Novel"
        case .kinderbuch: return "Kinderbuch"
        case .sachbuch: return "Sachbuch & Ratgeber"
        case .biografieGeschichte: return "Biografie & Geschichte"
        case .sonstiges: return "Sonstiges"
        }
    }

    public var shortName: String {
        switch self {
        case .manga: return "Manga"
        case .roman: return "Roman"
        case .fantasySciFi: return "Fantasy/Sci-Fi"
        case .krimiThriller: return "Krimi/Thriller"
        case .comic: return "Comic"
        case .lightNovel: return "Light Novel"
        case .kinderbuch: return "Kinderbuch"
        case .sachbuch: return "Sachbuch"
        case .biografieGeschichte: return "Biografie"
        case .sonstiges: return "Sonstiges"
        }
    }

    public var symbolName: String {
        switch self {
        case .manga: return "sparkles.rectangle.stack"
        case .roman: return "book.closed"
        case .fantasySciFi: return "wand.and.stars"
        case .krimiThriller: return "magnifyingglass"
        case .comic: return "rectangle.grid.2x2"
        case .lightNovel: return "text.book.closed"
        case .kinderbuch: return "teddybear"
        case .sachbuch: return "lightbulb"
        case .biografieGeschichte: return "clock.arrow.circlepath"
        case .sonstiges: return "books.vertical"
        }
    }

    public var accentColor: Color {
        switch self {
        case .manga: return Color(red: 0.90, green: 0.28, blue: 0.45)
        case .roman: return Color(red: 0.24, green: 0.50, blue: 0.85)
        case .fantasySciFi: return Color(red: 0.55, green: 0.34, blue: 0.88)
        case .krimiThriller: return Color(red: 0.85, green: 0.42, blue: 0.16)
        case .comic: return Color(red: 0.92, green: 0.62, blue: 0.12)
        case .lightNovel: return Color(red: 0.18, green: 0.66, blue: 0.72)
        case .kinderbuch: return Color(red: 0.36, green: 0.74, blue: 0.24)
        case .sachbuch: return Color(red: 0.22, green: 0.65, blue: 0.42)
        case .biografieGeschichte: return Color(red: 0.62, green: 0.46, blue: 0.30)
        case .sonstiges: return Color.secondary
        }
    }

    public var colorKey: CategoryColorKey {
        switch self {
        case .manga: return .pink
        case .roman: return .blue
        case .fantasySciFi: return .purple
        case .krimiThriller: return .orange
        case .comic: return .amber
        case .lightNovel: return .teal
        case .kinderbuch: return .green
        case .sachbuch: return .emerald
        case .biografieGeschichte: return .brown
        case .sonstiges: return .gray
        }
    }
}

public enum CategoryColorKey: String, CaseIterable, Codable, Identifiable, Hashable {
    case pink = "pink"
    case blue = "blue"
    case purple = "purple"
    case orange = "orange"
    case amber = "amber"
    case teal = "teal"
    case green = "green"
    case emerald = "emerald"
    case brown = "brown"
    case gray = "gray"
    case red = "red"
    case indigo = "indigo"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pink: return "Pink"
        case .blue: return "Blau"
        case .purple: return "Violett"
        case .orange: return "Orange"
        case .amber: return "Bernstein"
        case .teal: return "Türkis"
        case .green: return "Grün"
        case .emerald: return "Smaragd"
        case .brown: return "Braun"
        case .gray: return "Grau"
        case .red: return "Rot"
        case .indigo: return "Indigo"
        }
    }

    public var color: Color {
        switch self {
        case .pink: return Color(red: 0.90, green: 0.28, blue: 0.45)
        case .blue: return Color(red: 0.24, green: 0.50, blue: 0.85)
        case .purple: return Color(red: 0.55, green: 0.34, blue: 0.88)
        case .orange: return Color(red: 0.85, green: 0.42, blue: 0.16)
        case .amber: return Color(red: 0.92, green: 0.62, blue: 0.12)
        case .teal: return Color(red: 0.18, green: 0.66, blue: 0.72)
        case .green: return Color(red: 0.36, green: 0.74, blue: 0.24)
        case .emerald: return Color(red: 0.22, green: 0.65, blue: 0.42)
        case .brown: return Color(red: 0.62, green: 0.46, blue: 0.30)
        case .gray: return Color.secondary
        case .red: return Color(red: 0.84, green: 0.24, blue: 0.24)
        case .indigo: return Color(red: 0.34, green: 0.36, blue: 0.84)
        }
    }
}

public struct BookCategory: Identifiable, Codable, Hashable {
    public var id: String
    public var name: String
    public var shortName: String
    public var symbolName: String
    public var colorKey: CategoryColorKey
    public var isBuiltIn: Bool

    public init(
        id: String,
        name: String,
        shortName: String = "",
        symbolName: String = "folder",
        colorKey: CategoryColorKey = .blue,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.symbolName = symbolName
        self.colorKey = colorKey
        self.isBuiltIn = isBuiltIn
    }

    public var accentColor: Color { colorKey.color }

    public var effectiveShortName: String {
        shortName.isEmpty ? name : shortName
    }

    public static let fallbackID = BookType.sonstiges.rawValue

    public static func builtIn(for type: BookType) -> BookCategory {
        BookCategory(
            id: type.rawValue,
            name: type.displayName,
            shortName: type.shortName,
            symbolName: type.symbolName,
            colorKey: type.colorKey,
            isBuiltIn: true
        )
    }

    public static var allBuiltIns: [BookCategory] {
        BookType.allCases.map(Self.builtIn(for:))
    }

    public static let curatedSymbols: [String] = [
        "folder", "star.fill", "heart.fill", "bookmark.fill",
        "book.closed", "books.vertical", "sparkles", "flame.fill",
        "bolt.fill", "moon.stars.fill", "sun.max.fill", "leaf.fill",
        "globe.europe.africa", "graduationcap.fill", "paintpalette.fill", "music.note",
        "film", "gamecontroller.fill", "cpu", "wrench.and.screwdriver.fill",
        "theatermasks.fill", "crown.fill", "pawprint.fill", "gift.fill"
    ]
}

public enum LookupStatus: String, Codable, CaseIterable {
    case resolved = "resolved"
    case pending = "pending"
    case needsReview = "needs_review"
    case manual = "manual"

    public var displayName: String {
        switch self {
        case .resolved: return "Erkannt"
        case .pending: return "Lädt …"
        case .needsReview: return "Prüfen"
        case .manual: return "Manuell"
        }
    }
}

public enum SortDirection: String, CaseIterable, Identifiable, Codable, Sendable {
    case ascending = "asc"
    case descending = "desc"

    public var id: String { rawValue }

    public var toggled: SortDirection {
        self == .ascending ? .descending : .ascending
    }

    public var symbolName: String {
        self == .ascending ? "arrow.up" : "arrow.down"
    }
}

public enum BookSortOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case seriesAndVolume = "seriesAndVolume"
    case title = "title"
    case author = "author"
    case addedAt = "addedAt"
    case updatedAt = "updatedAt"
    case publishedYear = "publishedYear"
    case publisher = "publisher"
    case pageCount = "pageCount"
    case favorites = "favorites"
    case category = "category"
    case quantity = "quantity"
    case language = "language"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .seriesAndVolume: return "Reihe & Band"
        case .title: return "Titel"
        case .author: return "Autor"
        case .addedAt: return "Zuletzt hinzugefügt"
        case .updatedAt: return "Zuletzt bearbeitet"
        case .publishedYear: return "Erscheinungsjahr"
        case .publisher: return "Verlag"
        case .pageCount: return "Seitenanzahl"
        case .favorites: return "Favoriten"
        case .category: return "Buchtyp / Kategorie"
        case .quantity: return "Exemplare"
        case .language: return "Sprache"
        }
    }

    public var symbolName: String {
        switch self {
        case .seriesAndVolume: return "books.vertical"
        case .title: return "textformat.abc"
        case .author: return "person"
        case .addedAt: return "clock"
        case .updatedAt: return "pencil.circle"
        case .publishedYear: return "calendar"
        case .publisher: return "building.2"
        case .pageCount: return "doc.text"
        case .favorites: return "star.fill"
        case .category: return "tag"
        case .quantity: return "square.stack.3d.up"
        case .language: return "globe"
        }
    }

    public var defaultDirection: SortDirection {
        switch self {
        case .seriesAndVolume, .title, .author, .publisher, .category, .language:
            return .ascending
        case .addedAt, .updatedAt, .publishedYear, .pageCount, .favorites, .quantity:
            return .descending
        }
    }

    public func directionLabel(for direction: SortDirection) -> String {
        switch self {
        case .seriesAndVolume, .title, .author, .publisher, .category, .language:
            return direction == .ascending ? "A–Z" : "Z–A"
        case .addedAt, .updatedAt, .publishedYear:
            return direction == .descending ? "Neueste zuerst" : "Älteste zuerst"
        case .pageCount, .quantity:
            return direction == .descending ? "Meiste zuerst" : "Wenigste zuerst"
        case .favorites:
            return direction == .descending ? "Favoriten zuerst" : "Favoriten zuletzt"
        }
    }

    public static func fromStored(_ raw: String) -> BookSortOption? {
        if let direct = BookSortOption(rawValue: raw) {
            return direct
        }
        switch raw {
        case "Reihe & Band": return .seriesAndVolume
        case "Titel (A–Z)": return .title
        case "Autor (A–Z)": return .author
        case "Zuletzt gescannt": return .addedAt
        case "Buchtyp": return .category
        case "Erscheinungsjahr": return .publishedYear
        default: return nil
        }
    }
}

public enum SeriesSortOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case name = "name"
    case ownedCount = "ownedCount"
    case missingCount = "missingCount"
    case completion = "completion"
    case recentlyAdded = "recentlyAdded"
    case author = "author"
    case category = "category"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .name: return "Name"
        case .ownedCount: return "Bände im Besitz"
        case .missingCount: return "Fehlende Bände"
        case .completion: return "Vollständigkeit"
        case .recentlyAdded: return "Zuletzt ergänzt"
        case .author: return "Autor"
        case .category: return "Buchtyp / Kategorie"
        }
    }

    public var symbolName: String {
        switch self {
        case .name: return "textformat.abc"
        case .ownedCount: return "books.vertical"
        case .missingCount: return "exclamationmark.triangle"
        case .completion: return "chart.pie"
        case .recentlyAdded: return "clock"
        case .author: return "person"
        case .category: return "tag"
        }
    }

    public var defaultDirection: SortDirection {
        switch self {
        case .name, .author, .category:
            return .ascending
        case .ownedCount, .missingCount, .completion, .recentlyAdded:
            return .descending
        }
    }

    public func directionLabel(for direction: SortDirection) -> String {
        switch self {
        case .name, .author, .category:
            return direction == .ascending ? "A–Z" : "Z–A"
        case .ownedCount, .missingCount:
            return direction == .descending ? "Meiste zuerst" : "Wenigste zuerst"
        case .completion:
            return direction == .descending ? "Höchste zuerst" : "Niedrigste zuerst"
        case .recentlyAdded:
            return direction == .descending ? "Neueste zuerst" : "Älteste zuerst"
        }
    }
}

public enum ViewDisplayMode: String, CaseIterable {
    case grid = "Regal"
    case list = "Liste"
}

public enum BookTypeSortMode: String, CaseIterable, Identifiable, Codable {
    case defaultOrder = "default"
    case manual = "manual"
    case countDesc = "count_desc"
    case nameAsc = "name_asc"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .defaultOrder: return "Standard"
        case .manual: return "Eigene Reihenfolge"
        case .countDesc: return "Meiste Bücher zuerst"
        case .nameAsc: return "Alphabetisch (A–Z)"
        }
    }
}

public struct Book: Identifiable, Codable, Hashable {
    public var id: UUID
    public var isbn: String
    public var title: String
    public var subtitle: String
    public var authors: String
    public var publisher: String
    public var publishedYear: String
    public var language: String
    public var pageCount: Int?
    public var categoryID: String
    public var defaultCategoryID: String
    public var isCategoryLocked: Bool
    public var seriesName: String
    public var volumeNumber: Double?
    public var volumeEndNumber: Double?
    public var quantity: Int
    public var coverURL: String
    public var coverFilename: String
    public var synopsis: String
    public var notes: String
    public var isFavorite: Bool
    public var lookupStatus: LookupStatus
    public var source: String
    public var addedAt: Date
    public var updatedAt: Date

    public var bookType: BookType {
        get { BookType(rawValue: categoryID) ?? .sonstiges }
        set { categoryID = newValue.rawValue }
    }

    public init(
        id: UUID = UUID(),
        isbn: String,
        title: String,
        subtitle: String = "",
        authors: String = "",
        publisher: String = "",
        publishedYear: String = "",
        language: String = "",
        pageCount: Int? = nil,
        bookType: BookType = .sonstiges,
        categoryID: String? = nil,
        defaultCategoryID: String = "",
        isCategoryLocked: Bool = false,
        seriesName: String = "",
        volumeNumber: Double? = nil,
        volumeEndNumber: Double? = nil,
        quantity: Int = 1,
        coverURL: String = "",
        coverFilename: String = "",
        synopsis: String = "",
        notes: String = "",
        isFavorite: Bool = false,
        lookupStatus: LookupStatus = .resolved,
        source: String = "",
        addedAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.isbn = isbn
        self.title = title
        self.subtitle = subtitle
        self.authors = authors
        self.publisher = publisher
        self.publishedYear = publishedYear
        self.language = language
        self.pageCount = pageCount
        self.categoryID = categoryID ?? bookType.rawValue
        self.defaultCategoryID = defaultCategoryID
        self.isCategoryLocked = isCategoryLocked
        self.seriesName = seriesName
        self.volumeNumber = volumeNumber
        self.volumeEndNumber = volumeEndNumber
        self.quantity = max(1, quantity)
        self.coverURL = coverURL
        self.coverFilename = coverFilename
        self.synopsis = synopsis
        self.notes = notes
        self.isFavorite = isFavorite
        self.lookupStatus = lookupStatus
        self.source = source
        self.addedAt = addedAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, isbn, title, subtitle, authors, publisher, publishedYear, language, pageCount
        case categoryID = "bookType"
        case defaultCategoryID, isCategoryLocked
        case seriesName, volumeNumber, volumeEndNumber, quantity
        case coverURL, coverFilename, synopsis, notes, isFavorite
        case lookupStatus, source, addedAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.isbn = try c.decodeIfPresent(String.self, forKey: .isbn) ?? ""
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        self.authors = try c.decodeIfPresent(String.self, forKey: .authors) ?? ""
        self.publisher = try c.decodeIfPresent(String.self, forKey: .publisher) ?? ""
        self.publishedYear = try c.decodeIfPresent(String.self, forKey: .publishedYear) ?? ""
        self.language = try c.decodeIfPresent(String.self, forKey: .language) ?? ""
        self.pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount)
        self.categoryID = try c.decodeIfPresent(String.self, forKey: .categoryID) ?? BookCategory.fallbackID
        self.defaultCategoryID = try c.decodeIfPresent(String.self, forKey: .defaultCategoryID) ?? ""
        self.isCategoryLocked = try c.decodeIfPresent(Bool.self, forKey: .isCategoryLocked) ?? false
        self.seriesName = try c.decodeIfPresent(String.self, forKey: .seriesName) ?? ""
        self.volumeNumber = try c.decodeIfPresent(Double.self, forKey: .volumeNumber)
        self.volumeEndNumber = try c.decodeIfPresent(Double.self, forKey: .volumeEndNumber)
        self.quantity = max(1, try c.decodeIfPresent(Int.self, forKey: .quantity) ?? 1)
        self.coverURL = try c.decodeIfPresent(String.self, forKey: .coverURL) ?? ""
        self.coverFilename = try c.decodeIfPresent(String.self, forKey: .coverFilename) ?? ""
        self.synopsis = try c.decodeIfPresent(String.self, forKey: .synopsis) ?? ""
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        self.isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        self.lookupStatus = try c.decodeIfPresent(LookupStatus.self, forKey: .lookupStatus) ?? .resolved
        self.source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        self.addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(isbn, forKey: .isbn)
        try c.encode(title, forKey: .title)
        try c.encode(subtitle, forKey: .subtitle)
        try c.encode(authors, forKey: .authors)
        try c.encode(publisher, forKey: .publisher)
        try c.encode(publishedYear, forKey: .publishedYear)
        try c.encode(language, forKey: .language)
        try c.encodeIfPresent(pageCount, forKey: .pageCount)
        try c.encode(categoryID, forKey: .categoryID)
        try c.encode(defaultCategoryID, forKey: .defaultCategoryID)
        try c.encode(isCategoryLocked, forKey: .isCategoryLocked)
        try c.encode(seriesName, forKey: .seriesName)
        try c.encodeIfPresent(volumeNumber, forKey: .volumeNumber)
        try c.encodeIfPresent(volumeEndNumber, forKey: .volumeEndNumber)
        try c.encode(quantity, forKey: .quantity)
        try c.encode(coverURL, forKey: .coverURL)
        try c.encode(coverFilename, forKey: .coverFilename)
        try c.encode(synopsis, forKey: .synopsis)
        try c.encode(notes, forKey: .notes)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(lookupStatus, forKey: .lookupStatus)
        try c.encode(source, forKey: .source)
        try c.encode(addedAt, forKey: .addedAt)
        try c.encode(updatedAt, forKey: .updatedAt)
    }

    public var trimmedSeriesName: String {
        seriesName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isPartOfSeries: Bool {
        !trimmedSeriesName.isEmpty
    }

    /// Formats volume number(s) cleanly, e.g. "Band 3", "Band 1–3", "Band 13,5".
    public var formattedVolume: String? {
        guard let start = volumeNumber else { return nil }
        let startStr = Self.formatNumber(start)
        if let end = volumeEndNumber, end > start {
            return "Band \(startStr)–\(Self.formatNumber(end))"
        }
        return "Band \(startStr)"
    }

    public var compactVolumeLabel: String? {
        guard let start = volumeNumber else { return nil }
        let startStr = Self.formatNumber(start)
        if let end = volumeEndNumber, end > start {
            return "Bd. \(startStr)–\(Self.formatNumber(end))"
        }
        return "Bd. \(startStr)"
    }

    /// Integer volume numbers covered by this book (supports omnibus ranges like 1...3).
    public var coveredIntegerVolumes: [Int] {
        guard let start = volumeNumber else { return [] }
        let startInt = Int(start.rounded(.down))
        guard start >= 0 else { return [] }
        if let end = volumeEndNumber, end > start {
            let endInt = Int(end.rounded(.down))
            if endInt >= startInt && (endInt - startInt) <= 50 {
                return Array(startInt...endInt)
            }
        }
        // Only treat exact integers as standard numbered volumes for gap detection
        if abs(start - Double(startInt)) < 0.001 {
            return [startInt]
        }
        return []
    }

    public static func formatNumber(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.001 {
            return String(Int(value.rounded()))
        }
        return String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }
}
