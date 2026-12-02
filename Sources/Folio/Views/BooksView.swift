import SwiftUI

struct BooksView: View {
    @ObservedObject var vm: LibraryViewModel
    let section: SidebarSection

    private let gridColumns = [
        GridItem(.adaptive(minimum: 145, maximum: 175), spacing: 18, alignment: .top)
    ]

    var body: some View {
        let items = vm.filteredBooks(for: section)

        Group {
            if items.isEmpty {
                emptyState
            } else if vm.displayMode == .grid {
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: 22) {
                        ForEach(items) { book in
                            BookGridCard(book: book, database: vm.database) {
                                vm.editingBook = book
                            }
                            .draggable(LibraryViewModel.dragPayload(forBookID: book.id)) {
                                bookDragPreview(for: book)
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
                        BookListRow(book: book, database: vm.database)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                vm.editingBook = book
                            }
                            .draggable(LibraryViewModel.dragPayload(forBookID: book.id)) {
                                bookDragPreview(for: book)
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
        case .bookType(let t): return t.displayName
        case .series: return "Reihen & Staffeln"
        case .missing: return "Fehlende Bände"
        case .statistics: return "Statistik"
        case .help: return "Einstellungen"
        }
    }

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
        Button {
            vm.editingBook = book
        } label: {
            Label("Bearbeiten …", systemImage: "pencil")
        }

        Menu {
            ForEach(vm.orderedBookTypes) { targetType in
                Button {
                    vm.moveBook(id: book.id, toType: targetType)
                } label: {
                    if book.bookType == targetType {
                        Label(targetType.displayName, systemImage: "checkmark")
                    } else {
                        Label(targetType.displayName, systemImage: targetType.symbolName)
                    }
                }
            }
        } label: {
            Label("Kategorie ändern", systemImage: "folder.badge.gearshape")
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

    private func bookDragPreview(for book: Book) -> some View {
        HStack(spacing: 8) {
            CoverImageView(book: book, database: vm.database, width: 28, height: 40, cornerRadius: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(book.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(book.bookType.displayName)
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

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: vm.searchText.isEmpty ? "books.vertical" : "magnifyingglass")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)

            Text(vm.searchText.isEmpty ? emptyHeadline : "Keine Treffer für „\(vm.searchText)“")
                .font(.title3.weight(.semibold))

            Text(vm.searchText.isEmpty ? emptyDescription : "Versuche einen anderen Titel, Autor, Reihentitel oder eine ISBN.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            if vm.searchText.isEmpty && section == .allBooks {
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var emptyHeadline: String {
        switch section {
        case .allBooks: return "Dein Bücherregal ist noch leer"
        case .needsReview: return "Alles sauber erkannt"
        case .bookType(let t): return "Noch keine Bücher unter „\(t.displayName)“"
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
    let database: BookDatabase
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                CoverImageView(book: book, database: database, width: 132, height: 192, cornerRadius: 9)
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
                            .foregroundStyle(book.bookType.accentColor)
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

                    BookTypeBadge(type: book.bookType, compact: true)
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
    let database: BookDatabase

    var body: some View {
        HStack(spacing: 12) {
            CoverImageView(book: book, database: database, width: 36, height: 52, cornerRadius: 4)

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

            BookTypeBadge(type: book.bookType, compact: true)
        }
        .padding(.vertical, 4)
    }
}
