import Foundation
import SwiftUI

public enum BookType: String, CaseIterable, Codable, Identifiable, Hashable {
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

public enum BookSortOption: String, CaseIterable, Identifiable {
    case seriesAndVolume = "Reihe & Band"
    case titleAsc = "Titel (A–Z)"
    case authorAsc = "Autor (A–Z)"
    case addedDesc = "Zuletzt gescannt"
    case typeAsc = "Buchtyp"
    case yearDesc = "Erscheinungsjahr"

    public var id: String { rawValue }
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
    public var bookType: BookType
    public var seriesName: String
    public var volumeNumber: Double?
    public var volumeEndNumber: Double?
    public var quantity: Int
    public var coverURL: String
    public var coverFilename: String
    public var notes: String
    public var lookupStatus: LookupStatus
    public var source: String
    public var addedAt: Date
    public var updatedAt: Date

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
        seriesName: String = "",
        volumeNumber: Double? = nil,
        volumeEndNumber: Double? = nil,
        quantity: Int = 1,
        coverURL: String = "",
        coverFilename: String = "",
        notes: String = "",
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
        self.bookType = bookType
        self.seriesName = seriesName
        self.volumeNumber = volumeNumber
        self.volumeEndNumber = volumeEndNumber
        self.quantity = max(1, quantity)
        self.coverURL = coverURL
        self.coverFilename = coverFilename
        self.notes = notes
        self.lookupStatus = lookupStatus
        self.source = source
        self.addedAt = addedAt
        self.updatedAt = updatedAt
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
