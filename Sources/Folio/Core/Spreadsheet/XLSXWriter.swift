import Foundation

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
