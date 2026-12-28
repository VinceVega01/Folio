import Foundation

public struct SeriesMeta: Codable, Hashable, Identifiable {
    public var seriesKey: String
    public var displayName: String
    public var expectedTotalVolumes: Int?
    public var isCompletedSeries: Bool
    public var notes: String

    public var id: String { seriesKey }

    public init(
        seriesKey: String,
        displayName: String,
        expectedTotalVolumes: Int? = nil,
        isCompletedSeries: Bool = false,
        notes: String = ""
    ) {
        self.seriesKey = seriesKey
        self.displayName = displayName
        self.expectedTotalVolumes = expectedTotalVolumes
        self.isCompletedSeries = isCompletedSeries
        self.notes = notes
    }
}

public struct VolumeSlot: Identifiable, Hashable {
    public let number: Int
    public let isOwned: Bool
    public let isGapBetweenOwned: Bool
    public let matchingBookIDs: [UUID]
    public let isOmnibusCovered: Bool

    public var id: Int { number }
}

public struct SeriesGroup: Identifiable, Hashable {
    public let key: String
    public let name: String
    public let books: [Book]
    public let dominantCategoryID: String
    public let dominantType: BookType
    public let primaryAuthor: String
    public let expectedTotalVolumes: Int?
    public let isCompletedSeries: Bool
    public let ownedVolumeNumbers: Set<Int>
    public let missingInRange: [Int]
    public let missingAfterHighest: [Int]
    public let slots: [VolumeSlot]
    public let unnumberedBooks: [Book]
    public let specialVolumes: [Book] // e.g. Band 0 or 13.5

    public init(
        key: String,
        name: String,
        books: [Book],
        dominantCategoryID: String? = nil,
        dominantType: BookType = .sonstiges,
        primaryAuthor: String,
        expectedTotalVolumes: Int?,
        isCompletedSeries: Bool,
        ownedVolumeNumbers: Set<Int>,
        missingInRange: [Int],
        missingAfterHighest: [Int],
        slots: [VolumeSlot],
        unnumberedBooks: [Book],
        specialVolumes: [Book]
    ) {
        self.key = key
        self.name = name
        self.books = books
        let resolvedID = dominantCategoryID ?? dominantType.rawValue
        self.dominantCategoryID = resolvedID
        self.dominantType = BookType(rawValue: resolvedID) ?? dominantType
        self.primaryAuthor = primaryAuthor
        self.expectedTotalVolumes = expectedTotalVolumes
        self.isCompletedSeries = isCompletedSeries
        self.ownedVolumeNumbers = ownedVolumeNumbers
        self.missingInRange = missingInRange
        self.missingAfterHighest = missingAfterHighest
        self.slots = slots
        self.unnumberedBooks = unnumberedBooks
        self.specialVolumes = specialVolumes
    }

    public var id: String { key }

    public var allMissingVolumes: [Int] {
        (missingInRange + missingAfterHighest).sorted()
    }

    public var hasMissingVolumes: Bool {
        !allMissingVolumes.isEmpty
    }

    public var highestOwnedVolume: Int {
        ownedVolumeNumbers.max() ?? 0
    }

    public var targetVolumeCount: Int {
        max(expectedTotalVolumes ?? 0, highestOwnedVolume)
    }

    public var ownedCountInTarget: Int {
        guard targetVolumeCount > 0 else { return books.count }
        return (1...targetVolumeCount).filter { ownedVolumeNumbers.contains($0) }.count
    }

    public var progressFraction: Double {
        guard targetVolumeCount > 0 else { return 1.0 }
        return Double(ownedCountInTarget) / Double(targetVolumeCount)
    }

    public var representativeCoverBook: Book? {
        books.first(where: { !$0.coverFilename.isEmpty || !$0.coverURL.isEmpty }) ?? books.first
    }

    public var latestAddedAt: Date {
        books.map(\.addedAt).max() ?? .distantPast
    }

    public func missingGapEntries() -> [MissingVolumeEntry] {
        missingInRange.map { vol in
            MissingVolumeEntry(
                seriesKey: key,
                seriesName: name,
                categoryID: dominantCategoryID,
                bookType: dominantType,
                author: primaryAuthor,
                volumeNumber: vol,
                isGapBetweenOwned: true
            )
        }
    }

    public func missingTrailingEntries() -> [MissingVolumeEntry] {
        missingAfterHighest.map { vol in
            MissingVolumeEntry(
                seriesKey: key,
                seriesName: name,
                categoryID: dominantCategoryID,
                bookType: dominantType,
                author: primaryAuthor,
                volumeNumber: vol,
                isGapBetweenOwned: false
            )
        }
    }
}

public struct MissingVolumeEntry: Identifiable, Hashable {
    public let seriesKey: String
    public let seriesName: String
    public let categoryID: String
    public let bookType: BookType
    public let author: String
    public let volumeNumber: Int
    public let isGapBetweenOwned: Bool

    public var id: String { "\(seriesKey)#\(volumeNumber)" }

    public init(
        seriesKey: String,
        seriesName: String,
        categoryID: String? = nil,
        bookType: BookType = .sonstiges,
        author: String,
        volumeNumber: Int,
        isGapBetweenOwned: Bool
    ) {
        self.seriesKey = seriesKey
        self.seriesName = seriesName
        let resolvedID = categoryID ?? bookType.rawValue
        self.categoryID = resolvedID
        self.bookType = BookType(rawValue: resolvedID) ?? bookType
        self.author = author
        self.volumeNumber = volumeNumber
        self.isGapBetweenOwned = isGapBetweenOwned
    }
}
