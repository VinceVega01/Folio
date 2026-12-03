import Foundation
import SwiftUI
import AppKit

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
    let lookupService = ISBNLookupService()
    let onlineSearchService = OnlineBookSearchService()
    let seriesTotalService = SeriesTotalLookupService()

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
    var onlineSearchTask: Task<Void, Never>?
    var autoBackupDebounceTask: Task<Void, Never>?
    var hasPendingAutoBackupChange: Bool = false
    var terminationObserver: NSObjectProtocol?
    var didRunStartupUpdateCheck: Bool = false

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
