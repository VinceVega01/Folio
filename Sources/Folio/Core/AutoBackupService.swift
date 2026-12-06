import Foundation

public enum AutoBackupSchedule: String, CaseIterable, Identifiable, Codable {
    case onEveryChange = "on_change"
    case daily = "daily"
    case weekly = "weekly"
    case onAppQuit = "on_quit"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .onEveryChange: return "Bei jeder Änderung"
        case .daily: return "Täglich"
        case .weekly: return "Wöchentlich"
        case .onAppQuit: return "Beim Beenden der App"
        }
    }
}

public enum AutoBackupFormat: String, CaseIterable, Identifiable, Codable {
    case jsonOnly = "json"
    case jsonAndODS = "json_ods"
    case jsonAndCSV = "json_csv"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .jsonOnly: return "JSON (Wiederherstellbar)"
        case .jsonAndODS: return "JSON + LibreOffice (.ods)"
        case .jsonAndCSV: return "JSON + CSV-Tabelle"
        }
    }
}

public enum AutoBackupTriggerReason {
    case appLaunch
    case dataChanged
    case appWillTerminate
    case manual
}

public struct AutoBackupSettings: Equatable, Codable {
    public var isEnabled: Bool
    public var folderPath: String
    public var schedule: AutoBackupSchedule
    public var format: AutoBackupFormat
    public var keepHistoryCount: Int
    public var includeCovers: Bool
    public var lastBackupDate: Date?
    public var lastBackupSummary: String

    public init(
        isEnabled: Bool = false,
        folderPath: String = "",
        schedule: AutoBackupSchedule = .daily,
        format: AutoBackupFormat = .jsonOnly,
        keepHistoryCount: Int = 5,
        includeCovers: Bool = false,
        lastBackupDate: Date? = nil,
        lastBackupSummary: String = ""
    ) {
        self.isEnabled = isEnabled
        self.folderPath = folderPath
        self.schedule = schedule
        self.format = format
        self.keepHistoryCount = max(1, keepHistoryCount)
        self.includeCovers = includeCovers
        self.lastBackupDate = lastBackupDate
        self.lastBackupSummary = lastBackupSummary
    }

    public var hasValidFolder: Bool {
        !folderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var folderURL: URL? {
        let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(fileURLWithPath: trimmed, isDirectory: true)
    }

    public static let historyChoices: [Int] = [1, 5, 10, 30]
}

public struct AutoBackupResult: Equatable {
    public let timestamp: Date
    public let writtenFiles: [String]
    public let bookCount: Int
    public let syncedCoverCount: Int
}

public enum AutoBackupError: LocalizedError {
    case noFolderConfigured
    case folderNotAccessible(String)

    public var errorDescription: String? {
        switch self {
        case .noFolderConfigured:
            return "Es ist noch kein Backup-Ordner ausgewählt."
        case .folderNotAccessible(let path):
            return "Backup-Ordner ist aktuell nicht erreichbar oder schreibgeschützt: \(path)"
        }
    }
}

public enum AutoBackupService {
    private static let prefsKey = "folio.pref.autoBackupSettings.v1"
    private static let filePrefix = "Folio-AutoBackup"

    public static func loadSettings() -> AutoBackupSettings {
        guard let data = UserDefaults.standard.data(forKey: prefsKey),
              let decoded = try? JSONDecoder().decode(AutoBackupSettings.self, from: data) else {
            return AutoBackupSettings()
        }
        return decoded
    }

    public static func saveSettings(_ settings: AutoBackupSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: prefsKey)
        }
    }

    /// Pure decision helper: determines whether an automatic backup should run right now.
    public static func shouldRunBackup(
        settings: AutoBackupSettings,
        reason: AutoBackupTriggerReason,
        now: Date = Date()
    ) -> Bool {
        if reason == .manual {
            return settings.hasValidFolder
        }
        guard settings.isEnabled, settings.hasValidFolder else { return false }

        switch settings.schedule {
        case .onEveryChange:
            return reason == .dataChanged || reason == .appWillTerminate
        case .onAppQuit:
            return reason == .appWillTerminate
        case .daily:
            guard reason == .appLaunch || reason == .dataChanged || reason == .appWillTerminate else { return false }
            guard let last = settings.lastBackupDate else { return true }
            return now.timeIntervalSince(last) >= 24 * 3600
        case .weekly:
            guard reason == .appLaunch || reason == .dataChanged || reason == .appWillTerminate else { return false }
            guard let last = settings.lastBackupDate else { return true }
            return now.timeIntervalSince(last) >= 7 * 24 * 3600
        }
    }

    /// Writes the backup files into the configured directory, rotates old snapshots according to
    /// `keepHistoryCount`, and optionally syncs cover JPEGs incrementally.
    @discardableResult
    public static func performBackup(
        books: [Book],
        seriesMeta: [SeriesMeta],
        seriesGroups: [SeriesGroup],
        coversDirectory: URL,
        settings: AutoBackupSettings,
        categories: [BookCategory]? = nil,
        deletedBuiltInCategoryIDs: [String]? = nil,
        now: Date = Date()
    ) throws -> AutoBackupResult {
        guard let folderURL = settings.folderURL else {
            throw AutoBackupError.noFolderConfigured
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: folderURL.path, isDirectory: &isDir) {
            // If parent directory exists (e.g. local folder), create the target directory;
            // if parent is an unmounted external/network volume, fail cleanly without creating a ghost mount folder.
            let parent = folderURL.deletingLastPathComponent()
            guard fm.fileExists(atPath: parent.path), fm.isWritableFile(atPath: parent.path) else {
                throw AutoBackupError.folderNotAccessible(folderURL.path)
            }
            try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        } else if !isDir.boolValue || !fm.isWritableFile(atPath: folderURL.path) {
            throw AutoBackupError.folderNotAccessible(folderURL.path)
        }

        let keepCount = max(1, settings.keepHistoryCount)
        let stem: String
        if keepCount == 1 {
            stem = filePrefix
        } else {
            stem = "\(filePrefix)-\(timestampString(from: now))"
        }

        var writtenFiles: [String] = []

        var categoryLookup: [String: BookCategory]?
        if let categories {
            var map: [String: BookCategory] = [:]
            for builtIn in BookCategory.allBuiltIns { map[builtIn.id] = builtIn }
            for cat in categories { map[cat.id] = cat }
            categoryLookup = map
        }

        // 1. Always write full JSON backup (restorable)
        let jsonData = try ExportService.makeJSONBackup(
            books: books,
            seriesMeta: seriesMeta,
            categories: categories,
            deletedBuiltInCategoryIDs: deletedBuiltInCategoryIDs
        )
        let jsonName = "\(stem).json"
        let jsonURL = folderURL.appendingPathComponent(jsonName)
        try jsonData.write(to: jsonURL, options: .atomic)
        writtenFiles.append(jsonName)

        // 2. Optional companion spreadsheet
        switch settings.format {
        case .jsonOnly:
            break
        case .jsonAndODS:
            let odsData = ExportService.makeODS(
                books: books,
                seriesGroups: seriesGroups,
                categoryLookup: categoryLookup
            )
            let odsName = "\(stem).ods"
            try odsData.write(to: folderURL.appendingPathComponent(odsName), options: .atomic)
            writtenFiles.append(odsName)
        case .jsonAndCSV:
            let csvData = ExportService.makeCSV(books: books, categoryLookup: categoryLookup)
            let csvName = "\(stem).csv"
            try csvData.write(to: folderURL.appendingPathComponent(csvName), options: .atomic)
            writtenFiles.append(csvName)
        }

        // 3. Rotate older timestamped snapshots when keepHistoryCount > 1
        if keepCount > 1 {
            pruneOldBackups(in: folderURL, ext: "json", keep: keepCount)
            if settings.format == .jsonAndODS {
                pruneOldBackups(in: folderURL, ext: "ods", keep: keepCount)
            } else if settings.format == .jsonAndCSV {
                pruneOldBackups(in: folderURL, ext: "csv", keep: keepCount)
            }
        }

        // 4. Optional incremental cover sync
        var syncedCovers = 0
        if settings.includeCovers {
            syncedCovers = try syncCoversIncrementally(
                books: books,
                from: coversDirectory,
                into: folderURL.appendingPathComponent("\(filePrefix)-Cover", isDirectory: true)
            )
        }

        return AutoBackupResult(
            timestamp: now,
            writtenFiles: writtenFiles,
            bookCount: books.count,
            syncedCoverCount: syncedCovers
        )
    }

    private static func pruneOldBackups(in folderURL: URL, ext: String, keep: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let matching = entries.filter { url in
            let name = url.lastPathComponent
            return name.hasPrefix("\(filePrefix)-") && url.pathExtension.lowercased() == ext
        }

        guard matching.count > keep else { return }

        // Sort newest first by filename (ISO-like timestamp) with mtime fallback
        let sorted = matching.sorted { a, b in
            a.lastPathComponent > b.lastPathComponent
        }
        for stale in sorted.dropFirst(keep) {
            try? fm.removeItem(at: stale)
        }
    }

    private static func syncCoversIncrementally(
        books: [Book],
        from coversDir: URL,
        into destDir: URL
    ) throws -> Int {
        let fm = FileManager.default
        let filenames = Set(books.map(\.coverFilename).filter { !$0.isEmpty })
        guard !filenames.isEmpty else { return 0 }

        var copiedCount = 0
        for filename in filenames {
            let src = coversDir.appendingPathComponent(filename)
            guard fm.fileExists(atPath: src.path) else { continue }

            if !fm.fileExists(atPath: destDir.path) {
                try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            }

            let dst = destDir.appendingPathComponent(filename)
            if fm.fileExists(atPath: dst.path) {
                let srcSize = (try? src.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                let dstSize = (try? dst.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -2
                if srcSize == dstSize && srcSize > 0 {
                    continue // Already up-to-date!
                }
                try? fm.removeItem(at: dst)
            }
            try fm.copyItem(at: src, to: dst)
            copiedCount += 1
        }
        return copiedCount
    }

    private static func timestampString(from date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return df.string(from: date)
    }
}
