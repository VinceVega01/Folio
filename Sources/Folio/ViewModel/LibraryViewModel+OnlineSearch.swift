import Foundation

extension LibraryViewModel {
    // MARK: - Online Book Search & Instant Add

    public func triggerOnlineSearch(immediate: Bool = false) {
        onlineSearchTask?.cancel()
        let trimmed = onlineSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            onlineSearchResults = []
            isSearchingOnline = false
            return
        }

        isSearchingOnline = true
        let service = onlineSearchService
        let selectedLang = onlineSearchLanguage
        onlineSearchTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
            }
            let results = await service.search(query: trimmed, languageFilter: selectedLang)
            if Task.isCancelled { return }
            await MainActor.run {
                if self.onlineSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed
                    && self.onlineSearchLanguage == selectedLang {
                    self.onlineSearchResults = results
                    self.isSearchingOnline = false
                }
            }
        }
    }

    public func matchingBookInLibrary(for result: OnlineBookSearchResult) -> Book? {
        if !result.isbn.isEmpty,
           let byISBN = books.first(where: { $0.isbn == result.isbn }) {
            return byISBN
        }
        let targetTitle = Self.compactCompare(result.title)
        guard !targetTitle.isEmpty else { return nil }
        return books.first { book in
            Self.compactCompare(book.title) == targetTitle
        }
    }

    public func isOnlineResultInLibrary(_ result: OnlineBookSearchResult) -> Bool {
        matchingBookInLibrary(for: result) != nil
    }

    public func addBookFromOnlineSearch(_ result: OnlineBookSearchResult) {
        if var existing = matchingBookInLibrary(for: result) {
            SoundFeedback.playDuplicate(enabled: soundEnabled)
            if incrementOnDuplicate {
                existing.quantity += 1
                existing.updatedAt = Date()
                saveBook(existing)
                showBanner(ScanBanner(
                    kind: .duplicate,
                    title: "Exemplar erhöht (\(existing.quantity)×): \(existing.title)",
                    subtitle: "Buch war bereits im Regal.",
                    bookID: existing.id
                ))
            } else {
                showBanner(ScanBanner(
                    kind: .duplicate,
                    title: "Bereits im Inventar: \(existing.title)",
                    subtitle: "Klicke zum Bearbeiten auf das Buch in deiner Bibliothek.",
                    bookID: existing.id
                ))
            }
            return
        }

        let resolvedCatID = resolveActiveCategoryID(forClassifiedType: result.bookType)
        let book = Book(
            isbn: result.isbn,
            title: result.title,
            subtitle: result.subtitle,
            authors: result.authors,
            publisher: result.publisher,
            publishedYear: result.publishedYear,
            language: result.language,
            pageCount: result.pageCount,
            bookType: result.bookType,
            categoryID: resolvedCatID,
            defaultCategoryID: result.bookType.rawValue,
            isCategoryLocked: false,
            seriesName: result.seriesName,
            volumeNumber: result.volumeNumber,
            volumeEndNumber: result.volumeEndNumber,
            quantity: 1,
            coverURL: result.coverURL,
            synopsis: result.synopsis,
            lookupStatus: .resolved,
            source: result.source
        )
        saveBook(book)
        SoundFeedback.playSuccess(enabled: soundEnabled)
        showBanner(ScanBanner(
            kind: .success,
            title: "Hinzugefügt: \(book.title)",
            subtitle: "\(category(for: book.categoryID).effectiveShortName) · Quelle: \(result.source)",
            bookID: book.id
        ))

        let bookID = book.id
        addingOnlineResultIDs.insert(result.id)
        let lookup = lookupService
        let searchService = onlineSearchService

        Task {
            // 1. If result lacks ISBN, publisher, or page count (e.g. Apple Books), enrich with DNB print edition!
            var dnbMatch: (isbn: String, metadata: BookMetadataResult)?
            if result.isbn.isEmpty || result.publisher.isEmpty || result.pageCount == nil {
                dnbMatch = await searchService.enrichWithDNB(
                    title: result.title,
                    author: result.authors,
                    preferredLanguage: result.language.isEmpty ? "Deutsch" : result.language
                )
            }

            let effectiveISBN = result.isbn.isEmpty ? (dnbMatch?.isbn ?? "") : result.isbn
            let effectiveSeries = !result.seriesName.isEmpty ? result.seriesName : (dnbMatch?.metadata.seriesName ?? "")
            let effectiveOriginalTitle = !result.originalTitle.isEmpty ? result.originalTitle : (dnbMatch?.metadata.originalTitle ?? "")
            let primaryCoverURL = !result.coverURL.isEmpty ? result.coverURL : (dnbMatch?.metadata.coverURL ?? "")

            // 2. Download & cache cover locally (keeps crisp Apple cover or DNB/OpenLibrary cover)
            let coverFetched = await lookup.fetchCoverData(isbn: effectiveISBN, primaryURL: primaryCoverURL)

            // 3. Enrich series & volume via Wikidata if still empty
            var wikiResult: WikidataSeriesMatch?
            if effectiveSeries.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                wikiResult = await WikidataSeriesService.shared.lookupBookSeries(
                    title: result.title,
                    originalTitle: effectiveOriginalTitle,
                    author: result.authors
                )
            }

            await MainActor.run {
                self.addingOnlineResultIDs.remove(result.id)
                guard var current = self.books.first(where: { $0.id == bookID }) else { return }
                var changed = false

                if let dnb = dnbMatch {
                    let m = dnb.metadata
                    if current.isbn.isEmpty && !dnb.isbn.isEmpty {
                        current.isbn = dnb.isbn
                        changed = true
                    }
                    if current.publisher.isEmpty && !m.publisher.isEmpty {
                        current.publisher = m.publisher
                        changed = true
                    }
                    if current.pageCount == nil, let pages = m.pageCount {
                        current.pageCount = pages
                        changed = true
                    }
                    if current.subtitle.isEmpty && !m.subtitle.isEmpty {
                        current.subtitle = m.subtitle
                        changed = true
                    }
                    if current.publishedYear.isEmpty && !m.publishedYear.isEmpty {
                        current.publishedYear = m.publishedYear
                        changed = true
                    }
                    if current.language.isEmpty && !m.language.isEmpty {
                        current.language = m.language
                        changed = true
                    }
                    if current.seriesName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !m.seriesName.isEmpty {
                        current.seriesName = m.seriesName
                        changed = true
                    }
                    if current.volumeNumber == nil, let vol = m.volumeNumber {
                        current.volumeNumber = vol
                        current.volumeEndNumber = m.volumeEndNumber
                        changed = true
                    }
                    if m.bookType != .sonstiges {
                        if current.defaultCategoryID.isEmpty || current.defaultCategoryID == BookCategory.fallbackID {
                            current.defaultCategoryID = m.bookType.rawValue
                            changed = true
                        }
                        if !current.isCategoryLocked && current.categoryID == BookCategory.fallbackID {
                            current.categoryID = self.resolveActiveCategoryID(forClassifiedType: m.bookType)
                            changed = true
                        }
                    }
                    if current.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !m.synopsis.isEmpty {
                        current.synopsis = m.synopsis
                        changed = true
                    }
                    if !current.source.contains("DNB") {
                        current.source += " + DNB"
                        changed = true
                    }
                }

                if let fetched = coverFetched {
                    let key = current.isbn.isEmpty ? current.id.uuidString : current.isbn
                    if let savedName = self.database.saveCoverData(fetched.data, forISBN: key) {
                        current.coverFilename = savedName
                        current.coverURL = fetched.url
                        changed = true
                    }
                }

                if let wiki = wikiResult, current.seriesName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    current.seriesName = wiki.seriesName
                    if current.volumeNumber == nil {
                        current.volumeNumber = wiki.volumeNumber
                    }
                    if !current.source.contains("Wikidata") {
                        current.source += " + Wikidata"
                    }
                    changed = true
                }

                if changed {
                    self.saveBook(current)
                }

                if current.isPartOfSeries {
                    self.scheduleAutoSeriesTotalIfNeeded(
                        seriesName: current.trimmedSeriesName,
                        author: current.authors,
                        bookType: current.bookType
                    )
                }
            }
        }
    }

    private static func compactCompare(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }
}
