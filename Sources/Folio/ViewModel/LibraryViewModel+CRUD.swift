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

    nonisolated public static func dragPayload(forBookID id: UUID) -> String {
        "\(bookDragPrefix)\(id.uuidString)"
    }

    nonisolated public static func bookID(fromDragPayload payload: String) -> UUID? {
        guard payload.hasPrefix(bookDragPrefix) else { return nil }
        return UUID(uuidString: String(payload.dropFirst(bookDragPrefix.count)))
    }

    @discardableResult
    public func moveBook(id: UUID, toType newType: BookType) -> Bool {
        guard var book = books.first(where: { $0.id == id }) else { return false }
        if book.bookType == newType {
            return true
        }
        book.bookType = newType
        saveBook(book)
        showBanner(ScanBanner(
            kind: .success,
            title: "Verschoben nach „\(newType.displayName)“",
            subtitle: book.title,
            bookID: book.id
        ))
        return true
    }

    @discardableResult
    public func handleDroppedBookPayloads(_ payloads: [String], into targetType: BookType) -> Bool {
        let ids = payloads.compactMap { Self.bookID(fromDragPayload: $0) }
        guard !ids.isEmpty else { return false }
        var movedCount = 0
        var lastMovedTitle = ""
        for id in ids {
            if var book = books.first(where: { $0.id == id }) {
                if book.bookType != targetType {
                    book.bookType = targetType
                    saveBook(book)
                    movedCount += 1
                    lastMovedTitle = book.title
                }
            }
        }
        if movedCount == 1 {
            showBanner(ScanBanner(
                kind: .success,
                title: "Verschoben nach „\(targetType.displayName)“",
                subtitle: lastMovedTitle,
                bookID: ids.first
            ))
        } else if movedCount > 1 {
            showBanner(ScanBanner(
                kind: .success,
                title: "\(movedCount) Bücher nach „\(targetType.displayName)“ verschoben",
                subtitle: "Kategorie wurde aktualisiert.",
                bookID: nil
            ))
        }
        return true
    }

    public func deleteBook(_ book: Book) {
        database.deleteBook(id: book.id)
        books.removeAll { $0.id == book.id }
        if editingBook?.id == book.id {
            editingBook = nil
        }
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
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
            seriesName: entry.seriesName,
            volumeNumber: Double(entry.volumeNumber),
            lookupStatus: .manual,
            source: "Manuell"
        )
        saveBook(book)
        editingBook = book
    }
}
