import Foundation

extension LibraryViewModel {
    // MARK: - CRUD & Series Operations

    public func saveBook(_ book: Book) {
        var updated = book
        updated.updatedAt = Date()
        database.upsertBook(updated)
        if let idx = books.firstIndex(where: { $0.id == updated.id }) {
            books[idx] = updated
        } else {
            books.insert(updated, at: 0)
        }
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
    }

    nonisolated public static let bookDragPrefix = "folio-book:"
    nonisolated public static let booksDragPrefix = "folio-books:"

    nonisolated public static func dragPayload(forBookID id: UUID) -> String {
        "\(bookDragPrefix)\(id.uuidString)"
    }

    nonisolated public static func dragPayload(forBookIDs ids: [UUID]) -> String {
        if ids.count == 1, let single = ids.first {
            return dragPayload(forBookID: single)
        }
        var seen = Set<UUID>()
        let unique = ids.filter { seen.insert($0).inserted }
        return "\(booksDragPrefix)\(unique.map(\.uuidString).joined(separator: ","))"
    }

    nonisolated public static func bookID(fromDragPayload payload: String) -> UUID? {
        guard payload.hasPrefix(bookDragPrefix) else { return nil }
        return UUID(uuidString: String(payload.dropFirst(bookDragPrefix.count)))
    }

    nonisolated public static func bookIDs(fromDragPayload payload: String) -> [UUID] {
        if payload.hasPrefix(booksDragPrefix) {
            let raw = String(payload.dropFirst(booksDragPrefix.count))
            var seen = Set<UUID>()
            return raw.split(separator: ",")
                .compactMap { UUID(uuidString: String($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { seen.insert($0).inserted }
        }
        if let single = bookID(fromDragPayload: payload) {
            return [single]
        }
        return []
    }

    public func deleteBook(_ book: Book) {
        database.deleteBook(id: book.id)
        books.removeAll { $0.id == book.id }
        selectedBookIDs.remove(book.id)
        if selectionAnchorBookID == book.id {
            selectionAnchorBookID = nil
        }
        if focusedBookID == book.id {
            focusedBookID = nil
        }
        if editingBook?.id == book.id {
            editingBook = nil
        }
        if synopsisBook?.id == book.id {
            synopsisBook = nil
        }
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
    }

    // MARK: - Synopsis / Klappentext

    public func presentSynopsis(for book: Book) {
        let latest = books.first(where: { $0.id == book.id }) ?? book
        synopsisFetchError = nil
        synopsisBook = latest
        if latest.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fetchSynopsis(for: latest, force: false)
        }
    }

    public func fetchSynopsis(for book: Book, force: Bool) {
        let latest = books.first(where: { $0.id == book.id }) ?? book
        if !force && !latest.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        isFetchingSynopsis = true
        synopsisFetchError = nil
        let targetID = latest.id
        let isbn = latest.isbn
        let title = latest.title
        let author = latest.authors
        let language = latest.language
        let service = synopsisService

        Task {
            let fetched = await service.fetchSynopsis(
                isbn: isbn,
                title: title,
                author: author,
                language: language
            )
            await MainActor.run {
                self.isFetchingSynopsis = false
                if let text = fetched, !text.isEmpty {
                    self.saveSynopsis(text, for: targetID)
                } else {
                    self.synopsisFetchError = "Kein Klappentext online gefunden. Du kannst ihn unten direkt selbst eintragen."
                }
            }
        }
    }

    public func saveSynopsis(_ text: String, for bookID: UUID) {
        guard var current = books.first(where: { $0.id == bookID }) else { return }
        current.synopsis = text.trimmingCharacters(in: .whitespacesAndNewlines)
        saveBook(current)
        if synopsisBook?.id == bookID {
            synopsisBook = current
        }
        if editingBook?.id == bookID {
            editingBook = current
        }
    }

    public func updateSeriesMeta(key: String, displayName: String, expectedTotal: Int?, isCompleted: Bool) {
        let meta = SeriesMeta(
            seriesKey: key,
            displayName: displayName,
            expectedTotalVolumes: expectedTotal,
            isCompletedSeries: isCompleted,
            notes: seriesMeta[key]?.notes ?? ""
        )
        database.upsertSeriesMeta(meta)
        seriesMeta[key] = meta
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
    }

    /// Automatically detects total published volumes for a series in the background if not yet known.
    public func scheduleAutoSeriesTotalIfNeeded(seriesName: String, author: String, bookType: BookType) {
        let key = VolumeParser.seriesKey(for: seriesName)
        guard !key.isEmpty else { return }
        // Don't overwrite already known total or start duplicate concurrent lookups
        if seriesMeta[key]?.expectedTotalVolumes != nil || detectingSeriesKeys.contains(key) {
            return
        }
        detectingSeriesKeys.insert(key)
        Task {
            let result = await seriesTotalService.lookupTotalVolumes(
                seriesName: seriesName,
                author: author,
                bookType: bookType
            )
            await MainActor.run {
                self.detectingSeriesKeys.remove(key)
                if let res = result {
                    let current = self.seriesMeta[key]
                    // Only apply if user hasn't set a value manually in the meantime
                    if current?.expectedTotalVolumes == nil {
                        self.updateSeriesMeta(
                            key: key,
                            displayName: current?.displayName ?? seriesName,
                            expectedTotal: res.totalVolumes,
                            isCompleted: res.isCompleted
                        )
                    }
                }
            }
        }
    }

    /// Explicitly fetches total volumes for a specific series (used by the Auto-Detect button).
    public func detectSeriesTotal(for group: SeriesGroup) async -> SeriesTotalLookupResult? {
        let key = group.key
        detectingSeriesKeys.insert(key)
        let result = await seriesTotalService.lookupTotalVolumes(
            seriesName: group.name,
            author: group.primaryAuthor,
            bookType: group.dominantType
        )
        detectingSeriesKeys.remove(key)
        if let res = result {
            updateSeriesMeta(
                key: key,
                displayName: group.name,
                expectedTotal: res.totalVolumes,
                isCompleted: res.isCompleted
            )
        }
        return result
    }

    /// Auto-detects total volumes for all series in the library that don't have one yet.
    public func autoDetectAllMissingSeriesTotals() {
        let targets = seriesGroups.filter { $0.expectedTotalVolumes == nil }
        for group in targets {
            scheduleAutoSeriesTotalIfNeeded(
                seriesName: group.name,
                author: group.primaryAuthor,
                bookType: group.dominantType
            )
        }
    }

    public func renameOrMergeSeries(fromKey: String, toNewName: String) {
        let cleanTarget = VolumeParser.cleanSeriesName(toNewName)
        guard !cleanTarget.isEmpty else { return }
        let targetKey = VolumeParser.seriesKey(for: cleanTarget)

        for i in books.indices {
            if VolumeParser.seriesKey(for: books[i].trimmedSeriesName) == fromKey {
                books[i].seriesName = cleanTarget
                books[i].updatedAt = Date()
                database.upsertBook(books[i])
            }
        }

        if fromKey != targetKey {
            if let oldMeta = seriesMeta[fromKey] {
                if seriesMeta[targetKey] == nil {
                    let migrated = SeriesMeta(
                        seriesKey: targetKey,
                        displayName: cleanTarget,
                        expectedTotalVolumes: oldMeta.expectedTotalVolumes,
                        isCompletedSeries: oldMeta.isCompletedSeries,
                        notes: oldMeta.notes
                    )
                    database.upsertSeriesMeta(migrated)
                    seriesMeta[targetKey] = migrated
                }
                database.deleteSeriesMeta(key: fromKey)
                seriesMeta.removeValue(forKey: fromKey)
            }
        } else if var existing = seriesMeta[targetKey] {
            existing.displayName = cleanTarget
            database.upsertSeriesMeta(existing)
            seriesMeta[targetKey] = existing
        }
    }

    public func createMissingVolumePlaceholder(entry: MissingVolumeEntry) {
        let book = Book(
            isbn: "",
            title: "\(entry.seriesName) – Band \(entry.volumeNumber)",
            authors: entry.author,
            bookType: entry.bookType,
            categoryID: entry.categoryID,
            defaultCategoryID: entry.categoryID,
            seriesName: entry.seriesName,
            volumeNumber: Double(entry.volumeNumber),
            lookupStatus: .manual,
            source: "Manuell"
        )
        saveBook(book)
        editingBook = book
    }

    // MARK: - Direct Book Ordering (Single-Volume ISBN-13 Lookup)

    public func openOrderPage(
        for group: SeriesGroup,
        volumeNumber: Int,
        store: BookOrderStore? = nil
    ) {
        let targetStore = store ?? preferredBookStore
        let entryKey = "\(group.key)#\(volumeNumber)"
        guard !resolvingOrderVolumeIDs.contains(entryKey) else { return }

        if let cachedISBN = resolvedMissingISBNs[entryKey],
           let url = BookOrderService.orderURL(for: targetStore, isbn: cachedISBN) {
            BookOrderService.openInBrowser(url)
            showBanner(ScanBanner(
                kind: .success,
                title: "ISBN \(ISBNUtils.formatted(cachedISBN)) bei \(targetStore.shortName) geöffnet",
                subtitle: "\(group.name) – Band \(volumeNumber)",
                bookID: nil
            ))
            return
        }

        resolvingOrderVolumeIDs.insert(entryKey)
        Task {
            let resolvedISBN = await BookOrderService.resolvePrintISBN(for: group, volumeNumber: volumeNumber)
            await MainActor.run {
                self.resolvingOrderVolumeIDs.remove(entryKey)
                if let isbn = resolvedISBN,
                   let url = BookOrderService.orderURL(for: targetStore, isbn: isbn) {
                    self.resolvedMissingISBNs[entryKey] = isbn
                    BookOrderService.openInBrowser(url)
                    self.showBanner(ScanBanner(
                        kind: .success,
                        title: "ISBN \(ISBNUtils.formatted(isbn)) bei \(targetStore.shortName) geöffnet",
                        subtitle: "\(group.name) – Band \(volumeNumber)",
                        bookID: nil
                    ))
                } else {
                    let fallbackQuery = BookOrderService.fallbackSearchQuery(
                        seriesName: group.name,
                        volumeNumber: volumeNumber,
                        author: group.primaryAuthor,
                        bookType: group.dominantType
                    )
                    if let url = BookOrderService.orderURL(for: targetStore, query: fallbackQuery) {
                        BookOrderService.openInBrowser(url)
                    }
                    self.showBanner(ScanBanner(
                        kind: .needsReview,
                        title: "Keine exakte ISBN gefunden — Titelsuche geöffnet",
                        subtitle: "„\(fallbackQuery)“ bei \(targetStore.displayName)",
                        bookID: nil
                    ))
                }
            }
        }
    }
}
