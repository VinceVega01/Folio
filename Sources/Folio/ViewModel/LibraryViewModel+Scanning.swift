import Foundation

extension LibraryViewModel {
    // MARK: - Live Scanner & ISBN Lookup

    public func submitScanInput() {
        let raw = scanInputText
        scanInputText = ""
        handleScannedCode(raw)
    }

    public func handleScannedCode(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let isbn = ISBNUtils.normalize(trimmed) else {
            SoundFeedback.playError(enabled: soundEnabled)
            showBanner(ScanBanner(
                kind: .error,
                title: "Kein gültiger Buch-Barcode",
                subtitle: "„\(trimmed.prefix(32))“ ist keine gültige ISBN-10/13 oder EAN-13.",
                bookID: nil
            ))
            return
        }

        // Duplicate check
        if var existing = books.first(where: { $0.isbn == isbn }) {
            SoundFeedback.playDuplicate(enabled: soundEnabled)
            if incrementOnDuplicate {
                existing.quantity += 1
                existing.updatedAt = Date()
                saveBook(existing)
                showBanner(ScanBanner(
                    kind: .duplicate,
                    title: "Exemplar erhöht (\(existing.quantity)×): \(existing.title)",
                    subtitle: "ISBN \(ISBNUtils.formatted(isbn)) war bereits im Regal.",
                    bookID: existing.id
                ))
            } else {
                showBanner(ScanBanner(
                    kind: .duplicate,
                    title: "Bereits im Inventar: \(existing.title)",
                    subtitle: "ISBN \(ISBNUtils.formatted(isbn))\(existing.formattedVolume.map { " · \($0)" } ?? "")",
                    bookID: existing.id
                ))
            }
            return
        }

        // Insert placeholder immediately so rapid scanning never blocks!
        let placeholder = Book(
            isbn: isbn,
            title: "Suche ISBN \(ISBNUtils.formatted(isbn)) …",
            lookupStatus: .pending
        )
        saveBook(placeholder)
        showBanner(ScanBanner(
            kind: .loading,
            title: "Barcode erkannt: \(ISBNUtils.formatted(isbn))",
            subtitle: "Suche Buchdaten bei DNB / Google Books / Open Library …",
            bookID: placeholder.id
        ))

        activeLookupsCount += 1
        let bookID = placeholder.id
        Task {
            let meta = await lookupService.lookup(isbn: isbn)
            await MainActor.run {
                self.activeLookupsCount = max(0, self.activeLookupsCount - 1)
                self.applyLookupResult(meta, toBookID: bookID, isbn: isbn, playSound: true)
            }
        }
    }

    private func applyLookupResult(_ meta: BookMetadataResult?, toBookID bookID: UUID, isbn: String, playSound: Bool) {
        guard var current = books.first(where: { $0.id == bookID }) else { return }

        if let meta = meta {
            current.title = meta.title
            current.subtitle = meta.subtitle
            current.authors = meta.authors
            current.publisher = meta.publisher
            current.publishedYear = meta.publishedYear
            current.language = meta.language
            current.pageCount = meta.pageCount
            Self.applyAutomaticClassification(
                to: &current,
                classifiedType: meta.bookType,
                activeCategoryIDs: Set(categories.map(\.id)),
                fallbackActiveID: categories.first?.id ?? BookCategory.fallbackID
            )
            current.seriesName = meta.seriesName
            current.volumeNumber = meta.volumeNumber
            current.volumeEndNumber = meta.volumeEndNumber
            current.coverURL = meta.coverURL
            if current.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !meta.synopsis.isEmpty {
                current.synopsis = meta.synopsis
            }
            if let coverData = meta.coverData,
               let savedName = database.saveCoverData(coverData, forISBN: isbn) {
                current.coverFilename = savedName
            }
            current.lookupStatus = .resolved
            current.source = meta.source
            current.updatedAt = Date()
            saveBook(current)

            if current.isPartOfSeries {
                scheduleAutoSeriesTotalIfNeeded(
                    seriesName: current.trimmedSeriesName,
                    author: current.authors,
                    bookType: current.bookType
                )
            }

            if playSound {
                SoundFeedback.playSuccess(enabled: soundEnabled)
                let catShort = category(for: current.categoryID).effectiveShortName
                var parts: [String] = [catShort]
                if current.isPartOfSeries {
                    let vol = current.formattedVolume.map { " (\($0))" } ?? ""
                    parts.append("Reihe: \(current.trimmedSeriesName)\(vol)")
                }
                parts.append("Quelle: \(meta.source)")
                showBanner(ScanBanner(
                    kind: .success,
                    title: current.title,
                    subtitle: parts.joined(separator: " · "),
                    bookID: current.id
                ))
            }
        } else {
            current.title = "Unbekanntes Buch (\(ISBNUtils.formatted(isbn)))"
            current.lookupStatus = .needsReview
            current.source = "Nicht gefunden"
            current.updatedAt = Date()
            saveBook(current)

            if playSound {
                SoundFeedback.playNeedsReview(enabled: soundEnabled)
                showBanner(ScanBanner(
                    kind: .needsReview,
                    title: "ISBN gespeichert – bitte kurz prüfen",
                    subtitle: "\(ISBNUtils.formatted(isbn)) wurde online nicht gefunden. Du kannst einfach weiter scannen.",
                    bookID: current.id
                ))
            }
        }
    }

    public func refreshMetadata(for book: Book) {
        guard let isbn = ISBNUtils.normalize(book.isbn) else { return }
        activeLookupsCount += 1
        let bookID = book.id
        Task {
            let meta = await lookupService.lookup(isbn: isbn)
            await MainActor.run {
                self.activeLookupsCount = max(0, self.activeLookupsCount - 1)
                self.applyLookupResult(meta, toBookID: bookID, isbn: isbn, playSound: true)
            }
        }
    }

    // MARK: - Batch Import (Scanner Memory Mode / Paste List)

    public func runBatchImport(rawText: String) {
        let isbns = ISBNUtils.extractAllISBNs(from: rawText)
        guard !isbns.isEmpty else {
            batchProgress = BatchProgress(
                isRunning: false,
                total: 0,
                completed: 0,
                logLines: ["Keine gültigen ISBNs im Text erkannt."]
            )
            return
        }

        batchProgress = BatchProgress(
            isRunning: true,
            total: isbns.count,
            completed: 0,
            added: 0,
            duplicates: 0,
            needsReview: 0,
            logLines: ["Starte Stapel-Import für \(isbns.count) Barcodes …"]
        )

        Task {
            for isbn in isbns {
                if let existing = books.first(where: { $0.isbn == isbn }) {
                    batchProgress.duplicates += 1
                    batchProgress.completed += 1
                    batchProgress.logLines.append("↷ Duplikat übersprungen: \(existing.title) (\(isbn))")
                    continue
                }

                let meta = await lookupService.lookup(isbn: isbn)
                var newBook = Book(isbn: isbn, title: "Unbekanntes Buch (\(ISBNUtils.formatted(isbn)))")
                if let meta = meta {
                    newBook.title = meta.title
                    newBook.subtitle = meta.subtitle
                    newBook.authors = meta.authors
                    newBook.publisher = meta.publisher
                    newBook.publishedYear = meta.publishedYear
                    newBook.language = meta.language
                    newBook.pageCount = meta.pageCount
                    Self.applyAutomaticClassification(
                        to: &newBook,
                        classifiedType: meta.bookType,
                        activeCategoryIDs: Set(categories.map(\.id)),
                        fallbackActiveID: categories.first?.id ?? BookCategory.fallbackID
                    )
                    newBook.seriesName = meta.seriesName
                    newBook.volumeNumber = meta.volumeNumber
                    newBook.volumeEndNumber = meta.volumeEndNumber
                    newBook.coverURL = meta.coverURL
                    newBook.synopsis = meta.synopsis
                    if let coverData = meta.coverData,
                       let saved = database.saveCoverData(coverData, forISBN: isbn) {
                        newBook.coverFilename = saved
                    }
                    newBook.lookupStatus = .resolved
                    newBook.source = meta.source
                    saveBook(newBook)
                    if newBook.isPartOfSeries {
                        scheduleAutoSeriesTotalIfNeeded(
                            seriesName: newBook.trimmedSeriesName,
                            author: newBook.authors,
                            bookType: newBook.bookType
                        )
                    }
                    batchProgress.added += 1
                    let vol = newBook.compactVolumeLabel.map { " [\($0)]" } ?? ""
                    batchProgress.logLines.append("✓ \(newBook.title)\(vol) (\(meta.source))")
                } else {
                    newBook.lookupStatus = .needsReview
                    newBook.source = "Nicht gefunden"
                    saveBook(newBook)
                    batchProgress.needsReview += 1
                    batchProgress.logLines.append("? \(isbn) – nicht gefunden (als „Prüfen“ gespeichert)")
                }
                batchProgress.completed += 1
            }

            batchProgress.isRunning = false
            batchProgress.logLines.append("Fertig: \(batchProgress.added) erkannt, \(batchProgress.needsReview) prüfen, \(batchProgress.duplicates) Duplikate.")
            SoundFeedback.playSuccess(enabled: soundEnabled)
        }
    }
}
