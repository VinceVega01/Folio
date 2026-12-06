import Foundation

extension LibraryViewModel {
    // MARK: - Category Resolution, Lock Protection & CRUD

    nonisolated public static func resolveActiveCategoryID(
        forClassifiedType type: BookType,
        activeCategoryIDs: Set<String>,
        fallbackActiveID: String
    ) -> String {
        if activeCategoryIDs.contains(type.rawValue) {
            return type.rawValue
        }
        if activeCategoryIDs.contains(BookCategory.fallbackID) {
            return BookCategory.fallbackID
        }
        return fallbackActiveID
    }

    public func resolveActiveCategoryID(forClassifiedType type: BookType) -> String {
        let activeIDs = Set(categories.map(\.id))
        let fallback = categories.first?.id ?? BookCategory.fallbackID
        return Self.resolveActiveCategoryID(
            forClassifiedType: type,
            activeCategoryIDs: activeIDs,
            fallbackActiveID: fallback
        )
    }

    nonisolated public static func inferredDefaultCategoryID(for book: Book) -> String {
        if !book.defaultCategoryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return book.defaultCategoryID
        }
        let classified = BookTypeClassifier.classify(
            title: book.title,
            subtitle: book.subtitle,
            publisher: book.publisher,
            subjects: book.synopsis.isEmpty ? [] : [String(book.synopsis.prefix(400))],
            ddc: [],
            originalLanguage: ""
        )
        // If book was already a built-in type before defaultCategoryID existed and classifier gives sonstiges,
        // preserve the book's built-in rawValue if it's a valid BookType other than sonstiges.
        if classified == .sonstiges, let existingType = BookType(rawValue: book.categoryID), existingType != .sonstiges {
            return existingType.rawValue
        }
        return classified.rawValue
    }

    public func standardCategoryID(for book: Book) -> String {
        let rawDefault = Self.inferredDefaultCategoryID(for: book)
        if categories.contains(where: { $0.id == rawDefault }) {
            return rawDefault
        }
        if let mapped = BookType(rawValue: rawDefault) {
            return resolveActiveCategoryID(forClassifiedType: mapped)
        }
        return categories.contains(where: { $0.id == BookCategory.fallbackID })
            ? BookCategory.fallbackID
            : (categories.first?.id ?? BookCategory.fallbackID)
    }

    nonisolated public static func applyManualCategoryAssignment(
        to book: inout Book,
        targetCategoryID: String,
        activeCategoryIDs: Set<String>,
        fallbackActiveID: String
    ) {
        if book.defaultCategoryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            book.defaultCategoryID = inferredDefaultCategoryID(for: book)
        }
        let resolvedStandard: String
        if activeCategoryIDs.contains(book.defaultCategoryID) {
            resolvedStandard = book.defaultCategoryID
        } else if let mapped = BookType(rawValue: book.defaultCategoryID) {
            resolvedStandard = resolveActiveCategoryID(
                forClassifiedType: mapped,
                activeCategoryIDs: activeCategoryIDs,
                fallbackActiveID: fallbackActiveID
            )
        } else {
            resolvedStandard = fallbackActiveID
        }

        book.categoryID = targetCategoryID
        book.isCategoryLocked = (targetCategoryID != resolvedStandard)
    }

    nonisolated public static func applyAutomaticClassification(
        to book: inout Book,
        classifiedType: BookType,
        activeCategoryIDs: Set<String>,
        fallbackActiveID: String
    ) {
        book.defaultCategoryID = classifiedType.rawValue
        guard !book.isCategoryLocked else { return }
        book.categoryID = resolveActiveCategoryID(
            forClassifiedType: classifiedType,
            activeCategoryIDs: activeCategoryIDs,
            fallbackActiveID: fallbackActiveID
        )
    }

    public func assignManualCategory(_ targetCategoryID: String, to book: inout Book) {
        let activeIDs = Set(categories.map(\.id))
        let fallback = categories.first?.id ?? BookCategory.fallbackID
        Self.applyManualCategoryAssignment(
            to: &book,
            targetCategoryID: targetCategoryID,
            activeCategoryIDs: activeIDs,
            fallbackActiveID: fallback
        )
    }

    @discardableResult
    public func moveBook(id: UUID, toCategoryID targetID: String) -> Bool {
        guard var book = books.first(where: { $0.id == id }) else { return false }
        let targetCat = category(for: targetID)
        if book.categoryID == targetID {
            return true
        }
        assignManualCategory(targetID, to: &book)
        saveBook(book)
        showBanner(ScanBanner(
            kind: .success,
            title: "Verschoben nach „\(targetCat.name)“",
            subtitle: book.isCategoryLocked
                ? "\(book.title) · Kategorie angepinnt"
                : book.title,
            bookID: book.id
        ))
        return true
    }

    @discardableResult
    public func handleDroppedBookPayloads(_ payloads: [String], intoCategoryID targetID: String) -> Bool {
        let ids = payloads.compactMap { Self.bookID(fromDragPayload: $0) }
        guard !ids.isEmpty else { return false }
        let targetCat = category(for: targetID)
        var movedCount = 0
        var lastMovedTitle = ""
        for id in ids {
            if var book = books.first(where: { $0.id == id }), book.categoryID != targetID {
                assignManualCategory(targetID, to: &book)
                saveBook(book)
                movedCount += 1
                lastMovedTitle = book.title
            }
        }
        if movedCount == 1 {
            showBanner(ScanBanner(
                kind: .success,
                title: "Verschoben nach „\(targetCat.name)“",
                subtitle: "\(lastMovedTitle) · Kategorie angepinnt",
                bookID: ids.first
            ))
        } else if movedCount > 1 {
            showBanner(ScanBanner(
                kind: .success,
                title: "\(movedCount) Bücher nach „\(targetCat.name)“ verschoben",
                subtitle: "Kategorie wurde aktualisiert & angepinnt.",
                bookID: nil
            ))
        }
        return true
    }

    public func restoreStandardCategory(for bookID: UUID) {
        guard var book = books.first(where: { $0.id == bookID }) else { return }
        let standardID = standardCategoryID(for: book)
        let standardCat = category(for: standardID)
        if book.defaultCategoryID.isEmpty {
            book.defaultCategoryID = Self.inferredDefaultCategoryID(for: book)
        }
        book.categoryID = standardID
        book.isCategoryLocked = false
        saveBook(book)
        showBanner(ScanBanner(
            kind: .success,
            title: "Standard wiederhergestellt: „\(standardCat.name)“",
            subtitle: book.title,
            bookID: book.id
        ))
    }

    public func setCategoryLocked(_ locked: Bool, for bookID: UUID) {
        guard var book = books.first(where: { $0.id == bookID }) else { return }
        if book.defaultCategoryID.isEmpty {
            book.defaultCategoryID = Self.inferredDefaultCategoryID(for: book)
        }
        book.isCategoryLocked = locked
        saveBook(book)
        showBanner(ScanBanner(
            kind: .success,
            title: locked ? "Kategorie angepinnt" : "Kategorie-Pin entfernt",
            subtitle: book.title,
            bookID: book.id
        ))
    }

    // MARK: - Custom & Built-in Category Management

    @discardableResult
    public func addCustomCategory(
        name rawName: String,
        symbolName: String,
        colorKey: CategoryColorKey
    ) -> BookCategory {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = trimmed.isEmpty ? "Eigene Kategorie" : trimmed
        let newID = "custom_\(UUID().uuidString.prefix(8).lowercased())"
        let cat = BookCategory(
            id: newID,
            name: safeName,
            shortName: safeName,
            symbolName: symbolName.isEmpty ? "folder" : symbolName,
            colorKey: colorKey,
            isBuiltIn: false
        )
        database.upsertCategory(cat, sortIndex: categories.count + 100)
        categories = database.fetchActiveCategories()
        customCategoryOrderIDs = Self.normalizedCategoryOrder(
            from: customCategoryOrderIDs + [cat.id],
            availableIDs: categories.map(\.id)
        )
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
        showBanner(ScanBanner(
            kind: .success,
            title: "Kategorie erstellt: „\(cat.name)“",
            subtitle: "Du kannst Bücher direkt per Drag & Drop hierhin ziehen.",
            bookID: nil
        ))
        return cat
    }

    public func updateCategory(_ category: BookCategory) {
        let trimmed = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = category
        updated.name = trimmed
        if !updated.isBuiltIn {
            updated.shortName = trimmed
        }
        database.upsertCategory(updated)
        categories = database.fetchActiveCategories()
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
    }

    public func deleteCategory(id: String, moveBooksTo replacementID: String?) {
        guard categories.count > 1 else { return }
        guard let deleting = categories.first(where: { $0.id == id }) else { return }

        let remaining = categories.filter { $0.id != id }
        let targetID: String
        if let replacementID, remaining.contains(where: { $0.id == replacementID }) {
            targetID = replacementID
        } else if remaining.contains(where: { $0.id == BookCategory.fallbackID }) {
            targetID = BookCategory.fallbackID
        } else if let first = remaining.first {
            targetID = first.id
        } else {
            return
        }

        var movedCount = 0
        for index in books.indices where books[index].categoryID == id {
            if books[index].defaultCategoryID == id || books[index].defaultCategoryID.isEmpty {
                books[index].defaultCategoryID = targetID
            }
            books[index].categoryID = targetID
            if books[index].categoryID == books[index].defaultCategoryID {
                books[index].isCategoryLocked = false
            }
            books[index].updatedAt = Date()
            database.upsertBook(books[index])
            movedCount += 1
        }

        database.deleteCategory(id: id)
        categories = database.fetchActiveCategories()
        deletedBuiltInCategories = database.fetchDeletedBuiltInCategories()
        customCategoryOrderIDs.removeAll { $0 == id }

        if case .category(let selectedID) = selectedSection, selectedID == id {
            selectedSection = .allBooks
        }

        scheduleAutoBackupIfNeeded(reason: .dataChanged)
        let targetName = category(for: targetID).name
        showBanner(ScanBanner(
            kind: .success,
            title: "Kategorie „\(deleting.name)“ gelöscht",
            subtitle: movedCount > 0 ? "\(movedCount) Bücher nach „\(targetName)“ verschoben." : "Keine Bücher betroffen.",
            bookID: nil
        ))
    }

    public func restoreDeletedBuiltInCategories() {
        database.restoreAllDeletedBuiltInCategories()
        categories = database.fetchActiveCategories()
        deletedBuiltInCategories = database.fetchDeletedBuiltInCategories()
        customCategoryOrderIDs = Self.normalizedCategoryOrder(
            from: customCategoryOrderIDs,
            availableIDs: categories.map(\.id)
        )
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
        showBanner(ScanBanner(
            kind: .success,
            title: "Standard-Kategorien wiederhergestellt",
            subtitle: "Alle gelöschten Standard-Kategorien sind wieder in der Seitenleiste.",
            bookID: nil
        ))
    }

    public func restoreBuiltInCategory(id: String) {
        database.restoreBuiltInCategory(id: id)
        categories = database.fetchActiveCategories()
        deletedBuiltInCategories = database.fetchDeletedBuiltInCategories()
        customCategoryOrderIDs = Self.normalizedCategoryOrder(
            from: customCategoryOrderIDs,
            availableIDs: categories.map(\.id)
        )
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
    }

    // MARK: - Sidebar Category Ordering

    public func moveCategories(fromOffsets source: IndexSet, toOffset destination: Int) {
        var current = orderedCategories.map(\.id)
        current.move(fromOffsets: source, toOffset: destination)
        customCategoryOrderIDs = current
        bookTypeSortMode = .manual
    }

    public func moveCategory(_ id: String, direction: Int) {
        var current = orderedCategories.map(\.id)
        guard let idx = current.firstIndex(of: id) else { return }
        let target = idx + direction
        guard target >= 0 && target < current.count else { return }
        current.swapAt(idx, target)
        customCategoryOrderIDs = current
        bookTypeSortMode = .manual
    }

    public func resetCategoryOrder() {
        customCategoryOrderIDs = categories.map(\.id)
        bookTypeSortMode = .defaultOrder
    }
}
