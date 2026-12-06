import Foundation
import AppKit

public enum SelectionDirection: Sendable {
    case up
    case down
    case left
    case right
}

extension LibraryViewModel {
    // MARK: - Pure Selection Logic (Testable)

    nonisolated public static func resolveClickSelection(
        clickedID: UUID,
        orderedIDs: [UUID],
        currentSelection: Set<UUID>,
        anchorID: UUID?,
        isCommandPressed: Bool,
        isShiftPressed: Bool
    ) -> (selection: Set<UUID>, anchor: UUID?, focused: UUID?) {
        guard orderedIDs.contains(clickedID) else {
            return (currentSelection, anchorID, clickedID)
        }

        if isShiftPressed {
            let effectiveAnchor: UUID
            if let anchorID, orderedIDs.contains(anchorID) {
                effectiveAnchor = anchorID
            } else if let firstSelected = orderedIDs.first(where: { currentSelection.contains($0) }) {
                effectiveAnchor = firstSelected
            } else {
                effectiveAnchor = clickedID
            }

            if let anchorIdx = orderedIDs.firstIndex(of: effectiveAnchor),
               let clickedIdx = orderedIDs.firstIndex(of: clickedID) {
                let lower = min(anchorIdx, clickedIdx)
                let upper = max(anchorIdx, clickedIdx)
                let rangeSet = Set(orderedIDs[lower...upper])
                let resultSelection = isCommandPressed ? currentSelection.union(rangeSet) : rangeSet
                return (resultSelection, effectiveAnchor, clickedID)
            }
        }

        if isCommandPressed {
            var next = currentSelection
            if next.contains(clickedID) {
                next.remove(clickedID)
            } else {
                next.insert(clickedID)
            }
            return (next, clickedID, clickedID)
        }

        return ([clickedID], clickedID, clickedID)
    }

    nonisolated public static func resolveArrowSelection(
        direction: SelectionDirection,
        orderedIDs: [UUID],
        currentSelection: Set<UUID>,
        anchorID: UUID?,
        focusedID: UUID?,
        columnsCount: Int,
        extend: Bool
    ) -> (selection: Set<UUID>, anchor: UUID?, focused: UUID?) {
        guard !orderedIDs.isEmpty else {
            return ([], nil, nil)
        }

        let cols = max(1, columnsCount)
        let currentIndex: Int?
        if let focusedID, let idx = orderedIDs.firstIndex(of: focusedID) {
            currentIndex = idx
        } else if let firstSelectedIdx = orderedIDs.firstIndex(where: { currentSelection.contains($0) }) {
            currentIndex = firstSelectedIdx
        } else {
            currentIndex = nil
        }

        let targetIndex: Int
        if let idx = currentIndex {
            let delta: Int
            switch direction {
            case .left: delta = -1
            case .right: delta = 1
            case .up: delta = -cols
            case .down: delta = cols
            }
            targetIndex = min(max(0, idx + delta), orderedIDs.count - 1)
        } else {
            switch direction {
            case .right, .down:
                targetIndex = 0
            case .left, .up:
                targetIndex = orderedIDs.count - 1
            }
        }

        let targetID = orderedIDs[targetIndex]

        if extend {
            let effectiveAnchor: UUID
            if let anchorID, orderedIDs.contains(anchorID) {
                effectiveAnchor = anchorID
            } else if let idx = currentIndex {
                effectiveAnchor = orderedIDs[idx]
            } else {
                effectiveAnchor = targetID
            }
            if let anchorIdx = orderedIDs.firstIndex(of: effectiveAnchor) {
                let lower = min(anchorIdx, targetIndex)
                let upper = max(anchorIdx, targetIndex)
                return (Set(orderedIDs[lower...upper]), effectiveAnchor, targetID)
            }
        }

        return ([targetID], targetID, targetID)
    }

    // MARK: - Selection Actions

    public func clearSelection() {
        selectedBookIDs.removeAll()
        selectionAnchorBookID = nil
        focusedBookID = nil
    }

    public func selectAllBooks(in items: [Book]) {
        let ordered = items.map(\.id)
        selectedBookIDs = Set(ordered)
        if selectionAnchorBookID == nil || !(selectionAnchorBookID.map { selectedBookIDs.contains($0) } ?? false) {
            selectionAnchorBookID = ordered.first
        }
        if focusedBookID == nil || !(focusedBookID.map { selectedBookIDs.contains($0) } ?? false) {
            focusedBookID = ordered.last
        }
    }

    public func pruneSelection(to visibleIDs: Set<UUID>) {
        let filtered = selectedBookIDs.intersection(visibleIDs)
        if filtered != selectedBookIDs {
            selectedBookIDs = filtered
        }
        if let anchor = selectionAnchorBookID, !visibleIDs.contains(anchor) {
            selectionAnchorBookID = nil
        }
        if let focused = focusedBookID, !visibleIDs.contains(focused) {
            focusedBookID = nil
        }
    }

    public func toggleBookSelection(_ book: Book) {
        if selectedBookIDs.contains(book.id) {
            selectedBookIDs.remove(book.id)
        } else {
            selectedBookIDs.insert(book.id)
        }
        selectionAnchorBookID = book.id
        focusedBookID = book.id
    }

    public func handleBookClick(_ book: Book, in items: [Book], modifiers: NSEvent.ModifierFlags) {
        let orderedIDs = items.map(\.id)
        let resolved = Self.resolveClickSelection(
            clickedID: book.id,
            orderedIDs: orderedIDs,
            currentSelection: selectedBookIDs,
            anchorID: selectionAnchorBookID,
            isCommandPressed: modifiers.contains(.command),
            isShiftPressed: modifiers.contains(.shift)
        )
        selectedBookIDs = resolved.selection
        selectionAnchorBookID = resolved.anchor
        focusedBookID = resolved.focused
    }

    @discardableResult
    public func moveSelection(
        _ direction: SelectionDirection,
        in items: [Book],
        columnsCount: Int,
        extend: Bool
    ) -> UUID? {
        let orderedIDs = items.map(\.id)
        let resolved = Self.resolveArrowSelection(
            direction: direction,
            orderedIDs: orderedIDs,
            currentSelection: selectedBookIDs,
            anchorID: selectionAnchorBookID,
            focusedID: focusedBookID,
            columnsCount: columnsCount,
            extend: extend
        )
        selectedBookIDs = resolved.selection
        selectionAnchorBookID = resolved.anchor
        focusedBookID = resolved.focused
        return resolved.focused
    }

    public func selectedBooks(in items: [Book]) -> [Book] {
        items.filter { selectedBookIDs.contains($0.id) }
    }

    public func requestDeleteSelectedBooks() {
        guard !selectedBookIDs.isEmpty else { return }
        isConfirmingBulkDelete = true
    }

    // MARK: - Favorites & Transactional Bulk Mutations

    public func toggleFavorite(for bookID: UUID) {
        guard var book = books.first(where: { $0.id == bookID }) else { return }
        book.isFavorite.toggle()
        saveBook(book)
    }

    public func setFavorite(_ isFavorite: Bool, forBookIDs ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        var updatedBooks: [Book] = []
        for idx in books.indices where ids.contains(books[idx].id) {
            if books[idx].isFavorite != isFavorite {
                books[idx].isFavorite = isFavorite
                books[idx].updatedAt = now
                updatedBooks.append(books[idx])
            }
        }
        guard !updatedBooks.isEmpty else { return }
        database.upsertBooks(updatedBooks)
        syncOpenDetailSheets(with: updatedBooks)
        scheduleAutoBackupIfNeeded(reason: .dataChanged)

        if updatedBooks.count == 1, let single = updatedBooks.first {
            showBanner(ScanBanner(
                kind: .success,
                title: isFavorite ? "Zu Favoriten hinzugefügt" : "Aus Favoriten entfernt",
                subtitle: single.title,
                bookID: single.id
            ))
        } else {
            showBanner(ScanBanner(
                kind: .success,
                title: isFavorite
                    ? "\(updatedBooks.count) Bücher zu Favoriten hinzugefügt"
                    : "\(updatedBooks.count) Bücher aus Favoriten entfernt",
                subtitle: "Auswahl aktualisiert",
                bookID: nil
            ))
        }
    }

    @discardableResult
    public func handleDroppedBookPayloadsIntoFavorites(_ payloads: [String]) -> Bool {
        var seen = Set<UUID>()
        let ids = payloads.flatMap { Self.bookIDs(fromDragPayload: $0) }
            .filter { seen.insert($0).inserted }
        guard !ids.isEmpty else { return false }
        setFavorite(true, forBookIDs: Set(ids))
        return true
    }

    public func moveBooks(ids: Set<UUID>, toCategoryID targetID: String) {
        guard !ids.isEmpty else { return }
        let targetCat = category(for: targetID)
        let activeIDs = Set(categories.map(\.id))
        let fallback = categories.first?.id ?? BookCategory.fallbackID
        let now = Date()

        var updatedBooks: [Book] = []
        for idx in books.indices where ids.contains(books[idx].id) {
            if books[idx].categoryID != targetID {
                Self.applyManualCategoryAssignment(
                    to: &books[idx],
                    targetCategoryID: targetID,
                    activeCategoryIDs: activeIDs,
                    fallbackActiveID: fallback
                )
                books[idx].updatedAt = now
                updatedBooks.append(books[idx])
            }
        }
        guard !updatedBooks.isEmpty else { return }
        database.upsertBooks(updatedBooks)
        syncOpenDetailSheets(with: updatedBooks)
        scheduleAutoBackupIfNeeded(reason: .dataChanged)

        if updatedBooks.count == 1, let single = updatedBooks.first {
            showBanner(ScanBanner(
                kind: .success,
                title: "Verschoben nach „\(targetCat.name)“",
                subtitle: single.isCategoryLocked
                    ? "\(single.title) · Kategorie angepinnt"
                    : single.title,
                bookID: single.id
            ))
        } else {
            showBanner(ScanBanner(
                kind: .success,
                title: "\(updatedBooks.count) Bücher nach „\(targetCat.name)“ verschoben",
                subtitle: "Kategorie wurde aktualisiert & angepinnt.",
                bookID: nil
            ))
        }
    }

    public func restoreStandardCategory(forBookIDs ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        var updatedBooks: [Book] = []
        for idx in books.indices where ids.contains(books[idx].id) {
            let standardID = standardCategoryID(for: books[idx])
            if books[idx].defaultCategoryID.isEmpty {
                books[idx].defaultCategoryID = Self.inferredDefaultCategoryID(for: books[idx])
            }
            if books[idx].categoryID != standardID || books[idx].isCategoryLocked {
                books[idx].categoryID = standardID
                books[idx].isCategoryLocked = false
                books[idx].updatedAt = now
                updatedBooks.append(books[idx])
            }
        }
        guard !updatedBooks.isEmpty else { return }
        database.upsertBooks(updatedBooks)
        syncOpenDetailSheets(with: updatedBooks)
        scheduleAutoBackupIfNeeded(reason: .dataChanged)

        showBanner(ScanBanner(
            kind: .success,
            title: updatedBooks.count == 1
                ? "Standard wiederhergestellt"
                : "Standard für \(updatedBooks.count) Bücher wiederhergestellt",
            subtitle: updatedBooks.count == 1 ? updatedBooks[0].title : "Automatische Kategoriezuordnung aktiv",
            bookID: updatedBooks.count == 1 ? updatedBooks[0].id : nil
        ))
    }

    public func setCategoryLocked(_ locked: Bool, forBookIDs ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let now = Date()
        var updatedBooks: [Book] = []
        for idx in books.indices where ids.contains(books[idx].id) {
            if books[idx].defaultCategoryID.isEmpty {
                books[idx].defaultCategoryID = Self.inferredDefaultCategoryID(for: books[idx])
            }
            if books[idx].isCategoryLocked != locked {
                books[idx].isCategoryLocked = locked
                books[idx].updatedAt = now
                updatedBooks.append(books[idx])
            }
        }
        guard !updatedBooks.isEmpty else { return }
        database.upsertBooks(updatedBooks)
        syncOpenDetailSheets(with: updatedBooks)
        scheduleAutoBackupIfNeeded(reason: .dataChanged)

        showBanner(ScanBanner(
            kind: .success,
            title: locked
                ? (updatedBooks.count == 1 ? "Kategorie angepinnt" : "Kategorie für \(updatedBooks.count) Bücher angepinnt")
                : (updatedBooks.count == 1 ? "Kategorie-Pin entfernt" : "Kategorie-Pin für \(updatedBooks.count) Bücher entfernt"),
            subtitle: updatedBooks.count == 1 ? updatedBooks[0].title : "Auswahl aktualisiert",
            bookID: updatedBooks.count == 1 ? updatedBooks[0].id : nil
        ))
    }

    public func assignSeriesName(_ rawSeriesName: String, forBookIDs ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let trimmed = rawSeriesName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.isEmpty ? "" : VolumeParser.cleanSeriesName(trimmed)
        let now = Date()
        var updatedBooks: [Book] = []
        for idx in books.indices where ids.contains(books[idx].id) {
            if books[idx].seriesName != cleaned {
                books[idx].seriesName = cleaned
                books[idx].updatedAt = now
                updatedBooks.append(books[idx])
            }
        }
        guard !updatedBooks.isEmpty else { return }
        database.upsertBooks(updatedBooks)
        syncOpenDetailSheets(with: updatedBooks)
        scheduleAutoBackupIfNeeded(reason: .dataChanged)

        showBanner(ScanBanner(
            kind: .success,
            title: cleaned.isEmpty
                ? "Reihe bei \(updatedBooks.count) \(updatedBooks.count == 1 ? "Buch" : "Büchern") entfernt"
                : "Reihe „\(cleaned)“ zugewiesen",
            subtitle: "\(updatedBooks.count) \(updatedBooks.count == 1 ? "Buch" : "Bücher") aktualisiert",
            bookID: nil
        ))
    }

    public func deleteBooks(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let targetList = Array(ids)
        let count = books.filter { ids.contains($0.id) }.count
        guard count > 0 else { return }

        database.deleteBooks(ids: targetList)
        books.removeAll { ids.contains($0.id) }
        selectedBookIDs.subtract(ids)
        if let anchor = selectionAnchorBookID, ids.contains(anchor) {
            selectionAnchorBookID = nil
        }
        if let focused = focusedBookID, ids.contains(focused) {
            focusedBookID = nil
        }
        if let editing = editingBook, ids.contains(editing.id) {
            editingBook = nil
        }
        if let syn = synopsisBook, ids.contains(syn.id) {
            synopsisBook = nil
        }
        scheduleAutoBackupIfNeeded(reason: .dataChanged)

        showBanner(ScanBanner(
            kind: .success,
            title: count == 1 ? "1 Buch gelöscht" : "\(count) Bücher gelöscht",
            subtitle: "Aus deinem Inventar entfernt",
            bookID: nil
        ))
    }

    public func refreshMetadata(forBookIDs ids: Set<UUID>) {
        let targets: [(id: UUID, isbn: String)] = books.compactMap { book in
            guard ids.contains(book.id),
                  let isbn = ISBNUtils.normalize(book.isbn) else {
                return nil
            }
            return (book.id, isbn)
        }
        guard !targets.isEmpty else {
            showBanner(ScanBanner(
                kind: .error,
                title: "Keine gültigen ISBNs in der Auswahl",
                subtitle: "Online-Daten können nur für Bücher mit gültiger ISBN abgerufen werden.",
                bookID: nil
            ))
            return
        }

        activeLookupsCount += targets.count
        showBanner(ScanBanner(
            kind: .loading,
            title: "Aktualisiere \(targets.count) \(targets.count == 1 ? "Buch" : "Bücher") …",
            subtitle: "Frage DNB / Google Books / Open Library ab",
            bookID: nil
        ))

        Task {
            var updatedCount = 0
            for target in targets {
                let meta = await lookupService.lookup(isbn: target.isbn)
                await MainActor.run {
                    self.activeLookupsCount = max(0, self.activeLookupsCount - 1)
                    if meta != nil {
                        updatedCount += 1
                    }
                    self.applyLookupResult(meta, toBookID: target.id, isbn: target.isbn, playSound: false)
                }
            }
            await MainActor.run {
                self.showBanner(ScanBanner(
                    kind: .success,
                    title: "Online-Abruf abgeschlossen",
                    subtitle: "\(updatedCount) von \(targets.count) \(targets.count == 1 ? "Buch" : "Büchern") aktualisiert",
                    bookID: nil
                ))
            }
        }
    }

    private func syncOpenDetailSheets(with updatedBooks: [Book]) {
        let byID = Dictionary(uniqueKeysWithValues: updatedBooks.map { ($0.id, $0) })
        if let editing = editingBook, let fresh = byID[editing.id] {
            editingBook = fresh
        }
        if let syn = synopsisBook, let fresh = byID[syn.id] {
            synopsisBook = fresh
        }
    }
}
