import SwiftUI

// MARK: - Pure Statistics Calculator

public struct LibraryStatistics {
    public struct CountEntry: Identifiable, Equatable {
        public let name: String
        public let count: Int
        public var id: String { name }
    }

    public struct TypeEntry: Identifiable, Equatable {
        public let category: BookCategory
        public let count: Int
        public let fraction: Double
        public var id: String { category.id }
    }

    public let totalTitles: Int
    public let totalCopies: Int
    public let totalPages: Int
    public let booksWithPagesCount: Int
    public let averagePages: Int
    public let estimatedReadingHours: Int

    public let seriesCount: Int
    public let completedSeriesCount: Int
    public let totalMissingVolumes: Int
    public let seriesCompletionPercent: Int

    public let coverCount: Int
    public let coverPercent: Int

    public let typeBreakdown: [TypeEntry]
    public let topAuthors: [CountEntry]
    public let topPublishers: [CountEntry]
    public let languageBreakdown: [CountEntry]
    public let decadeBreakdown: [CountEntry]
    public let oldestYear: Int?
    public let newestYear: Int?
    public let topSeries: [SeriesGroup]

    public static func compute(
        books: [Book],
        seriesGroups: [SeriesGroup],
        localCoverCount: Int,
        categories: [BookCategory] = BookCategory.allBuiltIns
    ) -> LibraryStatistics {
        let totalTitles = books.count
        let totalCopies = books.reduce(0) { $0 + max(1, $1.quantity) }

        let pageValues = books.compactMap(\.pageCount).filter { $0 > 0 }
        let totalPages = pageValues.reduce(0, +)
        let booksWithPagesCount = pageValues.count
        let averagePages = booksWithPagesCount > 0 ? Int((Double(totalPages) / Double(booksWithPagesCount)).rounded()) : 0
        let estimatedReadingHours = totalPages > 0 ? max(1, Int((Double(totalPages) / 40.0).rounded())) : 0

        let seriesCount = seriesGroups.count
        let completedSeriesCount = seriesGroups.filter { !$0.hasMissingVolumes && ($0.isCompletedSeries || $0.expectedTotalVolumes != nil) }.count
        let totalMissingVolumes = seriesGroups.reduce(0) { $0 + $1.allMissingVolumes.count }

        let totalOwnedInSeries = seriesGroups.reduce(0) { $0 + $1.ownedCountInTarget }
        let totalTargetInSeries = seriesGroups.reduce(0) { $0 + $1.targetVolumeCount }
        let seriesCompletionPercent: Int
        if totalTargetInSeries > 0 {
            seriesCompletionPercent = Int((Double(totalOwnedInSeries) / Double(totalTargetInSeries) * 100.0).rounded())
        } else {
            seriesCompletionPercent = seriesCount > 0 ? 100 : 0
        }

        let coverCount = min(totalTitles, localCoverCount)
        let coverPercent = totalTitles > 0 ? Int((Double(coverCount) / Double(totalTitles) * 100.0).rounded()) : 0

        // Categories / Book types
        var categoryLookup: [String: BookCategory] = [:]
        for builtIn in BookCategory.allBuiltIns { categoryLookup[builtIn.id] = builtIn }
        for cat in categories { categoryLookup[cat.id] = cat }

        var typeCounts: [String: Int] = [:]
        for book in books {
            typeCounts[book.categoryID, default: 0] += 1
        }
        let typeBreakdown: [TypeEntry] = typeCounts
            .map { catID, count in
                let cat = categoryLookup[catID] ?? BookCategory.builtIn(for: BookType(rawValue: catID) ?? .sonstiges)
                return TypeEntry(
                    category: cat,
                    count: count,
                    fraction: totalTitles > 0 ? Double(count) / Double(totalTitles) : 0
                )
            }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.category.name.localizedCaseInsensitiveCompare(b.category.name) == .orderedAscending
            }

        // Top authors (split multi-author strings cleanly on "," or "&")
        var authorCounts: [String: Int] = [:]
        for book in books {
            let parts = book.authors
                .components(separatedBy: CharacterSet(charactersIn: ",;&"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.count >= 2 }
            for name in Set(parts) {
                authorCounts[name, default: 0] += 1
            }
        }
        let topAuthors = authorCounts
            .map { CountEntry(name: $0.key, count: $0.value) }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            .prefix(8)
            .map { $0 }

        // Top publishers
        var publisherCounts: [String: Int] = [:]
        for book in books {
            let pub = book.publisher.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pub.isEmpty {
                publisherCounts[pub, default: 0] += 1
            }
        }
        let topPublishers = publisherCounts
            .map { CountEntry(name: $0.key, count: $0.value) }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            .prefix(8)
            .map { $0 }

        // Languages
        var langCounts: [String: Int] = [:]
        for book in books {
            let lang = book.language.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = lang.isEmpty ? "Unbekannt" : lang
            langCounts[label, default: 0] += 1
        }
        let languageBreakdown = langCounts
            .map { CountEntry(name: $0.key, count: $0.value) }
            .sorted { a, b in
                if a.count != b.count { return a.count > b.count }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }

        // Years & Decades
        let years = books.compactMap { Int($0.publishedYear.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { $0 >= 1800 && $0 <= 2100 }
        let oldestYear = years.min()
        let newestYear = years.max()

        var decadeCounts: [Int: Int] = [:]
        for y in years {
            let dec = (y / 10) * 10
            decadeCounts[dec, default: 0] += 1
        }
        let decadeBreakdown = decadeCounts.keys.sorted().map { dec in
            CountEntry(name: "\(dec)er", count: decadeCounts[dec] ?? 0)
        }

        // Top series (largest / active)
        let topSeries = seriesGroups
            .sorted { a, b in
                if a.books.count != b.books.count { return a.books.count > b.books.count }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            .prefix(8)
            .map { $0 }

        return LibraryStatistics(
            totalTitles: totalTitles,
            totalCopies: totalCopies,
            totalPages: totalPages,
            booksWithPagesCount: booksWithPagesCount,
            averagePages: averagePages,
            estimatedReadingHours: estimatedReadingHours,
            seriesCount: seriesCount,
            completedSeriesCount: completedSeriesCount,
            totalMissingVolumes: totalMissingVolumes,
            seriesCompletionPercent: seriesCompletionPercent,
            coverCount: coverCount,
            coverPercent: coverPercent,
            typeBreakdown: typeBreakdown,
            topAuthors: topAuthors,
            topPublishers: topPublishers,
            languageBreakdown: languageBreakdown,
            decadeBreakdown: decadeBreakdown,
            oldestYear: oldestYear,
            newestYear: newestYear,
            topSeries: topSeries
        )
    }
}

// MARK: - Statistics Dashboard View

struct StatisticsView: View {
    @ObservedObject var vm: LibraryViewModel
    @State private var storageSize: String = "…"

    private var stats: LibraryStatistics {
        LibraryStatistics.compute(
            books: vm.books,
            seriesGroups: vm.seriesGroups,
            localCoverCount: vm.availableLocalCoverCount,
            categories: vm.categories
        )
    }

    var body: some View {
        Group {
            if vm.books.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text("Noch keine Statistik verfügbar")
                        .font(.title3.weight(.semibold))
                    Text("Scanne dein erstes Buch oder suche online nach Büchern (⌘K), dann siehst du hier spannende Auswertungen deiner Sammlung.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                    Button("Bücher online suchen") {
                        vm.isShowingOnlineSearch = true
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        kpiGrid
                        bookTypeCard

                        HStack(alignment: .top, spacing: 16) {
                            rankedListCard(
                                title: "Top Autoren",
                                icon: "person.2.fill",
                                tint: .blue,
                                emptyText: "Noch keine Autoren eingetragen.",
                                entries: stats.topAuthors
                            )
                            rankedListCard(
                                title: "Top Verlage",
                                icon: "building.2.fill",
                                tint: .purple,
                                emptyText: "Noch keine Verlage eingetragen.",
                                entries: stats.topPublishers
                            )
                        }

                        if !stats.topSeries.isEmpty {
                            seriesProgressCard
                        }

                        HStack(alignment: .top, spacing: 16) {
                            rankedListCard(
                                title: "Sprachen",
                                icon: "globe.europe.africa.fill",
                                tint: .teal,
                                emptyText: "Keine Sprachdaten vorhanden.",
                                entries: stats.languageBreakdown
                            )
                            decadesCard
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: 1020, alignment: .leading)
                }
            }
        }
        .navigationTitle("Statistik")
        .onAppear {
            storageSize = vm.database.storageFootprintString()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [.teal, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Sammlungs-Statistik")
                    .font(.title2.weight(.bold))
                Text("Überblick über Umfang, Kategorien, Reihen-Vollständigkeit, Autoren & Verlage deiner Bibliothek.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var kpiGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 195), spacing: 12)],
            spacing: 12
        ) {
            kpiCard(
                title: "Bücher im Regal",
                value: "\(stats.totalTitles)",
                subtitle: stats.totalCopies != stats.totalTitles
                    ? "\(stats.totalCopies) Exemplare gesamt"
                    : "\(stats.seriesCount) Reihen erfasst",
                icon: "books.vertical.fill",
                tint: .blue
            )
            kpiCard(
                title: "Gesamtseiten",
                value: formatInt(stats.totalPages),
                subtitle: stats.booksWithPagesCount > 0
                    ? "Ø \(stats.averagePages) S. · ca. \(formatInt(stats.estimatedReadingHours)) Std. Lesezeit"
                    : "Noch keine Seitenzahlen",
                icon: "book.pages.fill",
                tint: .indigo
            )
            kpiCard(
                title: "Reihen-Fortschritt",
                value: "\(stats.seriesCompletionPercent) %",
                subtitle: stats.totalMissingVolumes > 0
                    ? "\(stats.totalMissingVolumes) fehlende Bände"
                    : (stats.seriesCount > 0 ? "Alle Reihen lückenlos" : "Noch keine Reihen"),
                icon: "square.stack.3d.up.fill",
                tint: stats.totalMissingVolumes > 0 ? .orange : .green
            )
            kpiCard(
                title: "Buchcover & Speicher",
                value: "\(stats.coverPercent) %",
                subtitle: "\(stats.coverCount)/\(stats.totalTitles) Cover · \(storageSize)",
                icon: "photo.stack.fill",
                tint: .teal
            )
        }
    }

    private func kpiCard(
        title: String,
        value: String,
        subtitle: String,
        icon: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var bookTypeCard: some View {
        statCard(title: "Verteilung nach Buchtyp", icon: "tag.fill", tint: .pink) {
            VStack(spacing: 9) {
                ForEach(stats.typeBreakdown) { entry in
                    Button {
                        vm.selectedSection = .category(entry.category.id)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: entry.category.symbolName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(entry.category.accentColor)
                                .frame(width: 18)

                            Text(entry.category.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .frame(width: 165, alignment: .leading)
                                .lineLimit(1)

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill(entry.category.accentColor.gradient)
                                        .frame(width: max(6, geo.size.width * entry.fraction))
                                }
                            }
                            .frame(height: 10)

                            Text("\(entry.count)")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)

                            Text("\(Int((entry.fraction * 100).rounded())) %")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Klicken, um alle „\(entry.category.name)“-Bücher anzuzeigen")
                }
            }
        }
    }

    private func rankedListCard(
        title: String,
        icon: String,
        tint: Color,
        emptyText: String,
        entries: [LibraryStatistics.CountEntry]
    ) -> some View {
        let maxCount = max(1, entries.first?.count ?? 1)
        return statCard(title: title, icon: icon, tint: tint) {
            if entries.isEmpty {
                Text(emptyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(entries) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(item.count)")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill(tint.opacity(0.75))
                                        .frame(width: max(6, geo.size.width * (Double(item.count) / Double(maxCount))))
                                }
                            }
                            .frame(height: 6)
                        }
                    }
                }
            }
        }
    }

    private var seriesProgressCard: some View {
        statCard(title: "Größte Reihen & Vollständigkeit", icon: "square.stack.3d.up.fill", tint: .indigo) {
            VStack(spacing: 9) {
                ForEach(stats.topSeries) { group in
                    Button {
                        vm.selectedSection = .series
                    } label: {
                        HStack(spacing: 10) {
                            Text(group.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .frame(width: 210, alignment: .leading)
                                .lineLimit(1)

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill((group.hasMissingVolumes ? Color.orange : Color.green).gradient)
                                        .frame(width: max(6, geo.size.width * min(1.0, group.progressFraction)))
                                }
                            }
                            .frame(height: 9)

                            Text("\(group.ownedCountInTarget)/\(max(group.targetVolumeCount, group.books.count)) Bd.")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .frame(width: 72, alignment: .trailing)

                            Text("\(Int((min(1.0, group.progressFraction) * 100).rounded())) %")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var decadesCard: some View {
        let maxCount = max(1, stats.decadeBreakdown.map(\.count).max() ?? 1)
        return statCard(title: "Erscheinungsjahre", icon: "calendar", tint: .orange) {
            if stats.decadeBreakdown.isEmpty {
                Text("Noch keine Erscheinungsjahre erfasst.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if let oldest = stats.oldestYear, let newest = stats.newestYear {
                        Text("Zeitspanne: \(oldest) – \(newest)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(stats.decadeBreakdown) { item in
                        HStack(spacing: 8) {
                            Text(item.name)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 52, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill(Color.orange.opacity(0.8))
                                        .frame(width: max(6, geo.size.width * (Double(item.count) / Double(maxCount))))
                                }
                            }
                            .frame(height: 8)
                            Text("\(item.count)")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func statCard<Content: View>(
        title: String,
        icon: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 14.5, weight: .bold))
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func formatInt(_ value: Int) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.locale = Locale(identifier: "de_DE")
        return nf.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
