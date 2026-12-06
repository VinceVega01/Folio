import SwiftUI

struct BooksView: View {
    @ObservedObject var vm: LibraryViewModel
    let section: SidebarSection

    private let gridColumns = [
        GridItem(.adaptive(minimum: 145, maximum: 175), spacing: 18, alignment: .top)
    ]

    var body: some View {
        let baseBooks = vm.sectionBaseBooks(for: section)
        let items = vm.filteredBooks(for: section)
        let criteria = vm.filterCriteria(for: section)

        VStack(spacing: 0) {
            if !baseBooks.isEmpty || criteria.isActive {
                filterBar(baseBooks: baseBooks, filteredCount: items.count, criteria: criteria)
                Divider()
            }

            if items.isEmpty {
                emptyState(baseCount: baseBooks.count, criteria: criteria)
            } else if vm.displayMode == .grid {
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: 22) {
                        ForEach(items) { book in
                            let cat = vm.category(for: book.categoryID)
                            BookGridCard(book: book, category: cat, database: vm.database) {
                                vm.editingBook = book
                            }
                            .draggable(LibraryViewModel.dragPayload(forBookID: book.id)) {
                                bookDragPreview(for: book, category: cat)
                            }
                            .contextMenu {
                                bookContextMenu(for: book)
                            }
                        }
                    }
                    .padding(20)
                }
            } else {
                List {
                    ForEach(items) { book in
                        let cat = vm.category(for: book.categoryID)
                        BookListRow(book: book, category: cat, database: vm.database)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                vm.editingBook = book
                            }
                            .draggable(LibraryViewModel.dragPayload(forBookID: book.id)) {
                                bookDragPreview(for: book, category: cat)
                            }
                            .contextMenu {
                                bookContextMenu(for: book)
                            }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .navigationTitle(sectionTitle)
        .navigationSubtitle("\(items.count) \(items.count == 1 ? "Buch" : "Bücher")")
    }

    private var sectionTitle: String {
        switch section {
        case .allBooks: return "Alle Bücher"
        case .needsReview: return "Zu prüfen"
        case .category(let catID): return vm.category(for: catID).name
        case .series: return "Reihen & Staffeln"
        case .missing: return "Fehlende Bände"
        case .statistics: return "Statistik"
        case .help: return "Einstellungen"
        }
    }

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

                // Additional Filters Menu (Publisher, Language, Year, Synopsis, Locked, Multi-copy)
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

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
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

    @ViewBuilder
    private func emptyState(baseCount: Int, criteria: BookFilterCriteria) -> some View {
        let isFiltered = criteria.isActive
        let hasSearch = !vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(spacing: 14) {
            Image(systemName: (hasSearch || isFiltered) ? "magnifyingglass" : "books.vertical")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)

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

                if section == .allBooks && baseCount == 0 {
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
        case .allBooks: return "Dein Bücherregal ist noch leer"
        case .needsReview: return "Alles sauber erkannt"
        case .category(let catID): return "Noch keine Bücher unter „\(vm.category(for: catID).name)“"
        default: return "Keine Einträge"
        }
    }

    private var emptyDescription: String {
        switch section {
        case .allBooks:
            return "Scanne einfach den ersten Buch-Barcode, suche oben rechts online nach Büchern (⌘K) oder tippe eine ISBN ein."
        case .needsReview:
            return "Aktuell warten keine gescannten Barcodes auf eine manuelle Prüfung."
        default:
            return "Sobald du Bücher dieses Typs scannst oder einordnest, erscheinen sie automatisch hier."
        }
    }
}

private struct BookGridCard: View {
    let book: Book
    let category: BookCategory
    let database: BookDatabase
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                CoverImageView(book: book, database: database, category: category, width: 132, height: 192, cornerRadius: 9)
                    .frame(maxWidth: .infinity)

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
                    .fill(isHovered ? Color.primary.opacity(0.05) : Color.clear)
            )
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
    }
}

private struct BookListRow: View {
    let book: Book
    let category: BookCategory
    let database: BookDatabase

    var body: some View {
        HStack(spacing: 12) {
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

            if !book.isbn.isEmpty {
                Text(book.isbn)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            CategoryBadge(category: category, compact: true, isLocked: book.isCategoryLocked)
        }
        .padding(.vertical, 4)
    }
}
