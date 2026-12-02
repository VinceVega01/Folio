import Foundation
import SQLite3
import AppKit

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class BookDatabase {
    public let appSupportDirectory: URL
    public let databaseURL: URL
    public let coversDirectory: URL

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.folio.database", qos: .userInitiated)

    public init(baseDirectory: URL? = nil) throws {
        let fm = FileManager.default
        if let custom = baseDirectory {
            self.appSupportDirectory = custom
        } else {
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.appSupportDirectory = appSupport.appendingPathComponent("Folio", isDirectory: true)
        }
        self.coversDirectory = appSupportDirectory.appendingPathComponent("covers", isDirectory: true)
        self.databaseURL = appSupportDirectory.appendingPathComponent("folio.sqlite")

        try fm.createDirectory(at: appSupportDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: coversDirectory, withIntermediateDirectories: true)

        try openAndMigrate()
    }

    deinit {
        if let db = db {
            sqlite3_close(db)
        }
    }

    private func openAndMigrate() throws {
        if sqlite3_open(databaseURL.path, &db) != SQLITE_OK {
            throw NSError(domain: "Folio.DB", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "SQLite konnte nicht geöffnet werden: \(lastErrorMessage())"
            ])
        }

        try exec("PRAGMA journal_mode = WAL;")
        try exec("PRAGMA foreign_keys = ON;")

        try exec("""
            CREATE TABLE IF NOT EXISTS books (
                id TEXT PRIMARY KEY,
                isbn TEXT NOT NULL,
                title TEXT NOT NULL,
                subtitle TEXT NOT NULL DEFAULT '',
                authors TEXT NOT NULL DEFAULT '',
                publisher TEXT NOT NULL DEFAULT '',
                published_year TEXT NOT NULL DEFAULT '',
                language TEXT NOT NULL DEFAULT '',
                page_count INTEGER,
                book_type TEXT NOT NULL DEFAULT 'sonstiges',
                series_name TEXT NOT NULL DEFAULT '',
                volume_number REAL,
                volume_end_number REAL,
                quantity INTEGER NOT NULL DEFAULT 1,
                cover_url TEXT NOT NULL DEFAULT '',
                cover_filename TEXT NOT NULL DEFAULT '',
                notes TEXT NOT NULL DEFAULT '',
                lookup_status TEXT NOT NULL DEFAULT 'resolved',
                source TEXT NOT NULL DEFAULT '',
                added_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_books_isbn ON books(isbn);
            CREATE INDEX IF NOT EXISTS idx_books_series ON books(series_name);
        """)

        try exec("""
            CREATE TABLE IF NOT EXISTS series_meta (
                series_key TEXT PRIMARY KEY,
                display_name TEXT NOT NULL,
                expected_total_volumes INTEGER,
                is_completed_series INTEGER NOT NULL DEFAULT 0,
                notes TEXT NOT NULL DEFAULT ''
            );
        """)
    }

    private func exec(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? lastErrorMessage()
            sqlite3_free(errMsg)
            throw NSError(domain: "Folio.DB", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func lastErrorMessage() -> String {
        guard let db = db, let cStr = sqlite3_errmsg(db) else { return "Unbekannter SQLite-Fehler" }
        return String(cString: cStr)
    }

    // MARK: - Books CRUD

    public func fetchAllBooks() -> [Book] {
        queue.sync {
            let sql = """
                SELECT id, isbn, title, subtitle, authors, publisher, published_year, language,
                       page_count, book_type, series_name, volume_number, volume_end_number,
                       quantity, cover_url, cover_filename, notes, lookup_status, source,
                       added_at, updated_at
                FROM books
                ORDER BY added_at DESC;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

            var results: [Book] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let book = readBook(from: stmt) {
                    results.append(book)
                }
            }
            return results
        }
    }

    public func upsertBook(_ book: Book) {
        queue.sync {
            let sql = """
                INSERT INTO books (
                    id, isbn, title, subtitle, authors, publisher, published_year, language,
                    page_count, book_type, series_name, volume_number, volume_end_number,
                    quantity, cover_url, cover_filename, notes, lookup_status, source,
                    added_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    isbn = excluded.isbn,
                    title = excluded.title,
                    subtitle = excluded.subtitle,
                    authors = excluded.authors,
                    publisher = excluded.publisher,
                    published_year = excluded.published_year,
                    language = excluded.language,
                    page_count = excluded.page_count,
                    book_type = excluded.book_type,
                    series_name = excluded.series_name,
                    volume_number = excluded.volume_number,
                    volume_end_number = excluded.volume_end_number,
                    quantity = excluded.quantity,
                    cover_url = excluded.cover_url,
                    cover_filename = excluded.cover_filename,
                    notes = excluded.notes,
                    lookup_status = excluded.lookup_status,
                    source = excluded.source,
                    updated_at = excluded.updated_at;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }

            bindText(stmt, 1, book.id.uuidString)
            bindText(stmt, 2, book.isbn)
            bindText(stmt, 3, book.title)
            bindText(stmt, 4, book.subtitle)
            bindText(stmt, 5, book.authors)
            bindText(stmt, 6, book.publisher)
            bindText(stmt, 7, book.publishedYear)
            bindText(stmt, 8, book.language)
            if let pages = book.pageCount {
                sqlite3_bind_int(stmt, 9, Int32(pages))
            } else {
                sqlite3_bind_null(stmt, 9)
            }
            bindText(stmt, 10, book.bookType.rawValue)
            bindText(stmt, 11, book.seriesName)
            if let v = book.volumeNumber {
                sqlite3_bind_double(stmt, 12, v)
            } else {
                sqlite3_bind_null(stmt, 12)
            }
            if let ve = book.volumeEndNumber {
                sqlite3_bind_double(stmt, 13, ve)
            } else {
                sqlite3_bind_null(stmt, 13)
            }
            sqlite3_bind_int(stmt, 14, Int32(max(1, book.quantity)))
            bindText(stmt, 15, book.coverURL)
            bindText(stmt, 16, book.coverFilename)
            bindText(stmt, 17, book.notes)
            bindText(stmt, 18, book.lookupStatus.rawValue)
            bindText(stmt, 19, book.source)
            sqlite3_bind_double(stmt, 20, book.addedAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 21, book.updatedAt.timeIntervalSince1970)

            sqlite3_step(stmt)
        }
    }

    public func deleteBook(id: UUID) {
        queue.sync {
            let sql = "DELETE FROM books WHERE id = ?;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Series Meta CRUD

    public func fetchAllSeriesMeta() -> [String: SeriesMeta] {
        queue.sync {
            let sql = "SELECT series_key, display_name, expected_total_volumes, is_completed_series, notes FROM series_meta;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }

            var map: [String: SeriesMeta] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let key = colText(stmt, 0)
                let display = colText(stmt, 1)
                let expected: Int? = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 2))
                let completed = sqlite3_column_int(stmt, 3) != 0
                let notes = colText(stmt, 4)
                map[key] = SeriesMeta(
                    seriesKey: key,
                    displayName: display,
                    expectedTotalVolumes: expected,
                    isCompletedSeries: completed,
                    notes: notes
                )
            }
            return map
        }
    }

    public func upsertSeriesMeta(_ meta: SeriesMeta) {
        queue.sync {
            let sql = """
                INSERT INTO series_meta (series_key, display_name, expected_total_volumes, is_completed_series, notes)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(series_key) DO UPDATE SET
                    display_name = excluded.display_name,
                    expected_total_volumes = excluded.expected_total_volumes,
                    is_completed_series = excluded.is_completed_series,
                    notes = excluded.notes;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            bindText(stmt, 1, meta.seriesKey)
            bindText(stmt, 2, meta.displayName)
            if let exp = meta.expectedTotalVolumes, exp > 0 {
                sqlite3_bind_int(stmt, 3, Int32(exp))
            } else {
                sqlite3_bind_null(stmt, 3)
            }
            sqlite3_bind_int(stmt, 4, meta.isCompletedSeries ? 1 : 0)
            bindText(stmt, 5, meta.notes)
            sqlite3_step(stmt)
        }
    }

    public func deleteSeriesMeta(key: String) {
        queue.sync {
            let sql = "DELETE FROM series_meta WHERE series_key = ?;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            bindText(stmt, 1, key)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Cover Cache (space-efficient JPEG downscaling, max ~35 KB per cover)

    public func coverFileURL(filename: String) -> URL? {
        guard !filename.isEmpty else { return nil }
        let url = coversDirectory.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func saveCoverData(_ data: Data, forISBN isbn: String) -> String? {
        guard let image = NSImage(data: data),
              image.size.width >= 30,
              image.size.height >= 40 else {
            return nil
        }

        // Resize to max 420px wide to keep disk usage tiny (~25-45 KB per cover)
        let maxWidth: CGFloat = 420
        let targetSize: NSSize
        if image.size.width > maxWidth {
            let scale = maxWidth / image.size.width
            targetSize = NSSize(width: maxWidth, height: (image.size.height * scale).rounded())
        } else {
            targetSize = image.size
        }

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(targetSize.width),
            pixelsHigh: Int(targetSize.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        guard let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.78]) else {
            return nil
        }

        let safeName = isbn.filter { $0.isNumber || $0 == "X" }
        let filename = "\(safeName.isEmpty ? UUID().uuidString : safeName).jpg"
        let targetURL = coversDirectory.appendingPathComponent(filename)
        do {
            try jpegData.write(to: targetURL, options: .atomic)
            return filename
        } catch {
            return nil
        }
    }

    public func storageFootprintString() -> String {
        let fm = FileManager.default
        var totalBytes: Int64 = 0
        if let enumerator = fm.enumerator(at: appSupportDirectory, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let fileURL as URL in enumerator {
                if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    totalBytes += Int64(size)
                }
            }
        }
        return ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    // MARK: - Helpers

    private func readBook(from stmt: OpaquePointer?) -> Book? {
        let idStr = colText(stmt, 0)
        guard let uuid = UUID(uuidString: idStr) else { return nil }
        let pageCount: Int? = sqlite3_column_type(stmt, 8) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 8))
        let volNum: Double? = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 11)
        let volEnd: Double? = sqlite3_column_type(stmt, 12) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 12)

        return Book(
            id: uuid,
            isbn: colText(stmt, 1),
            title: colText(stmt, 2),
            subtitle: colText(stmt, 3),
            authors: colText(stmt, 4),
            publisher: colText(stmt, 5),
            publishedYear: colText(stmt, 6),
            language: colText(stmt, 7),
            pageCount: pageCount,
            bookType: BookType(rawValue: colText(stmt, 9)) ?? .sonstiges,
            seriesName: colText(stmt, 10),
            volumeNumber: volNum,
            volumeEndNumber: volEnd,
            quantity: max(1, Int(sqlite3_column_int(stmt, 13))),
            coverURL: colText(stmt, 14),
            coverFilename: colText(stmt, 15),
            notes: colText(stmt, 16),
            lookupStatus: LookupStatus(rawValue: colText(stmt, 17)) ?? .resolved,
            source: colText(stmt, 18),
            addedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 19)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 20))
        )
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
    }

    private func colText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }
}
