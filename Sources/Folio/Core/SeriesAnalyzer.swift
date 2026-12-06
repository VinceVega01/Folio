import Foundation

public enum SeriesAnalyzer {
    public static func analyze(
        books: [Book],
        seriesMetaMap: [String: SeriesMeta]
    ) -> [SeriesGroup] {
        var grouped: [String: [Book]] = [:]
        for book in books where book.isPartOfSeries {
            let key = VolumeParser.seriesKey(for: book.trimmedSeriesName)
            guard !key.isEmpty else { continue }
            grouped[key, default: []].append(book)
        }

        var results: [SeriesGroup] = []
        results.reserveCapacity(grouped.count)

        for (key, groupBooks) in grouped {
            let meta = seriesMetaMap[key]

            // Sort books by volume number, then title
            let sortedBooks = groupBooks.sorted { lhs, rhs in
                switch (lhs.volumeNumber, rhs.volumeNumber) {
                case let (l?, r?):
                    if abs(l - r) > 0.001 { return l < r }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
            }

            // Pick best display name (from saved meta, or most frequent capitalization among books)
            let displayName: String
            if let metaName = meta?.displayName, !metaName.trimmingCharacters(in: .whitespaces).isEmpty {
                displayName = metaName
            } else {
                let freq = Dictionary(grouping: sortedBooks, by: { $0.trimmedSeriesName })
                    .max(by: { $0.value.count < $1.value.count })?.key
                displayName = freq ?? sortedBooks.first?.trimmedSeriesName ?? key
            }

            // Dominant category / book type
            let dominantCategoryID = Dictionary(grouping: sortedBooks, by: { $0.categoryID })
                .max(by: { $0.value.count < $1.value.count })?.key ?? BookCategory.fallbackID
            let dominantType = BookType(rawValue: dominantCategoryID) ?? .sonstiges

            // Primary author
            let primaryAuthor = sortedBooks
                .map { $0.authors.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? ""

            // Map covered integer volumes (>= 1) -> book IDs
            var volToBooks: [Int: [UUID]] = [:]
            var omnibusCovered: Set<Int> = []
            var unnumbered: [Book] = []
            var special: [Book] = []

            for book in sortedBooks {
                guard let vStart = book.volumeNumber else {
                    unnumbered.append(book)
                    continue
                }
                let covered = book.coveredIntegerVolumes.filter { $0 >= 1 }
                if covered.isEmpty {
                    // Band 0 or decimal special like 13.5
                    special.append(book)
                } else {
                    let isOmnibus = (book.volumeEndNumber ?? vStart) > vStart
                    for num in covered {
                        volToBooks[num, default: []].append(book.id)
                        if isOmnibus {
                            omnibusCovered.insert(num)
                        }
                    }
                    // If omnibus starts at 0, also keep Band 0 as special
                    if vStart < 1 {
                        special.append(book)
                    }
                }
            }

            let ownedNumbers = Set(volToBooks.keys)
            let highestOwned = ownedNumbers.max() ?? 0
            let expectedTotal = meta?.expectedTotalVolumes
            let upperBound = min(max(highestOwned, expectedTotal ?? 0), 300)

            var slots: [VolumeSlot] = []
            var missingInRange: [Int] = []
            var missingAfterHighest: [Int] = []

            if upperBound >= 1 {
                for n in 1...upperBound {
                    let matchingIDs = volToBooks[n] ?? []
                    let owned = !matchingIDs.isEmpty
                    let inOwnedSpan = n < highestOwned
                    if !owned {
                        if inOwnedSpan {
                            missingInRange.append(n)
                        } else {
                            missingAfterHighest.append(n)
                        }
                    }
                    slots.append(
                        VolumeSlot(
                            number: n,
                            isOwned: owned,
                            isGapBetweenOwned: !owned && inOwnedSpan,
                            matchingBookIDs: matchingIDs,
                            isOmnibusCovered: omnibusCovered.contains(n)
                        )
                    )
                }
            }

            results.append(
                SeriesGroup(
                    key: key,
                    name: displayName,
                    books: sortedBooks,
                    dominantCategoryID: dominantCategoryID,
                    dominantType: dominantType,
                    primaryAuthor: primaryAuthor,
                    expectedTotalVolumes: expectedTotal,
                    isCompletedSeries: meta?.isCompletedSeries ?? false,
                    ownedVolumeNumbers: ownedNumbers,
                    missingInRange: missingInRange,
                    missingAfterHighest: missingAfterHighest,
                    slots: slots,
                    unnumberedBooks: unnumbered,
                    specialVolumes: special
                )
            )
        }

        return results.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public static func missingEntries(from groups: [SeriesGroup]) -> [MissingVolumeEntry] {
        var list: [MissingVolumeEntry] = []
        for group in groups {
            for vol in group.missingInRange {
                list.append(
                    MissingVolumeEntry(
                        seriesKey: group.key,
                        seriesName: group.name,
                        categoryID: group.dominantCategoryID,
                        bookType: group.dominantType,
                        author: group.primaryAuthor,
                        volumeNumber: vol,
                        isGapBetweenOwned: true
                    )
                )
            }
            for vol in group.missingAfterHighest {
                list.append(
                    MissingVolumeEntry(
                        seriesKey: group.key,
                        seriesName: group.name,
                        categoryID: group.dominantCategoryID,
                        bookType: group.dominantType,
                        author: group.primaryAuthor,
                        volumeNumber: vol,
                        isGapBetweenOwned: false
                    )
                )
            }
        }
        return list
    }
}
