import Foundation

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
