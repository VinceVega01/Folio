import Foundation
import AppKit

public struct FolioBackupPayload: Codable {
    public var exportedAt: Date
    public var appVersion: String
    public var books: [Book]
    public var seriesMeta: [SeriesMeta]
    public var categories: [BookCategory]?
    public var deletedBuiltInCategoryIDs: [String]?

    public init(
        exportedAt: Date,
        appVersion: String,
        books: [Book],
        seriesMeta: [SeriesMeta],
        categories: [BookCategory]? = nil,
        deletedBuiltInCategoryIDs: [String]? = nil
    ) {
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.books = books
        self.seriesMeta = seriesMeta
        self.categories = categories
        self.deletedBuiltInCategoryIDs = deletedBuiltInCategoryIDs
    }
}

public enum ExportService {
    /// Exports all books to a German-Excel/Numbers-friendly UTF-8 BOM CSV with `;` separator.
    public static func makeCSV(
        books: [Book],
        coverRelativePaths: [UUID: String]? = nil,
        categoryLookup: [String: BookCategory]? = nil
    ) -> Data {
        let sortedBooks = SpreadsheetWorkbook.sortBooksForExport(books)
        let includeCoverCol = coverRelativePaths != nil

        var headerCols = [
            "ISBN", "Titel", "Untertitel", "Autor", "Buchtyp", "Reihe", "Band",
            "Verlag", "Jahr", "Sprache", "Seiten", "Exemplare", "Status", "Notizen"
        ]
        if includeCoverCol {
            headerCols.insert("Cover", at: 0)
        }

        var lines: [String] = [headerCols.joined(separator: ";")]
        for b in sortedBooks {
            let categoryName = categoryLookup?[b.categoryID]?.name ?? b.bookType.displayName
            var cols: [String] = [
                b.isbn,
                b.title,
                b.subtitle,
                b.authors,
                categoryName,
                b.seriesName,
                b.formattedVolume ?? "",
                b.publisher,
                b.publishedYear,
                b.language,
                b.pageCount.map(String.init) ?? "",
                String(b.quantity),
                b.lookupStatus.displayName,
                b.notes
            ]
            if let coverMap = coverRelativePaths {
                cols.insert(coverMap[b.id] ?? "", at: 0)
            }
            lines.append(cols.map(escapeCSV).joined(separator: ";"))
        }

        let bom = "\u{FEFF}"
        let full = bom + lines.joined(separator: "\r\n")
        return Data(full.utf8)
    }

    /// Writes the CSV file and, if `includeCovers` is enabled, copies all available covers into
    /// a companion folder `<CSVName>-Cover/` next to the CSV file and links them in the `Cover` column.
    /// Returns the number of exported cover files.
    @discardableResult
    public static func exportCSV(
        books: [Book],
        to destinationURL: URL,
        includeCovers: Bool,
        coverFileURLProvider: ((Book) -> URL?)? = nil,
        categoryLookup: [String: BookCategory]? = nil
    ) throws -> Int {
        guard includeCovers, let provider = coverFileURLProvider else {
            let data = makeCSV(books: books, categoryLookup: categoryLookup)
            try data.write(to: destinationURL, options: .atomic)
            return 0
        }

        let fm = FileManager.default
        let baseName = destinationURL.deletingPathExtension().lastPathComponent
        let coverFolderName = "\(baseName)-Cover"
        let coverFolderURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(coverFolderName, isDirectory: true)

        var coverPaths: [UUID: String] = [:]
        var usedFilenames: Set<String> = []
        var exportedCount = 0

        for book in SpreadsheetWorkbook.sortBooksForExport(books) {
            guard let srcURL = provider(book) else { continue }
            if exportedCount == 0 {
                try fm.createDirectory(at: coverFolderURL, withIntermediateDirectories: true)
            }
            let ext = srcURL.pathExtension.isEmpty ? "jpg" : srcURL.pathExtension.lowercased()
            let rawStem = book.isbn.isEmpty ? sanitizedFilename(book.title) : book.isbn
            var candidate = "\(rawStem.isEmpty ? book.id.uuidString : rawStem).\(ext)"
            var suffix = 2
            while usedFilenames.contains(candidate.lowercased()) {
                candidate = "\(rawStem)_\(suffix).\(ext)"
                suffix += 1
            }
            usedFilenames.insert(candidate.lowercased())

            let dstCoverURL = coverFolderURL.appendingPathComponent(candidate)
            if fm.fileExists(atPath: dstCoverURL.path) {
                try fm.removeItem(at: dstCoverURL)
            }
            try fm.copyItem(at: srcURL, to: dstCoverURL)
            coverPaths[book.id] = "\(coverFolderName)/\(candidate)"
            exportedCount += 1
        }

        let data = makeCSV(books: books, coverRelativePaths: coverPaths, categoryLookup: categoryLookup)
        try data.write(to: destinationURL, options: .atomic)
        return exportedCount
    }

    /// Exports all books & series analyses as a native OpenDocument Spreadsheet (`.ods`)
    /// compatible with LibreOffice Calc, ONLYOFFICE, and Excel.
    public static func makeODS(
        books: [Book],
        seriesGroups: [SeriesGroup],
        includeCovers: Bool = false,
        coverProvider: ((Book) -> SpreadsheetImage?)? = nil,
        categoryLookup: [String: BookCategory]? = nil
    ) -> Data {
        let workbook = SpreadsheetWorkbook.makeFolioWorkbook(
            books: books,
            seriesGroups: seriesGroups,
            includeCovers: includeCovers,
            coverProvider: coverProvider,
            categoryLookup: categoryLookup
        )
        return ODSWriter.makeODS(workbook: workbook)
    }

    /// Exports all books & series analyses as an Office Open XML Spreadsheet (`.xlsx`).
    public static func makeXLSX(
        books: [Book],
        seriesGroups: [SeriesGroup],
        includeCovers: Bool = false,
        coverProvider: ((Book) -> SpreadsheetImage?)? = nil,
        categoryLookup: [String: BookCategory]? = nil
    ) -> Data {
        let workbook = SpreadsheetWorkbook.makeFolioWorkbook(
            books: books,
            seriesGroups: seriesGroups,
            includeCovers: includeCovers,
            coverProvider: coverProvider,
            categoryLookup: categoryLookup
        )
        return XLSXWriter.makeXLSX(workbook: workbook)
    }

    /// Exports all books & series analyses as a genuine Apple Numbers (`.numbers`) document.
    public static func exportNumbers(
        books: [Book],
        seriesGroups: [SeriesGroup],
        includeCovers: Bool = false,
        coverProvider: ((Book) -> SpreadsheetImage?)? = nil,
        categoryLookup: [String: BookCategory]? = nil,
        to url: URL
    ) async throws {
        let workbook = SpreadsheetWorkbook.makeFolioWorkbook(
            books: books,
            seriesGroups: seriesGroups,
            includeCovers: includeCovers,
            coverProvider: coverProvider,
            categoryLookup: categoryLookup
        )
        try await NumbersExporter.exportNumbers(workbook: workbook, to: url)
    }

    public static func makeJSONBackup(
        books: [Book],
        seriesMeta: [SeriesMeta],
        categories: [BookCategory]? = nil,
        deletedBuiltInCategoryIDs: [String]? = nil
    ) throws -> Data {
        let payload = FolioBackupPayload(
            exportedAt: Date(),
            appVersion: AppUpdateService.currentVersion,
            books: books,
            seriesMeta: seriesMeta,
            categories: categories,
            deletedBuiltInCategoryIDs: deletedBuiltInCategoryIDs
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    public static func parseJSONBackup(data: Data) throws -> FolioBackupPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(FolioBackupPayload.self, from: data)
    }

    public static func makeMissingVolumesText(groups: [SeriesGroup]) -> String {
        let missingGroups = groups.filter { $0.hasMissingVolumes }
        guard !missingGroups.isEmpty else {
            return "Alle erfassten Reihen sind aktuell lückenlos."
        }

        var lines: [String] = ["Fehlende Bände (Folio)", String(repeating: "─", count: 32)]
        for g in missingGroups {
            let formatted = formatVolumeRanges(g.allMissingVolumes)
            let authorSuffix = g.primaryAuthor.isEmpty ? "" : " – \(g.primaryAuthor)"
            lines.append("• \(g.name)\(authorSuffix): Band \(formatted)")
        }
        return lines.joined(separator: "\n")
    }

    /// Compresses consecutive integers like [3, 6, 7, 8, 10] -> "3, 6–8, 10".
    public static func formatVolumeRanges(_ numbers: [Int]) -> String {
        let sorted = Array(Set(numbers)).sorted()
        guard !sorted.isEmpty else { return "" }
        var parts: [String] = []
        var rangeStart = sorted[0]
        var prev = sorted[0]

        for n in sorted.dropFirst() {
            if n == prev + 1 {
                prev = n
            } else {
                parts.append(rangeStart == prev ? "\(rangeStart)" : "\(rangeStart)–\(prev)")
                rangeStart = n
                prev = n
            }
        }
        parts.append(rangeStart == prev ? "\(rangeStart)" : "\(rangeStart)–\(prev)")
        return parts.joined(separator: ", ")
    }

    public static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private static func escapeCSV(_ value: String) -> String {
        let clean = value.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        if clean.contains(";") || clean.contains("\"") {
            return "\"\(clean.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return clean
    }

    private static func sanitizedFilename(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(mapped).prefix(60).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }
}
