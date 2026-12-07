import Foundation
import SwiftUI
import AppKit

public enum SidebarSection: Hashable {
    case favorites
    case allBooks
    case series
    case missing
    case statistics
    case needsReview
    case category(String)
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
    let lookupService = ISBNLookupService()
    let onlineSearchService = OnlineBookSearchService()
    let seriesTotalService = SeriesTotalLookupService()
    let synopsisService = SynopsisLookupService()

    private enum PrefKey {
        static let sortOption = "folio.pref.sortOption"
        static let sortDirection = "folio.pref.sortDirection"
        static let seriesSortOption = "folio.pref.seriesSortOption"
        static let seriesSortDirection = "folio.pref.seriesSortDirection"
        static let displayMode = "folio.pref.displayMode"
        static let isScannerArmed = "folio.pref.isScannerArmed"
        static let soundEnabled = "folio.pref.soundEnabled"
        static let incrementOnDuplicate = "folio.pref.incrementOnDuplicate"
        static let exportIncludeCovers = "folio.pref.exportIncludeCovers"
        static let onlineSearchLanguage = "folio.pref.onlineSearchLanguage"
        static let preferredBookStore = "folio.pref.preferredBookStore"
        static let bookTypeSortMode = "folio.pref.bookTypeSortMode"
        static let customBookTypeOrder = "folio.pref.customBookTypeOrder"
    }

    @Published public var books: [Book] = []
    @Published public var categories: [BookCategory] = []
    @Published public var deletedBuiltInCategories: [BookCategory] = []
    @Published public var seriesMeta: [String: SeriesMeta] = [:]
    @Published public var detectingSeriesKeys: Set<String> = []
    @Published public var resolvingOrderVolumeIDs: Set<String> = []
    @Published public var resolvedMissingISBNs: [String: String] = [:]
    @Published public var selectedSection: SidebarSection = .allBooks {
        didSet {
            if oldValue != selectedSection {
                selectedBookIDs.removeAll()
                selectionAnchorBookID = nil
                focusedBookID = nil
            }
        }
    }
    @Published public var selectedBookIDs: Set<UUID> = []
    @Published public var selectionAnchorBookID: UUID?
    @Published public var focusedBookID: UUID?
    @Published public var isConfirmingBulkDelete: Bool = false
    @Published public var isShowingBulkSeriesAssign: Bool = false
    @Published public var searchText: String = ""
    @Published public var filtersBySection: [SidebarSection: BookFilterCriteria] = [:]
    @Published public var sortOption: BookSortOption {
        didSet { UserDefaults.standard.set(sortOption.rawValue, forKey: PrefKey.sortOption) }
    }
    @Published public var sortDirection: SortDirection {
        didSet { UserDefaults.standard.set(sortDirection.rawValue, forKey: PrefKey.sortDirection) }
    }
    @Published public var seriesSortOption: SeriesSortOption {
        didSet { UserDefaults.standard.set(seriesSortOption.rawValue, forKey: PrefKey.seriesSortOption) }
    }
    @Published public var seriesSortDirection: SortDirection {
        didSet { UserDefaults.standard.set(seriesSortDirection.rawValue, forKey: PrefKey.seriesSortDirection) }
    }
    @Published public var displayMode: ViewDisplayMode {
        didSet { UserDefaults.standard.set(displayMode.rawValue, forKey: PrefKey.displayMode) }
    }
    @Published public var bookTypeSortMode: BookTypeSortMode {
        didSet { UserDefaults.standard.set(bookTypeSortMode.rawValue, forKey: PrefKey.bookTypeSortMode) }
    }
    @Published public var customCategoryOrderIDs: [String] {
        didSet {
            UserDefaults.standard.set(customCategoryOrderIDs, forKey: PrefKey.customBookTypeOrder)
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
    @Published public var synopsisBook: Book?
    @Published public var isFetchingSynopsis: Bool = false
    @Published public var synopsisFetchError: String?
    @Published public var isShowingAddCategory: Bool = false
    @Published public var editingCategory: BookCategory?
    @Published public var categoryPendingDeletion: BookCategory?
    @Published public var isShowingBatchImport: Bool = false
    @Published public var isShowingAddManual: Bool = false
    @Published public var isShowingOnlineSearch: Bool = false
    @Published public var onlineSearchQuery: String = ""
    @Published public var onlineSearchLanguage: OnlineSearchLanguageFilter {
        didSet { UserDefaults.standard.set(onlineSearchLanguage.rawValue, forKey: PrefKey.onlineSearchLanguage) }
    }
    @Published public var preferredBookStore: BookOrderStore {
        didSet { UserDefaults.standard.set(preferredBookStore.rawValue, forKey: PrefKey.preferredBookStore) }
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
    var onlineSearchTask: Task<Void, Never>?
    var autoBackupDebounceTask: Task<Void, Never>?
    var hasPendingAutoBackupChange: Bool = false
    var terminationObserver: NSObjectProtocol?
    var didRunStartupUpdateCheck: Bool = false

    public init() {
        let defaults = UserDefaults.standard
        let initialSort: BookSortOption
        if let rawSort = defaults.string(forKey: PrefKey.sortOption),
           let savedSort = BookSortOption.fromStored(rawSort) {
            initialSort = savedSort
        } else {
            initialSort = .seriesAndVolume
        }
        self.sortOption = initialSort
        if let rawDir = defaults.string(forKey: PrefKey.sortDirection),
           let savedDir = SortDirection(rawValue: rawDir) {
            self.sortDirection = savedDir
        } else {
            self.sortDirection = initialSort.defaultDirection
        }

        let initialSeriesSort: SeriesSortOption
        if let rawSeriesSort = defaults.string(forKey: PrefKey.seriesSortOption),
           let savedSeriesSort = SeriesSortOption(rawValue: rawSeriesSort) {
            initialSeriesSort = savedSeriesSort
        } else {
            initialSeriesSort = .name
        }
        self.seriesSortOption = initialSeriesSort
        if let rawSeriesDir = defaults.string(forKey: PrefKey.seriesSortDirection),
           let savedSeriesDir = SortDirection(rawValue: rawSeriesDir) {
            self.seriesSortDirection = savedSeriesDir
        } else {
            self.seriesSortDirection = initialSeriesSort.defaultDirection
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
        self.customCategoryOrderIDs = savedOrderRaw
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
        if let rawStore = defaults.string(forKey: PrefKey.preferredBookStore),
           let savedStore = BookOrderStore(rawValue: rawStore) {
            self.preferredBookStore = savedStore
        } else {
            self.preferredBookStore = .amazon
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
        self.categories = database.fetchActiveCategories()
        self.deletedBuiltInCategories = database.fetchDeletedBuiltInCategories()
        self.seriesMeta = database.fetchAllSeriesMeta()
        self.customCategoryOrderIDs = Self.normalizedCategoryOrder(
            from: customCategoryOrderIDs,
            availableIDs: categories.map(\.id)
        )
    }

    // MARK: - Computed Collections

    public var categoryLookup: [String: BookCategory] {
        var map: [String: BookCategory] = [:]
        for builtIn in BookCategory.allBuiltIns {
            map[builtIn.id] = builtIn
        }
        for cat in categories {
            map[cat.id] = cat
        }
        return map
    }

    public func category(for id: String) -> BookCategory {
        if let active = categories.first(where: { $0.id == id }) {
            return active
        }
        if let type = BookType(rawValue: id) {
            return BookCategory.builtIn(for: type)
        }
        return BookCategory(id: id, name: "Sonstiges", shortName: "Sonstiges", symbolName: "books.vertical", colorKey: .gray, isBuiltIn: false)
    }

    public var localSearchSuggestions: [LocalSearchSuggestion] {
        let preferredCatID: String?
        if case .category(let catID) = selectedSection {
            preferredCatID = catID
        } else {
            preferredCatID = nil
        }
        return LocalSearchSuggestion.suggest(
            query: searchText,
            books: books,
            categoryLookup: categoryLookup,
            preferredCategoryID: preferredCatID
        )
    }

    public var seriesGroups: [SeriesGroup] {
        SeriesAnalyzer.analyze(books: books, seriesMetaMap: seriesMeta)
    }

    public var missingEntries: [MissingVolumeEntry] {
        SeriesAnalyzer.missingEntries(from: seriesGroups)
    }

    public var reviewBooks: [Book] {
        books.filter { $0.lookupStatus == .needsReview || $0.lookupStatus == .pending }
    }

    public var favoriteBooks: [Book] {
        books.filter(\.isFavorite)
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
        count(forCategoryID: type.rawValue)
    }

    public func count(forCategoryID categoryID: String) -> Int {
        books.filter { $0.categoryID == categoryID }.count
    }

    public var orderedCategories: [BookCategory] {
        let counts = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, count(forCategoryID: $0.id)) })
        return Self.orderedCategoryList(
            mode: bookTypeSortMode,
            customOrderIDs: customCategoryOrderIDs,
            categories: categories,
            counts: counts
        )
    }

    nonisolated public static func normalizedCategoryOrder(from rawIDs: [String], availableIDs: [String]) -> [String] {
        let availableSet = Set(availableIDs)
        var result: [String] = []
        var seen = Set<String>()
        for raw in rawIDs where availableSet.contains(raw) && seen.insert(raw).inserted {
            result.append(raw)
        }
        for fallback in availableIDs where seen.insert(fallback).inserted {
            result.append(fallback)
        }
        return result
    }

    nonisolated public static func orderedCategoryList(
        mode: BookTypeSortMode,
        customOrderIDs: [String],
        categories: [BookCategory],
        counts: [String: Int]
    ) -> [BookCategory] {
        switch mode {
        case .defaultOrder:
            return categories
        case .manual:
            let byID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
            let normalizedIDs = normalizedCategoryOrder(from: customOrderIDs, availableIDs: categories.map(\.id))
            return normalizedIDs.compactMap { byID[$0] }
        case .countDesc:
            return categories.sorted { a, b in
                let ca = counts[a.id] ?? 0
                let cb = counts[b.id] ?? 0
                if ca != cb { return ca > cb }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        case .nameAsc:
            return categories.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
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

    public func filterCriteria(for section: SidebarSection) -> BookFilterCriteria {
        filtersBySection[section] ?? BookFilterCriteria()
    }

    public func setFilterCriteria(_ criteria: BookFilterCriteria, for section: SidebarSection) {
        if criteria.isActive {
            filtersBySection[section] = criteria
        } else {
            filtersBySection.removeValue(forKey: section)
        }
    }

    public func resetFilters(for section: SidebarSection) {
        filtersBySection.removeValue(forKey: section)
    }

    public func hasActiveFilters(for section: SidebarSection) -> Bool {
        filtersBySection[section]?.isActive == true
    }

    public func sectionBaseBooks(for section: SidebarSection) -> [Book] {
        switch section {
        case .favorites:
            return favoriteBooks
        case .allBooks:
            return books
        case .needsReview:
            return reviewBooks
        case .category(let catID):
            return books.filter { $0.categoryID == catID }
        case .series, .missing, .statistics, .help:
            return books
        }
    }

    public func filteredBooks(for section: SidebarSection) -> [Book] {
        var result = sectionBaseBooks(for: section)

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            let lower = query.lowercased()
            let compactQuery = BookFilterCriteria.compactAlnum(query)
            let isbnDigits = lower.filter { $0.isNumber || $0 == "x" }
            let lookup = categoryLookup
            result = result.filter { book in
                let catName = (lookup[book.categoryID]?.name ?? book.bookType.displayName).lowercased()
                let direct = book.title.lowercased().contains(lower)
                    || book.subtitle.lowercased().contains(lower)
                    || book.authors.lowercased().contains(lower)
                    || book.seriesName.lowercased().contains(lower)
                    || book.publisher.lowercased().contains(lower)
                    || (!isbnDigits.isEmpty && book.isbn.contains(isbnDigits))
                    || catName.contains(lower)
                if direct { return true }
                guard !compactQuery.isEmpty else { return false }
                return BookFilterCriteria.compactAlnum(book.title).contains(compactQuery)
                    || BookFilterCriteria.compactAlnum(book.seriesName).contains(compactQuery)
                    || BookFilterCriteria.compactAlnum(book.authors).contains(compactQuery)
            }
        }

        let criteria = filterCriteria(for: section)
        if criteria.isActive {
            result = result.filter { criteria.matches($0) }
        }

        return BookSorter.sort(result, by: sortOption, direction: sortDirection, categoryLookup: categoryLookup)
    }

    public func selectBookSort(_ option: BookSortOption) {
        if option == sortOption {
            sortDirection = sortDirection.toggled
        } else {
            sortOption = option
            sortDirection = option.defaultDirection
        }
    }

    public func toggleBookSortDirection() {
        sortDirection = sortDirection.toggled
    }

    public func selectSeriesSort(_ option: SeriesSortOption) {
        if option == seriesSortOption {
            seriesSortDirection = seriesSortDirection.toggled
        } else {
            seriesSortOption = option
            seriesSortDirection = option.defaultDirection
        }
    }

    public func toggleSeriesSortDirection() {
        seriesSortDirection = seriesSortDirection.toggled
    }

    public var filteredSeriesGroups: [SeriesGroup] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lookup = categoryLookup
        let filtered: [SeriesGroup]
        if query.isEmpty {
            filtered = seriesGroups
        } else {
            filtered = seriesGroups.filter { group in
                let catName = (lookup[group.dominantCategoryID]?.name ?? group.dominantType.displayName).lowercased()
                return group.name.lowercased().contains(query)
                    || group.primaryAuthor.lowercased().contains(query)
                    || catName.contains(query)
                    || group.books.contains(where: { $0.title.lowercased().contains(query) })
            }
        }
        return SeriesSorter.sort(filtered, by: seriesSortOption, direction: seriesSortDirection, categoryLookup: lookup)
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
