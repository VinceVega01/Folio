import SwiftUI
import AppKit

private struct BookCardFramePreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct BooksView: View {
    @ObservedObject var vm: LibraryViewModel
    let section: SidebarSection

    @State private var cardFrames: [UUID: CGRect] = [:]
    @State private var marqueeStart: CGPoint?
    @State private var marqueeCurrent: CGPoint?
    @State private var marqueePreSelection: Set<UUID> = []
    @State private var marqueeAdditive: Bool = false
    @State private var gridWidth: CGFloat = 800

    private let gridColumns = [
        GridItem(.adaptive(minimum: 145, maximum: 175), spacing: 18, alignment: .top)
    ]

    private var gridColumnsCount: Int {
        max(1, Int((gridWidth - 40 + 18) / (145 + 18)))
    }

    private var activeMarqueeRect: CGRect? {
        guard let start = marqueeStart, let current = marqueeCurrent else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    private var isAnyModalOpen: Bool {
        vm.editingBook != nil
            || vm.synopsisBook != nil
            || vm.isShowingAddCategory
            || vm.editingCategory != nil
            || vm.categoryPendingDeletion != nil
            || vm.isShowingBatchImport
            || vm.isShowingAddManual
            || vm.isShowingOnlineSearch
            || vm.exportDialogFormat != nil
            || vm.availableUpdate != nil
            || vm.isConfirmingBulkDelete
            || vm.isShowingBulkSeriesAssign
    }

    var body: some View {
        let baseBooks = vm.sectionBaseBooks(for: section)
        let items = vm.filteredBooks(for: section)
        let criteria = vm.filterCriteria(for: section)
        let visibleIDs = Set(items.map(\.id))
        let visibleSelectedIDs = vm.selectedBookIDs.intersection(visibleIDs)
        let visibleSelectedBooks = items.filter { visibleSelectedIDs.contains($0.id) }

        ScrollViewReader { scrollProxy in
            VStack(spacing: 0) {
                if !baseBooks.isEmpty || criteria.isActive {
                    filterBar(baseBooks: baseBooks, filteredCount: items.count, criteria: criteria)
                    Divider()
                }

                if !visibleSelectedIDs.isEmpty {
                    bulkActionBar(
                        items: items,
                        selectedIDs: visibleSelectedIDs,
                        selectedBooks: visibleSelectedBooks
                    )
                    Divider()
                }

                if items.isEmpty {
                    emptyState(baseCount: baseBooks.count, criteria: criteria)
                } else if vm.displayMode == .grid {
                    GeometryReader { geo in
                        ScrollView {
                            ZStack(alignment: .topLeading) {
                                Color.clear
                                    .frame(
                                        maxWidth: .infinity,
                                        minHeight: max(300, geo.size.height)
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        vm.clearSelection()
                                    }

                                LazyVGrid(columns: gridColumns, spacing: 22) {
                                    ForEach(items) { book in
                                        let cat = vm.category(for: book.categoryID)
                                        let isSelected = visibleSelectedIDs.contains(book.id)
                                        let isFocused = vm.focusedBookID == book.id

                                        BookGridCard(
                                            book: book,
                                            category: cat,
                                            database: vm.database,
                                            isSelected: isSelected,
                                            isFocused: isFocused,
                                            isAnySelectionActive: !visibleSelectedIDs.isEmpty,
                                            onTapCard: { modifiers, clickCount in
                                                if clickCount >= 2 && !modifiers.contains(.command) && !modifiers.contains(.shift) {
                                                    vm.handleBookClick(book, in: items, modifiers: [])
                                                    vm.editingBook = book
                                                } else {
                                                    vm.handleBookClick(book, in: items, modifiers: modifiers)
                                                }
                                            },
                                            onToggleSelect: {
                                                vm.toggleBookSelection(book)
                                            },
                                            onToggleFavorite: {
                                                vm.toggleFavorite(for: book.id)
                                            }
                                        )
                                        .id(book.id)
                                        .background(
                                            GeometryReader { cardGeo in
                                                Color.clear.preference(
                                                    key: BookCardFramePreferenceKey.self,
                                                    value: [book.id: cardGeo.frame(in: .named("booksGridSpace"))]
                                                )
                                            }
                                        )
                                        .draggable(dragPayloadForBook(book, visibleSelectedIDs: visibleSelectedIDs)) {
                                            dragPreviewForBook(
                                                book,
                                                category: cat,
                                                visibleSelectedIDs: visibleSelectedIDs
                                            )
                                        }
                                        .contextMenu {
                                            if visibleSelectedIDs.count > 1 && isSelected {
                                                bulkContextMenu(for: visibleSelectedBooks)
                                            } else {
                                                bookContextMenu(for: book)
                                            }
                                        }
                                    }
                                }
                                .padding(20)

                                if let rect = activeMarqueeRect {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.14))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1)
                                        )
                                        .frame(width: rect.width, height: rect.height)
                                        .offset(x: rect.minX, y: rect.minY)
                                        .allowsHitTesting(false)
                                }
                            }
                            .coordinateSpace(name: "booksGridSpace")
                            .onPreferenceChange(BookCardFramePreferenceKey.self) { frames in
                                cardFrames = frames
                            }
                            .gesture(marqueeDragGesture(items: items, visibleSelectedIDs: visibleSelectedIDs))
                        }
                        .onAppear { gridWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, newWidth in
                            gridWidth = newWidth
                        }
                    }
                } else {
                    List(selection: $vm.selectedBookIDs) {
                        ForEach(items) { book in
                            let cat = vm.category(for: book.categoryID)
                            let isSelected = visibleSelectedIDs.contains(book.id)
                            BookListRow(
                                book: book,
                                category: cat,
                                database: vm.database,
                                isSelected: isSelected,
                                isAnySelectionActive: !visibleSelectedIDs.isEmpty,
                                onToggleSelect: {
                                    vm.toggleBookSelection(book)
                                },
                                onToggleFavorite: {
                                    vm.toggleFavorite(for: book.id)
                                }
                            )
                            .id(book.id)
                            .tag(book.id)
                            .draggable(dragPayloadForBook(book, visibleSelectedIDs: visibleSelectedIDs)) {
                                dragPreviewForBook(
                                    book,
                                    category: cat,
                                    visibleSelectedIDs: visibleSelectedIDs
                                )
                            }
                        }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                    .contextMenu(forSelectionType: UUID.self) { ids in
                        let resolvedIDs = ids.isEmpty ? visibleSelectedIDs : ids
                        let targetBooks = items.filter { resolvedIDs.contains($0.id) }
                        if targetBooks.count > 1 {
                            bulkContextMenu(for: targetBooks)
                        } else if let single = targetBooks.first {
                            bookContextMenu(for: single)
                        } else if !items.isEmpty {
                            Button {
                                vm.selectAllBooks(in: items)
                            } label: {
                                Label("Alle auswählen", systemImage: "checkmark.circle")
                            }
                        }
                    } primaryAction: { ids in
                        if ids.count == 1, let id = ids.first,
                           let book = items.first(where: { $0.id == id }) {
                            vm.editingBook = book
                        }
                    }
                }
            }
            .background(
                BookSelectionKeyMonitor(
                    isEnabled: !isAnyModalOpen && !items.isEmpty,
                    items: items,
                    selectedIDs: visibleSelectedIDs,
                    displayMode: vm.displayMode,
                    gridColumnsCount: gridColumnsCount,
                    onSelectAll: {
                        vm.selectAllBooks(in: items)
                    },
                    onClearSelection: {
                        vm.clearSelection()
                    },
                    onDeleteSelected: {
                        vm.requestDeleteSelectedBooks()
                    },
                    onEditSingle: { book in
                        vm.editingBook = book
                    },
                    onShowSynopsisSingle: { book in
                        vm.presentSynopsis(for: book)
                    },
                    onMoveSelection: { direction, extend in
                        let cols = vm.displayMode == .grid ? gridColumnsCount : 1
                        if let targetID = vm.moveSelection(direction, in: items, columnsCount: cols, extend: extend) {
                            withAnimation(.easeInOut(duration: 0.12)) {
                                scrollProxy.scrollTo(targetID)
                            }
                        }
                    }
                )
            )
            .onChange(of: items.map(\.id)) { _, newIDs in
                vm.pruneSelection(to: Set(newIDs))
            }
            .alert(
                visibleSelectedIDs.count == 1
                    ? "Buch wirklich löschen?"
                    : "\(visibleSelectedIDs.count) Bücher wirklich löschen?",
                isPresented: $vm.isConfirmingBulkDelete
            ) {
                Button(
                    visibleSelectedIDs.count == 1 ? "Buch löschen" : "\(visibleSelectedIDs.count) Bücher löschen",
                    role: .destructive
                ) {
                    vm.deleteBooks(ids: visibleSelectedIDs)
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Die ausgewählten Bücher werden dauerhaft aus deinem Folio-Inventar entfernt.")
            }
            .sheet(isPresented: $vm.isShowingBulkSeriesAssign) {
                BulkSeriesAssignSheet(
                    vm: vm,
                    targetBooks: visibleSelectedBooks
                )
            }
        }
        .navigationTitle(sectionTitle)
        .navigationSubtitle(navigationSubtitleText(itemCount: items.count, selectedCount: visibleSelectedIDs.count))
    }

    private var sectionTitle: String {
        switch section {
        case .favorites: return "Favoriten"
        case .allBooks: return "Alle Bücher"
        case .needsReview: return "Zu prüfen"
        case .category(let catID): return vm.category(for: catID).name
        case .series: return "Reihen & Staffeln"
        case .missing: return "Fehlende Bände"
        case .statistics: return "Statistik"
        case .help: return "Einstellungen"
        }
    }

    private func navigationSubtitleText(itemCount: Int, selectedCount: Int) -> String {
        let base = "\(itemCount) \(itemCount == 1 ? "Buch" : "Bücher")"
        if selectedCount > 0 {
            return "\(base) · \(selectedCount) ausgewählt"
        }
        return base
    }

    // MARK: - Marquee & Drag Helpers

    private func marqueeDragGesture(items: [Book], visibleSelectedIDs: Set<UUID>) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("booksGridSpace"))
            .onChanged { value in
                if marqueeStart == nil {
                    let mods = NSApp.currentEvent?.modifierFlags ?? []
                    marqueeAdditive = mods.contains(.command) || mods.contains(.shift)
                    marqueePreSelection = marqueeAdditive ? visibleSelectedIDs : []
                    marqueeStart = value.startLocation
                }
                marqueeCurrent = value.location
                let rect = CGRect(
                    x: min(value.startLocation.x, value.location.x),
                    y: min(value.startLocation.y, value.location.y),
                    width: abs(value.location.x - value.startLocation.x),
                    height: abs(value.location.y - value.startLocation.y)
                )
                let hitIDs = cardFrames.compactMap { id, frame in
                    frame.intersects(rect) ? id : nil
                }
                let nextSelection = marqueeAdditive ? marqueePreSelection.union(hitIDs) : Set(hitIDs)
                if nextSelection != vm.selectedBookIDs {
                    vm.selectedBookIDs = nextSelection
                    vm.selectionAnchorBookID = items.first(where: { nextSelection.contains($0.id) })?.id
                    vm.focusedBookID = items.last(where: { nextSelection.contains($0.id) })?.id
                }
            }
            .onEnded { _ in
                marqueeStart = nil
                marqueeCurrent = nil
                marqueePreSelection = []
                marqueeAdditive = false
            }
    }

    private func dragPayloadForBook(_ book: Book, visibleSelectedIDs: Set<UUID>) -> String {
        if visibleSelectedIDs.contains(book.id) && visibleSelectedIDs.count > 1 {
            return LibraryViewModel.dragPayload(forBookIDs: Array(visibleSelectedIDs))
        }
        return LibraryViewModel.dragPayload(forBookID: book.id)
    }

    @ViewBuilder
    private func dragPreviewForBook(
        _ book: Book,
        category: BookCategory,
        visibleSelectedIDs: Set<UUID>
    ) -> some View {
        if visibleSelectedIDs.contains(book.id) && visibleSelectedIDs.count > 1 {
            HStack(spacing: 8) {
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(visibleSelectedIDs.count) ausgewählte Bücher")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Auf Kategorie oder Favoriten ziehen")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1)
            )
        } else {
            bookDragPreview(for: book, category: category)
        }
    }

    // MARK: - Bulk Action Bar

    @ViewBuilder
    private func bulkActionBar(
        items: [Book],
        selectedIDs: Set<UUID>,
        selectedBooks: [Book]
    ) -> some View {
        let allFavorites = !selectedBooks.isEmpty && selectedBooks.allSatisfy(\.isFavorite)
        let anyLockedOrNonStandard = selectedBooks.contains {
            $0.isCategoryLocked || $0.categoryID != vm.standardCategoryID(for: $0)
        }
        let anyUnlocked = selectedBooks.contains { !$0.isCategoryLocked }
        let anyValidISBN = selectedBooks.contains { ISBNUtils.normalize($0.isbn) != nil }

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("\(selectedIDs.count) \(selectedIDs.count == 1 ? "Buch" : "Bücher") ausgewählt")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(Color.accentColor.opacity(0.14))
                .foregroundStyle(Color.accentColor)
                .clipShape(Capsule())

                if selectedIDs.count < items.count {
                    Button("Alle (\(items.count))") {
                        vm.selectAllBooks(in: items)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    vm.clearSelection()
                } label: {
                    Label("Aufheben", systemImage: "xmark")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Divider()
                    .frame(height: 18)
                    .padding(.horizontal, 2)

                Button {
                    vm.setFavorite(!allFavorites, forBookIDs: selectedIDs)
                } label: {
                    Label(
                        allFavorites ? "Aus Favoriten" : "Favorit",
                        systemImage: allFavorites ? "star.slash" : "star.fill"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(allFavorites ? .secondary : Color(red: 0.94, green: 0.65, blue: 0.10))

                Menu {
                    ForEach(vm.orderedCategories) { targetCat in
                        Button {
                            vm.moveBooks(ids: selectedIDs, toCategoryID: targetCat.id)
                        } label: {
                            Label(targetCat.name, systemImage: targetCat.symbolName)
                        }
                    }

                    Divider()

                    if anyLockedOrNonStandard {
                        Button {
                            vm.restoreStandardCategory(forBookIDs: selectedIDs)
                        } label: {
                            Label("Standard-Kategorie wiederherstellen", systemImage: "arrow.uturn.backward")
                        }
                    }

                    if anyUnlocked {
                        Button {
                            vm.setCategoryLocked(true, forBookIDs: selectedIDs)
                        } label: {
                            Label("Kategorie anpinnen", systemImage: "pin")
                        }
                    }

                    if selectedBooks.contains(where: \.isCategoryLocked) {
                        Button {
                            vm.setCategoryLocked(false, forBookIDs: selectedIDs)
                        } label: {
                            Label("Kategorie-Pin entfernen", systemImage: "pin.slash")
                        }
                    }
                } label: {
                    Label("Kategorie", systemImage: "folder.badge.gearshape")
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()

                Button {
                    vm.isShowingBulkSeriesAssign = true
                } label: {
                    Label("Reihe …", systemImage: "square.stack.3d.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if anyValidISBN {
                    Button {
                        vm.refreshMetadata(forBookIDs: selectedIDs)
                    } label: {
                        Label("Online abrufen", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(role: .destructive) {
                    vm.requestDeleteSelectedBooks()
                } label: {
                    Label("Löschen", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.red)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
        }
        .background(Color.accentColor.opacity(0.06))
    }

    // MARK: - Filter Bar

    @ViewBuilder
    private func filterBar(baseBooks: [Book], filteredCount: Int, criteria: BookFilterCriteria) -> some View {
        let titleBinding = Binding<String>(
            get: { vm.filterCriteria(for: section).titleQuery },
            set: { newValue in
                var updated = vm.filterCriteria(for: section)
                updated.titleQuery = newValue
                vm.setFilterCriteria(updated, for: section)
            }
        )

        let authors = distinctAuthors(from: baseBooks)
        let seriesOptions = distinctSeries(from: baseBooks)
        let publishers = distinctValues(from: baseBooks.map(\.publisher))
        let languages = distinctValues(from: baseBooks.map(\.language))
        let years = distinctValues(from: baseBooks.map(\.publishedYear)).sorted(by: >)

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Title quick-filter field
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(criteria.titleQuery.isEmpty ? Color.secondary : Color.accentColor)
                    TextField("Titel filtern …", text: titleBinding)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(width: 145)
                    if !criteria.titleQuery.isEmpty {
                        Button {
                            titleBinding.wrappedValue = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )

                // Book Sort Menu + Direction Toggle directly in filter bar
                let isCustomSort = vm.sortOption != .seriesAndVolume || vm.sortDirection != .ascending
                HStack(spacing: 4) {
                    Menu {
                        ForEach(BookSortOption.allCases) { opt in
                            Button {
                                vm.selectBookSort(opt)
                            } label: {
                                if vm.sortOption == opt {
                                    Label(
                                        "\(opt.displayName) (\(opt.directionLabel(for: vm.sortDirection)))",
                                        systemImage: "checkmark"
                                    )
                                } else {
                                    Label(opt.displayName, systemImage: opt.symbolName)
                                }
                            }
                        }
                    } label: {
                        filterPillLabel(
                            icon: "arrow.up.arrow.down",
                            title: vm.sortOption.displayName,
                            isActive: isCustomSort
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Sortierung wählen (\(vm.sortOption.displayName))")

                    Button {
                        vm.toggleBookSortDirection()
                    } label: {
                        Image(systemName: vm.sortDirection.symbolName)
                            .font(.system(size: 10.5, weight: .bold))
                            .frame(width: 24, height: 22)
                            .background(isCustomSort ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                            .foregroundStyle(isCustomSort ? Color.accentColor : Color.primary)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(isCustomSort ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Reihenfolge: \(vm.sortOption.directionLabel(for: vm.sortDirection)) — Klicken zum Umkehren")
                }

                Divider()
                    .frame(height: 16)

                // Author Menu
                Menu {
                    Button {
                        var updated = vm.filterCriteria(for: section)
                        updated.selectedAuthor = ""
                        vm.setFilterCriteria(updated, for: section)
                    } label: {
                        if criteria.selectedAuthor.isEmpty {
                            Label("Alle Autoren", systemImage: "checkmark")
                        } else {
                            Text("Alle Autoren")
                        }
                    }

                    if !authors.isEmpty {
                        Divider()
                        ForEach(authors, id: \.self) { author in
                            Button {
                                var updated = vm.filterCriteria(for: section)
                                updated.selectedAuthor = author
                                vm.setFilterCriteria(updated, for: section)
                            } label: {
                                if criteria.selectedAuthor == author {
                                    Label(author, systemImage: "checkmark")
                                } else {
                                    Text(author)
                                }
                            }
                        }
                    }
                } label: {
                    filterPillLabel(
                        icon: "person",
                        title: criteria.selectedAuthor.isEmpty ? "Autor" : criteria.selectedAuthor,
                        isActive: !criteria.selectedAuthor.isEmpty
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                // Series / Staffel Menu
                Menu {
                    seriesMenuButton(option: .all, label: "Alle (Reihen & Einzelbände)", current: criteria.seriesFilter)
                    seriesMenuButton(option: .onlySeries, label: "Nur Reihen / Staffeln", current: criteria.seriesFilter)
                    seriesMenuButton(option: .onlyStandalone, label: "Nur Einzelbände", current: criteria.seriesFilter)

                    if !seriesOptions.isEmpty {
                        Divider()
                        ForEach(seriesOptions, id: \.key) { item in
                            seriesMenuButton(
                                option: .specific(key: item.key, name: item.name),
                                label: "\(item.name) (\(item.count))",
                                current: criteria.seriesFilter
                            )
                        }
                    }
                } label: {
                    filterPillLabel(
                        icon: "square.stack.3d.up",
                        title: criteria.seriesFilter == .all ? "Staffel / Reihe" : criteria.seriesFilter.displayLabel,
                        isActive: criteria.seriesFilter != .all
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                // Additional Filters Menu (Publisher, Language, Year, Synopsis, Favorites, Locked, Multi-copy)
                Menu {
                    if !publishers.isEmpty {
                        Menu("Verlag\(criteria.selectedPublisher.isEmpty ? "" : ": \(criteria.selectedPublisher)")") {
                            Button("Alle Verlage") {
                                var u = vm.filterCriteria(for: section)
                                u.selectedPublisher = ""
                                vm.setFilterCriteria(u, for: section)
                            }
                            Divider()
                            ForEach(publishers, id: \.self) { pub in
                                Button {
                                    var u = vm.filterCriteria(for: section)
                                    u.selectedPublisher = pub
                                    vm.setFilterCriteria(u, for: section)
                                } label: {
                                    if criteria.selectedPublisher == pub {
                                        Label(pub, systemImage: "checkmark")
                                    } else {
                                        Text(pub)
                                    }
                                }
                            }
                        }
                    }

                    if !languages.isEmpty {
                        Menu("Sprache\(criteria.selectedLanguage.isEmpty ? "" : ": \(criteria.selectedLanguage)")") {
                            Button("Alle Sprachen") {
                                var u = vm.filterCriteria(for: section)
                                u.selectedLanguage = ""
                                vm.setFilterCriteria(u, for: section)
                            }
                            Divider()
                            ForEach(languages, id: \.self) { lang in
                                Button {
                                    var u = vm.filterCriteria(for: section)
                                    u.selectedLanguage = lang
                                    vm.setFilterCriteria(u, for: section)
                                } label: {
                                    if criteria.selectedLanguage == lang {
                                        Label(lang, systemImage: "checkmark")
                                    } else {
                                        Text(lang)
                                    }
                                }
                            }
                        }
                    }

                    if !years.isEmpty {
                        Menu("Erscheinungsjahr\(criteria.selectedYear.isEmpty ? "" : ": \(criteria.selectedYear)")") {
                            Button("Alle Jahre") {
                                var u = vm.filterCriteria(for: section)
                                u.selectedYear = ""
                                vm.setFilterCriteria(u, for: section)
                            }
                            Divider()
                            ForEach(years, id: \.self) { year in
                                Button {
                                    var u = vm.filterCriteria(for: section)
                                    u.selectedYear = year
                                    vm.setFilterCriteria(u, for: section)
                                } label: {
                                    if criteria.selectedYear == year {
                                        Label(year, systemImage: "checkmark")
                                    } else {
                                        Text(year)
                                    }
                                }
                            }
                        }
                    }

                    Menu("Klappentext") {
                        ForEach(SynopsisFilterOption.allCases) { opt in
                            Button {
                                var u = vm.filterCriteria(for: section)
                                u.synopsisFilter = opt
                                vm.setFilterCriteria(u, for: section)
                            } label: {
                                if criteria.synopsisFilter == opt {
                                    Label(opt.displayName, systemImage: "checkmark")
                                } else {
                                    Text(opt.displayName)
                                }
                            }
                        }
                    }

                    Divider()

                    if section != .favorites {
                        Button {
                            var u = vm.filterCriteria(for: section)
                            u.onlyFavorites.toggle()
                            vm.setFilterCriteria(u, for: section)
                        } label: {
                            if criteria.onlyFavorites {
                                Label("Nur Favoriten", systemImage: "checkmark")
                            } else {
                                Text("Nur Favoriten")
                            }
                        }
                    }

                    Button {
                        var u = vm.filterCriteria(for: section)
                        u.onlyLockedCategory.toggle()
                        vm.setFilterCriteria(u, for: section)
                    } label: {
                        if criteria.onlyLockedCategory {
                            Label("Nur angepinnte Kategorien", systemImage: "checkmark")
                        } else {
                            Text("Nur angepinnte Kategorien")
                        }
                    }

                    Button {
                        var u = vm.filterCriteria(for: section)
                        u.onlyMultipleCopies.toggle()
                        vm.setFilterCriteria(u, for: section)
                    } label: {
                        if criteria.onlyMultipleCopies {
                            Label("Nur Mehrfachexemplare (2×+)", systemImage: "checkmark")
                        } else {
                            Text("Nur Mehrfachexemplare (2×+)")
                        }
                    }
                } label: {
                    filterPillLabel(
                        icon: "slider.horizontal.3",
                        title: criteria.extraFilterCount > 0 ? "Mehr (\(criteria.extraFilterCount))" : "Weitere Filter",
                        isActive: criteria.extraFilterCount > 0
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                if criteria.isActive {
                    Text("\(filteredCount) von \(baseBooks.count)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)

                    Button("Zurücksetzen") {
                        vm.resetFilters(for: section)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5, weight: .medium))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private func filterPillLabel(icon: String, title: String, isActive: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .bold))
                .opacity(0.65)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(isActive ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(isActive ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }

    private func seriesMenuButton(option: SeriesFilterOption, label: String, current: SeriesFilterOption) -> some View {
        Button {
            var updated = vm.filterCriteria(for: section)
            updated.seriesFilter = option
            vm.setFilterCriteria(updated, for: section)
        } label: {
            if current == option {
                Label(label, systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
    }

    private func distinctAuthors(from books: [Book]) -> [String] {
        var set = Set<String>()
        for book in books {
            for token in BookFilterCriteria.authorTokens(from: book.authors) {
                set.insert(token)
            }
        }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private func distinctSeries(from books: [Book]) -> [(key: String, name: String, count: Int)] {
        var map: [String: (name: String, count: Int)] = [:]
        for book in books where book.isPartOfSeries {
            let key = VolumeParser.seriesKey(for: book.trimmedSeriesName)
            guard !key.isEmpty else { continue }
            if let existing = map[key] {
                map[key] = (existing.name, existing.count + 1)
            } else {
                map[key] = (book.trimmedSeriesName, 1)
            }
        }
        return map.map { (key: $0.key, name: $0.value.name, count: $0.value.count) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func distinctValues(from rawValues: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawValues {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }
        return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - Context Menus

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
        Button {
            vm.toggleFavorite(for: book.id)
        } label: {
            Label(
                book.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen",
                systemImage: book.isFavorite ? "star.slash" : "star.fill"
            )
        }

        Button {
            vm.presentSynopsis(for: book)
        } label: {
            Label("Klappentext anzeigen", systemImage: "text.book.closed")
        }

        Button {
            vm.editingBook = book
        } label: {
            Label("Bearbeiten …", systemImage: "pencil")
        }

        Menu {
            ForEach(vm.orderedCategories) { targetCat in
                Button {
                    vm.moveBook(id: book.id, toCategoryID: targetCat.id)
                } label: {
                    if book.categoryID == targetCat.id {
                        Label(targetCat.name, systemImage: "checkmark")
                    } else {
                        Label(targetCat.name, systemImage: targetCat.symbolName)
                    }
                }
            }
        } label: {
            Label("Kategorie ändern", systemImage: "folder.badge.gearshape")
        }

        let standardID = vm.standardCategoryID(for: book)
        let standardCat = vm.category(for: standardID)
        if book.isCategoryLocked || book.categoryID != standardID {
            Button {
                vm.restoreStandardCategory(for: book.id)
            } label: {
                Label("Standard wiederherstellen (\(standardCat.effectiveShortName))", systemImage: "arrow.uturn.backward")
            }
        }

        if book.isCategoryLocked {
            Button {
                vm.setCategoryLocked(false, for: book.id)
            } label: {
                Label("Kategorie-Pin entfernen", systemImage: "pin.slash")
            }
        } else {
            Button {
                vm.setCategoryLocked(true, for: book.id)
            } label: {
                Label("Kategorie anpinnen", systemImage: "pin")
            }
        }

        if !book.isbn.isEmpty {
            Button {
                vm.refreshMetadata(for: book)
            } label: {
                Label("Online-Daten neu abrufen", systemImage: "arrow.clockwise")
            }
            Button {
                ExportService.copyToClipboard(book.isbn)
            } label: {
                Label("ISBN kopieren", systemImage: "doc.on.doc")
            }
        }

        Divider()

        Button(role: .destructive) {
            vm.deleteBook(book)
        } label: {
            Label("Aus Inventar löschen", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func bulkContextMenu(for selectedBooks: [Book]) -> some View {
        let ids = Set(selectedBooks.map(\.id))
        let allFavorites = !selectedBooks.isEmpty && selectedBooks.allSatisfy(\.isFavorite)
        let anyLockedOrNonStandard = selectedBooks.contains {
            $0.isCategoryLocked || $0.categoryID != vm.standardCategoryID(for: $0)
        }
        let anyUnlocked = selectedBooks.contains { !$0.isCategoryLocked }
        let anyValidISBN = selectedBooks.contains { ISBNUtils.normalize($0.isbn) != nil }

        Button {
            vm.setFavorite(!allFavorites, forBookIDs: ids)
        } label: {
            Label(
                allFavorites
                    ? "\(selectedBooks.count) aus Favoriten entfernen"
                    : "\(selectedBooks.count) zu Favoriten hinzufügen",
                systemImage: allFavorites ? "star.slash" : "star.fill"
            )
        }

        Menu {
            ForEach(vm.orderedCategories) { targetCat in
                Button {
                    vm.moveBooks(ids: ids, toCategoryID: targetCat.id)
                } label: {
                    Label(targetCat.name, systemImage: targetCat.symbolName)
                }
            }
        } label: {
            Label("Kategorie für \(selectedBooks.count) Bücher ändern", systemImage: "folder.badge.gearshape")
        }

        if anyLockedOrNonStandard {
            Button {
                vm.restoreStandardCategory(forBookIDs: ids)
            } label: {
                Label("Standard-Kategorie wiederherstellen", systemImage: "arrow.uturn.backward")
            }
        }

        if anyUnlocked {
            Button {
                vm.setCategoryLocked(true, forBookIDs: ids)
            } label: {
                Label("Kategorie anpinnen", systemImage: "pin")
            }
        }

        if selectedBooks.contains(where: \.isCategoryLocked) {
            Button {
                vm.setCategoryLocked(false, forBookIDs: ids)
            } label: {
                Label("Kategorie-Pin entfernen", systemImage: "pin.slash")
            }
        }

        Button {
            vm.selectedBookIDs = ids
            vm.isShowingBulkSeriesAssign = true
        } label: {
            Label("Reihe zuweisen …", systemImage: "square.stack.3d.up")
        }

        if anyValidISBN {
            Button {
                vm.refreshMetadata(forBookIDs: ids)
            } label: {
                Label("Online-Daten neu abrufen", systemImage: "arrow.clockwise")
            }
        }

        Divider()

        Button(role: .destructive) {
            vm.selectedBookIDs = ids
            vm.requestDeleteSelectedBooks()
        } label: {
            Label("\(selectedBooks.count) Bücher löschen …", systemImage: "trash")
        }
    }

    private func bookDragPreview(for book: Book, category: BookCategory) -> some View {
        HStack(spacing: 8) {
            CoverImageView(book: book, database: vm.database, category: category, width: 28, height: 40, cornerRadius: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(book.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(category.name)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.4), lineWidth: 1)
        )
        .frame(maxWidth: 230)
    }

    // MARK: - Empty States

    @ViewBuilder
    private func emptyState(baseCount: Int, criteria: BookFilterCriteria) -> some View {
        let isFiltered = criteria.isActive
        let hasSearch = !vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(spacing: 14) {
            Image(systemName: (hasSearch || isFiltered) ? "magnifyingglass" : (section == .favorites ? "star" : "books.vertical"))
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(section == .favorites && !hasSearch && !isFiltered ? Color(red: 0.94, green: 0.65, blue: 0.10) : .secondary)

            if isFiltered {
                Text("Keine Bücher entsprechen deinen Filtern")
                    .font(.title3.weight(.semibold))
                Text("Passe die Filterkriterien oben an oder setze alle Filter zurück.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Button("Filter zurücksetzen") {
                    vm.resetFilters(for: section)
                }
                .buttonStyle(.borderedProminent)
            } else if hasSearch {
                Text("Keine Treffer für „\(vm.searchText)“")
                    .font(.title3.weight(.semibold))
                Text("Versuche einen anderen Titel, Autor, Reihentitel oder eine ISBN.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                if section != .allBooks && !vm.filteredBooks(for: .allBooks).isEmpty {
                    Button("In „Alle Bücher“ anzeigen") {
                        vm.selectedSection = .allBooks
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                Text(emptyHeadline)
                    .font(.title3.weight(.semibold))

                Text(emptyDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)

                if section == .favorites && baseCount == 0 && !vm.books.isEmpty {
                    Button("Zu „Alle Bücher“") {
                        vm.selectedSection = .allBooks
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                } else if section == .allBooks && baseCount == 0 {
                    HStack(spacing: 10) {
                        Button {
                            NotificationCenter.default.post(name: .folioFocusScanner, object: nil)
                        } label: {
                            Label("ISBN scannen / eingeben", systemImage: "barcode.viewfinder")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            vm.isShowingBatchImport = true
                        } label: {
                            Label("Stapel-Import", systemImage: "tray.and.arrow.down")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            vm.selectedSection = .help
                        } label: {
                            Label("Scanner-Hilfe", systemImage: "questionmark.circle")
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var emptyHeadline: String {
        switch section {
        case .favorites: return "Noch keine Favoriten"
        case .allBooks: return "Dein Bücherregal ist noch leer"
        case .needsReview: return "Alles sauber erkannt"
        case .category(let catID): return "Noch keine Bücher unter „\(vm.category(for: catID).name)“"
        default: return "Keine Einträge"
        }
    }

    private var emptyDescription: String {
        switch section {
        case .favorites:
            return "Markiere deine Lieblingsbücher mit dem Stern-Symbol, per Rechtsklick oder ziehe Bücher direkt auf „Favoriten“ in der Seitenleiste."
        case .allBooks:
            return "Scanne einfach den ersten Buch-Barcode, suche oben rechts online nach Büchern (⌘K) oder tippe eine ISBN ein."
        case .needsReview:
            return "Aktuell warten keine gescannten Barcodes auf eine manuelle Prüfung."
        default:
            return "Sobald du Bücher dieses Typs scannst oder einordnest, erscheinen sie automatisch hier."
        }
    }
}

// MARK: - Grid Card

private struct BookGridCard: View {
    let book: Book
    let category: BookCategory
    let database: BookDatabase
    let isSelected: Bool
    let isFocused: Bool
    let isAnySelectionActive: Bool
    let onTapCard: (NSEvent.ModifierFlags, Int) -> Void
    let onToggleSelect: () -> Void
    let onToggleFavorite: () -> Void

    @State private var isHovered = false

    private static let starGold = Color(red: 0.96, green: 0.72, blue: 0.14)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                CoverImageView(book: book, database: database, category: category, width: 132, height: 192, cornerRadius: 9)
                    .frame(maxWidth: .infinity)

                // Top-left selection checkbox
                VStack {
                    HStack {
                        if isSelected || isHovered || isAnySelectionActive {
                            Button(action: onToggleSelect) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.white.opacity(0.92))
                                    .background(
                                        Circle()
                                            .fill(isSelected ? Color.white : Color.black.opacity(0.45))
                                            .padding(2)
                                    )
                                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                            }
                            .buttonStyle(.plain)
                            .help(isSelected ? "Auswahl aufheben" : "Buch markieren")
                        }
                        Spacer()
                    }
                    Spacer()
                }
                .padding(6)

                // Bottom-left favorite star
                VStack {
                    Spacer()
                    HStack {
                        if book.isFavorite || isHovered {
                            Button(action: onToggleFavorite) {
                                Image(systemName: book.isFavorite ? "star.fill" : "star")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(book.isFavorite ? Self.starGold : Color.white.opacity(0.92))
                                    .padding(5)
                                    .background(Color.black.opacity(book.isFavorite ? 0.62 : 0.45))
                                    .clipShape(Circle())
                                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                            }
                            .buttonStyle(.plain)
                            .help(book.isFavorite ? "Aus Favoriten entfernen" : "Als Favorit markieren")
                        }
                        Spacer()
                    }
                }
                .padding(6)

                // Top-right volume / quantity / status badges
                VStack(alignment: .trailing, spacing: 4) {
                    if let vol = book.compactVolumeLabel {
                        Text(vol)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial)
                            .background(Color.black.opacity(0.45))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                    if book.quantity > 1 {
                        Text("\(book.quantity)×")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                    if book.lookupStatus == .needsReview {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.yellow)
                            .padding(4)
                            .background(Color.black.opacity(0.65))
                            .clipShape(Circle())
                    } else if book.lookupStatus == .pending {
                        ProgressView()
                            .controlSize(.small)
                            .padding(4)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
                }
                .padding(6)
            }

            VStack(alignment: .leading, spacing: 3) {
                if book.isPartOfSeries {
                    Text(book.trimmedSeriesName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(category.accentColor)
                        .lineLimit(1)
                }

                Text(book.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !book.authors.isEmpty {
                    Text(book.authors)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                CategoryBadge(category: category, compact: true, isLocked: book.isCategoryLocked)
                    .padding(.top, 2)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    isSelected
                        ? Color.accentColor.opacity(0.12)
                        : (isHovered ? Color.primary.opacity(0.05) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.accentColor
                        : (isFocused ? Color.accentColor.opacity(0.55) : Color.clear),
                    lineWidth: isSelected ? 2.2 : 1.5
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            let event = NSApp.currentEvent
            let modifiers = event?.modifierFlags ?? []
            let clickCount = event?.clickCount ?? 1
            onTapCard(modifiers, clickCount)
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - List Row

private struct BookListRow: View {
    let book: Book
    let category: BookCategory
    let database: BookDatabase
    let isSelected: Bool
    let isAnySelectionActive: Bool
    let onToggleSelect: () -> Void
    let onToggleFavorite: () -> Void

    @State private var isHovered = false
    private static let starGold = Color(red: 0.94, green: 0.65, blue: 0.10)

    var body: some View {
        HStack(spacing: 10) {
            if isSelected || isHovered || isAnySelectionActive {
                Button(action: onToggleSelect) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.75))
                }
                .buttonStyle(.plain)
                .frame(width: 18)
            }

            CoverImageView(book: book, database: database, category: category, width: 36, height: 52, cornerRadius: 4)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(book.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if let vol = book.compactVolumeLabel {
                        Text(vol)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.14))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                    if book.quantity > 1 {
                        Text("\(book.quantity)×")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    if book.lookupStatus == .needsReview {
                        Label("Prüfen", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                }

                HStack(spacing: 8) {
                    if !book.authors.isEmpty {
                        Text(book.authors)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if book.isPartOfSeries {
                        Text("· Reihe: \(book.trimmedSeriesName)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !book.publisher.isEmpty {
                        Text("· \(book.publisher)")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            Button(action: onToggleFavorite) {
                Image(systemName: book.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(book.isFavorite ? Self.starGold : Color.secondary.opacity(isHovered ? 0.75 : 0.25))
            }
            .buttonStyle(.plain)
            .help(book.isFavorite ? "Aus Favoriten entfernen" : "Als Favorit markieren")

            if !book.isbn.isEmpty {
                Text(book.isbn)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            CategoryBadge(category: category, compact: true, isLocked: book.isCategoryLocked)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Bulk Series Assignment Sheet

private struct BulkSeriesAssignSheet: View {
    @ObservedObject var vm: LibraryViewModel
    let targetBooks: [Book]
    @Environment(\.dismiss) private var dismiss

    @State private var seriesName: String = ""

    var body: some View {
        let existingSeries = vm.seriesGroups.map(\.name)
        let targetIDs = Set(targetBooks.map(\.id))
        let anyHasSeries = targetBooks.contains(where: \.isPartOfSeries)

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Reihe zuweisen")
                    .font(.title3.weight(.bold))
                Text("\(targetBooks.count) ausgewählte \(targetBooks.count == 1 ? "Buch" : "Bücher")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                TextField("Reihenname eingeben …", text: $seriesName)
                    .textFieldStyle(.roundedBorder)

                if !existingSeries.isEmpty {
                    Menu {
                        ForEach(existingSeries, id: \.self) { name in
                            Button(name) {
                                seriesName = name
                            }
                        }
                    } label: {
                        Label("Vorhandene Reihe übernehmen", systemImage: "square.stack.3d.up")
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                }
            }

            HStack {
                if anyHasSeries {
                    Button("Reihe entfernen", role: .destructive) {
                        vm.assignSeriesName("", forBookIDs: targetIDs)
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button("Abbrechen") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Zuweisen") {
                    vm.assignSeriesName(seriesName, forBookIDs: targetIDs)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(seriesName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 420)
        .onAppear {
            let distinct = Set(targetBooks.map(\.trimmedSeriesName).filter { !$0.isEmpty })
            if distinct.count == 1, let only = distinct.first {
                seriesName = only
            }
        }
    }
}

// MARK: - Keyboard Selection Monitor

private struct BookSelectionKeyMonitor: NSViewRepresentable {
    var isEnabled: Bool
    var items: [Book]
    var selectedIDs: Set<UUID>
    var displayMode: ViewDisplayMode
    var gridColumnsCount: Int
    var onSelectAll: () -> Void
    var onClearSelection: () -> Void
    var onDeleteSelected: () -> Void
    var onEditSingle: (Book) -> Void
    var onShowSynopsisSingle: (Book) -> Void
    var onMoveSelection: (SelectionDirection, Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        context.coordinator.startMonitoring()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.parent = self
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopMonitoring()
    }

    final class Coordinator {
        var parent: BookSelectionKeyMonitor
        weak var hostView: NSView?
        private var monitor: Any?

        init(parent: BookSelectionKeyMonitor) {
            self.parent = parent
        }

        func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handle(event: event)
            }
        }

        func stopMonitoring() {
            if let monitor = monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handle(event: NSEvent) -> NSEvent? {
            guard parent.isEnabled,
                  let hostWindow = hostView?.window,
                  event.window == hostWindow else {
                return event
            }

            if hostWindow.attachedSheet != nil {
                return event
            }
            if hostWindow.firstResponder is NSTextView {
                return event
            }

            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])

            // Cmd+A: Select all visible books
            if event.keyCode == 0 && mods == .command {
                DispatchQueue.main.async {
                    self.parent.onSelectAll()
                }
                return nil
            }

            // Esc: Clear selection
            if event.keyCode == 53 && mods.isEmpty && !parent.selectedIDs.isEmpty {
                DispatchQueue.main.async {
                    self.parent.onClearSelection()
                }
                return nil
            }

            // Backspace / Cmd+Backspace / Forward-Delete: Delete selected books
            if (event.keyCode == 51 || event.keyCode == 117)
                && (mods.isEmpty || mods == .command)
                && !parent.selectedIDs.isEmpty {
                DispatchQueue.main.async {
                    self.parent.onDeleteSelected()
                }
                return nil
            }

            // Return / Numpad Enter: Edit single selected book
            if (event.keyCode == 36 || event.keyCode == 76)
                && mods.isEmpty
                && parent.selectedIDs.count == 1,
               let singleID = parent.selectedIDs.first,
               let book = parent.items.first(where: { $0.id == singleID }) {
                DispatchQueue.main.async {
                    self.parent.onEditSingle(book)
                }
                return nil
            }

            // Space: Quick Look synopsis for single selected book
            if event.keyCode == 49
                && mods.isEmpty
                && parent.selectedIDs.count == 1,
               let singleID = parent.selectedIDs.first,
               let book = parent.items.first(where: { $0.id == singleID }) {
                DispatchQueue.main.async {
                    self.parent.onShowSynopsisSingle(book)
                }
                return nil
            }

            // Arrow keys (with optional Shift)
            let arrowDirection: SelectionDirection?
            switch event.keyCode {
            case 123: arrowDirection = .left
            case 124: arrowDirection = .right
            case 125: arrowDirection = .down
            case 126: arrowDirection = .up
            default: arrowDirection = nil
            }

            if let direction = arrowDirection, mods.subtracting(.shift).isEmpty {
                // In List mode when NSTableView already owns focus, let macOS native table navigation handle Up/Down
                if parent.displayMode == .list, hostWindow.firstResponder is NSTableView {
                    return event
                }
                let extend = mods.contains(.shift)
                DispatchQueue.main.async {
                    self.parent.onMoveSelection(direction, extend)
                }
                return nil
            }

            return event
        }
    }
}
