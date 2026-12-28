import XCTest
@testable import Folio

final class FolioTests: XCTestCase {
    func testISBNNormalizationAndQuirks() {
        // Standard ISBN-13 with hyphens
        XCTAssertEqual(ISBNUtils.normalize("978-3-551-74581-1"), "9783551745811")
        // German HID scanner quirk ('ß' instead of '-')
        XCTAssertEqual(ISBNUtils.normalize("978ß3ß551ß74581ß1"), "9783551745811")
        // ISBN-13 with 5-digit price add-on
        XCTAssertEqual(ISBNUtils.normalize("978355174581100795"), "9783551745811")
        // ISBN-10 to ISBN-13 conversion
        XCTAssertEqual(ISBNUtils.normalize("3551745811"), "9783551745811")
        // Invalid checksum rejected
        XCTAssertNil(ISBNUtils.normalize("9783551745819"))
    }

    func testBatchISBNExtraction() {
        let dump = """
        9783551745811
        978-3-551-74582-8
        invalid-line
        9783551745811
        3551745846
        """
        let extracted = ISBNUtils.extractAllISBNs(from: dump)
        XCTAssertEqual(extracted, ["9783551745811", "9783551745828", "9783551745842"])
    }

    func testVolumeParserPatterns() {
        let p1 = VolumeParser.parse(title: "Chainsaw Man 04")
        XCTAssertEqual(p1.seriesName, "Chainsaw Man")
        XCTAssertEqual(p1.volumeStart, 4.0)
        XCTAssertNil(p1.volumeEnd)

        let p2 = VolumeParser.parse(title: "Naruto Massiv - Band 1-3")
        XCTAssertEqual(p2.seriesName, "Naruto Massiv")
        XCTAssertEqual(p2.volumeStart, 1.0)
        XCTAssertEqual(p2.volumeEnd, 3.0)

        let p3 = VolumeParser.parse(title: "Der Stein der Weisen (Harry Potter 1)")
        XCTAssertEqual(p3.seriesName, "Harry Potter")
        XCTAssertEqual(p3.volumeStart, 1.0)

        let p4 = VolumeParser.parse(title: "One piece", explicitSeries: "One piece", explicitVolume: "12.")
        XCTAssertEqual(p4.seriesName, "One piece")
        XCTAssertEqual(p4.volumeStart, 12.0)
    }

    func testSeriesGapDetectionMissingBand3() {
        let books = [
            Book(isbn: "1", title: "Chainsaw Man 1", bookType: .manga, seriesName: "Chainsaw Man", volumeNumber: 1),
            Book(isbn: "2", title: "Chainsaw Man 2", bookType: .manga, seriesName: "Chainsaw Man", volumeNumber: 2),
            Book(isbn: "4", title: "Chainsaw Man 4", bookType: .manga, seriesName: "Chainsaw Man", volumeNumber: 4),
            Book(isbn: "5", title: "Chainsaw Man 5", bookType: .manga, seriesName: "Chainsaw Man", volumeNumber: 5)
        ]

        let groups = SeriesAnalyzer.analyze(books: books, seriesMetaMap: [:])
        XCTAssertEqual(groups.count, 1)
        let group = groups[0]
        XCTAssertEqual(group.missingInRange, [3])
        XCTAssertEqual(group.missingAfterHighest, [])
        XCTAssertEqual(group.allMissingVolumes, [3])
        XCTAssertEqual(group.ownedCountInTarget, 4)
        XCTAssertEqual(group.targetVolumeCount, 5)
    }

    func testSeriesOmnibusAndExpectedTotal() {
        let books = [
            Book(isbn: "1", title: "Naruto Massiv 1-3", bookType: .manga, seriesName: "Naruto", volumeNumber: 1, volumeEndNumber: 3),
            Book(isbn: "2", title: "Naruto 4", bookType: .manga, seriesName: "Naruto", volumeNumber: 4)
        ]
        let key = VolumeParser.seriesKey(for: "Naruto")
        let meta = [key: SeriesMeta(seriesKey: key, displayName: "Naruto", expectedTotalVolumes: 6)]

        let groups = SeriesAnalyzer.analyze(books: books, seriesMetaMap: meta)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].missingInRange, [])
        XCTAssertEqual(groups[0].missingAfterHighest, [5, 6])
        XCTAssertEqual(groups[0].ownedVolumeNumbers, [1, 2, 3, 4])
    }

    func testDNBParserRealMarcXML() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <searchRetrieveResponse xmlns="http://www.loc.gov/zing/srw/">
          <records><record><recordData>
            <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
              <datafield tag="041" ind1=" " ind2=" ">
                <subfield code="a">ger</subfield>
                <subfield code="h">jpn</subfield>
              </datafield>
              <datafield tag="082" ind1="7" ind2="4">
                <subfield code="a">741.5</subfield>
              </datafield>
              <datafield tag="100" ind1="1" ind2=" ">
                <subfield code="a">Oda, Eiichiro</subfield>
              </datafield>
              <datafield tag="245" ind1="1" ind2="0">
                <subfield code="a">One piece</subfield>
                <subfield code="n">1.</subfield>
                <subfield code="p">Das Abenteuer beginnt</subfield>
              </datafield>
              <datafield tag="264" ind1="3" ind2="1">
                <subfield code="b">Carlsen Manga!</subfield>
                <subfield code="c">2001</subfield>
              </datafield>
              <datafield tag="300" ind1=" " ind2=" ">
                <subfield code="a">205 S.</subfield>
              </datafield>
            </record>
          </recordData></record></records>
        </searchRetrieveResponse>
        """
        let result = DNBParser.parse(xmlData: Data(xml.utf8), isbn: "9783551745811")
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.seriesName, "One piece")
        XCTAssertEqual(result?.volumeNumber, 1.0)
        XCTAssertEqual(result?.authors, "Eiichiro Oda")
        XCTAssertEqual(result?.publisher, "Carlsen Manga!")
        XCTAssertEqual(result?.bookType, .manga)
        XCTAssertEqual(result?.pageCount, 205)
    }

    func testDNBSeriesMaxVolumeParser() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <searchRetrieveResponse xmlns="http://www.loc.gov/zing/srw/">
          <records>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="490"><subfield code="a">One piece</subfield><subfield code="v">115</subfield></datafield>
              </record>
            </recordData></record>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="490"><subfield code="a">One piece</subfield><subfield code="v">Episode 8</subfield></datafield>
              </record>
            </recordData></record>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="490"><subfield code="a">One piece</subfield><subfield code="v">1.6</subfield></datafield>
              </record>
            </recordData></record>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="490"><subfield code="a">One piece</subfield><subfield code="v">Band 112</subfield></datafield>
              </record>
            </recordData></record>
          </records>
        </searchRetrieveResponse>
        """
        let maxVol = DNBSeriesMaxVolumeParser.parseMaxVolume(xmlData: Data(xml.utf8), seriesName: "One Piece")
        XCTAssertEqual(maxVol, 115)
    }

    func testSpiceAndWolfNormalizationAndDNB245() {
        XCTAssertEqual(
            SeriesTotalLookupService.normalizedCompareKey("Spice & Wolf"),
            SeriesTotalLookupService.normalizedCompareKey("Spice and Wolf")
        )
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <searchRetrieveResponse xmlns="http://www.loc.gov/zing/srw/">
          <records>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="245"><subfield code="a">Spice &amp; Wolf</subfield><subfield code="n">1</subfield></datafield>
              </record>
            </recordData></record>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="245"><subfield code="a">Spice &amp; Wolf</subfield><subfield code="n">16</subfield></datafield>
              </record>
            </recordData></record>
          </records>
        </searchRetrieveResponse>
        """
        let maxVol = DNBSeriesMaxVolumeParser.parseMaxVolume(xmlData: Data(xml.utf8), seriesName: "Spice & Wolf")
        XCTAssertEqual(maxVol, 16)
    }

    func testDNBOriginalTitle240Extraction() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <searchRetrieveResponse xmlns="http://www.loc.gov/zing/srw/">
          <records><record><recordData>
            <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
              <datafield tag="100"><subfield code="a">Rothfuss, Patrick</subfield></datafield>
              <datafield tag="240"><subfield code="a">The name of the wind</subfield></datafield>
              <datafield tag="245"><subfield code="a">Der Name des Windes</subfield><subfield code="b">Roman</subfield></datafield>
            </record>
          </recordData></record></records>
        </searchRetrieveResponse>
        """
        let result = DNBParser.parse(xmlData: Data(xml.utf8), isbn: "9783608938159")
        XCTAssertEqual(result?.title, "Der Name des Windes")
        XCTAssertEqual(result?.originalTitle, "The name of the wind")
        XCTAssertEqual(result?.authors, "Patrick Rothfuss")
    }

    func testODSExportStructureAndValidXML() throws {
        let books = [
            Book(
                isbn: "9783551745811",
                title: "Spice & Wolf <Edition>",
                subtitle: "Band \"1\"",
                authors: "Isuna Hasekura",
                publisher: "Panini",
                publishedYear: "2011",
                language: "de",
                pageCount: 192,
                bookType: .manga,
                seriesName: "Spice & Wolf",
                volumeNumber: 1,
                quantity: 1,
                notes: "Erste Zeile\nZweite Zeile & <Test>"
            ),
            Book(
                isbn: "9783551745835",
                title: "Spice & Wolf 3",
                authors: "Isuna Hasekura",
                publisher: "Panini",
                publishedYear: "2012",
                language: "de",
                pageCount: 196,
                bookType: .manga,
                seriesName: "Spice & Wolf",
                volumeNumber: 3,
                quantity: 2
            )
        ]
        let key = VolumeParser.seriesKey(for: "Spice & Wolf")
        let meta = [key: SeriesMeta(seriesKey: key, displayName: "Spice & Wolf", expectedTotalVolumes: 4, isCompletedSeries: true)]
        let groups = SeriesAnalyzer.analyze(books: books, seriesMetaMap: meta)

        let odsData = ExportService.makeODS(books: books, seriesGroups: groups)
        XCTAssertGreaterThan(odsData.count, 500)

        // Verify strict OASIS ODF requirement: uncompressed `mimetype` at offset 30
        XCTAssertEqual(Array(odsData.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        let expectedMagic = Data("mimetypeapplication/vnd.oasis.opendocument.spreadsheet".utf8)
        let slice = odsData.subdata(in: 30..<(30 + expectedMagic.count))
        XCTAssertEqual(slice, expectedMagic)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("FolioODSTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let odsURL = tempDir.appendingPathComponent("test.ods")
        try odsData.write(to: odsURL)

        // Validate ZIP integrity and unpack via `/usr/bin/unzip`
        let unzipDir = tempDir.appendingPathComponent("unzipped")
        try FileManager.default.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", odsURL.path, "-d", unzipDir.path]
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)

        let xmlFiles = ["META-INF/manifest.xml", "meta.xml", "styles.xml", "settings.xml", "content.xml"]
        for relPath in xmlFiles {
            let fileURL = unzipDir.appendingPathComponent(relPath)
            let xmlData = try Data(contentsOf: fileURL)
            let parser = XMLParser(data: xmlData)
            XCTAssertTrue(parser.parse(), "XML invalid in \(relPath): \(parser.parserError?.localizedDescription ?? "unknown")")
        }

        let contentXML = try String(contentsOf: unzipDir.appendingPathComponent("content.xml"), encoding: .utf8)
        XCTAssertTrue(contentXML.contains("table:name=\"Inventar\""))
        XCTAssertTrue(contentXML.contains("table:name=\"Reihen &amp; Lücken\""))
        XCTAssertTrue(contentXML.contains("table:name=\"Fehlende Bände\""))
        XCTAssertTrue(contentXML.contains("office:value-type=\"string\"><text:p>9783551745811</text:p>"))
        XCTAssertTrue(contentXML.contains("office:value-type=\"float\" office:value=\"192\""))
        XCTAssertTrue(contentXML.contains("Spice &amp; Wolf &lt;Edition&gt;"))
        XCTAssertTrue(contentXML.contains("Lücke dazwischen"))
        XCTAssertTrue(contentXML.contains("Offener Folgeband"))
    }

    func testXLSXExportStructureAndValidXML() throws {
        let books = [
            Book(
                isbn: "9783551745811",
                title: "One Piece 1",
                authors: "Eiichiro Oda",
                publishedYear: "2001",
                pageCount: 205,
                bookType: .manga,
                seriesName: "One Piece",
                volumeNumber: 1
            )
        ]
        let groups = SeriesAnalyzer.analyze(books: books, seriesMetaMap: [:])
        let xlsxData = ExportService.makeXLSX(books: books, seriesGroups: groups)
        XCTAssertGreaterThan(xlsxData.count, 500)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("FolioXLSXTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let xlsxURL = tempDir.appendingPathComponent("test.xlsx")
        try xlsxData.write(to: xlsxURL)

        let unzipDir = tempDir.appendingPathComponent("unzipped")
        try FileManager.default.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", xlsxURL.path, "-d", unzipDir.path]
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)

        let xmlFiles = [
            "[Content_Types].xml",
            "_rels/.rels",
            "xl/workbook.xml",
            "xl/_rels/workbook.xml.rels",
            "xl/styles.xml",
            "xl/worksheets/sheet1.xml",
            "xl/worksheets/sheet2.xml",
            "xl/worksheets/sheet3.xml"
        ]
        for relPath in xmlFiles {
            let fileURL = unzipDir.appendingPathComponent(relPath)
            let xmlData = try Data(contentsOf: fileURL)
            let parser = XMLParser(data: xmlData)
            XCTAssertTrue(parser.parse(), "XML invalid in \(relPath): \(parser.parserError?.localizedDescription ?? "unknown")")
        }

        let sheet1 = try String(contentsOf: unzipDir.appendingPathComponent("xl/worksheets/sheet1.xml"), encoding: .utf8)
        XCTAssertTrue(sheet1.contains("<t>9783551745811</t>"))
        XCTAssertTrue(sheet1.contains("<v>205</v>"))
        XCTAssertTrue(sheet1.contains("state=\"frozen\""))
    }

    func testEmptyLibrarySpreadsheetExports() {
        let ods = ExportService.makeODS(books: [], seriesGroups: [])
        let xlsx = ExportService.makeXLSX(books: [], seriesGroups: [])
        XCTAssertGreaterThan(ods.count, 400)
        XCTAssertGreaterThan(xlsx.count, 400)
    }

    func testODSAndXLSXAndCSVExportWithEmbeddedCovers() throws {
        // Create a real synthetic JPEG cover image (120x180)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 120,
            pixelsHigh: 180,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            XCTFail("Failed to allocate bitmap")
            return
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemIndigo.setFill()
        NSRect(x: 0, y: 0, width: 120, height: 180).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let sampleJPEG = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]),
              let thumb = SpreadsheetImage.makeThumbnail(from: sampleJPEG, label: "One Piece 1") else {
            XCTFail("Failed to create thumbnail")
            return
        }

        let book = Book(
            isbn: "9783551745811",
            title: "One Piece 1",
            authors: "Eiichiro Oda",
            publishedYear: "2001",
            pageCount: 205,
            bookType: .manga,
            seriesName: "One Piece",
            volumeNumber: 1,
            coverFilename: "9783551745811.jpg"
        )
        let groups = SeriesAnalyzer.analyze(books: [book], seriesMetaMap: [:])

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("FolioCoverExportTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. ODS with embedded cover
        let odsData = ExportService.makeODS(
            books: [book],
            seriesGroups: groups,
            includeCovers: true,
            coverProvider: { _ in thumb }
        )
        let odsURL = tempDir.appendingPathComponent("with_covers.ods")
        try odsData.write(to: odsURL)
        let odsUnzip = tempDir.appendingPathComponent("ods_unzip")
        try FileManager.default.createDirectory(at: odsUnzip, withIntermediateDirectories: true)
        let p1 = Process()
        p1.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p1.arguments = ["-q", odsURL.path, "-d", odsUnzip.path]
        try p1.run()
        p1.waitUntilExit()
        XCTAssertEqual(p1.terminationStatus, 0)

        XCTAssertTrue(FileManager.default.fileExists(atPath: odsUnzip.appendingPathComponent("Pictures/cover_0001.jpg").path))
        let odsManifest = try String(contentsOf: odsUnzip.appendingPathComponent("META-INF/manifest.xml"), encoding: .utf8)
        XCTAssertTrue(odsManifest.contains("Pictures/cover_0001.jpg"))
        let odsContent = try String(contentsOf: odsUnzip.appendingPathComponent("content.xml"), encoding: .utf8)
        XCTAssertTrue(odsContent.contains("xlink:href=\"Pictures/cover_0001.jpg\""))
        XCTAssertTrue(XMLParser(data: Data(odsContent.utf8)).parse())
        XCTAssertTrue(XMLParser(data: Data(odsManifest.utf8)).parse())

        // 2. XLSX (Numbers pipeline) with embedded cover
        let xlsxData = ExportService.makeXLSX(
            books: [book],
            seriesGroups: groups,
            includeCovers: true,
            coverProvider: { _ in thumb }
        )
        let xlsxURL = tempDir.appendingPathComponent("with_covers.xlsx")
        try xlsxData.write(to: xlsxURL)
        let xlsxUnzip = tempDir.appendingPathComponent("xlsx_unzip")
        try FileManager.default.createDirectory(at: xlsxUnzip, withIntermediateDirectories: true)
        let p2 = Process()
        p2.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p2.arguments = ["-q", xlsxURL.path, "-d", xlsxUnzip.path]
        try p2.run()
        p2.waitUntilExit()
        XCTAssertEqual(p2.terminationStatus, 0)

        XCTAssertTrue(FileManager.default.fileExists(atPath: xlsxUnzip.appendingPathComponent("xl/media/image1.jpg").path))
        for xmlRel in [
            "[Content_Types].xml",
            "xl/worksheets/sheet1.xml",
            "xl/worksheets/_rels/sheet1.xml.rels",
            "xl/drawings/drawing1.xml",
            "xl/drawings/_rels/drawing1.xml.rels"
        ] {
            let xmlData = try Data(contentsOf: xlsxUnzip.appendingPathComponent(xmlRel))
            XCTAssertTrue(XMLParser(data: xmlData).parse(), "Invalid XML in \(xmlRel)")
        }
        let sheet1 = try String(contentsOf: xlsxUnzip.appendingPathComponent("xl/worksheets/sheet1.xml"), encoding: .utf8)
        XCTAssertTrue(sheet1.contains("<drawing r:id=\"rId1\"/>"))

        // 3. CSV with companion cover folder
        let srcCover = tempDir.appendingPathComponent("9783551745811.jpg")
        try sampleJPEG.write(to: srcCover)
        let csvURL = tempDir.appendingPathComponent("Folio-Inventar.csv")
        let exportedCovers = try ExportService.exportCSV(
            books: [book],
            to: csvURL,
            includeCovers: true,
            coverFileURLProvider: { _ in srcCover }
        )
        XCTAssertEqual(exportedCovers, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Folio-Inventar-Cover/9783551745811.jpg").path))
        let csvContent = try String(contentsOf: csvURL, encoding: .utf8)
        XCTAssertTrue(csvContent.contains("Cover;ISBN;"))
        XCTAssertTrue(csvContent.contains("Folio-Inventar-Cover/9783551745811.jpg"))
    }

    func testUpdateServiceSemVerAndReleaseJSON() {
        XCTAssertTrue(AppUpdateService.isVersion("1.4.1", newerThan: "1.4.0"))
        XCTAssertTrue(AppUpdateService.isVersion("v2.0.0", newerThan: "1.9.9"))
        XCTAssertTrue(AppUpdateService.isVersion("1.10.0", newerThan: "1.9.0"))
        XCTAssertTrue(AppUpdateService.isVersion("1.5.0", newerThan: "1.5.0-dev"))
        XCTAssertFalse(AppUpdateService.isVersion("1.4.3", newerThan: "1.5.0-dev"))
        XCTAssertFalse(AppUpdateService.isVersion("1.5.0-dev", newerThan: "1.5.0"))
        XCTAssertFalse(AppUpdateService.isVersion("1.4.0", newerThan: "1.4.0"))
        XCTAssertFalse(AppUpdateService.isVersion("1.3.9", newerThan: "1.4.0"))

        let json = """
        {
          "tag_name": "v1.5.0",
          "name": "Folio v1.5.0",
          "body": "- Neues Feature\\n- Bugfixes",
          "html_url": "https://github.com/VinceVega01/Folio/releases/tag/v1.5.0",
          "published_at": "2026-12-03T12:00:00Z",
          "assets": [
            {
              "name": "Folio-v1.5.0-macOS-arm64.zip",
              "browser_download_url": "https://github.com/VinceVega01/Folio/releases/download/v1.5.0/Folio-v1.5.0-macOS-arm64.zip",
              "size": 2150000
            }
          ]
        }
        """
        let release = AppUpdateService.parseLatestReleaseJSON(data: Data(json.utf8))
        XCTAssertNotNil(release)
        XCTAssertEqual(release?.tagName, "v1.5.0")
        XCTAssertEqual(release?.version, "1.5.0")
        XCTAssertEqual(release?.assetName, "Folio-v1.5.0-macOS-arm64.zip")
        XCTAssertEqual(release?.assetSizeBytes, 2150000)
        XCTAssertEqual(
            release?.assetDownloadURL?.absoluteString,
            "https://github.com/VinceVega01/Folio/releases/download/v1.5.0/Folio-v1.5.0-macOS-arm64.zip"
        )
    }

    func testAppUpdateServiceNeverSelectsWindowsOrLinuxZip() {
        let windowsOnlyJSON = """
        {
          "tag_name": "v1.8.0",
          "name": "Folio v1.8.0",
          "body": "Test",
          "html_url": "https://github.com/VinceVega01/Folio/releases/tag/v1.8.0",
          "assets": [
            {
              "name": "Folio-v1.8.0-Windows-x64-experimental-portable.zip",
              "browser_download_url": "https://github.com/VinceVega01/Folio/releases/download/v1.8.0/Folio-v1.8.0-Windows-x64-experimental-portable.zip",
              "size": 130893612
            },
            {
              "name": "Folio-v1.8.0-Windows-x64-experimental-setup.exe",
              "browser_download_url": "https://github.com/VinceVega01/Folio/releases/download/v1.8.0/Folio-v1.8.0-Windows-x64-experimental-setup.exe",
              "size": 103394079
            },
            {
              "name": "Folio-v1.8.0-Linux-x86_64-experimental.AppImage",
              "browser_download_url": "https://github.com/VinceVega01/Folio/releases/download/v1.8.0/Folio-v1.8.0-Linux-x86_64-experimental.AppImage",
              "size": 127100288
            }
          ]
        }
        """
        let missingMacRelease = AppUpdateService.parseLatestReleaseJSON(data: Data(windowsOnlyJSON.utf8))
        XCTAssertNotNil(missingMacRelease)
        XCTAssertNil(missingMacRelease?.assetName)
        XCTAssertNil(missingMacRelease?.assetDownloadURL)

        let mixedOrderJSON = """
        {
          "tag_name": "v1.8.0",
          "name": "Folio v1.8.0",
          "body": "Test",
          "html_url": "https://github.com/VinceVega01/Folio/releases/tag/v1.8.0",
          "assets": [
            {
              "name": "Folio-v1.8.0-Windows-x64-experimental-portable.zip",
              "browser_download_url": "https://github.com/VinceVega01/Folio/releases/download/v1.8.0/Folio-v1.8.0-Windows-x64-experimental-portable.zip",
              "size": 130893612
            },
            {
              "name": "Folio-v1.8.0-macOS-arm64.zip",
              "browser_download_url": "https://github.com/VinceVega01/Folio/releases/download/v1.8.0/Folio-v1.8.0-macOS-arm64.zip",
              "size": 3212429
            }
          ]
        }
        """
        let mixedRelease = AppUpdateService.parseLatestReleaseJSON(data: Data(mixedOrderJSON.utf8))
        XCTAssertEqual(mixedRelease?.assetName, "Folio-v1.8.0-macOS-arm64.zip")
        XCTAssertEqual(
            mixedRelease?.assetDownloadURL?.absoluteString,
            "https://github.com/VinceVega01/Folio/releases/download/v1.8.0/Folio-v1.8.0-macOS-arm64.zip"
        )
    }

    func testOnlineBookSearchAppleParsingAndRanking() {
        let appleJSON = """
        {
          "resultCount": 2,
          "results": [
            {
              "trackId": 1001,
              "trackName": "Harry Potter und der Stein der Weisen (Enhanced Edition)",
              "artistName": "J.K. Rowling & Klaus Fritz",
              "releaseDate": "2015-10-08T07:00:00Z",
              "genres": ["Fantasy", "Belletristik"],
              "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/100x100bb.jpg"
            },
            {
              "trackId": 1002,
              "trackName": "Unofficial HarryPotter Cookbook",
              "artistName": "Someone",
              "releaseDate": "2020-01-01T00:00:00Z",
              "genres": ["Kochbuch"],
              "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/100x100bb.jpg"
            }
          ]
        }
        """
        let parsed = OnlineBookSearchService.parseAppleBooksJSON(data: Data(appleJSON.utf8))
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].title, "Harry Potter und der Stein der Weisen")
        XCTAssertEqual(parsed[0].publishedYear, "2015")
        XCTAssertEqual(parsed[0].bookType, .fantasySciFi)
        XCTAssertTrue(parsed[0].coverURL.contains("400x400bb"))

        let ranked = OnlineBookSearchService.mergeAndRank(
            query: "harrypotter",
            languageFilter: .german,
            dnb: [],
            apple: parsed,
            openLibrary: []
        )
        XCTAssertEqual(ranked.first?.title, "Harry Potter und der Stein der Weisen")
        XCTAssertEqual(ranked.count, 1) // English cookbook filtered out by German filter!

        let kidsType = BookTypeClassifier.classify(
            title: "Pettersson kriegt Weihnachtsbesuch",
            subtitle: "Bilderbuch ab 4 Jahren",
            publisher: "Oetinger",
            subjects: ["Kinderbuch"],
            ddc: ["K"],
            originalLanguage: "swe"
        )
        XCTAssertEqual(kidsType, .kinderbuch)
    }

    func testSynthesizedSoundWAVHeaders() {
        for preset in SoundPreset.scannerPresets {
            let wav = SoundFeedback.synthesizedWAV(for: preset)
            XCTAssertGreaterThan(wav.count, 1000, "WAV too small for \(preset)")
            XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
            XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        }
    }

    func testAutoBackupSchedulingRotationAndCovers() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("FolioAutoBackupTest-\(UUID().uuidString)")
        let coversDir = tempRoot.appendingPathComponent("covers", isDirectory: true)
        let backupDir = tempRoot.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let coverData = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        try coverData.write(to: coversDir.appendingPathComponent("9783551745811.jpg"))

        let book = Book(
            isbn: "9783551745811",
            title: "One Piece 1",
            authors: "Eiichiro Oda",
            publisher: "Carlsen Manga!",
            publishedYear: "2001",
            pageCount: 205,
            bookType: .manga,
            seriesName: "One Piece",
            volumeNumber: 1,
            coverFilename: "9783551745811.jpg"
        )
        let groups = SeriesAnalyzer.analyze(books: [book], seriesMetaMap: [:])

        var settings = AutoBackupSettings(
            isEnabled: true,
            folderPath: backupDir.path,
            schedule: .daily,
            format: .jsonAndODS,
            keepHistoryCount: 2,
            includeCovers: true,
            lastBackupDate: nil
        )

        // Daily schedule runs when never backed up, skips 1 hour later, runs 25 hours later
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(AutoBackupService.shouldRunBackup(settings: settings, reason: .appLaunch, now: t0))
        settings.lastBackupDate = t0
        XCTAssertFalse(AutoBackupService.shouldRunBackup(settings: settings, reason: .appLaunch, now: t0.addingTimeInterval(3600)))
        XCTAssertTrue(AutoBackupService.shouldRunBackup(settings: settings, reason: .appLaunch, now: t0.addingTimeInterval(25 * 3600)))

        // Run 3 backups at different timestamps with keepHistoryCount = 2 -> only 2 JSON + 2 ODS should remain!
        let r1 = try AutoBackupService.performBackup(books: [book], seriesMeta: [], seriesGroups: groups, coversDirectory: coversDir, settings: settings, now: t0)
        XCTAssertEqual(r1.writtenFiles.count, 2)
        XCTAssertEqual(r1.syncedCoverCount, 1)

        let r2 = try AutoBackupService.performBackup(books: [book], seriesMeta: [], seriesGroups: groups, coversDirectory: coversDir, settings: settings, now: t0.addingTimeInterval(10))
        XCTAssertEqual(r2.syncedCoverCount, 0) // Incremental cover sync skips identical file!

        _ = try AutoBackupService.performBackup(books: [book], seriesMeta: [], seriesGroups: groups, coversDirectory: coversDir, settings: settings, now: t0.addingTimeInterval(20))

        let files = try FileManager.default.contentsOfDirectory(atPath: backupDir.path)
        XCTAssertEqual(files.filter { $0.hasSuffix(".json") }.count, 2)
        XCTAssertEqual(files.filter { $0.hasSuffix(".ods") }.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupDir.appendingPathComponent("Folio-AutoBackup-Cover/9783551745811.jpg").path))
    }

    func testLibraryStatisticsComputation() {
        let books = [
            Book(isbn: "1", title: "Harry Potter 1", authors: "J.K. Rowling", publisher: "Carlsen", publishedYear: "1998", language: "Deutsch", pageCount: 336, bookType: .fantasySciFi, seriesName: "Harry Potter", volumeNumber: 1, quantity: 1),
            Book(isbn: "2", title: "Harry Potter 3", authors: "J.K. Rowling", publisher: "Carlsen", publishedYear: "2000", language: "Deutsch", pageCount: 448, bookType: .fantasySciFi, seriesName: "Harry Potter", volumeNumber: 3, quantity: 2),
            Book(isbn: "3", title: "Pettersson", authors: "Sven Nordqvist", publisher: "Oetinger", publishedYear: "2012", language: "Deutsch", pageCount: 32, bookType: .kinderbuch, quantity: 1)
        ]
        let key = VolumeParser.seriesKey(for: "Harry Potter")
        let meta = [key: SeriesMeta(seriesKey: key, displayName: "Harry Potter", expectedTotalVolumes: 4)]
        let groups = SeriesAnalyzer.analyze(books: books, seriesMetaMap: meta)

        let stats = LibraryStatistics.compute(books: books, seriesGroups: groups, localCoverCount: 2)
        XCTAssertEqual(stats.totalTitles, 3)
        XCTAssertEqual(stats.totalCopies, 4)
        XCTAssertEqual(stats.totalPages, 816)
        XCTAssertEqual(stats.averagePages, 272)
        XCTAssertEqual(stats.seriesCompletionPercent, 50)
        XCTAssertEqual(stats.totalMissingVolumes, 2)
        XCTAssertEqual(stats.topAuthors.first?.name, "J.K. Rowling")
        XCTAssertEqual(stats.topAuthors.first?.count, 2)
        XCTAssertEqual(stats.topPublishers.first?.name, "Carlsen")
        XCTAssertEqual(stats.oldestYear, 1998)
        XCTAssertEqual(stats.newestYear, 2012)
        XCTAssertEqual(stats.coverPercent, 67)
    }

    func testBookTypeSortingAndCustomOrderHealing() {
        // 1. Alphabetical sort
        let alpha = LibraryViewModel.orderedBookTypes(mode: .nameAsc, customOrder: [], counts: [:])
        XCTAssertEqual(alpha.first, .biografieGeschichte)
        XCTAssertEqual(alpha.count, BookType.allCases.count)

        // 2. Count descending sort
        let byCount = LibraryViewModel.orderedBookTypes(
            mode: .countDesc,
            customOrder: [],
            counts: [.kinderbuch: 12, .manga: 5]
        )
        XCTAssertEqual(byCount[0], .kinderbuch)
        XCTAssertEqual(byCount[1], .manga)

        // 3. Custom order preserves drag order & heals any missing/new types
        let healed = LibraryViewModel.normalizedBookTypeOrder(from: ["kinderbuch", "unknown_old", "roman", "kinderbuch"])
        XCTAssertEqual(healed[0], .kinderbuch)
        XCTAssertEqual(healed[1], .roman)
        XCTAssertEqual(healed.count, BookType.allCases.count)

        // 4. Book drag payload round-trip & safety prefix check
        let id = UUID()
        let payload = LibraryViewModel.dragPayload(forBookID: id)
        XCTAssertEqual(LibraryViewModel.bookID(fromDragPayload: payload), id)
        XCTAssertNil(LibraryViewModel.bookID(fromDragPayload: "random text"))
    }

    func testAppVersionFallbackMatchesSourceOfTruth() {
        XCTAssertFalse(AppVersion.current.isEmpty)
        let components = AppVersion.current.split(separator: ".")
        XCTAssertGreaterThanOrEqual(components.count, 3)
        XCTAssertGreaterThan(Int(AppVersion.buildNumber) ?? 0, 0)
        // Outside a bundled .app (like `swift test`), currentVersion falls back to AppVersion.current.
        XCTAssertEqual(AppUpdateService.currentVersion, AppUpdateService.normalizedVersion(AppVersion.current))
    }

    func testSynopsisCleanerStripsHTMLAndDecodesEntities() {
        let raw = """
        <html><head><style>body{color:red}</style></head><body>
        <p>Harry Potter erf&auml;hrt an seinem 11. Geburtstag, dass er ein Zauberer ist.<br/>
        &bdquo;Du bist ein Zauberer, Harry&ldquo; &ndash; ein gro&szlig;es Abenteuer &amp; Geheimnis beginnt!</p>
        <p>Mit <i>Hermine</i> &amp; Ron entdeckt er Hogwarts&#39; Magie.</p>
        </body></html>
        """
        let cleaned = SynopsisCleaner.clean(raw)
        XCTAssertFalse(cleaned.contains("<p>"))
        XCTAssertFalse(cleaned.contains("color:red"))
        XCTAssertTrue(cleaned.contains("erfährt"))
        XCTAssertTrue(cleaned.contains("großes Abenteuer & Geheimnis"))
        XCTAssertTrue(cleaned.contains("Hogwarts' Magie"))
        XCTAssertEqual(SynopsisCleaner.clean("<p>Kurz</p>"), "")
    }

    func testDNBParserExtracts520And856Inhaltstext() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <searchRetrieveResponse xmlns="http://www.loc.gov/zing/srw/">
          <records>
            <record>
              <recordData>
                <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                  <datafield tag="020" ind1=" " ind2=" ">
                    <subfield code="a">9783551557414</subfield>
                  </datafield>
                  <datafield tag="245" ind1="1" ind2="0">
                    <subfield code="a">Harry Potter und der Stein der Weisen</subfield>
                  </datafield>
                  <datafield tag="100" ind1="1" ind2=" ">
                    <subfield code="a">Rowling, J. K.</subfield>
                  </datafield>
                  <datafield tag="520" ind1=" " ind2=" ">
                    <subfield code="a">Ein Junge entdeckt am elften Geburtstag seine magischen F&amp;auml;higkeiten.</subfield>
                  </datafield>
                  <datafield tag="856" ind1="4" ind2="2">
                    <subfield code="3">Inhaltstext</subfield>
                    <subfield code="u">https://deposit.dnb.de/cgi-bin/dokserv?id=12345&amp;prov=M</subfield>
                  </datafield>
                </record>
              </recordData>
            </record>
          </records>
        </searchRetrieveResponse>
        """
        let parsed = DNBParser.parse(xmlData: Data(xml.utf8), isbn: "9783551557414")
        XCTAssertNotNil(parsed)
        XCTAssertTrue(parsed?.synopsis.contains("magischen Fähigkeiten") == true)
        XCTAssertEqual(parsed?.synopsisURL, "https://deposit.dnb.de/cgi-bin/dokserv?id=12345&prov=M")
    }

    func testLocalSearchSuggestionsFuzzyAndPrefixRanking() {
        let books = [
            Book(isbn: "1", title: "Harry Potter und der Stein der Weisen", authors: "J.K. Rowling", bookType: .fantasySciFi, seriesName: "Harry Potter", volumeNumber: 1),
            Book(isbn: "2", title: "Harry Potter und die Kammer des Schreckens", authors: "J.K. Rowling", bookType: .fantasySciFi, seriesName: "Harry Potter", volumeNumber: 2),
            Book(isbn: "3", title: "One Piece 1", authors: "Eiichiro Oda", bookType: .manga, seriesName: "One Piece", volumeNumber: 1)
        ]
        let lookup = Dictionary(uniqueKeysWithValues: BookCategory.allBuiltIns.map { ($0.id, $0) })

        XCTAssertTrue(LocalSearchSuggestion.suggest(query: "   ", books: books, categoryLookup: lookup).isEmpty)

        let prefixHits = LocalSearchSuggestion.suggest(query: "harry", books: books, categoryLookup: lookup)
        XCTAssertFalse(prefixHits.isEmpty)
        XCTAssertTrue(prefixHits.contains(where: { $0.title == "Harry Potter" }))
        XCTAssertTrue(prefixHits.contains(where: { $0.title == "Harry Potter und der Stein der Weisen" }))

        let fuzzyHits = LocalSearchSuggestion.suggest(query: "harrypotter", books: books, categoryLookup: lookup)
        XCTAssertTrue(fuzzyHits.contains(where: { $0.title.contains("Harry Potter") }))
        XCTAssertFalse(fuzzyHits.contains(where: { $0.title.contains("One Piece") }))
    }

    func testBookDatabaseCategoriesMigrationAndDeletion() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("FolioDBCatTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var customID = ""
        let bookID = UUID()

        do {
            let db = try BookDatabase(baseDirectory: tempDir)
            let initialCats = db.fetchActiveCategories()
            XCTAssertEqual(initialCats.count, BookType.allCases.count)

            let custom = BookCategory(
                id: "custom_artbooks",
                name: "Artbooks",
                shortName: "Artbooks",
                symbolName: "paintpalette.fill",
                colorKey: .purple,
                isBuiltIn: false
            )
            customID = custom.id
            db.upsertCategory(custom, sortIndex: 100)

            // Soft-delete built-in 'comic'
            db.deleteCategory(id: BookType.comic.rawValue)
            XCTAssertFalse(db.fetchActiveCategories().contains(where: { $0.id == BookType.comic.rawValue }))
            XCTAssertTrue(db.fetchDeletedBuiltInCategories().contains(where: { $0.id == BookType.comic.rawValue }))

            let book = Book(
                id: bookID,
                isbn: "9783000000001",
                title: "Ghibli Artbook",
                authors: "Hayao Miyazaki",
                bookType: .sonstiges,
                categoryID: customID,
                defaultCategoryID: BookType.sachbuch.rawValue,
                isCategoryLocked: true,
                synopsis: "Ein umfassender Bildband mit Skizzen und Konzeptzeichnungen."
            )
            db.upsertBook(book)
        }

        // Reopen DB to verify migration idempotency (deleted built-in stays deleted!) & full field persistence
        let db2 = try BookDatabase(baseDirectory: tempDir)
        let activeAfterReopen = db2.fetchActiveCategories()
        XCTAssertTrue(activeAfterReopen.contains(where: { $0.id == customID && $0.name == "Artbooks" }))
        XCTAssertFalse(activeAfterReopen.contains(where: { $0.id == BookType.comic.rawValue }))

        let loadedBook = db2.fetchAllBooks().first(where: { $0.id == bookID })
        XCTAssertEqual(loadedBook?.categoryID, customID)
        XCTAssertEqual(loadedBook?.defaultCategoryID, BookType.sachbuch.rawValue)
        XCTAssertEqual(loadedBook?.isCategoryLocked, true)
        XCTAssertEqual(loadedBook?.synopsis, "Ein umfassender Bildband mit Skizzen und Konzeptzeichnungen.")

        db2.restoreAllDeletedBuiltInCategories()
        XCTAssertTrue(db2.fetchActiveCategories().contains(where: { $0.id == BookType.comic.rawValue }))
        XCTAssertTrue(db2.fetchDeletedBuiltInCategories().isEmpty)
    }

    func testCategoryLockProtectionAndRestoreStandard() {
        let activeIDs = Set(BookCategory.allBuiltIns.map(\.id) + ["custom_fav"])
        var book = Book(
            isbn: "9783551745811",
            title: "One Piece 1",
            publisher: "Carlsen Manga!",
            bookType: .manga,
            categoryID: BookType.manga.rawValue,
            defaultCategoryID: BookType.manga.rawValue,
            isCategoryLocked: false
        )

        // Manual move to custom/other category automatically flags protection
        LibraryViewModel.applyManualCategoryAssignment(
            to: &book,
            targetCategoryID: "custom_fav",
            activeCategoryIDs: activeIDs,
            fallbackActiveID: BookCategory.fallbackID
        )
        XCTAssertEqual(book.categoryID, "custom_fav")
        XCTAssertEqual(book.defaultCategoryID, BookType.manga.rawValue)
        XCTAssertTrue(book.isCategoryLocked)

        // Automatic lookup must NOT overwrite locked category, while updating defaultCategoryID
        LibraryViewModel.applyAutomaticClassification(
            to: &book,
            classifiedType: .manga,
            activeCategoryIDs: activeIDs,
            fallbackActiveID: BookCategory.fallbackID
        )
        XCTAssertEqual(book.categoryID, "custom_fav")
        XCTAssertTrue(book.isCategoryLocked)

        // Restoring back to standard clears the lock flag
        LibraryViewModel.applyManualCategoryAssignment(
            to: &book,
            targetCategoryID: BookType.manga.rawValue,
            activeCategoryIDs: activeIDs,
            fallbackActiveID: BookCategory.fallbackID
        )
        XCTAssertEqual(book.categoryID, BookType.manga.rawValue)
        XCTAssertFalse(book.isCategoryLocked)
    }

    func testBookFilterCriteriaAuthorSeriesTitleAndExtras() {
        let b1 = Book(
            isbn: "1",
            title: "Harry Potter und der Stein der Weisen",
            authors: "J.K. Rowling, Klaus Fritz",
            publisher: "Carlsen",
            publishedYear: "1998",
            language: "Deutsch",
            bookType: .fantasySciFi,
            isCategoryLocked: true,
            seriesName: "Harry Potter",
            volumeNumber: 1,
            quantity: 2,
            synopsis: "Ein Junge entdeckt die Zaubererwelt."
        )
        let b2 = Book(
            isbn: "2",
            title: "Der Schwarm",
            authors: "Frank Schätzing",
            publisher: "Kiepenheuer & Witsch",
            publishedYear: "2004",
            language: "Deutsch",
            bookType: .krimiThriller,
            isCategoryLocked: false,
            seriesName: "",
            quantity: 1,
            synopsis: ""
        )

        var criteria = BookFilterCriteria()
        criteria.selectedAuthor = "J.K. Rowling"
        criteria.seriesFilter = .onlySeries
        criteria.selectedPublisher = "Carlsen"
        criteria.selectedLanguage = "Deutsch"
        criteria.selectedYear = "1998"
        criteria.onlyLockedCategory = true
        criteria.onlyMultipleCopies = true
        criteria.synopsisFilter = .withSynopsis
        criteria.titleQuery = "harrypotter"

        XCTAssertTrue(criteria.isActive)
        XCTAssertTrue(criteria.matches(b1))
        XCTAssertFalse(criteria.matches(b2))

        var standaloneCriteria = BookFilterCriteria()
        standaloneCriteria.seriesFilter = .onlyStandalone
        standaloneCriteria.synopsisFilter = .withoutSynopsis
        XCTAssertFalse(standaloneCriteria.matches(b1))
        XCTAssertTrue(standaloneCriteria.matches(b2))
    }

    func testLegacyJSONBackupCompatibilityWithNewBookFields() throws {
        // Simulate a v1.5.x JSON backup without synopsis, defaultCategoryID, isCategoryLocked, or categories
        let legacyJSON = """
        {
          "appVersion": "1.5.3",
          "exportedAt": "2026-12-03T12:00:00Z",
          "books": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "isbn": "9783551745811",
              "title": "One Piece 1",
              "subtitle": "",
              "authors": "Eiichiro Oda",
              "publisher": "Carlsen Manga",
              "publishedYear": "2001",
              "language": "Deutsch",
              "bookType": "manga",
              "seriesName": "One Piece",
              "volumeNumber": 1,
              "quantity": 1,
              "coverURL": "",
              "coverFilename": "",
              "notes": "",
              "lookupStatus": "resolved",
              "source": "DNB",
              "addedAt": "2026-12-03T12:00:00Z",
              "updatedAt": "2026-12-03T12:00:00Z"
            }
          ],
          "seriesMeta": []
        }
        """
        let decodedLegacy = try ExportService.parseJSONBackup(data: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.books.count, 1)
        XCTAssertEqual(decodedLegacy.books[0].categoryID, "manga")
        XCTAssertEqual(decodedLegacy.books[0].synopsis, "")
        XCTAssertEqual(decodedLegacy.books[0].isCategoryLocked, false)
        XCTAssertNil(decodedLegacy.categories)

        // Round-trip modern backup with custom category + synopsis + lock flag
        let customCat = BookCategory(id: "custom_1", name: "Favoriten", shortName: "Favoriten", symbolName: "star.fill", colorKey: .amber)
        let modernBook = Book(
            isbn: "9783000000002",
            title: "Testbuch",
            categoryID: customCat.id,
            defaultCategoryID: "roman",
            isCategoryLocked: true,
            synopsis: "Spannende Geschichte über Bücher."
        )
        let encoded = try ExportService.makeJSONBackup(
            books: [modernBook],
            seriesMeta: [],
            categories: [customCat],
            deletedBuiltInCategoryIDs: ["comic"]
        )
        let decodedModern = try ExportService.parseJSONBackup(data: encoded)
        XCTAssertEqual(decodedModern.books.first?.categoryID, "custom_1")
        XCTAssertEqual(decodedModern.books.first?.isCategoryLocked, true)
        XCTAssertEqual(decodedModern.books.first?.synopsis, "Spannende Geschichte über Bücher.")
        XCTAssertEqual(decodedModern.categories?.first?.name, "Favoriten")
        XCTAssertEqual(decodedModern.deletedBuiltInCategoryIDs, ["comic"])
    }

    func testBookIsFavoriteCodableAndLegacyCompatibility() throws {
        let jsonData = try ExportService.makeJSONBackup(
            books: [
                Book(isbn: "9783000000001", title: "Fav Book", isFavorite: true),
                Book(isbn: "9783000000002", title: "Normal Book", isFavorite: false)
            ],
            seriesMeta: []
        )
        let decoded = try ExportService.parseJSONBackup(data: jsonData)
        XCTAssertEqual(decoded.books.first(where: { $0.isbn == "9783000000001" })?.isFavorite, true)
        XCTAssertEqual(decoded.books.first(where: { $0.isbn == "9783000000002" })?.isFavorite, false)

        let legacyJSON = """
        {
          "appVersion": "1.6.0",
          "exportedAt": "2026-12-06T12:00:00Z",
          "books": [
            {
              "id": "22222222-2222-2222-2222-222222222222",
              "isbn": "9783551745811",
              "title": "Legacy Book",
              "bookType": "roman"
            }
          ],
          "seriesMeta": []
        }
        """
        let decodedLegacy = try ExportService.parseJSONBackup(data: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.books.count, 1)
        XCTAssertEqual(decodedLegacy.books[0].isFavorite, false)
    }

    func testBookDatabaseFavoritesAndBatchTransactions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("folio-db-batch-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try BookDatabase(baseDirectory: tempDir)
        let b1 = Book(isbn: "1", title: "Buch 1", bookType: .roman, isFavorite: true)
        let b2 = Book(isbn: "2", title: "Buch 2", bookType: .manga, isFavorite: false)
        let b3 = Book(isbn: "3", title: "Buch 3", bookType: .sachbuch, isFavorite: false)

        db.upsertBooks([b1, b2, b3])
        var fetched = db.fetchAllBooks()
        XCTAssertEqual(fetched.count, 3)
        XCTAssertEqual(fetched.first(where: { $0.id == b1.id })?.isFavorite, true)
        XCTAssertEqual(fetched.first(where: { $0.id == b2.id })?.isFavorite, false)

        var updatedB2 = b2
        updatedB2.isFavorite = true
        updatedB2.seriesName = "Testreihe"
        db.upsertBooks([updatedB2])

        fetched = db.fetchAllBooks()
        XCTAssertEqual(fetched.first(where: { $0.id == b2.id })?.isFavorite, true)
        XCTAssertEqual(fetched.first(where: { $0.id == b2.id })?.seriesName, "Testreihe")

        db.deleteBooks(ids: [b1.id, b3.id])
        fetched = db.fetchAllBooks()
        XCTAssertEqual(fetched.map(\.id), [b2.id])
    }

    func testBookFilterCriteriaOnlyFavorites() {
        let favBook = Book(isbn: "1", title: "Lieblingsbuch", isFavorite: true)
        let normalBook = Book(isbn: "2", title: "Normales Buch", isFavorite: false)

        var criteria = BookFilterCriteria()
        XCTAssertEqual(criteria.extraFilterCount, 0)
        XCTAssertTrue(criteria.matches(favBook))
        XCTAssertTrue(criteria.matches(normalBook))

        criteria.onlyFavorites = true
        XCTAssertEqual(criteria.extraFilterCount, 1)
        XCTAssertTrue(criteria.isActive)
        XCTAssertTrue(criteria.matches(favBook))
        XCTAssertFalse(criteria.matches(normalBook))
    }

    func testMultiBookDragPayloads() {
        let id1 = UUID()
        let id2 = UUID()
        let singlePayload = LibraryViewModel.dragPayload(forBookIDs: [id1])
        XCTAssertEqual(singlePayload, "folio-book:\(id1.uuidString)")
        XCTAssertEqual(LibraryViewModel.bookIDs(fromDragPayload: singlePayload), [id1])

        let multiPayload = LibraryViewModel.dragPayload(forBookIDs: [id1, id2, id1])
        XCTAssertTrue(multiPayload.hasPrefix("folio-books:"))
        XCTAssertEqual(LibraryViewModel.bookIDs(fromDragPayload: multiPayload), [id1, id2])
    }

    func testSelectionClickAndArrowNavigationMath() {
        let ids = (0..<6).map { _ in UUID() }

        // Plain click selects single
        let r1 = LibraryViewModel.resolveClickSelection(
            clickedID: ids[1],
            orderedIDs: ids,
            currentSelection: [],
            anchorID: nil,
            isCommandPressed: false,
            isShiftPressed: false
        )
        XCTAssertEqual(r1.selection, [ids[1]])
        XCTAssertEqual(r1.anchor, ids[1])

        // Shift+Click selects contiguous range 1...4
        let r2 = LibraryViewModel.resolveClickSelection(
            clickedID: ids[4],
            orderedIDs: ids,
            currentSelection: r1.selection,
            anchorID: r1.anchor,
            isCommandPressed: false,
            isShiftPressed: true
        )
        XCTAssertEqual(r2.selection, Set(ids[1...4]))
        XCTAssertEqual(r2.anchor, ids[1])

        // Cmd+Click toggles id[2] off and id[5] on
        let r3 = LibraryViewModel.resolveClickSelection(
            clickedID: ids[2],
            orderedIDs: ids,
            currentSelection: r2.selection,
            anchorID: r2.anchor,
            isCommandPressed: true,
            isShiftPressed: false
        )
        XCTAssertFalse(r3.selection.contains(ids[2]))
        XCTAssertTrue(r3.selection.contains(ids[1]))

        // Arrow navigation in 3-column grid: down from index 1 -> index 4
        let a1 = LibraryViewModel.resolveArrowSelection(
            direction: .down,
            orderedIDs: ids,
            currentSelection: [ids[1]],
            anchorID: ids[1],
            focusedID: ids[1],
            columnsCount: 3,
            extend: false
        )
        XCTAssertEqual(a1.selection, [ids[4]])
        XCTAssertEqual(a1.focused, ids[4])

        // Shift+Left from index 4 (anchor 4) -> selects 3...4
        let a2 = LibraryViewModel.resolveArrowSelection(
            direction: .left,
            orderedIDs: ids,
            currentSelection: a1.selection,
            anchorID: a1.anchor,
            focusedID: a1.focused,
            columnsCount: 3,
            extend: true
        )
        XCTAssertEqual(a2.selection, Set([ids[3], ids[4]]))
        XCTAssertEqual(a2.anchor, ids[4])
        XCTAssertEqual(a2.focused, ids[3])
    }

    func testBookOrderServiceQueriesAndURLs() {
        let q1 = BookOrderService.fallbackSearchQuery(
            seriesName: "One Piece",
            volumeNumber: 3,
            author: "Eiichiro Oda",
            bookType: .manga
        )
        XCTAssertEqual(q1, "One Piece Band 3 Oda")

        let q2 = BookOrderService.fallbackSearchQuery(
            seriesName: "Harry Potter",
            volumeNumber: 1,
            author: "Rowling, J.K.",
            bookType: .fantasySciFi
        )
        XCTAssertEqual(q2, "Harry Potter Band 1 Rowling")

        let q3 = BookOrderService.fallbackSearchQuery(
            seriesName: "Chainsaw Man",
            volumeNumber: 12,
            author: "",
            bookType: .manga
        )
        XCTAssertEqual(q3, "Chainsaw Man Band 12 Manga")

        for store in BookOrderStore.allCases {
            let url = BookOrderService.orderURL(for: store, isbn: "978-3-551-74583-5")
            XCTAssertNotNil(url, "Missing ISBN URL for \(store)")
            let comps = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            XCTAssertEqual(comps?.scheme, "https")
            XCTAssertFalse(comps?.queryItems?.contains(where: { $0.name == "tag" }) ?? true)
            XCTAssertTrue(url?.absoluteString.contains("9783551745835") ?? false)
        }

        let amazonURL = BookOrderService.orderURL(for: .amazon, isbn: "9783551745835")
        let amazonComps = amazonURL.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        XCTAssertEqual(amazonComps?.host, "www.amazon.de")
        XCTAssertEqual(amazonComps?.queryItems?.first(where: { $0.name == "i" })?.value, "stripbooks")
        XCTAssertEqual(amazonComps?.queryItems?.first(where: { $0.name == "k" })?.value, "9783551745835")

        // Verify print MARC21 candidate filtering & scoring rejects e-books, DVDs, Sammelschuber & spin-offs
        let marcXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <searchRetrieveResponse xmlns="http://www.loc.gov/zing/srw/">
          <records>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="020"><subfield code="a">9783646704235</subfield></datafield>
                <datafield tag="245"><subfield code="a">One Piece, Band 3</subfield></datafield>
                <datafield tag="338"><subfield code="a">Online-Ressource</subfield></datafield>
              </record>
            </recordData></record>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="020"><subfield code="a">9783551024398</subfield></datafield>
                <datafield tag="245"><subfield code="a">One Piece Sammelschuber 3</subfield></datafield>
                <datafield tag="338"><subfield code="a">Band</subfield></datafield>
              </record>
            </recordData></record>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="020"><subfield code="a">9783551718457</subfield></datafield>
                <datafield tag="100"><subfield code="a">Andoh, Ei</subfield></datafield>
                <datafield tag="245"><subfield code="a">One piece party</subfield><subfield code="n">3</subfield></datafield>
                <datafield tag="264"><subfield code="b">Carlsen Manga!</subfield></datafield>
                <datafield tag="338"><subfield code="a">Band</subfield></datafield>
              </record>
            </recordData></record>
            <record><recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim" type="Bibliographic">
                <datafield tag="020"><subfield code="a">9783551745835</subfield></datafield>
                <datafield tag="041"><subfield code="a">ger</subfield></datafield>
                <datafield tag="100"><subfield code="a">Oda, Eiichiro</subfield></datafield>
                <datafield tag="245"><subfield code="a">One piece</subfield><subfield code="n">3.</subfield><subfield code="p">Die Suche geht weiter</subfield></datafield>
                <datafield tag="264"><subfield code="b">Carlsen Manga!</subfield></datafield>
                <datafield tag="338"><subfield code="a">Band</subfield></datafield>
              </record>
            </recordData></record>
          </records>
        </searchRetrieveResponse>
        """
        let candidates = BookOrderService.extractPrintCandidates(from: Data(marcXML.utf8))
        XCTAssertEqual(candidates.count, 3) // Online-Ressource skipped
        let best = BookOrderService.selectBestISBN(
            from: candidates,
            seriesName: "One Piece",
            volumeNumber: 3,
            preferredPublisher: "Carlsen Manga!",
            preferredAuthor: "Eiichiro Oda",
            preferredLanguage: "Deutsch"
        )
        XCTAssertEqual(best, "9783551745835")
    }

    func testISBNHyphensPrefixesAndUnicodeDashes() {
        XCTAssertEqual(ISBNUtils.normalize("ISBN-13: 978-2-88951-270-6"), "9782889512706")
        XCTAssertEqual(ISBNUtils.normalize("ISBN-10: 3-551-74581-1"), "9783551745811")
        XCTAssertEqual(ISBNUtils.normalize("978–2–88951–270–6"), "9782889512706")
        XCTAssertEqual(ISBNUtils.normalize("978 2 88951 270 6"), "9782889512706")
        XCTAssertEqual(ISBNUtils.normalize("978ß2ß88951ß270ß6"), "9782889512706")

        let extracted = ISBNUtils.extractAllISBNs(from: """
        ISBN-13: 978-2-88951-270-6
        Buch: 978–3–551–74581–1 (Band 1)
        978 3 551 74582 8
        """)
        XCTAssertEqual(extracted, ["9782889512706", "9783551745811", "9783551745828"])
    }

    func testHelveticatMultiVolumeMARC21Parser() {
        let helveticatXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="no"?>
        <searchRetrieveResponse xmlns="http://www.loc.gov/zing/srw/">
          <version>1.2</version>
          <numberOfRecords>1</numberOfRecords>
          <records>
            <record>
              <recordSchema>marcxml</recordSchema>
              <recordPacking>xml</recordPacking>
              <recordData>
                <record xmlns="http://www.loc.gov/MARC21/slim">
                  <datafield ind1=" " ind2=" " tag="020">
                    <subfield code="a">9782889512706</subfield>
                    <subfield code="q">1</subfield>
                    <subfield code="q">Broschur</subfield>
                  </datafield>
                  <datafield ind1=" " ind2=" " tag="020">
                    <subfield code="a">9782889512713</subfield>
                    <subfield code="q">2</subfield>
                    <subfield code="q">Broschur</subfield>
                  </datafield>
                  <datafield ind1="1" ind2=" " tag="041">
                    <subfield code="a">ger</subfield>
                    <subfield code="h">jpn</subfield>
                  </datafield>
                  <datafield ind1="7" ind2="4" tag="082">
                    <subfield code="a">741.5</subfield>
                  </datafield>
                  <datafield ind1="1" ind2=" " tag="100">
                    <subfield code="a">Tsutsui, Taishi</subfield>
                  </datafield>
                  <datafield ind1="1" ind2="0" tag="245">
                    <subfield code="a">We never learn</subfield>
                  </datafield>
                  <datafield ind1=" " ind2="1" tag="264">
                    <subfield code="b">Kazé Manga</subfield>
                    <subfield code="c">[2019]-</subfield>
                  </datafield>
                  <datafield ind1="0" ind2=" " tag="490">
                    <subfield code="a">Comedy</subfield>
                  </datafield>
                  <datafield ind1="0" ind2=" " tag="505">
                    <subfield code="a">1: [2019]. - 187 Seiten</subfield>
                  </datafield>
                  <datafield ind1="0" ind2=" " tag="505">
                    <subfield code="a">2: [2020]. - 188 Seiten</subfield>
                  </datafield>
                </record>
              </recordData>
            </record>
          </records>
        </searchRetrieveResponse>
        """
        let res1 = DNBParser.parse(xmlData: Data(helveticatXML.utf8), isbn: "9782889512706", sourceName: "Helveticat (CH)")
        XCTAssertNotNil(res1)
        XCTAssertEqual(res1?.title, "We never learn")
        XCTAssertEqual(res1?.authors, "Taishi Tsutsui")
        XCTAssertEqual(res1?.publisher, "Kazé Manga")
        XCTAssertEqual(res1?.seriesName, "We never learn")
        XCTAssertEqual(res1?.volumeNumber, 1.0)
        XCTAssertEqual(res1?.publishedYear, "2019")
        XCTAssertEqual(res1?.pageCount, 187)
        XCTAssertEqual(res1?.bookType, .manga)
        XCTAssertEqual(res1?.source, "Helveticat (CH)")

        let res2 = DNBParser.parse(xmlData: Data(helveticatXML.utf8), isbn: "9782889512713", sourceName: "Helveticat (CH)")
        XCTAssertEqual(res2?.volumeNumber, 2.0)
        XCTAssertEqual(res2?.publishedYear, "2020")
        XCTAssertEqual(res2?.pageCount, 188)
    }

    func testK10plusBracketedYearAndMultiple490() {
        let k10plusXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <zs:searchRetrieveResponse xmlns:zs="http://www.loc.gov/zing/srw/">
          <zs:records><zs:record><zs:recordData>
            <record xmlns="http://www.loc.gov/MARC21/slim">
              <datafield tag="020" ind1=" " ind2=" ">
                <subfield code="a">9783551745811</subfield>
                <subfield code="q">Broschur : EUR 7.00</subfield>
              </datafield>
              <datafield tag="041" ind1=" " ind2=" ">
                <subfield code="a">ger</subfield>
                <subfield code="h">jpn</subfield>
              </datafield>
              <datafield tag="082" ind1="7" ind2="4">
                <subfield code="a">741.5</subfield>
              </datafield>
              <datafield tag="100" ind1="1" ind2=" ">
                <subfield code="a">Oda, Eiichiro</subfield>
              </datafield>
              <datafield tag="245" ind1="1" ind2="4">
                <subfield code="a">Das Abenteuer beginnt</subfield>
              </datafield>
              <datafield tag="264" ind1=" " ind2="1">
                <subfield code="b">Carlsen</subfield>
                <subfield code="c">[20]23</subfield>
              </datafield>
              <datafield tag="490" ind1="1" ind2=" ">
                <subfield code="a">One piece / Eiichiro Oda</subfield>
                <subfield code="v">1</subfield>
              </datafield>
              <datafield tag="490" ind1="0" ind2=" ">
                <subfield code="a">Carlsen-Manga!</subfield>
              </datafield>
            </record>
          </zs:recordData></zs:record></zs:records>
        </zs:searchRetrieveResponse>
        """
        let res = DNBParser.parse(xmlData: Data(k10plusXML.utf8), isbn: "9783551745811", sourceName: "K10plus")
        XCTAssertNotNil(res)
        XCTAssertEqual(res?.publishedYear, "2023")
        XCTAssertEqual(res?.seriesName, "One piece")
        XCTAssertEqual(res?.volumeNumber, 1.0)
        XCTAssertEqual(res?.bookType, .manga)
        XCTAssertEqual(res?.source, "K10plus")
    }

    func testParenthesizedAndColonVolumeParsing() {
        let p1 = VolumeParser.parse(title: "Horimiya (14)")
        XCTAssertEqual(p1.seriesName, "Horimiya")
        XCTAssertEqual(p1.volumeStart, 14.0)
        XCTAssertNil(p1.volumeEnd)

        let p2 = VolumeParser.parse(title: "Naruto (1-3)")
        XCTAssertEqual(p2.seriesName, "Naruto")
        XCTAssertEqual(p2.volumeStart, 1.0)
        XCTAssertEqual(p2.volumeEnd, 3.0)

        let p3 = VolumeParser.parse(title: "We Never Learn: 01")
        XCTAssertEqual(p3.seriesName, "We Never Learn")
        XCTAssertEqual(p3.volumeStart, 1.0)

        let p4 = VolumeParser.parse(title: "Der Stein der Weisen (Harry Potter 1)")
        XCTAssertEqual(p4.seriesName, "Harry Potter")
        XCTAssertEqual(p4.volumeStart, 1.0)

        let p5 = VolumeParser.parse(title: "1984")
        XCTAssertEqual(p5.seriesName, "")
        XCTAssertNil(p5.volumeStart)
    }

    func testOEVKMultiRecordScoringAndGarbage490Filter() {
        let oevkXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <zs:searchRetrieveResponse xmlns:zs="http://www.loc.gov/zing/srw/">
          <zs:numberOfRecords>3</zs:numberOfRecords>
          <zs:records>
            <zs:record><zs:recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim">
                <datafield tag="020" ind1=" " ind2=" ">
                  <subfield code="a">9783770457267</subfield>
                </datafield>
                <datafield tag="245" ind1="0" ind2="0">
                  <subfield code="a">Horimiya</subfield>
                  <subfield code="b">Hori und Miyamura</subfield>
                  <subfield code="n">14.</subfield>
                  <subfield code="p">14.</subfield>
                </datafield>
                <datafield tag="264" ind1=" " ind2="1">
                  <subfield code="c">2021</subfield>
                </datafield>
                <datafield tag="300" ind1=" " ind2=" ">
                  <subfield code="a">172 Seiten</subfield>
                </datafield>
              </record>
            </zs:recordData></zs:record>
            <zs:record><zs:recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim">
                <datafield tag="020" ind1=" " ind2=" ">
                  <subfield code="a">9783770457267</subfield>
                </datafield>
                <datafield tag="100" ind1="1" ind2=" ">
                  <subfield code="a">HERO</subfield>
                  <subfield code="4">aut</subfield>
                </datafield>
                <datafield tag="245" ind1="1" ind2="0">
                  <subfield code="a">Horimiya (14)</subfield>
                </datafield>
                <datafield tag="264" ind1=" " ind2="1">
                  <subfield code="a">Berlin</subfield>
                  <subfield code="b">Egmont Manga</subfield>
                  <subfield code="c">2020</subfield>
                </datafield>
                <datafield tag="300" ind1=" " ind2=" ">
                  <subfield code="a">circa 178 ungezählte Seiten</subfield>
                </datafield>
                <datafield tag="490" ind1="0" ind2=" ">
                  <subfield code="a">OCLC.OPEN.SL.DomainLayer.Catalogue.SeriesInfo</subfield>
                </datafield>
                <datafield tag="520" ind1=" " ind2=" ">
                  <subfield code="a">Kyoko ist in der Schule allen bekannt als klug, hübsch und beliebt.</subfield>
                </datafield>
                <datafield tag="650" ind1=" " ind2=" ">
                  <subfield code="a">Manga</subfield>
                </datafield>
                <datafield tag="700" ind1="1" ind2=" ">
                  <subfield code="a">Hagiwara, Daisuke</subfield>
                  <subfield code="4">oth</subfield>
                </datafield>
              </record>
            </zs:recordData></zs:record>
            <zs:record><zs:recordData>
              <record xmlns="http://www.loc.gov/MARC21/slim">
                <datafield tag="020" ind1=" " ind2=" ">
                  <subfield code="a">9783770457267</subfield>
                </datafield>
                <datafield tag="245" ind1="0" ind2="0">
                  <subfield code="a">Horimiya</subfield>
                  <subfield code="n">14</subfield>
                  <subfield code="p">14</subfield>
                </datafield>
                <datafield tag="264" ind1=" " ind2="1">
                  <subfield code="b">Egmont</subfield>
                  <subfield code="c">2020</subfield>
                </datafield>
              </record>
            </zs:recordData></zs:record>
          </zs:records>
        </zs:searchRetrieveResponse>
        """
        let res = DNBParser.parse(xmlData: Data(oevkXML.utf8), isbn: "9783770457267", sourceName: "ÖVK (ÖB)")
        XCTAssertNotNil(res)
        XCTAssertEqual(res?.title, "Horimiya (14)")
        XCTAssertEqual(res?.authors, "HERO")
        XCTAssertEqual(res?.publisher, "Egmont Manga")
        XCTAssertEqual(res?.publishedYear, "2020")
        XCTAssertEqual(res?.pageCount, 178)
        XCTAssertEqual(res?.seriesName, "Horimiya")
        XCTAssertEqual(res?.volumeNumber, 14.0)
        XCTAssertEqual(res?.bookType, .manga)
        XCTAssertFalse(res?.synopsis.isEmpty ?? true)
        XCTAssertEqual(res?.source, "ÖVK (ÖB)")
    }

    func testISBNRegionDetectionAndRoutingWaves() {
        XCTAssertEqual(ISBNRegion.detect(isbn: "9783770457267"), .dach)
        XCTAssertEqual(ISBNRegion.dach.catalogWaves.first, [.dnb])
        XCTAssertEqual(ISBNRegion.dach.catalogWaves[1], [.oevk])

        XCTAssertEqual(ISBNRegion.detect(isbn: "9782889512706"), .francophone)
        XCTAssertEqual(ISBNRegion.detect(isbn: "9791032305690"), .francophone)
        XCTAssertTrue(ISBNRegion.francophone.catalogWaves[2].contains(.bnf))
        XCTAssertTrue(ISBNRegion.francophone.catalogWaves[2].contains(.helveticat))
        XCTAssertTrue(ISBNRegion.francophone.catalogWaves[2].contains(.swisscovery))

        XCTAssertEqual(ISBNRegion.detect(isbn: "9780545010221"), .english)
        XCTAssertEqual(ISBNRegion.detect(isbn: "9781421582696"), .english)
        XCTAssertEqual(ISBNRegion.english.catalogWaves.first, [.loc, .openLibrary])

        XCTAssertEqual(ISBNRegion.detect(isbn: "9784088820200"), .japan)
        XCTAssertEqual(ISBNRegion.japan.catalogWaves.first, [.openbd])

        XCTAssertEqual(ISBNRegion.detect(isbn: "9789061697008"), .netherlands)
        XCTAssertEqual(ISBNRegion.detect(isbn: "9789400401235"), .netherlands)
        XCTAssertEqual(ISBNRegion.netherlands.catalogWaves.first, [.kbNL])

        XCTAssertEqual(ISBNRegion.detect(isbn: "9789113084909"), .sweden)
        XCTAssertEqual(ISBNRegion.sweden.catalogWaves.first, [.librisSE])

        XCTAssertEqual(ISBNRegion.detect(isbn: "9788202564124"), .norway)
        XCTAssertEqual(ISBNRegion.norway.catalogWaves.first, [.bibsysNO])

        XCTAssertEqual(ISBNRegion.detect(isbn: "9788375780635"), .poland)
        XCTAssertEqual(ISBNRegion.poland.catalogWaves.first, [.bnPL])

        XCTAssertEqual(ISBNRegion.detect(isbn: "9788804668237"), .international)
    }

    func testMARC008LanguageFallbackForEnglishLoCRecord() {
        let locXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <zs:searchRetrieveResponse xmlns:zs="http://www.loc.gov/zing/srw/">
          <zs:records><zs:record><zs:recordData>
            <record xmlns="http://www.loc.gov/MARC21/slim">
              <controlfield tag="008">070607s2007    nyu    d      000 1 eng  </controlfield>
              <datafield tag="020"><subfield code="a">9780545010221</subfield></datafield>
              <datafield tag="100"><subfield code="a">Rowling, J. K.</subfield></datafield>
              <datafield tag="245"><subfield code="a">Harry Potter and the Deathly Hallows /</subfield></datafield>
              <datafield tag="260"><subfield code="b">Arthur A. Levine Books,</subfield><subfield code="c">2007.</subfield></datafield>
              <datafield tag="300"><subfield code="a">759 p.</subfield></datafield>
              <datafield tag="520"><subfield code="a">Burdened with the dark, dangerous, and seemingly impossible task of locating and destroying Voldemort's remaining Horcruxes.</subfield></datafield>
            </record>
          </zs:recordData></zs:record></zs:records>
        </zs:searchRetrieveResponse>
        """
        let res = DNBParser.parse(xmlData: Data(locXML.utf8), isbn: "9780545010221", sourceName: "Library of Congress (US)")
        XCTAssertNotNil(res)
        XCTAssertEqual(res?.language, "Englisch")
        XCTAssertEqual(res?.title, "Harry Potter and the Deathly Hallows")
        XCTAssertEqual(res?.authors, "J. K. Rowling")
        XCTAssertEqual(res?.publishedYear, "2007")
        XCTAssertEqual(res?.pageCount, 759)
    }

    func testInternationalCatalogParsers() {
        // 1. BnF Dublin Core SRU
        let bnfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <srw:searchRetrieveResponse xmlns:srw="http://www.loc.gov/zing/srw/">
          <srw:records><srw:record><srw:recordData>
            <oai_dc:dc xmlns:oai_dc="http://www.openarchives.org/OAI/2.0/oai_dc/" xmlns:dc="http://purl.org/dc/elements/1.1/">
              <dc:title>Le petit prince / Antoine de Saint-Exupéry ; avec des aquarelles de l'auteur</dc:title>
              <dc:creator>Saint-Exupéry, Antoine de (1900-1944). Auteur du texte</dc:creator>
              <dc:publisher>Gallimard (Paris)</dc:publisher>
              <dc:date>2007</dc:date>
              <dc:description>Collection : Folio junior ; 100</dc:description>
              <dc:identifier>ISBN 9782070612758</dc:identifier>
              <dc:description>Code à barres commercial : EAN 9782070612758</dc:description>
              <dc:format>1 vol. (113 p.) : ill.</dc:format>
              <dc:language>fre</dc:language>
            </oai_dc:dc>
          </srw:recordData></srw:record></srw:records>
        </srw:searchRetrieveResponse>
        """
        let bnf = DublinCoreSRUParser.parse(xmlData: Data(bnfXML.utf8), isbn: "9782070612758", sourceName: "BnF (FR)")
        XCTAssertEqual(bnf?.title, "Le petit prince")
        XCTAssertEqual(bnf?.authors, "Antoine de Saint-Exupéry")
        XCTAssertEqual(bnf?.publisher, "Gallimard")
        XCTAssertEqual(bnf?.publishedYear, "2007")
        XCTAssertEqual(bnf?.pageCount, 113)
        XCTAssertEqual(bnf?.language, "Französisch")
        XCTAssertEqual(bnf?.seriesName, "Folio junior")
        XCTAssertEqual(bnf?.volumeNumber, 100.0)
        XCTAssertEqual(bnf?.source, "BnF (FR)")

        // 2. KB Netherlands direct Dublin Core SRU
        let kbXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <srw:searchRetrieveResponse xmlns:srw="http://www.loc.gov/zing/srw/" xmlns:dc="http://purl.org/dc/elements/1.1/">
          <srw:records><srw:record><srw:recordData>
            <dc:creator>Rowling, J.K.</dc:creator>
            <dc:date>Fri Jan 01 01:00:00 CET 2016</dc:date>
            <dc:identifier>ISBN 9789061697008</dc:identifier>
            <dc:publisher>De Harmonie</dc:publisher>
            <dc:title>Harry Potter en de steen der wijzen</dc:title>
          </srw:recordData></srw:record></srw:records>
        </srw:searchRetrieveResponse>
        """
        let kb = DublinCoreSRUParser.parse(xmlData: Data(kbXML.utf8), isbn: "9789061697008", sourceName: "KB (NL)")
        XCTAssertEqual(kb?.title, "Harry Potter en de steen der wijzen")
        XCTAssertEqual(kb?.authors, "J.K. Rowling")
        XCTAssertEqual(kb?.publisher, "De Harmonie")
        XCTAssertEqual(kb?.publishedYear, "2016")
        XCTAssertEqual(kb?.language, "Niederländisch")
        XCTAssertEqual(kb?.source, "KB (NL)")

        // 3. openBD Japan JSON
        let openbdJSON = """
        [
          {
            "summary": {
              "isbn": "9784088820200",
              "title": "ne0;lation 3",
              "volume": "",
              "series": "ジャンプコミックス",
              "publisher": "集英社",
              "pubdate": "201907",
              "cover": "",
              "author": "平尾,友秀 依田,瑞稀"
            },
            "onix": {
              "CollateralDetail": {
                "TextContent": [
                  { "TextType": "04", "Text": "ネットの外の人達との戦いが今始まる。" }
                ]
              }
            }
          }
        ]
        """
        let jp = ISBNLookupService.parseOpenBD(data: Data(openbdJSON.utf8), isbn: "9784088820200")
        XCTAssertEqual(jp?.title, "ne0;lation 3")
        XCTAssertEqual(jp?.authors, "平尾 友秀, 依田 瑞稀")
        XCTAssertEqual(jp?.publisher, "集英社")
        XCTAssertEqual(jp?.publishedYear, "2019")
        XCTAssertEqual(jp?.language, "Japanisch")
        XCTAssertEqual(jp?.bookType, .manga)
        XCTAssertEqual(jp?.volumeNumber, 3.0)
        XCTAssertEqual(jp?.source, "openBD (JP)")

        // 4. Libris Sweden JSON
        let librisJSON = """
        {
          "xsearch": {
            "records": 1,
            "list": [
              {
                "title": "Ringens brödraskap",
                "creator": "Tolkien, J. R. R., 1892-1973, (John Ronald Reuel)",
                "publisher": "Stockholm : Norstedts",
                "date": "2019",
                "language": "swe"
              }
            ]
          }
        }
        """
        let se = ISBNLookupService.parseLibrisSE(data: Data(librisJSON.utf8), isbn: "9789113084909")
        XCTAssertEqual(se?.title, "Ringens brödraskap")
        XCTAssertEqual(se?.authors, "J. R. R. Tolkien")
        XCTAssertEqual(se?.publisher, "Norstedts")
        XCTAssertEqual(se?.publishedYear, "2019")
        XCTAssertEqual(se?.language, "Schwedisch")
        XCTAssertEqual(se?.source, "Libris (SE)")

        // 5. BN Poland JSON
        let bnJSON = """
        {
          "bibs": [
            {
              "title": "Ostatnie życzenie / Wiedźmin",
              "author": "Sapkowski, Andrzej (1948- ) SuperNowa Sapkowski, Andrzej (1948- ).",
              "publisher": "SuperNowa SuperNOWA,",
              "publicationYear": "2014",
              "language": "polski",
              "genre": "Fantasy Opowiadania i nowele"
            }
          ]
        }
        """
        let pl = ISBNLookupService.parseBNPoland(data: Data(bnJSON.utf8), isbn: "9788375780635")
        XCTAssertEqual(pl?.title, "Ostatnie życzenie")
        XCTAssertEqual(pl?.authors, "Andrzej Sapkowski")
        XCTAssertEqual(pl?.publisher, "SuperNowa")
        XCTAssertEqual(pl?.publishedYear, "2014")
        XCTAssertEqual(pl?.language, "Polnisch")
        XCTAssertEqual(pl?.bookType, .fantasySciFi)
        XCTAssertEqual(pl?.source, "BN (PL)")
    }

    func testJPCParserAndAuthorPrefixStripping() {
        // 1. 9783770426973: Pseudonym split as "Yoshi, T: ...", numberOfPages=0, Klappentext
        let html1 = """
        <!DOCTYPE html><html><head>
        <script type="application/ld+json">
        {
          "@context": "https://schema.org",
          "@type": "Product",
          "name": "Yoshi, T: Wenn ich deine Stimme höre... 01",
          "gtin": "9783770426973",
          "category": "Buch",
          "image": "https://media1.jpc.de/image/w600/front/0/9783770426973.jpg",
          "subjectOf": {
            "@type": "Book",
            "name": "Yoshi, T: Wenn ich deine Stimme höre... 01",
            "image": "https://media1.jpc.de/image/w600/front/0/9783770426973.jpg",
            "datePublished": "2020-07-02T21:36:43+02:00",
            "keywords": [
              {"code": "Boys Love", "text": null},
              {"code": "Manga", "text": null},
              {"code": "MANG2540", "text": "Manga / Erotik - Hentai, Yaoi, Yuri"}
            ],
            "author": [{"@type": "Person", "name": "Toriyoshi", "familyName": "Toriyoshi"}],
            "translationOfWork": "Aitsu no Koe wo Kiku Dake de",
            "numberOfPages": 0,
            "publisher": {"@type": "Organization", "name": "Egmont Manga"}
          }
        }
        </script>
        </head><body>
        <dl><dt>Verlag:</dt><dd>Egmont Manga, 07/2020</dd></dl>
        <div><h3>Klappentext</h3><p>Tatsumi fährt total auf die Stimme eines bekannten Synchronsprechers ab. Da seine Schwester Kontakte in die Branche hat, steht er plötzlich vor ihm.</p></div>
        </body></html>
        """
        let res1 = ISBNLookupService.parseJPC(html: html1, isbn: "9783770426973")
        XCTAssertNotNil(res1)
        XCTAssertEqual(res1?.title, "Wenn ich deine Stimme höre... 01")
        XCTAssertEqual(res1?.seriesName, "Wenn ich deine Stimme höre...")
        XCTAssertEqual(res1?.volumeNumber, 1.0)
        XCTAssertEqual(res1?.authors, "Toriyoshi")
        XCTAssertEqual(res1?.publisher, "Egmont Manga")
        XCTAssertEqual(res1?.publishedYear, "2020")
        XCTAssertEqual(res1?.originalTitle, "Aitsu no Koe wo Kiku Dake de")
        XCTAssertEqual(res1?.language, "Deutsch")
        XCTAssertEqual(res1?.bookType, .manga)
        XCTAssertNil(res1?.pageCount)
        XCTAssertTrue(res1?.synopsis.contains("Tatsumi fährt total auf die Stimme") ?? false)
        XCTAssertEqual(res1?.source, "JPC (Buchhandel)")

        // 2. 9783770426980: Full author prefix "Toriyoshi: ...", empty keywords
        let html2 = """
        <script type="application/ld+json">
        {
          "@context": "https://schema.org",
          "@type": "Product",
          "gtin": "9783770426980",
          "subjectOf": {
            "@type": "Book",
            "name": "Toriyoshi: Wenn ich deine Stimme höre 02",
            "datePublished": "2020-09-03T21:36:59+02:00",
            "keywords": [],
            "author": [{"@type": "Person", "name": "Toriyoshi", "familyName": "Toriyoshi"}],
            "numberOfPages": 0,
            "publisher": {"@type": "Organization", "name": "Egmont Manga"}
          }
        }
        </script>
        """
        let res2 = ISBNLookupService.parseJPC(html: html2, isbn: "9783770426980")
        XCTAssertEqual(res2?.title, "Wenn ich deine Stimme höre 02")
        XCTAssertEqual(res2?.volumeNumber, 2.0)
        XCTAssertEqual(res2?.bookType, .manga)
        XCTAssertEqual(
            VolumeParser.seriesKey(for: res1?.seriesName ?? ""),
            VolumeParser.seriesKey(for: res2?.seriesName ?? "")
        )

        // 3. 9783770458189: "Beriko, S: Jealousy 01" with givenName/familyName
        let html3 = """
        <script type="application/ld+json">
        {
          "@context": "https://schema.org",
          "@type": "Product",
          "gtin": "9783770458189",
          "subjectOf": {
            "@type": "Book",
            "name": "Beriko, S: Jealousy 01",
            "datePublished": "2019-05-02T21:37:00+02:00",
            "author": [{"@type": "Person", "name": "Scarlet Beriko", "givenName": "Scarlet", "familyName": "Beriko"}],
            "numberOfPages": 0,
            "publisher": {"@type": "Organization", "name": "Egmont Manga"}
          }
        }
        </script>
        """
        let res3 = ISBNLookupService.parseJPC(html: html3, isbn: "9783770458189")
        XCTAssertEqual(res3?.title, "Jealousy 01")
        XCTAssertEqual(res3?.seriesName, "Jealousy")
        XCTAssertEqual(res3?.volumeNumber, 1.0)
        XCTAssertEqual(res3?.authors, "Scarlet Beriko")

        // 4. Non-author colon preservation
        let sampleAuthor = [(name: "Hajime Isayama", givenName: "Hajime", familyName: "Isayama")]
        XCTAssertEqual(ISBNLookupService.stripJPCAuthorPrefix("We Never Learn: 01", authors: sampleAuthor), "We Never Learn: 01")
        XCTAssertEqual(ISBNLookupService.stripJPCAuthorPrefix("Re:Zero 1", authors: sampleAuthor), "Re:Zero 1")
        XCTAssertEqual(ISBNLookupService.stripJPCAuthorPrefix("Attack on Titan: Before the Fall 1", authors: sampleAuthor), "Attack on Titan: Before the Fall 1")

        // 5. HTML Sprache & Umfang extraction
        let htmlEN = """
        <script type="application/ld+json">
        {
          "@type": "Product",
          "gtin": "9780451524935",
          "subjectOf": {
            "@type": "Book",
            "name": "Orwell, G: 1984",
            "datePublished": "1990-12-15T21:38:07+01:00",
            "author": [{"@type": "Person", "name": "George Orwell", "givenName": "George", "familyName": "Orwell"}],
            "numberOfPages": 0,
            "publisher": {"@type": "Organization", "name": "Penguin LLC US"}
          }
        }
        </script>
        <dl><dt>Sprache:</dt><dd>Englisch</dd><dt>Umfang:</dt><dd>352 Seiten</dd></dl>
        """
        let resEN = ISBNLookupService.parseJPC(html: htmlEN, isbn: "9780451524935")
        XCTAssertEqual(resEN?.title, "1984")
        XCTAssertEqual(resEN?.language, "Englisch")
        XCTAssertEqual(resEN?.pageCount, 352)

        // 6. GTIN mismatch & non-Book rejection
        XCTAssertNil(ISBNLookupService.parseJPC(html: html1, isbn: "9783770499999"))
        let musicHTML = """
        <script type="application/ld+json">
        {"@type": "Product", "gtin": "9783770426973", "subjectOf": {"@type": "MusicAlbum", "name": "Test"}}
        </script>
        """
        XCTAssertNil(ISBNLookupService.parseJPC(html: musicHTML, isbn: "9783770426973"))

        // 7. Routing wave includes .jpc after .dnb and .oevk
        let dachWaves = ISBNRegion.dach.catalogWaves
        XCTAssertEqual(dachWaves[0], [.dnb])
        XCTAssertEqual(dachWaves[1], [.oevk])
        XCTAssertTrue(dachWaves[3].contains(.jpc))
    }

    func testBookSorterAllOptionsDirectionsAndEmptyHandling() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let b1 = Book(
            isbn: "9780000000001",
            title: "Alpha Band 2",
            authors: "Zoe Autor",
            publisher: "Tokyopop",
            publishedYear: "2022",
            language: "Englisch",
            pageCount: 220,
            bookType: .manga,
            seriesName: "Alpha",
            volumeNumber: 2,
            quantity: 1,
            isFavorite: false,
            addedAt: now.addingTimeInterval(100),
            updatedAt: now.addingTimeInterval(300)
        )
        let b2 = Book(
            isbn: "9780000000002",
            title: "Alpha Band 1",
            authors: "Anna Autor",
            publisher: "Carlsen",
            publishedYear: "2018",
            language: "Deutsch",
            pageCount: 180,
            bookType: .roman,
            seriesName: "Alpha",
            volumeNumber: 1,
            quantity: 3,
            isFavorite: true,
            addedAt: now.addingTimeInterval(300),
            updatedAt: now.addingTimeInterval(100)
        )
        let b3 = Book(
            isbn: "9780000000003",
            title: "Beta Einzelband",
            authors: "",
            publisher: "",
            publishedYear: "",
            language: "",
            pageCount: nil,
            bookType: .sachbuch,
            seriesName: "",
            volumeNumber: nil,
            quantity: 2,
            isFavorite: true,
            addedAt: now.addingTimeInterval(200),
            updatedAt: now.addingTimeInterval(200)
        )
        let sample = [b1, b2, b3]
        let catLookup = Dictionary(uniqueKeysWithValues: BookCategory.allBuiltIns.map { ($0.id, $0) })

        // 1. Series & Volume (asc & desc)
        let sAsc = BookSorter.sort(sample, by: .seriesAndVolume, direction: .ascending, categoryLookup: catLookup)
        XCTAssertEqual(sAsc.map(\.title), ["Alpha Band 1", "Alpha Band 2", "Beta Einzelband"])
        let sDesc = BookSorter.sort(sample, by: .seriesAndVolume, direction: .descending, categoryLookup: catLookup)
        XCTAssertEqual(sDesc.map(\.title), ["Beta Einzelband", "Alpha Band 2", "Alpha Band 1"])

        // 2. Title (asc & desc)
        XCTAssertEqual(
            BookSorter.sort(sample, by: .title, direction: .ascending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 1", "Alpha Band 2", "Beta Einzelband"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .title, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Beta Einzelband", "Alpha Band 2", "Alpha Band 1"]
        )

        // 3. Author (empty sinks to bottom in BOTH directions)
        XCTAssertEqual(
            BookSorter.sort(sample, by: .author, direction: .ascending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 1", "Alpha Band 2", "Beta Einzelband"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .author, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 2", "Alpha Band 1", "Beta Einzelband"]
        )

        // 4. AddedAt & UpdatedAt
        XCTAssertEqual(
            BookSorter.sort(sample, by: .addedAt, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 1", "Beta Einzelband", "Alpha Band 2"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .addedAt, direction: .ascending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 2", "Beta Einzelband", "Alpha Band 1"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .updatedAt, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 2", "Beta Einzelband", "Alpha Band 1"]
        )

        // 5. PublishedYear (empty sinks to bottom in BOTH directions)
        XCTAssertEqual(
            BookSorter.sort(sample, by: .publishedYear, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 2", "Alpha Band 1", "Beta Einzelband"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .publishedYear, direction: .ascending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 1", "Alpha Band 2", "Beta Einzelband"]
        )

        // 6. Publisher (empty sinks to bottom in BOTH directions)
        XCTAssertEqual(
            BookSorter.sort(sample, by: .publisher, direction: .ascending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 1", "Alpha Band 2", "Beta Einzelband"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .publisher, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 2", "Alpha Band 1", "Beta Einzelband"]
        )

        // 7. PageCount (nil sinks to bottom in BOTH directions)
        XCTAssertEqual(
            BookSorter.sort(sample, by: .pageCount, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 2", "Alpha Band 1", "Beta Einzelband"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .pageCount, direction: .ascending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 1", "Alpha Band 2", "Beta Einzelband"]
        )

        // 8. Favorites (descending = favorites first, ascending = favorites last)
        let favDesc = BookSorter.sort(sample, by: .favorites, direction: .descending, categoryLookup: catLookup)
        XCTAssertEqual(favDesc.map(\.title), ["Alpha Band 1", "Beta Einzelband", "Alpha Band 2"])
        let favAsc = BookSorter.sort(sample, by: .favorites, direction: .ascending, categoryLookup: catLookup)
        XCTAssertEqual(favAsc.map(\.title), ["Alpha Band 2", "Alpha Band 1", "Beta Einzelband"])

        // 9. Category, Quantity, Language
        XCTAssertEqual(
            BookSorter.sort(sample, by: .category, direction: .ascending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 2", "Alpha Band 1", "Beta Einzelband"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .quantity, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 1", "Beta Einzelband", "Alpha Band 2"]
        )
        XCTAssertEqual(
            BookSorter.sort(sample, by: .language, direction: .descending, categoryLookup: catLookup).map(\.title),
            ["Alpha Band 2", "Alpha Band 1", "Beta Einzelband"]
        )

        // 10. Legacy stored raw value migration
        XCTAssertEqual(BookSortOption.fromStored("Titel (A–Z)"), .title)
        XCTAssertEqual(BookSortOption.fromStored("Autor (A–Z)"), .author)
        XCTAssertEqual(BookSortOption.fromStored("Zuletzt gescannt"), .addedAt)
        XCTAssertEqual(BookSortOption.fromStored("Buchtyp"), .category)
        XCTAssertEqual(BookSortOption.fromStored("Erscheinungsjahr"), .publishedYear)
        XCTAssertEqual(BookSortOption.fromStored("Reihe & Band"), .seriesAndVolume)
    }

    func testSeriesSorterAllOptionsAndDirections() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let gA = SeriesGroup(
            key: "alpha",
            name: "Alpha",
            books: [
                Book(isbn: "1", title: "Alpha 1", authors: "Zara", bookType: .roman, seriesName: "Alpha", volumeNumber: 1, addedAt: now.addingTimeInterval(50)),
                Book(isbn: "2", title: "Alpha 3", authors: "Zara", bookType: .roman, seriesName: "Alpha", volumeNumber: 3, addedAt: now.addingTimeInterval(300))
            ],
            dominantCategoryID: BookType.roman.rawValue,
            dominantType: .roman,
            primaryAuthor: "Zara",
            expectedTotalVolumes: 4,
            isCompletedSeries: false,
            ownedVolumeNumbers: [1, 3],
            missingInRange: [2],
            missingAfterHighest: [4],
            slots: [],
            unnumberedBooks: [],
            specialVolumes: []
        )
        let gB = SeriesGroup(
            key: "beta",
            name: "Beta",
            books: [
                Book(isbn: "3", title: "Beta 1", authors: "Alex", bookType: .manga, seriesName: "Beta", volumeNumber: 1, addedAt: now.addingTimeInterval(100)),
                Book(isbn: "4", title: "Beta 2", authors: "Alex", bookType: .manga, seriesName: "Beta", volumeNumber: 2, addedAt: now.addingTimeInterval(150)),
                Book(isbn: "5", title: "Beta 3", authors: "Alex", bookType: .manga, seriesName: "Beta", volumeNumber: 3, addedAt: now.addingTimeInterval(200))
            ],
            dominantCategoryID: BookType.manga.rawValue,
            dominantType: .manga,
            primaryAuthor: "Alex",
            expectedTotalVolumes: 3,
            isCompletedSeries: true,
            ownedVolumeNumbers: [1, 2, 3],
            missingInRange: [],
            missingAfterHighest: [],
            slots: [],
            unnumberedBooks: [],
            specialVolumes: []
        )
        let gC = SeriesGroup(
            key: "gamma",
            name: "Gamma",
            books: [
                Book(isbn: "6", title: "Gamma 1", authors: "", bookType: .comic, seriesName: "Gamma", volumeNumber: 1, addedAt: now.addingTimeInterval(400))
            ],
            dominantCategoryID: BookType.comic.rawValue,
            dominantType: .comic,
            primaryAuthor: "",
            expectedTotalVolumes: 5,
            isCompletedSeries: false,
            ownedVolumeNumbers: [1],
            missingInRange: [],
            missingAfterHighest: [2, 3, 4, 5],
            slots: [],
            unnumberedBooks: [],
            specialVolumes: []
        )
        let groups = [gB, gC, gA]
        let catLookup = Dictionary(uniqueKeysWithValues: BookCategory.allBuiltIns.map { ($0.id, $0) })

        XCTAssertEqual(SeriesSorter.sort(groups, by: .name, direction: .ascending, categoryLookup: catLookup).map(\.name), ["Alpha", "Beta", "Gamma"])
        XCTAssertEqual(SeriesSorter.sort(groups, by: .name, direction: .descending, categoryLookup: catLookup).map(\.name), ["Gamma", "Beta", "Alpha"])
        XCTAssertEqual(SeriesSorter.sort(groups, by: .ownedCount, direction: .descending, categoryLookup: catLookup).map(\.name), ["Beta", "Alpha", "Gamma"])
        XCTAssertEqual(SeriesSorter.sort(groups, by: .missingCount, direction: .descending, categoryLookup: catLookup).map(\.name), ["Gamma", "Alpha", "Beta"])
        XCTAssertEqual(SeriesSorter.sort(groups, by: .completion, direction: .descending, categoryLookup: catLookup).map(\.name), ["Beta", "Alpha", "Gamma"])
        XCTAssertEqual(SeriesSorter.sort(groups, by: .recentlyAdded, direction: .descending, categoryLookup: catLookup).map(\.name), ["Gamma", "Alpha", "Beta"])
        // Author: empty primaryAuthor ("Gamma") always stays at bottom in both directions
        XCTAssertEqual(SeriesSorter.sort(groups, by: .author, direction: .ascending, categoryLookup: catLookup).map(\.name), ["Beta", "Alpha", "Gamma"])
        XCTAssertEqual(SeriesSorter.sort(groups, by: .author, direction: .descending, categoryLookup: catLookup).map(\.name), ["Alpha", "Beta", "Gamma"])
        XCTAssertEqual(SeriesSorter.sort(groups, by: .category, direction: .ascending, categoryLookup: catLookup).map(\.name), ["Gamma", "Beta", "Alpha"])
    }

    func testMissingVolumeEntriesHaveGloballyUniqueIDsAcrossSeries() {
        let books: [Book] = [
            // Chivalry of a failed knight: owned 1-2, total 11 -> trailing 3-11
            Book(isbn: "9780000000001", title: "Chivalry of a failed knight", bookType: .manga, seriesName: "Chivalry of a failed knight", volumeNumber: 1),
            Book(isbn: "9780000000002", title: "Chivalry of a failed knight", bookType: .manga, seriesName: "Chivalry of a failed knight", volumeNumber: 2),
            // Unverschämt verliebt: owned 2, total 7 -> gap 1, trailing 3-7
            Book(isbn: "9780000000003", title: "Unverschämt verliebt", bookType: .manga, seriesName: "Unverschämt verliebt", volumeNumber: 2),
            // Sasaki & Miyano: owned 1, total 10 -> trailing 2-10
            Book(isbn: "9780000000004", title: "Sasaki & Miyano", bookType: .manga, seriesName: "Sasaki & Miyano", volumeNumber: 1),
            // Short cake cake: owned 1,2,3,5,6,7,8,10, total 12 -> gaps 4,9; trailing 11,12
            Book(isbn: "9780000000005", title: "Short cake cake", bookType: .manga, seriesName: "Short cake cake", volumeNumber: 1),
            Book(isbn: "9780000000006", title: "Short cake cake", bookType: .manga, seriesName: "Short cake cake", volumeNumber: 2),
            Book(isbn: "9780000000007", title: "Short cake cake", bookType: .manga, seriesName: "Short cake cake", volumeNumber: 3),
            Book(isbn: "9780000000008", title: "Short cake cake", bookType: .manga, seriesName: "Short cake cake", volumeNumber: 5),
            Book(isbn: "9780000000009", title: "Short cake cake", bookType: .manga, seriesName: "Short cake cake", volumeNumber: 6),
            Book(isbn: "9780000000010", title: "Short cake cake", bookType: .manga, seriesName: "Short cake cake", volumeNumber: 7),
            Book(isbn: "9780000000011", title: "Short cake cake", bookType: .manga, seriesName: "Short cake cake", volumeNumber: 8),
            Book(isbn: "9780000000012", title: "Short cake cake", bookType: .manga, seriesName: "Short cake cake", volumeNumber: 10)
        ]

        let metaMap: [String: SeriesMeta] = [
            VolumeParser.seriesKey(for: "Chivalry of a failed knight"): SeriesMeta(seriesKey: VolumeParser.seriesKey(for: "Chivalry of a failed knight"), displayName: "Chivalry of a failed knight", expectedTotalVolumes: 11),
            VolumeParser.seriesKey(for: "Unverschämt verliebt"): SeriesMeta(seriesKey: VolumeParser.seriesKey(for: "Unverschämt verliebt"), displayName: "Unverschämt verliebt", expectedTotalVolumes: 7),
            VolumeParser.seriesKey(for: "Sasaki & Miyano"): SeriesMeta(seriesKey: VolumeParser.seriesKey(for: "Sasaki & Miyano"), displayName: "Sasaki & Miyano", expectedTotalVolumes: 10),
            VolumeParser.seriesKey(for: "Short cake cake"): SeriesMeta(seriesKey: VolumeParser.seriesKey(for: "Short cake cake"), displayName: "Short cake cake", expectedTotalVolumes: 12)
        ]

        let groups = SeriesAnalyzer.analyze(books: books, seriesMetaMap: metaMap)
        XCTAssertEqual(groups.count, 4)

        var allEntries: [MissingVolumeEntry] = []
        for group in groups {
            let gaps = group.missingGapEntries()
            let trailing = group.missingTrailingEntries()

            XCTAssertTrue(gaps.allSatisfy { $0.seriesKey == group.key && $0.seriesName == group.name && $0.isGapBetweenOwned })
            XCTAssertTrue(trailing.allSatisfy { $0.seriesKey == group.key && $0.seriesName == group.name && !$0.isGapBetweenOwned })
            XCTAssertEqual(gaps.map(\.volumeNumber), group.missingInRange)
            XCTAssertEqual(trailing.map(\.volumeNumber), group.missingAfterHighest)

            allEntries.append(contentsOf: gaps)
            allEntries.append(contentsOf: trailing)
        }

        // Total missing: 9 (Chivalry) + 6 (Unverschämt) + 9 (Sasaki) + 4 (Short cake cake) = 28
        XCTAssertEqual(allEntries.count, 28)
        // Every entry ID must be globally unique even though volume numbers 3-11 overlap across series
        XCTAssertEqual(Set(allEntries.map(\.id)).count, allEntries.count)

        let shortCake = try? XCTUnwrap(groups.first(where: { $0.name == "Short cake cake" }))
        XCTAssertEqual(shortCake?.missingGapEntries().map(\.volumeNumber), [4, 9])
        XCTAssertEqual(shortCake?.missingTrailingEntries().map(\.volumeNumber), [11, 12])
    }
}
