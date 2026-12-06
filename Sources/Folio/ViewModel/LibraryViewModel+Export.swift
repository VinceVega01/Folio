import Foundation
import AppKit
import UniformTypeIdentifiers

extension LibraryViewModel {
    // MARK: - Import / Export Panels

    public func openExportDialog(format: InventoryExportFormat) {
        exportDialogFormat = format
    }

    public func runInventoryExport(format: InventoryExportFormat, includeCovers: Bool) {
        switch format {
        case .numbers:
            exportNumbersPanel(includeCovers: includeCovers)
        case .ods:
            exportODSPanel(includeCovers: includeCovers)
        case .csv:
            exportCSVPanel(includeCovers: includeCovers)
        }
    }

    public func exportCSVPanel(includeCovers: Bool = false) {
        let panel = NSSavePanel()
        panel.title = includeCovers
            ? "Bücherinventar als CSV inkl. Cover-Ordner exportieren"
            : "Bücherinventar als CSV exportieren"
        panel.nameFieldStringValue = "Folio-Inventar.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let db = database
                let lookup = categoryLookup
                let coverCount = try ExportService.exportCSV(
                    books: books,
                    to: url,
                    includeCovers: includeCovers,
                    coverFileURLProvider: includeCovers ? { db.coverFileURL(filename: $0.coverFilename) } : nil,
                    categoryLookup: lookup
                )
                let subtitle = includeCovers && coverCount > 0
                    ? "\(url.lastPathComponent) + \(coverCount) Cover im Begleitordner"
                    : url.lastPathComponent
                showBanner(ScanBanner(kind: .success, title: "CSV exportiert", subtitle: subtitle, bookID: nil))
            } catch {
                showBanner(ScanBanner(kind: .error, title: "CSV-Export fehlgeschlagen", subtitle: error.localizedDescription, bookID: nil))
            }
        }
    }

    public func exportODSPanel(includeCovers: Bool = false) {
        let panel = NSSavePanel()
        panel.title = includeCovers
            ? "Bücherinventar als LibreOffice-Tabelle (.ods) inkl. Cover exportieren"
            : "Bücherinventar als LibreOffice-Tabelle (.ods) exportieren"
        panel.nameFieldStringValue = "Folio-Inventar.ods"
        if let odsType = UTType(filenameExtension: "ods") {
            panel.allowedContentTypes = [odsType]
        } else {
            panel.allowedContentTypes = [.spreadsheet]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let snapshotBooks = books
        let snapshotGroups = seriesGroups
        let snapshotLookup = categoryLookup
        let coversDir = database.coversDirectory

        if includeCovers {
            showBanner(ScanBanner(
                kind: .loading,
                title: "Erstelle LibreOffice-Tabelle mit Covern …",
                subtitle: url.lastPathComponent,
                bookID: nil
            ), autoDismissSeconds: 30)
        }

        Task.detached(priority: .userInitiated) {
            do {
                let coverProvider: ((Book) -> SpreadsheetImage?)? = includeCovers
                    ? { book in
                        guard !book.coverFilename.isEmpty else { return nil }
                        let coverURL = coversDir.appendingPathComponent(book.coverFilename)
                        guard FileManager.default.fileExists(atPath: coverURL.path) else { return nil }
                        return SpreadsheetImage.makeThumbnail(from: coverURL, label: book.title)
                    }
                    : nil

                let data = ExportService.makeODS(
                    books: snapshotBooks,
                    seriesGroups: snapshotGroups,
                    includeCovers: includeCovers,
                    coverProvider: coverProvider,
                    categoryLookup: snapshotLookup
                )
                try data.write(to: url, options: .atomic)
                await MainActor.run {
                    let detail = includeCovers
                        ? "\(url.lastPathComponent) (inkl. eingebetteter Cover)"
                        : "\(url.lastPathComponent) (Inventar, Reihen & Fehlende Bände)"
                    self.showBanner(ScanBanner(
                        kind: .success,
                        title: "LibreOffice-Tabelle exportiert",
                        subtitle: detail,
                        bookID: nil
                    ))
                }
            } catch {
                await MainActor.run {
                    self.showBanner(ScanBanner(
                        kind: .error,
                        title: "ODS-Export fehlgeschlagen",
                        subtitle: error.localizedDescription,
                        bookID: nil
                    ))
                }
            }
        }
    }

    public func exportNumbersPanel(includeCovers: Bool = false) {
        guard NumbersExporter.detectInstalledNumbersBundleID() != nil else {
            showBanner(ScanBanner(
                kind: .error,
                title: "Apple Numbers nicht gefunden",
                subtitle: NumbersExportError.numbersNotInstalled.localizedDescription,
                bookID: nil
            ))
            return
        }

        let panel = NSSavePanel()
        panel.title = includeCovers
            ? "Bücherinventar als Apple Numbers (.numbers) inkl. Cover exportieren"
            : "Bücherinventar als Apple Numbers (.numbers) exportieren"
        panel.nameFieldStringValue = "Folio-Inventar.numbers"
        if let numbersType = UTType(filenameExtension: "numbers") {
            panel.allowedContentTypes = [numbersType]
        } else {
            panel.allowedContentTypes = [.spreadsheet]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let snapshotBooks = books
        let snapshotGroups = seriesGroups
        let snapshotLookup = categoryLookup
        let coversDir = database.coversDirectory
        showBanner(ScanBanner(
            kind: .loading,
            title: includeCovers ? "Erstelle Apple Numbers-Tabelle mit Covern …" : "Erstelle Apple Numbers-Tabelle …",
            subtitle: url.lastPathComponent,
            bookID: nil
        ), autoDismissSeconds: 45)

        Task.detached(priority: .userInitiated) {
            do {
                let coverProvider: ((Book) -> SpreadsheetImage?)? = includeCovers
                    ? { book in
                        guard !book.coverFilename.isEmpty else { return nil }
                        let coverURL = coversDir.appendingPathComponent(book.coverFilename)
                        guard FileManager.default.fileExists(atPath: coverURL.path) else { return nil }
                        return SpreadsheetImage.makeThumbnail(from: coverURL, label: book.title)
                    }
                    : nil

                try await ExportService.exportNumbers(
                    books: snapshotBooks,
                    seriesGroups: snapshotGroups,
                    includeCovers: includeCovers,
                    coverProvider: coverProvider,
                    categoryLookup: snapshotLookup,
                    to: url
                )
                await MainActor.run {
                    let detail = includeCovers
                        ? "\(url.lastPathComponent) (inkl. eingebetteter Cover)"
                        : "\(url.lastPathComponent) (Inventar, Reihen & Fehlende Bände)"
                    self.showBanner(ScanBanner(
                        kind: .success,
                        title: "Numbers-Tabelle exportiert",
                        subtitle: detail,
                        bookID: nil
                    ))
                }
            } catch {
                await MainActor.run {
                    self.showBanner(ScanBanner(
                        kind: .error,
                        title: "Numbers-Export fehlgeschlagen",
                        subtitle: error.localizedDescription,
                        bookID: nil
                    ))
                }
            }
        }
    }

    public func exportJSONBackupPanel() {
        let panel = NSSavePanel()
        panel.title = "Folio-Backup (JSON) sichern"
        panel.nameFieldStringValue = "Folio-Backup.json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try ExportService.makeJSONBackup(
                    books: books,
                    seriesMeta: Array(seriesMeta.values),
                    categories: categories,
                    deletedBuiltInCategoryIDs: deletedBuiltInCategories.map(\.id)
                )
                try data.write(to: url, options: .atomic)
                showBanner(ScanBanner(kind: .success, title: "Backup gespeichert", subtitle: url.lastPathComponent, bookID: nil))
            } catch {
                showBanner(ScanBanner(kind: .error, title: "Backup fehlgeschlagen", subtitle: error.localizedDescription, bookID: nil))
            }
        }
    }

    public func importJSONBackupPanel() {
        let panel = NSOpenPanel()
        panel.title = "Folio-Backup (JSON) wiederherstellen"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                let payload = try ExportService.parseJSONBackup(data: data)
                if let backupCategories = payload.categories {
                    for (idx, cat) in backupCategories.enumerated() {
                        database.upsertCategory(cat, sortIndex: idx)
                    }
                }
                if let deletedIDs = payload.deletedBuiltInCategoryIDs {
                    for delID in deletedIDs {
                        database.deleteCategory(id: delID)
                    }
                }
                for b in payload.books {
                    database.upsertBook(b)
                }
                for m in payload.seriesMeta {
                    database.upsertSeriesMeta(m)
                }
                reloadFromDisk()
                showBanner(ScanBanner(
                    kind: .success,
                    title: "Backup importiert",
                    subtitle: "\(payload.books.count) Bücher geladen.",
                    bookID: nil
                ))
            } catch {
                showBanner(ScanBanner(
                    kind: .error,
                    title: "Backup konnte nicht gelesen werden",
                    subtitle: error.localizedDescription,
                    bookID: nil
                ))
            }
        }
    }

    public func copyMissingVolumesList() {
        let text = ExportService.makeMissingVolumesText(groups: seriesGroups)
        ExportService.copyToClipboard(text)
        showBanner(ScanBanner(
            kind: .success,
            title: "Fehlende Bände kopiert",
            subtitle: "Die Einkaufsliste liegt jetzt in deiner Zwischenablage.",
            bookID: nil
        ))
    }

    public func exportMissingVolumesPanel() {
        let panel = NSSavePanel()
        panel.title = "Fehlende Bände als Textdatei speichern"
        panel.nameFieldStringValue = "Folio-Fehlende-Baende.txt"
        panel.allowedContentTypes = [.plainText]
        if panel.runModal() == .OK, let url = panel.url {
            let text = ExportService.makeMissingVolumesText(groups: seriesGroups)
            try? Data(text.utf8).write(to: url, options: .atomic)
            showBanner(ScanBanner(kind: .success, title: "Liste gespeichert", subtitle: url.lastPathComponent, bookID: nil))
        }
    }

    public func revealDataFolderInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([database.databaseURL])
    }
}
