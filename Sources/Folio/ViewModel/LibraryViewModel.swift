import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

public enum SidebarSection: Hashable {
    case allBooks
    case series
    case missing
    case statistics
    case needsReview
    case bookType(BookType)
    case help
}

public struct ScanBanner: Identifiable, Equatable {
    public enum Kind {
        case loading
        case success
        case duplicate
        case needsReview
        case error
    }

    public let id = UUID()
    public let kind: Kind
    public let title: String
    public let subtitle: String
    public let bookID: UUID?
}

public struct BatchProgress {
    public var isRunning: Bool = false
    public var total: Int = 0
    public var completed: Int = 0
    public var added: Int = 0
    public var duplicates: Int = 0
    public var needsReview: Int = 0
    public var logLines: [String] = []
}

@MainActor
public final class LibraryViewModel: ObservableObject {
    public let database: BookDatabase
    private let lookupService = ISBNLookupService()
    private let onlineSearchService = OnlineBookSearchService()
    private let seriesTotalService = SeriesTotalLookupService()

    private enum PrefKey {
        static let sortOption = "folio.pref.sortOption"
        static let displayMode = "folio.pref.displayMode"
        static let isScannerArmed = "folio.pref.isScannerArmed"
        static let soundEnabled = "folio.pref.soundEnabled"
        static let incrementOnDuplicate = "folio.pref.incrementOnDuplicate"
        static let exportIncludeCovers = "folio.pref.exportIncludeCovers"
        static let onlineSearchLanguage = "folio.pref.onlineSearchLanguage"
        static let bookTypeSortMode = "folio.pref.bookTypeSortMode"
        static let customBookTypeOrder = "folio.pref.customBookTypeOrder"
    }

    @Published public var books: [Book] = []
    @Published public var seriesMeta: [String: SeriesMeta] = [:]
    @Published public var detectingSeriesKeys: Set<String> = []
    @Published public var selectedSection: SidebarSection = .allBooks
    @Published public var searchText: String = ""
    @Published public var sortOption: BookSortOption {
        didSet { UserDefaults.standard.set(sortOption.rawValue, forKey: PrefKey.sortOption) }
    }
    @Published public var displayMode: ViewDisplayMode {
        didSet { UserDefaults.standard.set(displayMode.rawValue, forKey: PrefKey.displayMode) }
    }
    @Published public var bookTypeSortMode: BookTypeSortMode {
        didSet { UserDefaults.standard.set(bookTypeSortMode.rawValue, forKey: PrefKey.bookTypeSortMode) }
    }
    @Published public var customBookTypeOrder: [BookType] {
        didSet {
            UserDefaults.standard.set(customBookTypeOrder.map(\.rawValue), forKey: PrefKey.customBookTypeOrder)
        }
    }

    @Published public var isScannerArmed: Bool {
        didSet { UserDefaults.standard.set(isScannerArmed, forKey: PrefKey.isScannerArmed) }
    }
    @Published public var soundEnabled: Bool {
        didSet { UserDefaults.standard.set(soundEnabled, forKey: PrefKey.soundEnabled) }
    }
    @Published public var soundSettings: SoundFeedbackSettings {
        didSet { SoundFeedback.saveSettings(soundSettings) }
    }
    @Published public var autoBackupSettings: AutoBackupSettings {
        didSet { AutoBackupService.saveSettings(autoBackupSettings) }
    }
    @Published public var isRunningAutoBackup: Bool = false
    @Published public var incrementOnDuplicate: Bool {
        didSet { UserDefaults.standard.set(incrementOnDuplicate, forKey: PrefKey.incrementOnDuplicate) }
    }
    @Published public var scanInputText: String = ""
    @Published public var activeLookupsCount: Int = 0
    @Published public var lastBanner: ScanBanner?

    @Published public var editingBook: Book?
    @Published public var isShowingBatchImport: Bool = false
    @Published public var isShowingAddManual: Bool = false
    @Published public var isShowingOnlineSearch: Bool = false
    @Published public var onlineSearchQuery: String = ""
    @Published public var onlineSearchLanguage: OnlineSearchLanguageFilter {
        didSet { UserDefaults.standard.set(onlineSearchLanguage.rawValue, forKey: PrefKey.onlineSearchLanguage) }
    }
    @Published public var onlineSearchResults: [OnlineBookSearchResult] = []
    @Published public var isSearchingOnline: Bool = false
    @Published public var addingOnlineResultIDs: Set<String> = []
    @Published public var exportDialogFormat: InventoryExportFormat?
    @Published public var exportIncludeCovers: Bool {
        didSet { UserDefaults.standard.set(exportIncludeCovers, forKey: PrefKey.exportIncludeCovers) }
    }
    @Published public var batchProgress = BatchProgress()

    @Published public var availableUpdate: AppReleaseInfo?
    @Published public var isCheckingForUpdates: Bool = false
    @Published public var isInstallingUpdate: Bool = false
    @Published public var updateInstallProgress: Double?
    @Published public var updateStatusMessage: String = ""
    @Published public var updateInstallError: String?
    @Published public var lastUpdateCheckNote: String?

    private var bannerDismissTask: Task<Void, Never>?
    private var onlineSearchTask: Task<Void, Never>?
    private var autoBackupDebounceTask: Task<Void, Never>?
    private var hasPendingAutoBackupChange: Bool = false
    private var terminationObserver: NSObjectProtocol?
    private var didRunStartupUpdateCheck: Bool = false

    public init() {
        let defaults = UserDefaults.standard
        if let rawSort = defaults.string(forKey: PrefKey.sortOption),
           let savedSort = BookSortOption(rawValue: rawSort) {
            self.sortOption = savedSort
        } else {
            self.sortOption = .seriesAndVolume
        }
        if let rawMode = defaults.string(forKey: PrefKey.displayMode),
           let savedMode = ViewDisplayMode(rawValue: rawMode) {
            self.displayMode = savedMode
        } else {
            self.displayMode = .grid
        }
        if let rawTypeSort = defaults.string(forKey: PrefKey.bookTypeSortMode),
           let savedTypeSort = BookTypeSortMode(rawValue: rawTypeSort) {
            self.bookTypeSortMode = savedTypeSort
        } else {
            self.bookTypeSortMode = .defaultOrder
        }
        let savedOrderRaw = defaults.stringArray(forKey: PrefKey.customBookTypeOrder) ?? []
        self.customBookTypeOrder = Self.normalizedBookTypeOrder(from: savedOrderRaw)
        self.isScannerArmed = defaults.object(forKey: PrefKey.isScannerArmed) as? Bool ?? true
        self.soundEnabled = defaults.object(forKey: PrefKey.soundEnabled) as? Bool ?? true
        self.soundSettings = SoundFeedback.loadSettings()
        self.autoBackupSettings = AutoBackupService.loadSettings()
        self.incrementOnDuplicate = defaults.object(forKey: PrefKey.incrementOnDuplicate) as? Bool ?? false
        self.exportIncludeCovers = defaults.object(forKey: PrefKey.exportIncludeCovers) as? Bool ?? false
        if let rawLang = defaults.string(forKey: PrefKey.onlineSearchLanguage),
           let savedLang = OnlineSearchLanguageFilter(rawValue: rawLang) {
            self.onlineSearchLanguage = savedLang
        } else {
            self.onlineSearchLanguage = .german
        }

        do {
            self.database = try BookDatabase()
        } catch {
            fatalError("Folio-Datenbank konnte nicht initialisiert werden: \(error.localizedDescription)")
        }
        reloadFromDisk()
        autoDetectAllMissingSeriesTotals()
        scheduleStartupUpdateCheck()
        installTerminationBackupObserver()
        scheduleAutoBackupIfNeeded(reason: .appLaunch)
    }

    public func reloadFromDisk() {
        self.books = database.fetchAllBooks()
        self.seriesMeta = database.fetchAllSeriesMeta()
    }

    // MARK: - Computed Collections

    public var seriesGroups: [SeriesGroup] {
        SeriesAnalyzer.analyze(books: books, seriesMetaMap: seriesMeta)
    }

    public var missingEntries: [MissingVolumeEntry] {
        SeriesAnalyzer.missingEntries(from: seriesGroups)
    }

    public var reviewBooks: [Book] {
        books.filter { $0.lookupStatus == .needsReview || $0.lookupStatus == .pending }
    }

    public var totalPhysicalCopies: Int {
        books.reduce(0) { $0 + max(1, $1.quantity) }
    }

    public var availableLocalCoverCount: Int {
        books.reduce(0) { partial, book in
            partial + (database.coverFileURL(filename: book.coverFilename) != nil ? 1 : 0)
        }
    }

    public func count(for type: BookType) -> Int {
        books.filter { $0.bookType == type }.count
    }

    public var orderedBookTypes: [BookType] {
        Self.orderedBookTypes(
            mode: bookTypeSortMode,
            customOrder: customBookTypeOrder,
            counts: Dictionary(uniqueKeysWithValues: BookType.allCases.map { ($0, count(for: $0)) })
        )
    }

    public func moveBookTypes(fromOffsets source: IndexSet, toOffset destination: Int) {
        var current = orderedBookTypes
        current.move(fromOffsets: source, toOffset: destination)
        customBookTypeOrder = current
        bookTypeSortMode = .manual
    }

    public func moveBookType(_ type: BookType, direction: Int) {
        var current = orderedBookTypes
        guard let idx = current.firstIndex(of: type) else { return }
        let target = idx + direction
        guard target >= 0 && target < current.count else { return }
        current.swapAt(idx, target)
        customBookTypeOrder = current
        bookTypeSortMode = .manual
    }

    public func resetBookTypeOrder() {
        customBookTypeOrder = BookType.allCases
        bookTypeSortMode = .defaultOrder
    }

    nonisolated public static func normalizedBookTypeOrder(from rawValues: [String]) -> [BookType] {
        var result: [BookType] = []
        for raw in rawValues {
            if let type = BookType(rawValue: raw), !result.contains(type) {
                result.append(type)
            }
        }
        for fallback in BookType.allCases where !result.contains(fallback) {
            result.append(fallback)
        }
        return result
    }

    nonisolated public static func orderedBookTypes(
        mode: BookTypeSortMode,
        customOrder: [BookType],
        counts: [BookType: Int]
    ) -> [BookType] {
        switch mode {
        case .defaultOrder:
            return BookType.allCases
        case .manual:
            var seen = Set<BookType>()
            var out = customOrder.filter { seen.insert($0).inserted }
            for fallback in BookType.allCases where !seen.contains(fallback) {
                out.append(fallback)
            }
            return out
        case .countDesc:
            return BookType.allCases.sorted { a, b in
                let ca = counts[a] ?? 0
                let cb = counts[b] ?? 0
                if ca != cb { return ca > cb }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
        case .nameAsc:
            return BookType.allCases.sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
        }
    }

    public func filteredBooks(for section: SidebarSection) -> [Book] {
        var result: [Book]
        switch section {
        case .allBooks:
            result = books
        case .needsReview:
            result = reviewBooks
        case .bookType(let type):
            result = books.filter { $0.bookType == type }
        case .series, .missing, .statistics, .help:
            result = books
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            let lower = query.lowercased()
            result = result.filter { book in
                book.title.lowercased().contains(lower)
                || book.subtitle.lowercased().contains(lower)
                || book.authors.lowercased().contains(lower)
                || book.seriesName.lowercased().contains(lower)
                || book.publisher.lowercased().contains(lower)
                || book.isbn.contains(lower.filter { $0.isNumber || $0 == "x" })
                || book.bookType.displayName.lowercased().contains(lower)
            }
        }

        return sortBooks(result, by: sortOption)
    }

    public var filteredSeriesGroups: [SeriesGroup] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return seriesGroups }
        return seriesGroups.filter { group in
            group.name.lowercased().contains(query)
            || group.primaryAuthor.lowercased().contains(query)
            || group.dominantType.displayName.lowercased().contains(query)
            || group.books.contains(where: { $0.title.lowercased().contains(query) })
        }
    }

    private func sortBooks(_ list: [Book], by option: BookSortOption) -> [Book] {
        switch option {
        case .seriesAndVolume:
            return list.sorted { a, b in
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
        case .titleAsc:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .authorAsc:
            return list.sorted {
                let lhs = $0.authors.isEmpty ? "ZZZ" : $0.authors
                let rhs = $1.authors.isEmpty ? "ZZZ" : $1.authors
                let cmp = lhs.localizedCaseInsensitiveCompare(rhs)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .addedDesc:
            return list.sorted { $0.addedAt > $1.addedAt }
        case .typeAsc:
            return list.sorted {
                let cmp = $0.bookType.displayName.localizedCaseInsensitiveCompare($1.bookType.displayName)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .yearDesc:
            return list.sorted {
                let lhs = Int($0.publishedYear) ?? 0
                let rhs = Int($1.publishedYear) ?? 0
                if lhs != rhs { return lhs > rhs }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
    }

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
            current.bookType = meta.bookType
            current.seriesName = meta.seriesName
            current.volumeNumber = meta.volumeNumber
            current.volumeEndNumber = meta.volumeEndNumber
            current.coverURL = meta.coverURL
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
                var parts: [String] = [current.bookType.shortName]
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
            seriesName: result.seriesName,
            volumeNumber: result.volumeNumber,
            volumeEndNumber: result.volumeEndNumber,
            quantity: 1,
            coverURL: result.coverURL,
            lookupStatus: .resolved,
            source: result.source
        )
        saveBook(book)
        SoundFeedback.playSuccess(enabled: soundEnabled)
        showBanner(ScanBanner(
            kind: .success,
            title: "Hinzugefügt: \(book.title)",
            subtitle: "\(book.bookType.shortName) · Quelle: \(result.source)",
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
                    if current.bookType == .sonstiges && m.bookType != .sonstiges {
                        current.bookType = m.bookType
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
                    newBook.bookType = meta.bookType
                    newBook.seriesName = meta.seriesName
                    newBook.volumeNumber = meta.volumeNumber
                    newBook.volumeEndNumber = meta.volumeEndNumber
                    newBook.coverURL = meta.coverURL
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

    // MARK: - CRUD & Series Operations

    public func saveBook(_ book: Book) {
        var updated = book
        updated.updatedAt = Date()
        database.upsertBook(updated)
        if let idx = books.firstIndex(where: { $0.id == updated.id }) {
            books[idx] = updated
        } else {
            books.insert(updated, at: 0)
        }
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
    }

    nonisolated public static let bookDragPrefix = "folio-book:"

    nonisolated public static func dragPayload(forBookID id: UUID) -> String {
        "\(bookDragPrefix)\(id.uuidString)"
    }

    nonisolated public static func bookID(fromDragPayload payload: String) -> UUID? {
        guard payload.hasPrefix(bookDragPrefix) else { return nil }
        return UUID(uuidString: String(payload.dropFirst(bookDragPrefix.count)))
    }

    @discardableResult
    public func moveBook(id: UUID, toType newType: BookType) -> Bool {
        guard var book = books.first(where: { $0.id == id }) else { return false }
        if book.bookType == newType {
            return true
        }
        book.bookType = newType
        saveBook(book)
        showBanner(ScanBanner(
            kind: .success,
            title: "Verschoben nach „\(newType.displayName)“",
            subtitle: book.title,
            bookID: book.id
        ))
        return true
    }

    @discardableResult
    public func handleDroppedBookPayloads(_ payloads: [String], into targetType: BookType) -> Bool {
        let ids = payloads.compactMap { Self.bookID(fromDragPayload: $0) }
        guard !ids.isEmpty else { return false }
        var movedCount = 0
        var lastMovedTitle = ""
        for id in ids {
            if var book = books.first(where: { $0.id == id }) {
                if book.bookType != targetType {
                    book.bookType = targetType
                    saveBook(book)
                    movedCount += 1
                    lastMovedTitle = book.title
                }
            }
        }
        if movedCount == 1 {
            showBanner(ScanBanner(
                kind: .success,
                title: "Verschoben nach „\(targetType.displayName)“",
                subtitle: lastMovedTitle,
                bookID: ids.first
            ))
        } else if movedCount > 1 {
            showBanner(ScanBanner(
                kind: .success,
                title: "\(movedCount) Bücher nach „\(targetType.displayName)“ verschoben",
                subtitle: "Kategorie wurde aktualisiert.",
                bookID: nil
            ))
        }
        return true
    }

    public func deleteBook(_ book: Book) {
        database.deleteBook(id: book.id)
        books.removeAll { $0.id == book.id }
        if editingBook?.id == book.id {
            editingBook = nil
        }
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
    }

    public func updateSeriesMeta(key: String, displayName: String, expectedTotal: Int?, isCompleted: Bool) {
        let meta = SeriesMeta(
            seriesKey: key,
            displayName: displayName,
            expectedTotalVolumes: expectedTotal,
            isCompletedSeries: isCompleted,
            notes: seriesMeta[key]?.notes ?? ""
        )
        database.upsertSeriesMeta(meta)
        seriesMeta[key] = meta
        scheduleAutoBackupIfNeeded(reason: .dataChanged)
    }

    /// Automatically detects total published volumes for a series in the background if not yet known.
    public func scheduleAutoSeriesTotalIfNeeded(seriesName: String, author: String, bookType: BookType) {
        let key = VolumeParser.seriesKey(for: seriesName)
        guard !key.isEmpty else { return }
        // Don't overwrite already known total or start duplicate concurrent lookups
        if seriesMeta[key]?.expectedTotalVolumes != nil || detectingSeriesKeys.contains(key) {
            return
        }
        detectingSeriesKeys.insert(key)
        Task {
            let result = await seriesTotalService.lookupTotalVolumes(
                seriesName: seriesName,
                author: author,
                bookType: bookType
            )
            await MainActor.run {
                self.detectingSeriesKeys.remove(key)
                if let res = result {
                    let current = self.seriesMeta[key]
                    // Only apply if user hasn't set a value manually in the meantime
                    if current?.expectedTotalVolumes == nil {
                        self.updateSeriesMeta(
                            key: key,
                            displayName: current?.displayName ?? seriesName,
                            expectedTotal: res.totalVolumes,
                            isCompleted: res.isCompleted
                        )
                    }
                }
            }
        }
    }

    /// Explicitly fetches total volumes for a specific series (used by the Auto-Detect button).
    public func detectSeriesTotal(for group: SeriesGroup) async -> SeriesTotalLookupResult? {
        let key = group.key
        detectingSeriesKeys.insert(key)
        let result = await seriesTotalService.lookupTotalVolumes(
            seriesName: group.name,
            author: group.primaryAuthor,
            bookType: group.dominantType
        )
        detectingSeriesKeys.remove(key)
        if let res = result {
            updateSeriesMeta(
                key: key,
                displayName: group.name,
                expectedTotal: res.totalVolumes,
                isCompleted: res.isCompleted
            )
        }
        return result
    }

    /// Auto-detects total volumes for all series in the library that don't have one yet.
    public func autoDetectAllMissingSeriesTotals() {
        let targets = seriesGroups.filter { $0.expectedTotalVolumes == nil }
        for group in targets {
            scheduleAutoSeriesTotalIfNeeded(
                seriesName: group.name,
                author: group.primaryAuthor,
                bookType: group.dominantType
            )
        }
    }

    public func renameOrMergeSeries(fromKey: String, toNewName: String) {
        let cleanTarget = VolumeParser.cleanSeriesName(toNewName)
        guard !cleanTarget.isEmpty else { return }
        let targetKey = VolumeParser.seriesKey(for: cleanTarget)

        for i in books.indices {
            if VolumeParser.seriesKey(for: books[i].trimmedSeriesName) == fromKey {
                books[i].seriesName = cleanTarget
                books[i].updatedAt = Date()
                database.upsertBook(books[i])
            }
        }

        if fromKey != targetKey {
            if let oldMeta = seriesMeta[fromKey] {
                if seriesMeta[targetKey] == nil {
                    let migrated = SeriesMeta(
                        seriesKey: targetKey,
                        displayName: cleanTarget,
                        expectedTotalVolumes: oldMeta.expectedTotalVolumes,
                        isCompletedSeries: oldMeta.isCompletedSeries,
                        notes: oldMeta.notes
                    )
                    database.upsertSeriesMeta(migrated)
                    seriesMeta[targetKey] = migrated
                }
                database.deleteSeriesMeta(key: fromKey)
                seriesMeta.removeValue(forKey: fromKey)
            }
        } else if var existing = seriesMeta[targetKey] {
            existing.displayName = cleanTarget
            database.upsertSeriesMeta(existing)
            seriesMeta[targetKey] = existing
        }
    }

    public func createMissingVolumePlaceholder(entry: MissingVolumeEntry) {
        let book = Book(
            isbn: "",
            title: "\(entry.seriesName) – Band \(entry.volumeNumber)",
            authors: entry.author,
            bookType: entry.bookType,
            seriesName: entry.seriesName,
            volumeNumber: Double(entry.volumeNumber),
            lookupStatus: .manual,
            source: "Manuell"
        )
        saveBook(book)
        editingBook = book
    }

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
                let coverCount = try ExportService.exportCSV(
                    books: books,
                    to: url,
                    includeCovers: includeCovers,
                    coverFileURLProvider: includeCovers ? { db.coverFileURL(filename: $0.coverFilename) } : nil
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
                    coverProvider: coverProvider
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
                let data = try ExportService.makeJSONBackup(books: books, seriesMeta: Array(seriesMeta.values))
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

    // MARK: - Sound Feedback Customization

    public func setSoundPreset(_ preset: SoundPreset, for event: SoundFeedbackEvent) {
        var cfg = soundSettings.config(for: event)
        if preset == .customFile && SoundFeedback.customSoundURL(storedFilename: cfg.customStoredFilename) == nil {
            pickCustomSoundFile(for: event)
            return
        }
        cfg.preset = preset
        soundSettings.configs[event] = cfg
        if soundEnabled && preset != .silent {
            SoundFeedback.play(config: cfg)
        }
    }

    public func pickCustomSoundFile(for event: SoundFeedbackEvent) {
        let panel = NSOpenPanel()
        panel.title = "Eigene Audiodatei für „\(event.displayName)“ wählen"
        panel.allowedContentTypes = [.mp3, .wav, .mpeg4Audio, .aiff, .audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let imported = try SoundFeedback.importCustomSound(from: url, for: event)
            let cfg = EventSoundConfig(
                preset: .customFile,
                customStoredFilename: imported.storedFilename,
                customDisplayName: imported.displayName
            )
            soundSettings.configs[event] = cfg
            SoundFeedback.play(config: cfg)
            showBanner(ScanBanner(
                kind: .success,
                title: "Eigener Sound gespeichert",
                subtitle: "\(event.displayName): \(imported.displayName)",
                bookID: nil
            ))
        } catch {
            showBanner(ScanBanner(
                kind: .error,
                title: "Audiodatei konnte nicht importiert werden",
                subtitle: error.localizedDescription,
                bookID: nil
            ))
        }
    }

    public func clearCustomSound(for event: SoundFeedbackEvent) {
        let cfg = EventSoundConfig(preset: event.defaultScannerPreset)
        soundSettings.configs[event] = cfg
    }

    public func applySoundProfile(_ profile: SoundFeedbackSettings, label: String) {
        soundSettings = profile
        if soundEnabled {
            SoundFeedback.play(.success, enabled: true, settings: profile)
        }
        showBanner(ScanBanner(
            kind: .success,
            title: "Sound-Profil übernommen",
            subtitle: label,
            bookID: nil
        ))
    }

    public func previewSound(for event: SoundFeedbackEvent) {
        SoundFeedback.play(config: soundSettings.config(for: event))
    }

    // MARK: - Automatic Backup

    public func chooseAutoBackupFolder() {
        let panel = NSOpenPanel()
        panel.title = "Ordner für automatische Folio-Backups wählen"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let existing = autoBackupSettings.folderURL,
           FileManager.default.fileExists(atPath: existing.path) {
            panel.directoryURL = existing
        }
        if panel.runModal() == .OK, let url = panel.url {
            autoBackupSettings.folderPath = url.path
            if !autoBackupSettings.isEnabled {
                autoBackupSettings.isEnabled = true
            }
            showBanner(ScanBanner(
                kind: .success,
                title: "Backup-Ordner festgelegt",
                subtitle: url.path,
                bookID: nil
            ))
        }
    }

    public func revealAutoBackupFolder() {
        guard let url = autoBackupSettings.folderURL else { return }
        NSWorkspace.shared.open(url)
    }

    public func runAutoBackupNow(userInitiated: Bool) {
        guard !isRunningAutoBackup else { return }
        guard autoBackupSettings.hasValidFolder else {
            if userInitiated {
                showBanner(ScanBanner(
                    kind: .error,
                    title: "Kein Backup-Ordner gewählt",
                    subtitle: "Wähle zuerst einen Zielordner unter Einstellungen → Automatisches Backup.",
                    bookID: nil
                ))
            }
            return
        }

        isRunningAutoBackup = true
        hasPendingAutoBackupChange = false
        let snapshotBooks = books
        let snapshotMeta = Array(seriesMeta.values)
        let snapshotGroups = seriesGroups
        let coversDir = database.coversDirectory
        let currentSettings = autoBackupSettings

        Task.detached(priority: .utility) {
            do {
                let result = try AutoBackupService.performBackup(
                    books: snapshotBooks,
                    seriesMeta: snapshotMeta,
                    seriesGroups: snapshotGroups,
                    coversDirectory: coversDir,
                    settings: currentSettings
                )
                await MainActor.run {
                    self.isRunningAutoBackup = false
                    var updated = self.autoBackupSettings
                    updated.lastBackupDate = result.timestamp
                    let coverSuffix = result.syncedCoverCount > 0 ? " · +\(result.syncedCoverCount) Cover" : ""
                    updated.lastBackupSummary = "\(result.bookCount) Bücher (\(result.writtenFiles.count) \(result.writtenFiles.count == 1 ? "Datei" : "Dateien")\(coverSuffix))"
                    self.autoBackupSettings = updated
                    if userInitiated {
                        self.showBanner(ScanBanner(
                            kind: .success,
                            title: "Automatisches Backup gespeichert",
                            subtitle: updated.lastBackupSummary,
                            bookID: nil
                        ))
                    }
                }
            } catch {
                await MainActor.run {
                    self.isRunningAutoBackup = false
                    var updated = self.autoBackupSettings
                    updated.lastBackupSummary = "Fehler: \(error.localizedDescription)"
                    self.autoBackupSettings = updated
                    if userInitiated {
                        self.showBanner(ScanBanner(
                            kind: .error,
                            title: "Backup fehlgeschlagen",
                            subtitle: error.localizedDescription,
                            bookID: nil
                        ))
                    }
                }
            }
        }
    }

    public func scheduleAutoBackupIfNeeded(reason: AutoBackupTriggerReason) {
        guard AutoBackupService.shouldRunBackup(settings: autoBackupSettings, reason: reason) else {
            return
        }
        if reason == .dataChanged {
            hasPendingAutoBackupChange = true
            autoBackupDebounceTask?.cancel()
            autoBackupDebounceTask = Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                self.runAutoBackupNow(userInitiated: false)
            }
        } else {
            runAutoBackupNow(userInitiated: false)
        }
    }

    private func installTerminationBackupObserver() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let shouldFlush = self.hasPendingAutoBackupChange
                    || AutoBackupService.shouldRunBackup(settings: self.autoBackupSettings, reason: .appWillTerminate)
                guard shouldFlush, self.autoBackupSettings.isEnabled, self.autoBackupSettings.hasValidFolder else { return }
                self.autoBackupDebounceTask?.cancel()
                if let result = try? AutoBackupService.performBackup(
                    books: self.books,
                    seriesMeta: Array(self.seriesMeta.values),
                    seriesGroups: self.seriesGroups,
                    coversDirectory: self.database.coversDirectory,
                    settings: self.autoBackupSettings
                ) {
                    var updated = self.autoBackupSettings
                    updated.lastBackupDate = result.timestamp
                    updated.lastBackupSummary = "\(result.bookCount) Bücher (beim Beenden gesichert)"
                    self.autoBackupSettings = updated
                }
            }
        }
    }

    // MARK: - GitHub Updates

    public func scheduleStartupUpdateCheck() {
        guard !didRunStartupUpdateCheck else { return }
        didRunStartupUpdateCheck = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.checkForUpdates(userInitiated: false)
        }
    }

    public func checkForUpdates(userInitiated: Bool) {
        guard !isCheckingForUpdates && !isInstallingUpdate else { return }
        isCheckingForUpdates = true
        updateInstallError = nil

        if userInitiated {
            showBanner(ScanBanner(
                kind: .loading,
                title: "Suche nach Updates …",
                subtitle: "Prüfe GitHub-Releases für Folio (aktuell v\(AppUpdateService.currentVersion))",
                bookID: nil
            ), autoDismissSeconds: 15)
        }

        Task {
            let outcome = await AppUpdateService.checkLatestRelease()
            await MainActor.run {
                self.isCheckingForUpdates = false
                switch outcome {
                case .updateAvailable(let release):
                    self.lastUpdateCheckNote = "Neue Version v\(release.version) verfügbar"
                    self.availableUpdate = release
                    if userInitiated {
                        self.dismissBanner()
                    }
                case .upToDate(let current, _):
                    self.lastUpdateCheckNote = "Aktuell (v\(current))"
                    if userInitiated {
                        self.showBanner(ScanBanner(
                            kind: .success,
                            title: "Folio ist auf dem neuesten Stand",
                            subtitle: "Installierte Version: v\(current)",
                            bookID: nil
                        ))
                    }
                case .failed(let message):
                    if userInitiated {
                        self.lastUpdateCheckNote = "Prüfung fehlgeschlagen"
                        self.showBanner(ScanBanner(
                            kind: .error,
                            title: "Update-Prüfung fehlgeschlagen",
                            subtitle: message,
                            bookID: nil
                        ))
                    }
                }
            }
        }
    }

    public func installAvailableUpdate(_ release: AppReleaseInfo) {
        guard !isInstallingUpdate else { return }
        isInstallingUpdate = true
        updateInstallError = nil
        updateInstallProgress = 0.0
        updateStatusMessage = "Bereite Download von \(release.tagName) vor …"

        Task {
            do {
                try await AppUpdateService.downloadAndInstall(release: release) { status, progress in
                    Task { @MainActor in
                        self.updateStatusMessage = status
                        self.updateInstallProgress = progress
                    }
                }
            } catch {
                await MainActor.run {
                    self.isInstallingUpdate = false
                    self.updateInstallProgress = nil
                    self.updateStatusMessage = ""
                    self.updateInstallError = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Banner helper

    public func showBanner(_ banner: ScanBanner, autoDismissSeconds: Double = 6.5) {
        lastBanner = banner
        bannerDismissTask?.cancel()
        bannerDismissTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(autoDismissSeconds * 1_000_000_000))
            if !Task.isCancelled && lastBanner?.id == banner.id {
                withAnimation(.easeOut(duration: 0.25)) {
                    lastBanner = nil
                }
            }
        }
    }

    public func dismissBanner() {
        bannerDismissTask?.cancel()
        lastBanner = nil
    }
}
