import SwiftUI

struct SeriesView: View {
    @ObservedObject var vm: LibraryViewModel
    @State private var onlyWithGaps: Bool = false
    @State private var editingSeries: SeriesGroup?
    @State private var mergingSeries: SeriesGroup?

    var body: some View {
        let groups = vm.filteredSeriesGroups.filter { !onlyWithGaps || $0.hasMissingVolumes }

        VStack(spacing: 0) {
            // Compact filter & sort bar
            HStack(spacing: 12) {
                Toggle("Nur Reihen mit fehlenden Bänden", isOn: $onlyWithGaps)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                Divider()
                    .frame(height: 16)

                let isCustomSeriesSort = vm.seriesSortOption != .name || vm.seriesSortDirection != .ascending
                HStack(spacing: 4) {
                    Menu {
                        ForEach(SeriesSortOption.allCases) { opt in
                            Button {
                                vm.selectSeriesSort(opt)
                            } label: {
                                if vm.seriesSortOption == opt {
                                    Label(
                                        "\(opt.displayName) (\(opt.directionLabel(for: vm.seriesSortDirection)))",
                                        systemImage: "checkmark"
                                    )
                                } else {
                                    Label(opt.displayName, systemImage: opt.symbolName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11, weight: .semibold))
                            Text(vm.seriesSortOption.displayName)
                                .font(.system(size: 11.5, weight: isCustomSeriesSort ? .semibold : .medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .opacity(0.65)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(isCustomSeriesSort ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                        .foregroundStyle(isCustomSeriesSort ? Color.accentColor : Color.primary)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(isCustomSeriesSort ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Reihen sortieren (\(vm.seriesSortOption.displayName))")

                    Button {
                        vm.toggleSeriesSortDirection()
                    } label: {
                        Image(systemName: vm.seriesSortDirection.symbolName)
                            .font(.system(size: 10.5, weight: .bold))
                            .frame(width: 24, height: 22)
                            .background(isCustomSeriesSort ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                            .foregroundStyle(isCustomSeriesSort ? Color.accentColor : Color.primary)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(isCustomSeriesSort ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Reihenfolge: \(vm.seriesSortOption.directionLabel(for: vm.seriesSortDirection)) — Klicken zum Umkehren")
                }

                Spacer()

                if vm.seriesGroups.contains(where: { $0.expectedTotalVolumes == nil }) {
                    Button {
                        vm.autoDetectAllMissingSeriesTotals()
                    } label: {
                        HStack(spacing: 5) {
                            if !vm.detectingSeriesKeys.isEmpty {
                                ProgressView().controlSize(.small).scaleEffect(0.7)
                            } else {
                                Image(systemName: "wand.and.stars")
                            }
                            Text("Gesamtbände erkennen")
                        }
                        .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!vm.detectingSeriesKeys.isEmpty)
                    .help("Ermittelt automatisch über AniList & Deutsche Nationalbibliothek, wie viele Bände jede Reihe hat.")
                }

                if !vm.missingEntries.isEmpty {
                    Button {
                        vm.copyMissingVolumesList()
                    } label: {
                        Label("Fehlende Bände kopieren", systemImage: "doc.on.clipboard")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            if groups.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(groups) { group in
                            SeriesCardView(
                                group: group,
                                category: vm.category(for: group.dominantCategoryID),
                                database: vm.database,
                                isDetectingTotal: vm.detectingSeriesKeys.contains(group.key),
                                preferredStore: vm.preferredBookStore,
                                onSelectBook: { book in
                                    vm.editingBook = book
                                },
                                onShowSynopsis: { book in
                                    vm.presentSynopsis(for: book)
                                },
                                onToggleFavorite: { book in
                                    vm.toggleFavorite(for: book.id)
                                },
                                onAddMissingVolume: { volNum in
                                    let entry = MissingVolumeEntry(
                                        seriesKey: group.key,
                                        seriesName: group.name,
                                        categoryID: group.dominantCategoryID,
                                        bookType: group.dominantType,
                                        author: group.primaryAuthor,
                                        volumeNumber: volNum,
                                        isGapBetweenOwned: volNum < group.highestOwnedVolume
                                    )
                                    vm.createMissingVolumePlaceholder(entry: entry)
                                },
                                onOrderMissingVolume: { volNum, store in
                                    vm.openOrderPage(for: group, volumeNumber: volNum, store: store)
                                },
                                onAutoDetectTotal: {
                                    Task {
                                        _ = await vm.detectSeriesTotal(for: group)
                                    }
                                },
                                onEditSettings: {
                                    editingSeries = group
                                },
                                onMergeSeries: {
                                    mergingSeries = group
                                }
                            )
                        }
                    }
                    .padding(18)
                }
            }
        }
        .navigationTitle("Reihen & Staffeln")
        .navigationSubtitle("\(groups.count) \(groups.count == 1 ? "Reihe" : "Reihen")")
        .sheet(item: $editingSeries) { group in
            SeriesSettingsSheet(vm: vm, group: group)
        }
        .sheet(item: $mergingSeries) { group in
            SeriesMergeSheet(vm: vm, sourceGroup: group)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: onlyWithGaps ? "checkmark.seal" : "square.stack.3d.up")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(onlyWithGaps ? .green : .secondary)
            Text(onlyWithGaps ? "Alle Reihen sind lückenlos!" : "Noch keine Reihen erkannt")
                .font(.title3.weight(.semibold))
            Text(onlyWithGaps
                 ? "Aktuell fehlt in keiner deiner erfassten Reihen ein Band."
                 : "Sobald du Mangas oder Buchreihen scannst, gruppiert Folio sie automatisch nach Reihe und Bandnummer und zeigt dir fehlende Bände an.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

private struct SeriesCardView: View {
    let group: SeriesGroup
    let category: BookCategory
    let database: BookDatabase
    let isDetectingTotal: Bool
    let preferredStore: BookOrderStore
    let onSelectBook: (Book) -> Void
    let onShowSynopsis: (Book) -> Void
    let onToggleFavorite: (Book) -> Void
    let onAddMissingVolume: (Int) -> Void
    let onOrderMissingVolume: (Int, BookOrderStore) -> Void
    let onAutoDetectTotal: () -> Void
    let onEditSettings: () -> Void
    let onMergeSeries: () -> Void

    @State private var isExpandedBooks = false
    @State private var showAllTrailingSlots = false

    private let pillColumns = [
        GridItem(.adaptive(minimum: 48, maximum: 68), spacing: 6)
    ]

    private var visibleSlots: [VolumeSlot] {
        if showAllTrailingSlots || group.slots.count <= 24 {
            return group.slots
        }
        // For huge ongoing series (> 24 volumes like One Piece 115), show all slots up to highest owned + 12 upcoming
        let cutoff = max(group.highestOwnedVolume + 12, 20)
        return group.slots.filter { $0.number <= cutoff }
    }

    private var hiddenTrailingCount: Int {
        max(0, group.slots.count - visibleSlots.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(alignment: .top, spacing: 14) {
                if let coverBook = group.representativeCoverBook {
                    CoverImageView(book: coverBook, database: database, category: category, width: 58, height: 84, cornerRadius: 6)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(group.name)
                            .font(.system(size: 16, weight: .bold))
                        CategoryBadge(category: category, compact: true)
                        if group.isCompletedSeries && !group.hasMissingVolumes {
                            Label("Komplett", systemImage: "checkmark.seal.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.green)
                        } else if group.isCompletedSeries {
                            Text("Abgeschlossen")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        if isDetectingTotal {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                                .help("Ermittle Gesamtanzahl Bände …")
                        }
                    }

                    if !group.primaryAuthor.isEmpty {
                        Text(group.primaryAuthor)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }

                    // Progress + Missing summary
                    HStack(spacing: 10) {
                        if group.targetVolumeCount > 0 {
                            let totalLabel = group.expectedTotalVolumes.map { "\($0)" } ?? "\(group.highestOwnedVolume)+"
                            Text("\(group.ownedCountInTarget) / \(totalLabel) Bände")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()

                            ProgressView(value: group.progressFraction)
                                .tint(group.hasMissingVolumes ? .orange : .green)
                                .frame(width: 110)
                        } else {
                            Text("\(group.books.count) Bücher in dieser Reihe")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }

                        if !group.missingInRange.isEmpty {
                            let formatted = ExportService.formatVolumeRanges(group.missingInRange)
                            Label("Lücke: Bd. \(formatted)", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.red.opacity(0.12))
                                .clipShape(Capsule())
                        }

                        if !group.missingAfterHighest.isEmpty {
                            let formatted = ExportService.formatVolumeRanges(group.missingAfterHighest)
                            Label("Noch offen: Bd. \(formatted)", systemImage: "plus.circle")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.12))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.top, 2)
                }

                Spacer()

                Menu {
                    Button {
                        onAutoDetectTotal()
                    } label: {
                        Label("Gesamtbände automatisch erkennen", systemImage: "wand.and.stars")
                    }
                    Button {
                        onEditSettings()
                    } label: {
                        Label("Gesamtbände & Status bearbeiten …", systemImage: "slider.horizontal.3")
                    }
                    Divider()
                    Button {
                        onMergeSeries()
                    } label: {
                        Label("Reihe umbenennen / zusammenführen …", systemImage: "arrow.triangle.merge")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Reihen-Optionen")
            }

            // Visual volume slots bar: [1✓] [2✓] [3!] [4✓] [5✓]
            if !group.slots.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    LazyVGrid(columns: pillColumns, alignment: .leading, spacing: 6) {
                        ForEach(visibleSlots) { slot in
                            VolumePillView(slot: slot) {
                                if slot.isOwned, let firstID = slot.matchingBookIDs.first,
                                   let book = group.books.first(where: { $0.id == firstID }) {
                                    onSelectBook(book)
                                } else {
                                    onAddMissingVolume(slot.number)
                                }
                            }
                            .contextMenu {
                                if !slot.isOwned {
                                    Button {
                                        onOrderMissingVolume(slot.number, preferredStore)
                                    } label: {
                                        Label("Band \(slot.number) bei \(preferredStore.shortName) bestellen", systemImage: "cart")
                                    }
                                    Menu("In anderem Shop suchen") {
                                        ForEach(BookOrderStore.allCases) { store in
                                            Button {
                                                onOrderMissingVolume(slot.number, store)
                                            } label: {
                                                Label(store.displayName, systemImage: store.symbolName)
                                            }
                                        }
                                    }
                                    Divider()
                                    Button {
                                        onAddMissingVolume(slot.number)
                                    } label: {
                                        Label("Manuell eintragen …", systemImage: "square.and.pencil")
                                    }
                                }
                            }
                        }
                    }

                    if hiddenTrailingCount > 0 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showAllTrailingSlots = true
                            }
                        } label: {
                            Label("+\(hiddenTrailingCount) weitere offene Bände anzeigen (bis Bd. \(group.targetVolumeCount))", systemImage: "chevron.down.circle")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.plain)
                    } else if showAllTrailingSlots && group.slots.count > 24 && group.slots.count > max(group.highestOwnedVolume + 12, 20) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showAllTrailingSlots = false
                            }
                        } label: {
                            Label("Offene Folgebände wieder einklappen", systemImage: "chevron.up.circle")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if !group.specialVolumes.isEmpty {
                        HStack(spacing: 6) {
                            Text("Sonderbände:")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            ForEach(group.specialVolumes) { sp in
                                Button {
                                    onSelectBook(sp)
                                } label: {
                                    Text(sp.compactVolumeLabel ?? sp.title)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Color.indigo.opacity(0.14))
                                        .foregroundStyle(.indigo)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            // Expandable list of actual volumes in this series
            DisclosureGroup(isExpanded: $isExpandedBooks) {
                VStack(spacing: 4) {
                    ForEach(group.books) { book in
                        HStack(spacing: 10) {
                            Text(book.compactVolumeLabel ?? "—")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .frame(width: 58, alignment: .leading)
                                .foregroundStyle(.secondary)
                            Text(book.title)
                                .font(.system(size: 12.5))
                                .lineLimit(1)
                            Spacer()
                            if book.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color(red: 0.94, green: 0.65, blue: 0.10))
                            }
                            if !book.isbn.isEmpty {
                                Text(book.isbn)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            Button("Bearbeiten") {
                                onSelectBook(book)
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 11.5))
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 8)
                        .background(Color.primary.opacity(0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contextMenu {
                            Button {
                                onToggleFavorite(book)
                            } label: {
                                Label(
                                    book.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen",
                                    systemImage: book.isFavorite ? "star.slash" : "star.fill"
                                )
                            }
                            Button {
                                onShowSynopsis(book)
                            } label: {
                                Label("Klappentext anzeigen", systemImage: "text.book.closed")
                            }
                            Button {
                                onSelectBook(book)
                            } label: {
                                Label("Bearbeiten …", systemImage: "pencil")
                            }
                        }
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("Alle \(group.books.count) erfassten Bände anzeigen")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(group.missingInRange.isEmpty ? Color.primary.opacity(0.08) : Color.red.opacity(0.32), lineWidth: 1)
        )
    }
}

private struct SeriesSettingsSheet: View {
    @ObservedObject var vm: LibraryViewModel
    let group: SeriesGroup
    @Environment(\.dismiss) private var dismiss

    @State private var totalText: String = ""
    @State private var isCompleted: Bool = false
    @State private var isAutoDetecting: Bool = false
    @State private var autoDetectStatus: String?

    private var parsedTotal: Int? {
        guard let n = Int(totalText.trimmingCharacters(in: .whitespaces)), n > 0 else { return nil }
        return n
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            VStack(alignment: .leading, spacing: 4) {
                Text("Reihe & Gesamtanzahl Bände")
                    .font(.title3.weight(.bold))
                Text(group.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Divider()

            // Total volumes input with visible box, stepper and auto-detect
            VStack(alignment: .leading, spacing: 8) {
                Text("Gesamtanzahl Bände")
                    .font(.system(size: 12.5, weight: .semibold))

                HStack(spacing: 10) {
                    TextField("", text: $totalText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 92)

                    Stepper("", value: Binding(
                        get: { parsedTotal ?? max(1, group.highestOwnedVolume) },
                        set: { newVal in
                            totalText = String(max(1, min(300, newVal)))
                        }
                    ), in: 1...300)
                    .labelsHidden()

                    if !totalText.isEmpty {
                        Button("Leeren") {
                            totalText = ""
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer()

                    Button {
                        runAutoDetect()
                    } label: {
                        HStack(spacing: 5) {
                            if isAutoDetecting {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.72)
                            } else {
                                Image(systemName: "wand.and.stars")
                            }
                            Text("Automatisch erkennen")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isAutoDetecting)
                }

                if let status = autoDetectStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("Wenn hier eine Gesamtzahl steht, zeigt Folio neben Lücken dazwischen auch offene Folgebände an. Bleibt das Feld leer, prüft Folio nur Lücken zwischen deinen vorhandenen Bänden.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Reihe ist vom Verlag abgeschlossen", isOn: $isCompleted)
                .font(.system(size: 13))

            Divider()

            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Speichern") {
                    vm.updateSeriesMeta(
                        key: group.key,
                        displayName: group.name,
                        expectedTotal: parsedTotal,
                        isCompleted: isCompleted
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 470)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let exp = group.expectedTotalVolumes {
                totalText = String(exp)
            }
            isCompleted = group.isCompletedSeries
        }
    }

    private func runAutoDetect() {
        isAutoDetecting = true
        autoDetectStatus = "Suche aktuelle Bandzahl über AniList & DNB …"
        Task {
            let result = await vm.detectSeriesTotal(for: group)
            await MainActor.run {
                isAutoDetecting = false
                if let res = result {
                    totalText = String(res.totalVolumes)
                    isCompleted = res.isCompleted
                    let stateStr = res.isCompleted ? "abgeschlossen" : "läuft noch"
                    autoDetectStatus = "Erkannt: \(res.totalVolumes) Bände (\(stateStr)) · Quelle: \(res.source)"
                } else {
                    autoDetectStatus = "Keine eindeutige Gesamtanzahl online gefunden — du kannst sie links manuell eintragen."
                }
            }
        }
    }
}

private struct SeriesMergeSheet: View {
    @ObservedObject var vm: LibraryViewModel
    let sourceGroup: SeriesGroup
    @Environment(\.dismiss) private var dismiss

    @State private var targetName: String = ""

    var body: some View {
        let otherSeries = vm.seriesGroups.filter { $0.key != sourceGroup.key }

        VStack(alignment: .leading, spacing: 14) {
            Text("Reihe umbenennen / zusammenführen")
                .font(.title3.weight(.bold))

            Text("Alle \(sourceGroup.books.count) Bücher aus „\(sourceGroup.name)“ werden auf den neuen Reihennamen übertragen. Wenn der Zielname schon existiert, werden beide Reihen automatisch zusammengeführt.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Reihenname", text: $targetName)
                .textFieldStyle(.roundedBorder)

            if !otherSeries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Oder bestehende Reihe auswählen:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(otherSeries) { other in
                                Button {
                                    targetName = other.name
                                } label: {
                                    HStack {
                                        Text(other.name)
                                        Spacer()
                                        Text("\(other.books.count) Bände")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(targetName == other.name ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(height: min(150, CGFloat(otherSeries.count) * 32 + 8))
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Übernehmen") {
                    vm.renameOrMergeSeries(fromKey: sourceGroup.key, toNewName: targetName)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(targetName.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 450)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            targetName = sourceGroup.name
        }
    }
}
