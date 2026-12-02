import Foundation
import AppKit
import UniformTypeIdentifiers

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
        coverProvider: ((Book) -> SpreadsheetImage?)? = nil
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
                .string(b.bookType.displayName),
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
                .string(g.dominantType.displayName),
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
                .string(entry.bookType.displayName),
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

// MARK: - OpenDocument Spreadsheet (.ods) Writer (LibreOffice Calc / ONLYOFFICE / Excel)

public enum ODSWriter {
    public static let mimeType = "application/vnd.oasis.opendocument.spreadsheet"

    public static func makeODS(workbook: SpreadsheetWorkbook, createdAt: Date = Date()) -> Data {
        var embeddedPictures: [(path: String, data: Data)] = []
        let contentXML = makeContentXML(workbook: workbook, embeddedPictures: &embeddedPictures)

        var zip = ZipArchive()
        // OASIS ODF 1.2/1.3 requirement: `mimetype` MUST be first and MUST be uncompressed (STORED).
        zip.add(path: "mimetype", text: mimeType, compress: false)
        zip.add(path: "META-INF/manifest.xml", text: makeManifestXML(picturePaths: embeddedPictures.map(\.path)), compress: true)
        zip.add(path: "meta.xml", text: makeMetaXML(title: workbook.title, createdAt: createdAt), compress: true)
        zip.add(path: "styles.xml", text: makeStylesXML(), compress: true)
        zip.add(path: "settings.xml", text: makeSettingsXML(sheets: workbook.sheets), compress: true)
        zip.add(path: "content.xml", text: contentXML, compress: true)

        for pic in embeddedPictures {
            // JPEGs are already compressed; store directly for speed & optimal size.
            zip.add(path: pic.path, data: pic.data, compress: false)
        }
        return zip.build(timestamp: createdAt)
    }

    private static func makeManifestXML(picturePaths: [String]) -> String {
        var extraEntries = ""
        for path in picturePaths {
            extraEntries += "  <manifest:file-entry manifest:full-path=\"\(XMLHelper.escape(path))\" manifest:media-type=\"image/jpeg\"/>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">
          <manifest:file-entry manifest:full-path="/" manifest:version="1.2" manifest:media-type="\(mimeType)"/>
          <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>
          <manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/>
          <manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>
          <manifest:file-entry manifest:full-path="settings.xml" manifest:media-type="text/xml"/>
        \(extraEntries)</manifest:manifest>
        """
    }

    private static func makeMetaXML(title: String, createdAt: Date) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let dateString = iso.string(from: createdAt)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-meta xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" office:version="1.2">
          <office:meta>
            <meta:generator>Folio/\(XMLHelper.escape(AppUpdateService.currentVersion))</meta:generator>
            <dc:title>\(XMLHelper.escape(title))</dc:title>
            <meta:creation-date>\(dateString)</meta:creation-date>
            <dc:date>\(dateString)</dc:date>
          </office:meta>
        </office:document-meta>
        """
    }

    private static func makeStylesXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-styles xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" office:version="1.2">
          <office:font-face-decls>
            <style:font-face style:name="Helvetica Neue" svg:font-family="&apos;Helvetica Neue&apos;, &apos;Liberation Sans&apos;, Arial, sans-serif" style:font-family-generic="swiss"/>
          </office:font-face-decls>
          <office:styles>
            <style:default-style style:family="table-cell">
              <style:text-properties style:font-name="Helvetica Neue" fo:font-size="10pt" fo:color="#1E293B"/>
            </style:default-style>
            <style:style style:name="Default" style:family="table-cell">
              <style:text-properties style:font-name="Helvetica Neue" fo:font-size="10pt" fo:color="#1E293B"/>
            </style:style>
          </office:styles>
        </office:document-styles>
        """
    }

    private static func makeSettingsXML(sheets: [SpreadsheetSheet]) -> String {
        let firstName = sheets.first?.name ?? "Inventar"
        var tableEntries = ""
        for sheet in sheets {
            tableEntries += """
                    <config:config-item-map-entry config:name="\(XMLHelper.escape(sheet.name))">
                      <config:config-item config:name="CursorPositionX" config:type="int">0</config:config-item>
                      <config:config-item config:name="CursorPositionY" config:type="int">1</config:config-item>
                      <config:config-item config:name="VerticalSplitMode" config:type="short">2</config:config-item>
                      <config:config-item config:name="VerticalSplitPosition" config:type="int">1</config:config-item>
                      <config:config-item config:name="ActiveSplitRange" config:type="short">2</config:config-item>
                      <config:config-item config:name="PositionBottom" config:type="int">1</config:config-item>
                    </config:config-item-map-entry>\n
            """
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-settings xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:config="urn:oasis:names:tc:opendocument:xmlns:config:1.0" xmlns:ooo="http://openoffice.org/2004/office" office:version="1.2">
          <office:settings>
            <config:config-item-set config:name="ooo:view-settings">
              <config:config-item-map-indexed config:name="Views">
                <config:config-item-map-entry>
                  <config:config-item config:name="ActiveTable" config:type="string">\(XMLHelper.escape(firstName))</config:config-item>
                  <config:config-item-map-named config:name="Tables">
        \(tableEntries)          </config:config-item-map-named>
                </config:config-item-map-entry>
              </config:config-item-map-indexed>
            </config:config-item-set>
          </office:settings>
        </office:document-settings>
        """
    }

    private static func makeContentXML(
        workbook: SpreadsheetWorkbook,
        embeddedPictures: inout [(path: String, data: Data)]
    ) -> String {
        let coverCellWidthCm: Double = 2.00
        let coverRowHeightCm: Double = 2.48
        let coverMaxWidthCm: Double = 1.66
        let coverMaxHeightCm: Double = 2.18

        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" office:version="1.2">
          <office:font-face-decls>
            <style:font-face style:name="Helvetica Neue" svg:font-family="&apos;Helvetica Neue&apos;, &apos;Liberation Sans&apos;, Arial, sans-serif" style:font-family-generic="swiss"/>
          </office:font-face-decls>
          <office:automatic-styles>
            <style:style style:name="ta1" style:family="table">
              <style:table-properties table:display="true"/>
            </style:style>
            <style:style style:name="grCover" style:family="graphic">
              <style:graphic-properties draw:stroke="none" draw:fill="none" style:protect="none"/>
            </style:style>
            <style:style style:name="roHeader" style:family="table-row">
              <style:table-row-properties style:row-height="0.72cm" style:use-optimal-row-height="false"/>
            </style:style>
            <style:style style:name="roData" style:family="table-row">
              <style:table-row-properties style:row-height="0.56cm" style:use-optimal-row-height="true"/>
            </style:style>
            <style:style style:name="roDataCover" style:family="table-row">
              <style:table-row-properties style:row-height="\(String(format: "%.2f", coverRowHeightCm))cm" style:use-optimal-row-height="false"/>
            </style:style>
            <style:style style:name="ceHeader" style:family="table-cell" style:parent-style-name="Default">
              <style:table-cell-properties fo:background-color="#2C3E50" style:vertical-align="middle" fo:padding="0.12cm" fo:border="0.5pt solid #1E293B" fo:wrap-option="wrap"/>
              <style:paragraph-properties fo:text-align="start"/>
              <style:text-properties style:font-name="Helvetica Neue" fo:font-size="10pt" fo:font-weight="bold" fo:color="#FFFFFF"/>
            </style:style>
            <style:style style:name="ceHeaderCenter" style:family="table-cell" style:parent-style-name="Default">
              <style:table-cell-properties fo:background-color="#2C3E50" style:vertical-align="middle" fo:padding="0.12cm" fo:border="0.5pt solid #1E293B" fo:wrap-option="wrap"/>
              <style:paragraph-properties fo:text-align="center"/>
              <style:text-properties style:font-name="Helvetica Neue" fo:font-size="10pt" fo:font-weight="bold" fo:color="#FFFFFF"/>
            </style:style>
            <style:style style:name="ceHeaderNum" style:family="table-cell" style:parent-style-name="Default">
              <style:table-cell-properties fo:background-color="#2C3E50" style:vertical-align="middle" fo:padding="0.12cm" fo:border="0.5pt solid #1E293B" fo:wrap-option="wrap"/>
              <style:paragraph-properties fo:text-align="end"/>
              <style:text-properties style:font-name="Helvetica Neue" fo:font-size="10pt" fo:font-weight="bold" fo:color="#FFFFFF"/>
            </style:style>
            <style:style style:name="ceText" style:family="table-cell" style:parent-style-name="Default">
              <style:table-cell-properties fo:background-color="#FFFFFF" style:vertical-align="middle" fo:padding="0.10cm" fo:border="0.4pt solid #E2E8F0" fo:wrap-option="wrap"/>
              <style:paragraph-properties fo:text-align="start"/>
            </style:style>
            <style:style style:name="ceTextAlt" style:family="table-cell" style:parent-style-name="Default">
              <style:table-cell-properties fo:background-color="#F8FAFC" style:vertical-align="middle" fo:padding="0.10cm" fo:border="0.4pt solid #E2E8F0" fo:wrap-option="wrap"/>
              <style:paragraph-properties fo:text-align="start"/>
            </style:style>
            <style:style style:name="ceNum" style:family="table-cell" style:parent-style-name="Default">
              <style:table-cell-properties fo:background-color="#FFFFFF" style:vertical-align="middle" fo:padding="0.10cm" fo:border="0.4pt solid #E2E8F0"/>
              <style:paragraph-properties fo:text-align="end"/>
            </style:style>
            <style:style style:name="ceNumAlt" style:family="table-cell" style:parent-style-name="Default">
              <style:table-cell-properties fo:background-color="#F8FAFC" style:vertical-align="middle" fo:padding="0.10cm" fo:border="0.4pt solid #E2E8F0"/>
              <style:paragraph-properties fo:text-align="end"/>
            </style:style>\n
        """

        // Generate per-column width styles across sheets
        for (sheetIndex, sheet) in workbook.sheets.enumerated() {
            for (colIndex, col) in sheet.columns.enumerated() {
                let widthValue = col.isImageColumn ? coverCellWidthCm : max(1.6, col.widthChars * 0.21)
                let widthCm = String(format: "%.2f", widthValue)
                xml += """
                    <style:style style:name="co_\(sheetIndex)_\(colIndex)" style:family="table-column">
                      <style:table-column-properties style:column-width="\(widthCm)cm"/>
                    </style:style>\n
                """
            }
        }

        xml += """
          </office:automatic-styles>
          <office:body>
            <office:spreadsheet>\n
        """

        for (sheetIndex, sheet) in workbook.sheets.enumerated() {
            let rowStyleName = sheet.hasCoverColumn ? "roDataCover" : "roData"
            let sheetAddrPrefix = odsSheetAddressPrefix(sheet.name)
            xml += "      <table:table table:name=\"\(XMLHelper.escape(sheet.name))\" table:style-name=\"ta1\">\n"

            for colIndex in sheet.columns.indices {
                xml += "        <table:table-column table:style-name=\"co_\(sheetIndex)_\(colIndex)\" table:default-cell-style-name=\"Default\"/>\n"
            }

            // Header row
            xml += "        <table:table-header-rows>\n"
            xml += "          <table:table-row table:style-name=\"roHeader\">\n"
            for col in sheet.columns {
                let style = col.isImageColumn ? "ceHeaderCenter" : (col.isNumericDefault ? "ceHeaderNum" : "ceHeader")
                xml += "            <table:table-cell table:style-name=\"\(style)\" office:value-type=\"string\"><text:p>\(XMLHelper.escape(col.title))</text:p></table:table-cell>\n"
            }
            xml += "          </table:table-row>\n"
            xml += "        </table:table-header-rows>\n"

            // Data rows
            for (rowIdx, row) in sheet.rows.enumerated() {
                let isAlt = (rowIdx % 2 == 1)
                let oneBasedRow = rowIdx + 2
                xml += "        <table:table-row table:style-name=\"\(rowStyleName)\">\n"
                for (colIdx, cell) in row.enumerated() {
                    let numericCol = colIdx < sheet.columns.count && sheet.columns[colIdx].isNumericDefault
                    switch cell {
                    case .empty:
                        let style = numericCol ? (isAlt ? "ceNumAlt" : "ceNum") : (isAlt ? "ceTextAlt" : "ceText")
                        xml += "          <table:table-cell table:style-name=\"\(style)\"/>\n"
                    case .integer(let number):
                        let style = isAlt ? "ceNumAlt" : "ceNum"
                        xml += "          <table:table-cell table:style-name=\"\(style)\" office:value-type=\"float\" office:value=\"\(number)\"><text:p>\(number)</text:p></table:table-cell>\n"
                    case .string(let value):
                        let style = isAlt ? "ceTextAlt" : "ceText"
                        let lines = value
                            .replacingOccurrences(of: "\r\n", with: "\n")
                            .replacingOccurrences(of: "\r", with: "\n")
                            .split(separator: "\n", omittingEmptySubsequences: false)
                        let paragraphs = lines.map { "<text:p>\(XMLHelper.escape(String($0)))</text:p>" }.joined()
                        xml += "          <table:table-cell table:style-name=\"\(style)\" office:value-type=\"string\">\(paragraphs)</table:table-cell>\n"
                    case .image(let img):
                        let style = isAlt ? "ceTextAlt" : "ceText"
                        let picNum = embeddedPictures.count + 1
                        let picPath = String(format: "Pictures/cover_%04d.jpg", picNum)
                        embeddedPictures.append((path: picPath, data: img.jpegData))

                        let (fitW, fitH) = aspectFitSize(
                            pixelWidth: img.pixelWidth,
                            pixelHeight: img.pixelHeight,
                            maxWidth: coverMaxWidthCm,
                            maxHeight: coverMaxHeightCm
                        )
                        let xCm = max(0.05, (coverCellWidthCm - fitW) / 2.0)
                        let yCm = max(0.05, (coverRowHeightCm - fitH) / 2.0)
                        let endX = xCm + fitW
                        let endY = yCm + fitH
                        let cellAddr = "\(sheetAddrPrefix).\(SpreadsheetColumnAddress.letter(for: colIdx))\(oneBasedRow)"
                        let frameName = "Cover_\(picNum)"

                        xml += """
                                  <table:table-cell table:style-name="\(style)">
                                    <draw:frame table:end-cell-address="\(XMLHelper.escape(cellAddr))" table:end-x="\(String(format: "%.3f", endX))cm" table:end-y="\(String(format: "%.3f", endY))cm" draw:z-index="0" draw:name="\(frameName)" draw:style-name="grCover" svg:width="\(String(format: "%.3f", fitW))cm" svg:height="\(String(format: "%.3f", fitH))cm" svg:x="\(String(format: "%.3f", xCm))cm" svg:y="\(String(format: "%.3f", yCm))cm">
                                      <draw:image xlink:href="\(picPath)" xlink:type="simple" xlink:show="embed" xlink:actuate="onLoad"/>
                                    </draw:frame>
                                  </table:table-cell>\n
                        """
                    }
                }
                xml += "        </table:table-row>\n"
            }

            xml += "      </table:table>\n"
        }

        xml += """
            </office:spreadsheet>
          </office:body>
        </office:document-content>
        """
        return xml
    }

    private static func odsSheetAddressPrefix(_ name: String) -> String {
        let isSimple = name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" }
        if isSimple { return name }
        let escaped = name.replacingOccurrences(of: "'", with: "''")
        return "'\(escaped)'"
    }

    private static func aspectFitSize(
        pixelWidth: Int,
        pixelHeight: Int,
        maxWidth: Double,
        maxHeight: Double
    ) -> (Double, Double) {
        let aspect = Double(max(1, pixelWidth)) / Double(max(1, pixelHeight))
        var w = maxHeight * aspect
        var h = maxHeight
        if w > maxWidth {
            w = maxWidth
            h = maxWidth / aspect
        }
        return (w, h)
    }
}

// MARK: - Office Open XML (.xlsx) Writer (Intermediate for Apple Numbers & Universal Compatibility)

public enum XLSXWriter {
    private struct SheetDrawingAnchor {
        let localRelId: Int
        let docPrId: Int
        let name: String
        let colZeroBased: Int
        let rowZeroBased: Int
        let xEMU: Int64
        let yEMU: Int64
        let widthEMU: Int64
        let heightEMU: Int64
    }

    public static func makeXLSX(workbook: SpreadsheetWorkbook, createdAt: Date = Date()) -> Data {
        var zip = ZipArchive()
        var mediaFiles: [(index: Int, data: Data)] = []
        var drawingSheetIndices: [Int] = [] // 1-based sheet indices that have a drawing XML

        var sheetXMLs: [(sheetNumber: Int, xml: String, hasDrawing: Bool)] = []
        var drawingPayloads: [(sheetNumber: Int, drawingXML: String, relsXML: String)] = []

        let coverCellWidthPt: Double = 62.0
        let coverRowHeightPt: Double = 72.0
        let coverMaxWidthPt: Double = 50.0
        let coverMaxHeightPt: Double = 62.0
        let emuPerPt: Double = 12700.0

        for (index, sheet) in workbook.sheets.enumerated() {
            let sheetNum = index + 1
            var anchors: [SheetDrawingAnchor] = []
            var drawingRels: [(relId: Int, mediaIndex: Int)] = []

            for (rowIdx, row) in sheet.rows.enumerated() {
                for (colIdx, cell) in row.enumerated() {
                    if case .image(let img) = cell {
                        let mediaIdx = mediaFiles.count + 1
                        mediaFiles.append((index: mediaIdx, data: img.jpegData))

                        let localRelId = drawingRels.count + 1
                        drawingRels.append((relId: localRelId, mediaIndex: mediaIdx))

                        let aspect = Double(max(1, img.pixelWidth)) / Double(max(1, img.pixelHeight))
                        var wPt = coverMaxHeightPt * aspect
                        var hPt = coverMaxHeightPt
                        if wPt > coverMaxWidthPt {
                            wPt = coverMaxWidthPt
                            hPt = coverMaxWidthPt / aspect
                        }
                        let xPt = max(2.0, (coverCellWidthPt - wPt) / 2.0)
                        let yPt = max(2.0, (coverRowHeightPt - hPt) / 2.0)

                        anchors.append(SheetDrawingAnchor(
                            localRelId: localRelId,
                            docPrId: mediaIdx,
                            name: "Cover \(mediaIdx)",
                            colZeroBased: colIdx,
                            rowZeroBased: rowIdx + 1, // row 0 = header row
                            xEMU: Int64((xPt * emuPerPt).rounded()),
                            yEMU: Int64((yPt * emuPerPt).rounded()),
                            widthEMU: Int64((wPt * emuPerPt).rounded()),
                            heightEMU: Int64((hPt * emuPerPt).rounded())
                        ))
                    }
                }
            }

            let hasDrawing = !anchors.isEmpty
            if hasDrawing {
                drawingSheetIndices.append(sheetNum)
                drawingPayloads.append((
                    sheetNumber: sheetNum,
                    drawingXML: makeDrawingXML(anchors: anchors),
                    relsXML: makeDrawingRelsXML(rels: drawingRels)
                ))
            }

            let wsXML = makeWorksheetXML(
                sheet: sheet,
                hasDrawing: hasDrawing,
                coverRowHeightPt: coverRowHeightPt
            )
            sheetXMLs.append((sheetNumber: sheetNum, xml: wsXML, hasDrawing: hasDrawing))
        }

        zip.add(path: "[Content_Types].xml", text: makeContentTypesXML(
            sheetCount: workbook.sheets.count,
            drawingSheetIndices: drawingSheetIndices,
            hasJPEGMedia: !mediaFiles.isEmpty
        ))
        zip.add(path: "_rels/.rels", text: makeRootRelsXML())
        zip.add(path: "xl/workbook.xml", text: makeWorkbookXML(sheets: workbook.sheets))
        zip.add(path: "xl/_rels/workbook.xml.rels", text: makeWorkbookRelsXML(sheetCount: workbook.sheets.count))
        zip.add(path: "xl/styles.xml", text: makeStylesXML())

        for item in sheetXMLs {
            zip.add(path: "xl/worksheets/sheet\(item.sheetNumber).xml", text: item.xml)
            if item.hasDrawing {
                zip.add(
                    path: "xl/worksheets/_rels/sheet\(item.sheetNumber).xml.rels",
                    text: makeWorksheetRelsXML(drawingNumber: item.sheetNumber)
                )
            }
        }

        for payload in drawingPayloads {
            zip.add(path: "xl/drawings/drawing\(payload.sheetNumber).xml", text: payload.drawingXML)
            zip.add(path: "xl/drawings/_rels/drawing\(payload.sheetNumber).xml.rels", text: payload.relsXML)
        }

        for media in mediaFiles {
            zip.add(path: "xl/media/image\(media.index).jpg", data: media.data, compress: false)
        }

        return zip.build(timestamp: createdAt)
    }

    private static func makeContentTypesXML(
        sheetCount: Int,
        drawingSheetIndices: [Int],
        hasJPEGMedia: Bool
    ) -> String {
        var defaults = """
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>\n
        """
        if hasJPEGMedia {
            defaults += "  <Default Extension=\"jpg\" ContentType=\"image/jpeg\"/>\n"
        }

        var overrides = ""
        for i in 1...max(1, sheetCount) {
            overrides += "  <Override PartName=\"/xl/worksheets/sheet\(i).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>\n"
        }
        for d in drawingSheetIndices {
            overrides += "  <Override PartName=\"/xl/drawings/drawing\(d).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/>\n"
        }

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        \(defaults)  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        \(overrides)</Types>
        """
    }

    private static func makeRootRelsXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """
    }

    private static func makeWorkbookXML(sheets: [SpreadsheetSheet]) -> String {
        var sheetEntries = ""
        for (idx, sheet) in sheets.enumerated() {
            let safeName = sanitizeSheetName(sheet.name)
            sheetEntries += "    <sheet name=\"\(XMLHelper.escape(safeName))\" sheetId=\"\(idx + 1)\" r:id=\"rId\(idx + 1)\"/>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets>
        \(sheetEntries)  </sheets>
        </workbook>
        """
    }

    private static func makeWorkbookRelsXML(sheetCount: Int) -> String {
        var rels = ""
        for i in 1...max(1, sheetCount) {
            rels += "  <Relationship Id=\"rId\(i)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(i).xml\"/>\n"
        }
        rels += "  <Relationship Id=\"rId\(sheetCount + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>\n"
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \(rels)</Relationships>
        """
    }

    private static func makeWorksheetRelsXML(drawingNumber: Int) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing\(drawingNumber).xml"/>
        </Relationships>
        """
    }

    private static func makeDrawingRelsXML(rels: [(relId: Int, mediaIndex: Int)]) -> String {
        var entries = ""
        for r in rels {
            entries += "  <Relationship Id=\"rId\(r.relId)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/image\(r.mediaIndex).jpg\"/>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \(entries)</Relationships>
        """
    }

    private static func makeDrawingXML(anchors: [SheetDrawingAnchor]) -> String {
        var body = ""
        for a in anchors {
            let toX = a.xEMU + a.widthEMU
            let toY = a.yEMU + a.heightEMU
            body += """
              <xdr:twoCellAnchor editAs="oneCell">
                <xdr:from>
                  <xdr:col>\(a.colZeroBased)</xdr:col>
                  <xdr:colOff>\(a.xEMU)</xdr:colOff>
                  <xdr:row>\(a.rowZeroBased)</xdr:row>
                  <xdr:rowOff>\(a.yEMU)</xdr:rowOff>
                </xdr:from>
                <xdr:to>
                  <xdr:col>\(a.colZeroBased)</xdr:col>
                  <xdr:colOff>\(toX)</xdr:colOff>
                  <xdr:row>\(a.rowZeroBased)</xdr:row>
                  <xdr:rowOff>\(toY)</xdr:rowOff>
                </xdr:to>
                <xdr:pic>
                  <xdr:nvPicPr>
                    <xdr:cNvPr id="\(a.docPrId)" name="\(XMLHelper.escape(a.name))"/>
                    <xdr:cNvPicPr>
                      <a:picLocks noChangeAspect="1"/>
                    </xdr:cNvPicPr>
                  </xdr:nvPicPr>
                  <xdr:blipFill>
                    <a:blip r:embed="rId\(a.localRelId)"/>
                    <a:stretch><a:fillRect/></a:stretch>
                  </xdr:blipFill>
                  <xdr:spPr>
                    <a:xfrm>
                      <a:off x="0" y="0"/>
                      <a:ext cx="\(a.widthEMU)" cy="\(a.heightEMU)"/>
                    </a:xfrm>
                    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
                  </xdr:spPr>
                </xdr:pic>
                <xdr:clientData/>
              </xdr:twoCellAnchor>\n
            """
        }

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        \(body)</xdr:wsDr>
        """
    }

    /// Style indices (`s="..."`):
    /// 0 = default
    /// 1 = header left (bold white on #2C3E50)
    /// 2 = header right (bold white on #2C3E50)
    /// 3 = text even row (@ text format)
    /// 4 = text odd row (zebra #F8FAFC, @ text format)
    /// 5 = integer even row (0 format)
    /// 6 = integer odd row (zebra #F8FAFC, 0 format)
    /// 7 = header center (bold white on #2C3E50)
    private static func makeStylesXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <fonts count="2">
            <font><sz val="11"/><color rgb="FF1E293B"/><name val="Helvetica Neue"/></font>
            <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Helvetica Neue"/></font>
          </fonts>
          <fills count="4">
            <fill><patternFill patternType="none"/></fill>
            <fill><patternFill patternType="gray125"/></fill>
            <fill><patternFill patternType="solid"><fgColor rgb="FF2C3E50"/><bgColor indexed="64"/></patternFill></fill>
            <fill><patternFill patternType="solid"><fgColor rgb="FFF8FAFC"/><bgColor indexed="64"/></patternFill></fill>
          </fills>
          <borders count="2">
            <border><left/><right/><top/><bottom/><diagonal/></border>
            <border>
              <left style="thin"><color rgb="FFE2E8F0"/></left>
              <right style="thin"><color rgb="FFE2E8F0"/></right>
              <top style="thin"><color rgb="FFE2E8F0"/></top>
              <bottom style="thin"><color rgb="FFE2E8F0"/></bottom>
              <diagonal/>
            </border>
          </borders>
          <cellStyleXfs count="1">
            <xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
          </cellStyleXfs>
          <cellXfs count="8">
            <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
            <xf numFmtId="49" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">
              <alignment horizontal="left" vertical="center" wrapText="1"/>
            </xf>
            <xf numFmtId="49" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">
              <alignment horizontal="right" vertical="center" wrapText="1"/>
            </xf>
            <xf numFmtId="49" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1">
              <alignment horizontal="left" vertical="center" wrapText="1"/>
            </xf>
            <xf numFmtId="49" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1">
              <alignment horizontal="left" vertical="center" wrapText="1"/>
            </xf>
            <xf numFmtId="1" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1">
              <alignment horizontal="right" vertical="center"/>
            </xf>
            <xf numFmtId="1" fontId="0" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFill="1" applyBorder="1" applyAlignment="1">
              <alignment horizontal="right" vertical="center"/>
            </xf>
            <xf numFmtId="49" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">
              <alignment horizontal="center" vertical="center" wrapText="1"/>
            </xf>
          </cellXfs>
        </styleSheet>
        """
    }

    private static func makeWorksheetXML(
        sheet: SpreadsheetSheet,
        hasDrawing: Bool,
        coverRowHeightPt: Double
    ) -> String {
        let colCount = max(1, sheet.columns.count)
        let lastCol = SpreadsheetColumnAddress.letter(for: colCount - 1)
        let lastRow = max(1, sheet.rows.count + 1)

        var colsXML = "  <cols>\n"
        for (idx, col) in sheet.columns.enumerated() {
            let w = col.isImageColumn ? "12.0" : String(format: "%.1f", max(8.0, col.widthChars + 2.0))
            colsXML += "    <col min=\"\(idx + 1)\" max=\"\(idx + 1)\" width=\"\(w)\" customWidth=\"1\"/>\n"
        }
        colsXML += "  </cols>\n"

        var rowsXML = "  <sheetData>\n"
        // Header row (Row 1)
        rowsXML += "    <row r=\"1\" ht=\"24\" customHeight=\"1\">\n"
        for (colIdx, col) in sheet.columns.enumerated() {
            let ref = "\(SpreadsheetColumnAddress.letter(for: colIdx))1"
            let style = col.isImageColumn ? 7 : (col.isNumericDefault ? 2 : 1)
            rowsXML += "      <c r=\"\(ref)\" s=\"\(style)\" t=\"inlineStr\"><is><t>\(XMLHelper.escape(col.title))</t></is></c>\n"
        }
        rowsXML += "    </row>\n"

        // Data rows (Row 2+)
        for (rowIdx, row) in sheet.rows.enumerated() {
            let excelRow = rowIdx + 2
            let isAlt = (rowIdx % 2 == 1)
            if sheet.hasCoverColumn {
                rowsXML += "    <row r=\"\(excelRow)\" ht=\"\(String(format: "%.1f", coverRowHeightPt))\" customHeight=\"1\">\n"
            } else {
                rowsXML += "    <row r=\"\(excelRow)\">\n"
            }
            for (colIdx, cell) in row.enumerated() {
                let ref = "\(SpreadsheetColumnAddress.letter(for: colIdx))\(excelRow)"
                let numericCol = colIdx < sheet.columns.count && sheet.columns[colIdx].isNumericDefault
                switch cell {
                case .empty, .image:
                    let style = numericCol ? (isAlt ? 6 : 5) : (isAlt ? 4 : 3)
                    rowsXML += "      <c r=\"\(ref)\" s=\"\(style)\"/>\n"
                case .integer(let number):
                    let style = isAlt ? 6 : 5
                    rowsXML += "      <c r=\"\(ref)\" s=\"\(style)\"><v>\(number)</v></c>\n"
                case .string(let value):
                    let style = isAlt ? 4 : 3
                    let preserve = (value.hasPrefix(" ") || value.hasSuffix(" ") || value.contains("\n"))
                        ? " xml:space=\"preserve\""
                        : ""
                    rowsXML += "      <c r=\"\(ref)\" s=\"\(style)\" t=\"inlineStr\"><is><t\(preserve)>\(XMLHelper.escape(value))</t></is></c>\n"
                }
            }
            rowsXML += "    </row>\n"
        }
        rowsXML += "  </sheetData>\n"

        let drawingTag = hasDrawing ? "  <drawing r:id=\"rId1\"/>\n" : ""

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <dimension ref="A1:\(lastCol)\(lastRow)"/>
          <sheetViews>
            <sheetView tabSelected="0" workbookViewId="0">
              <pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>
            </sheetView>
          </sheetViews>
        \(colsXML)\(rowsXML)  <autoFilter ref="A1:\(lastCol)\(lastRow)"/>
        \(drawingTag)</worksheet>
        """
    }

    private static func sanitizeSheetName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: ":\\/?*[]")
        let cleaned = name.components(separatedBy: forbidden).joined(separator: " ")
        return String(cleaned.prefix(31))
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

// MARK: - Apple Numbers (.numbers) Exporter

public enum NumbersExportError: LocalizedError {
    case numbersNotInstalled
    case scriptFailed(String)
    case outputMissing

    public var errorDescription: String? {
        switch self {
        case .numbersNotInstalled:
            return "Apple Numbers ist auf diesem Mac nicht installiert. Nutze stattdessen den LibreOffice- (.ods) oder CSV-Export."
        case .scriptFailed(let detail):
            return "Apple Numbers konnte die Datei nicht erzeugen: \(detail)"
        case .outputMissing:
            return "Die erzeugte .numbers-Datei wurde von Apple Numbers nicht gespeichert."
        }
    }
}

public enum NumbersExporter {
    /// Known Apple Numbers bundle identifiers (Numbers Creator Studio v16+ and classic Numbers v14).
    private static let knownAppleBundleIDs = [
        "com.apple.Numbers",
        "com.apple.iWork.Numbers"
    ]

    /// Finds the preferred installed Apple Numbers bundle ID on this Mac.
    public static func detectInstalledNumbersBundleID() -> String? {
        if let numbersType = UTType(filenameExtension: "numbers"),
           let defaultAppURL = NSWorkspace.shared.urlForApplication(toOpen: numbersType),
           let bundle = Bundle(url: defaultAppURL),
           let bundleID = bundle.bundleIdentifier,
           knownAppleBundleIDs.contains(bundleID) {
            return bundleID
        }
        for bundleID in knownAppleBundleIDs {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
                return bundleID
            }
        }
        return nil
    }

    /// Exports a workbook to a genuine native `.numbers` document by generating an intermediate
    /// styled multi-sheet `.xlsx` (including embedded covers if enabled) and converting it via Apple Numbers.
    public static func exportNumbers(workbook: SpreadsheetWorkbook, to destinationURL: URL) async throws {
        guard let bundleID = detectInstalledNumbersBundleID() else {
            throw NumbersExportError.numbersNotInstalled
        }

        let xlsxData = XLSXWriter.makeXLSX(workbook: workbook)
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("FolioNumbersExport-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let tempXLSX = tempDir.appendingPathComponent("Folio-Inventar.xlsx")
        try xlsxData.write(to: tempXLSX, options: .atomic)

        // Preserve any pre-existing file at destinationURL so a failed export never causes data loss.
        let backupURL = tempDir.appendingPathComponent("previous.numbers")
        var movedExisting = false
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.moveItem(at: destinationURL, to: backupURL)
            movedExisting = true
        }

        let wasAlreadyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty

        let script = """
        on run argv
            set srcPath to item 1 of argv
            set dstPath to item 2 of argv
            set appBundleId to item 3 of argv
            set shouldQuit to (item 4 of argv) is "1"
            set srcFile to POSIX file srcPath
            set dstFile to POSIX file dstPath
            with timeout of 45 seconds
                tell application id appBundleId
                    set initialCount to count of documents
                    open srcFile
                    set waitSteps to 0
                    repeat while (count of documents) <= initialCount and waitSteps < 75
                        delay 0.2
                        set waitSteps to waitSteps + 1
                    end repeat
                    if (count of documents) <= initialCount then
                        error "Numbers hat die importierte Tabelle nicht rechtzeitig geöffnet." number -1712
                    end if
                    set importedDoc to front document
                    save importedDoc in dstFile
                    close importedDoc saving no
                    if shouldQuit and (count of documents) is 0 then
                        quit
                    end if
                end tell
            end timeout
        end run
        """

        do {
            try await runOsascript(
                script: script,
                arguments: [
                    tempXLSX.path,
                    destinationURL.path,
                    bundleID,
                    wasAlreadyRunning ? "0" : "1"
                ]
            )

            guard fm.fileExists(atPath: destinationURL.path) else {
                throw NumbersExportError.outputMissing
            }
        } catch {
            if movedExisting && !fm.fileExists(atPath: destinationURL.path) && fm.fileExists(atPath: backupURL.path) {
                try? fm.moveItem(at: backupURL, to: destinationURL)
            }
            throw error
        }
    }

    private static func runOsascript(script: String, arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-"] + arguments

                let stdinPipe = Pipe()
                let stderrPipe = Pipe()
                let stdoutPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardError = stderrPipe
                process.standardOutput = stdoutPipe

                do {
                    try process.run()
                    if let data = script.data(using: .utf8) {
                        stdinPipe.fileHandleForWriting.write(data)
                    }
                    try? stdinPipe.fileHandleForWriting.close()

                    process.waitUntilExit()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let errText = String(data: errData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        let friendly: String
                        if errText.contains("-1743") || errText.localizedCaseInsensitiveContains("not authorized") {
                            friendly = "Folio hat keine Automatisierungs-Freigabe für Numbers. Bitte unter Systemeinstellungen → Datenschutz & Sicherheit → Automation erlauben."
                        } else if errText.contains("-1712") || errText.localizedCaseInsensitiveContains("timed out") || errText.localizedCaseInsensitiveContains("Zeitüberschreitung") {
                            friendly = "Apple Numbers hat nicht rechtzeitig geantwortet. Falls Numbers erstmals startet, schließe bitte das Willkommens-Fenster in Numbers und exportiere erneut."
                        } else {
                            friendly = errText.isEmpty ? "osascript Exit-Code \(process.terminationStatus)" : errText
                        }
                        continuation.resume(throwing: NumbersExportError.scriptFailed(friendly))
                    }
                } catch {
                    continuation.resume(throwing: NumbersExportError.scriptFailed(error.localizedDescription))
                }
            }
        }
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
