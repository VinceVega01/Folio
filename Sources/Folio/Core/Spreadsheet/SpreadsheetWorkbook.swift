import Foundation
import AppKit

// MARK: - Export Format & Options

public enum InventoryExportFormat: String, CaseIterable, Identifiable {
    case numbers = "numbers"
    case ods = "ods"
    case csv = "csv"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .numbers: return "Apple Numbers (.numbers)"
        case .ods: return "LibreOffice-Tabelle (.ods)"
        case .csv: return "CSV-Tabelle (.csv)"
        }
    }

    public var shortName: String {
        switch self {
        case .numbers: return "Apple Numbers"
        case .ods: return "LibreOffice (.ods)"
        case .csv: return "CSV"
        }
    }

    public var fileExtension: String { rawValue }

    public var defaultFilename: String {
        "Folio-Inventar.\(fileExtension)"
    }

    public var symbolName: String {
        switch self {
        case .numbers: return "chart.bar.doc.horizontal"
        case .ods: return "tablecells.badge.ellipsis"
        case .csv: return "tablecells"
        }
    }

    public var formatSubtitle: String {
        switch self {
        case .numbers: return "3 Tabellenblätter (Inventar, Reihen & Lücken, Fehlende Bände) im nativen Apple-Format."
        case .ods: return "3 Tabellenblätter im offenen OpenDocument-Format für LibreOffice Calc, ONLYOFFICE & Excel."
        case .csv: return "Kompakte UTF-8-Texttabelle (Semikolon-getrennt) für universellen Import."
        }
    }

    public var coverBehaviorDescription: String {
        switch self {
        case .numbers: return "Cover werden direkt als eingebettete Vorschaubilder in die erste Spalte der Tabelle eingefügt."
        case .ods: return "Cover werden direkt als eingebettete Bilder in die erste Spalte von „Inventar“ eingefügt."
        case .csv: return "Cover werden als eigener Ordner „…-Cover“ neben der CSV gespeichert und in der Spalte „Cover“ verlinkt."
        }
    }
}

// MARK: - Embedded Cover Thumbnail

public struct SpreadsheetImage: Equatable {
    public let jpegData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let label: String

    public init(jpegData: Data, pixelWidth: Int, pixelHeight: Int, label: String) {
        self.jpegData = jpegData
        self.pixelWidth = max(1, pixelWidth)
        self.pixelHeight = max(1, pixelHeight)
        self.label = label
    }

    /// Loads an image file and scales it to a crisp, lightweight JPEG thumbnail for spreadsheet cells.
    public static func makeThumbnail(
        from fileURL: URL,
        label: String,
        maxHeight: CGFloat = 180,
        jpegQuality: CGFloat = 0.78
    ) -> SpreadsheetImage? {
        guard let rawData = try? Data(contentsOf: fileURL) else { return nil }
        return makeThumbnail(from: rawData, label: label, maxHeight: maxHeight, jpegQuality: jpegQuality)
    }

    public static func makeThumbnail(
        from rawData: Data,
        label: String,
        maxHeight: CGFloat = 180,
        jpegQuality: CGFloat = 0.78
    ) -> SpreadsheetImage? {
        guard let image = NSImage(data: rawData),
              image.size.width > 1,
              image.size.height > 1 else {
            return nil
        }

        let targetSize: NSSize
        if image.size.height > maxHeight {
            let scale = maxHeight / image.size.height
            targetSize = NSSize(
                width: max(1, (image.size.width * scale).rounded()),
                height: maxHeight.rounded()
            )
        } else {
            targetSize = NSSize(
                width: max(1, image.size.width.rounded()),
                height: max(1, image.size.height.rounded())
            )
        }

        let pxW = Int(targetSize.width)
        let pxH = Int(targetSize.height)

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSColor.white.setFill()
        NSRect(origin: .zero, size: targetSize).fill()
        image.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        guard let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: jpegQuality]) else {
            return nil
        }

        return SpreadsheetImage(
            jpegData: jpegData,
            pixelWidth: pxW,
            pixelHeight: pxH,
            label: label
        )
    }
}

// MARK: - Shared Workbook Model

public enum SpreadsheetCell: Equatable {
    case string(String)
    case integer(Int)
    case image(SpreadsheetImage)
    case empty

    public var isNumeric: Bool {
        if case .integer = self { return true }
        return false
    }
}

public struct SpreadsheetColumn: Equatable {
    public let title: String
    /// Approximate character width (converted to cm for ODS and character units for XLSX).
    public let widthChars: Double
    public let isNumericDefault: Bool
    public let isImageColumn: Bool

    public init(title: String, widthChars: Double, isNumericDefault: Bool = false, isImageColumn: Bool = false) {
        self.title = title
        self.widthChars = widthChars
        self.isNumericDefault = isNumericDefault
        self.isImageColumn = isImageColumn
    }
}

public struct SpreadsheetSheet: Equatable {
    public let name: String
    public let columns: [SpreadsheetColumn]
    public let rows: [[SpreadsheetCell]]
    public let hasCoverColumn: Bool

    public init(name: String, columns: [SpreadsheetColumn], rows: [[SpreadsheetCell]], hasCoverColumn: Bool = false) {
        self.name = name
        self.columns = columns
        self.rows = rows
        self.hasCoverColumn = hasCoverColumn
    }

    public var containsAnyImage: Bool {
        rows.contains { row in
            row.contains { cell in
                if case .image = cell { return true }
                return false
            }
        }
    }
}

public struct SpreadsheetWorkbook: Equatable {
    public let title: String
    public let sheets: [SpreadsheetSheet]

    public init(title: String = "Folio Bücherinventar", sheets: [SpreadsheetSheet]) {
        self.title = title
        self.sheets = sheets
    }

    /// Builds a structured 3-sheet workbook from Folio's library data:
    /// 1. Inventar (all books, optionally with embedded book covers in Column A)
    /// 2. Reihen & Lücken (series summary)
    /// 3. Fehlende Bände (actionable missing-volumes checklist)
    public static func makeFolioWorkbook(
        books: [Book],
        seriesGroups: [SeriesGroup],
        includeCovers: Bool = false,
        coverProvider: ((Book) -> SpreadsheetImage?)? = nil,
        categoryLookup: [String: BookCategory]? = nil
    ) -> SpreadsheetWorkbook {
        let sortedBooks = sortBooksForExport(books)

        // Sheet 1: Inventar
        var inventoryColumns: [SpreadsheetColumn] = []
        if includeCovers {
            inventoryColumns.append(SpreadsheetColumn(title: "Cover", widthChars: 10.5, isImageColumn: true))
        }
        inventoryColumns.append(contentsOf: [
            SpreadsheetColumn(title: "ISBN", widthChars: 17),
            SpreadsheetColumn(title: "Titel", widthChars: 34),
            SpreadsheetColumn(title: "Untertitel", widthChars: 26),
            SpreadsheetColumn(title: "Autor", widthChars: 24),
            SpreadsheetColumn(title: "Buchtyp", widthChars: 20),
            SpreadsheetColumn(title: "Reihe", widthChars: 24),
            SpreadsheetColumn(title: "Band", widthChars: 12),
            SpreadsheetColumn(title: "Verlag", widthChars: 20),
            SpreadsheetColumn(title: "Jahr", widthChars: 8, isNumericDefault: true),
            SpreadsheetColumn(title: "Sprache", widthChars: 10),
            SpreadsheetColumn(title: "Seiten", widthChars: 9, isNumericDefault: true),
            SpreadsheetColumn(title: "Exemplare", widthChars: 11, isNumericDefault: true),
            SpreadsheetColumn(title: "Status", widthChars: 12),
            SpreadsheetColumn(title: "Notizen", widthChars: 34)
        ])

        let inventoryRows: [[SpreadsheetCell]] = sortedBooks.map { b in
            let yearTrimmed = b.publishedYear.trimmingCharacters(in: .whitespacesAndNewlines)
            let yearCell: SpreadsheetCell
            if yearTrimmed.count == 4, let yearInt = Int(yearTrimmed) {
                yearCell = .integer(yearInt)
            } else if yearTrimmed.isEmpty {
                yearCell = .empty
            } else {
                yearCell = .string(yearTrimmed)
            }

            var row: [SpreadsheetCell] = []
            if includeCovers {
                if let thumb = coverProvider?(b) {
                    row.append(.image(thumb))
                } else {
                    row.append(.empty)
                }
            }
            row.append(contentsOf: [
                cellStringOrEmpty(b.isbn),
                cellStringOrEmpty(b.title),
                cellStringOrEmpty(b.subtitle),
                cellStringOrEmpty(b.authors),
                .string(categoryLookup?[b.categoryID]?.name ?? b.bookType.displayName),
                cellStringOrEmpty(b.trimmedSeriesName),
                cellStringOrEmpty(b.formattedVolume ?? ""),
                cellStringOrEmpty(b.publisher),
                yearCell,
                cellStringOrEmpty(b.language),
                b.pageCount.map { .integer($0) } ?? .empty,
                .integer(max(1, b.quantity)),
                .string(b.lookupStatus.displayName),
                cellStringOrEmpty(b.notes)
            ])
            return row
        }

        let inventorySheet = SpreadsheetSheet(
            name: "Inventar",
            columns: inventoryColumns,
            rows: inventoryRows,
            hasCoverColumn: includeCovers
        )

        // Sheet 2: Reihen & Lücken
        let seriesColumns: [SpreadsheetColumn] = [
            SpreadsheetColumn(title: "Reihe", widthChars: 28),
            SpreadsheetColumn(title: "Buchtyp", widthChars: 20),
            SpreadsheetColumn(title: "Autor", widthChars: 24),
            SpreadsheetColumn(title: "Im Besitz", widthChars: 11, isNumericDefault: true),
            SpreadsheetColumn(title: "Gesamtbände", widthChars: 13, isNumericDefault: true),
            SpreadsheetColumn(title: "Status", widthChars: 16),
            SpreadsheetColumn(title: "Lücken dazwischen", widthChars: 22),
            SpreadsheetColumn(title: "Offene Folgebände", widthChars: 22),
            SpreadsheetColumn(title: "Alle fehlenden Bände", widthChars: 24)
        ]

        let sortedGroups = seriesGroups.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        let seriesRows: [[SpreadsheetCell]] = sortedGroups.map { g in
            let status: String
            if !g.missingInRange.isEmpty {
                status = "Lückenhaft"
            } else if !g.missingAfterHighest.isEmpty {
                status = g.isCompletedSeries ? "Unvollständig" : "Laufend"
            } else if g.isCompletedSeries {
                status = "Vollständig"
            } else {
                status = "Lückenlos"
            }

            return [
                .string(g.name),
                .string(categoryLookup?[g.dominantCategoryID]?.name ?? g.dominantType.displayName),
                cellStringOrEmpty(g.primaryAuthor),
                .integer(g.ownedCountInTarget),
                g.expectedTotalVolumes.map { .integer($0) } ?? .empty,
                .string(status),
                cellStringOrEmpty(ExportService.formatVolumeRanges(g.missingInRange)),
                cellStringOrEmpty(ExportService.formatVolumeRanges(g.missingAfterHighest)),
                cellStringOrEmpty(ExportService.formatVolumeRanges(g.allMissingVolumes))
            ]
        }

        let seriesSheet = SpreadsheetSheet(
            name: "Reihen & Lücken",
            columns: seriesColumns,
            rows: seriesRows
        )

        // Sheet 3: Fehlende Bände
        let missingEntries = SeriesAnalyzer.missingEntries(from: sortedGroups)
        let missingColumns: [SpreadsheetColumn] = [
            SpreadsheetColumn(title: "Reihe", widthChars: 28),
            SpreadsheetColumn(title: "Band", widthChars: 10, isNumericDefault: true),
            SpreadsheetColumn(title: "Buchtyp", widthChars: 20),
            SpreadsheetColumn(title: "Autor", widthChars: 24),
            SpreadsheetColumn(title: "Kategorie", widthChars: 20)
        ]

        let missingRows: [[SpreadsheetCell]] = missingEntries.map { entry in
            [
                .string(entry.seriesName),
                .integer(entry.volumeNumber),
                .string(categoryLookup?[entry.categoryID]?.name ?? entry.bookType.displayName),
                cellStringOrEmpty(entry.author),
                .string(entry.isGapBetweenOwned ? "Lücke dazwischen" : "Offener Folgeband")
            ]
        }

        let missingSheet = SpreadsheetSheet(
            name: "Fehlende Bände",
            columns: missingColumns,
            rows: missingRows
        )

        return SpreadsheetWorkbook(
            title: "Folio Bücherinventar",
            sheets: [inventorySheet, seriesSheet, missingSheet]
        )
    }

    public static func sortBooksForExport(_ books: [Book]) -> [Book] {
        books.sorted { a, b in
            let aKey = a.isPartOfSeries ? a.trimmedSeriesName : a.title
            let bKey = b.isPartOfSeries ? b.trimmedSeriesName : b.title
            let cmp = aKey.localizedCaseInsensitiveCompare(bKey)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            switch (a.volumeNumber, b.volumeNumber) {
            case let (av?, bv?):
                if abs(av - bv) > 0.001 { return av < bv }
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): break
            }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    private static func cellStringOrEmpty(_ value: String) -> SpreadsheetCell {
        value.isEmpty ? .empty : .string(value)
    }
}

public enum SpreadsheetColumnAddress {
    public static func letter(for zeroBasedIndex: Int) -> String {
        var n = zeroBasedIndex + 1
        var result = ""
        while n > 0 {
            let rem = (n - 1) % 26
            result = String(UnicodeScalar(65 + rem)!) + result
            n = (n - 1) / 26
        }
        return result
    }
}

// MARK: - XML Escaping

public enum XMLHelper {
    public static func escape(_ input: String) -> String {
        var result = String()
        result.reserveCapacity(input.count + 8)
        for scalar in input.unicodeScalars {
            switch scalar.value {
            case 0x26: result += "&amp;"
            case 0x3C: result += "&lt;"
            case 0x3E: result += "&gt;"
            case 0x22: result += "&quot;"
            case 0x27: result += "&apos;"
            // Filter illegal XML 1.0 control chars while keeping TAB, LF, CR
            case 0x09, 0x0A, 0x0D:
                result.unicodeScalars.append(scalar)
            case 0x00...0x1F, 0xFFFE, 0xFFFF:
                continue
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
