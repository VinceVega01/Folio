import SwiftUI

struct ContentView: View {
    @ObservedObject var vm: LibraryViewModel

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 205, ideal: 230, max: 270)
        } detail: {
            VStack(spacing: 0) {
                if vm.selectedSection != .help {
                    ScanBarView(vm: vm)
                }
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .searchable(text: $vm.searchText, placement: .toolbar, prompt: "Titel, Reihe, Autor, ISBN …")
        .toolbar {
            toolbarContent
        }
        .sheet(item: $vm.editingBook) { book in
            BookDetailSheet(vm: vm, book: book, isNew: false)
        }
        .sheet(isPresented: $vm.isShowingAddManual) {
            BookDetailSheet(
                vm: vm,
                book: Book(isbn: "", title: "", lookupStatus: .manual, source: "Manuell"),
                isNew: true
            )
        }
        .sheet(isPresented: $vm.isShowingBatchImport) {
            BatchImportSheet(vm: vm)
        }
        .sheet(item: $vm.exportDialogFormat) { format in
            ExportDialogSheet(vm: vm, initialFormat: format)
        }
        .sheet(item: $vm.availableUpdate) { release in
            UpdateAvailableSheet(vm: vm, release: release)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $vm.selectedSection) {
            Section("Bibliothek") {
                sidebarRow(
                    title: "Alle Bücher",
                    icon: "books.vertical",
                    count: vm.books.count,
                    tint: .accentColor
                )
                .tag(SidebarSection.allBooks)

                sidebarRow(
                    title: "Reihen & Staffeln",
                    icon: "square.stack.3d.up",
                    count: vm.seriesGroups.count,
                    tint: .indigo
                )
                .tag(SidebarSection.series)

                sidebarRow(
                    title: "Fehlende Bände",
                    icon: "exclamationmark.circle",
                    count: vm.missingEntries.count,
                    tint: vm.missingEntries.isEmpty ? .secondary : .red,
                    highlightBadge: !vm.missingEntries.isEmpty
                )
                .tag(SidebarSection.missing)

                if !vm.reviewBooks.isEmpty {
                    sidebarRow(
                        title: "Zu prüfen",
                        icon: "questionmark.circle",
                        count: vm.reviewBooks.count,
                        tint: .orange,
                        highlightBadge: true
                    )
                    .tag(SidebarSection.needsReview)
                }
            }

            Section("Buchtypen") {
                ForEach(BookType.allCases) { type in
                    sidebarRow(
                        title: type.displayName,
                        icon: type.symbolName,
                        count: vm.count(for: type),
                        tint: type.accentColor
                    )
                    .tag(SidebarSection.bookType(type))
                }
            }

            Section("Support") {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18)
                    Text("Hilfe & Scanner")
                    Spacer()
                }
                .tag(SidebarSection.help)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Divider()
                HStack {
                    Text("\(vm.books.count) Titel · \(vm.seriesGroups.count) Reihen")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .background(.ultraThinMaterial)
        }
    }

    private func sidebarRow(
        title: String,
        icon: String,
        count: Int,
        tint: Color,
        highlightBadge: Bool = false
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(title)
                .lineLimit(1)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(highlightBadge ? tint.opacity(0.18) : Color.primary.opacity(0.07))
                    .foregroundStyle(highlightBadge ? tint : Color.secondary)
                    .clipShape(Capsule())
            }
        }
    }

    // MARK: - Detail Content

    @ViewBuilder
    private var detailContent: some View {
        switch vm.selectedSection {
        case .allBooks, .needsReview, .bookType:
            BooksView(vm: vm, section: vm.selectedSection)
        case .series:
            SeriesView(vm: vm)
        case .missing:
            MissingVolumesView(vm: vm)
        case .help:
            HelpView(vm: vm)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            if case .allBooks = vm.selectedSection {
                displayControls
            } else if case .bookType = vm.selectedSection {
                displayControls
            } else if case .needsReview = vm.selectedSection {
                displayControls
            }

            Button {
                vm.checkForUpdates(userInitiated: true)
            } label: {
                if vm.isCheckingForUpdates {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 16, height: 16)
                } else {
                    Label("Updates", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(vm.isCheckingForUpdates || vm.isInstallingUpdate)
            .help("Auf GitHub nach einer neuen Folio-Version suchen")

            Button {
                vm.isShowingAddManual = true
            } label: {
                Label("Buch manuell", systemImage: "plus")
            }
            .help("Buch ohne Barcode manuell anlegen")

            Menu {
                Button {
                    vm.copyMissingVolumesList()
                } label: {
                    Label("Fehlende Bände kopieren", systemImage: "doc.on.clipboard")
                }
                Button {
                    vm.exportMissingVolumesPanel()
                } label: {
                    Label("Fehlende Bände als Text speichern …", systemImage: "doc.text")
                }
                Divider()
                Button {
                    vm.openExportDialog(format: .numbers)
                } label: {
                    Label("Inventar als Apple Numbers (.numbers) …", systemImage: "chart.bar.doc.horizontal")
                }
                Button {
                    vm.openExportDialog(format: .ods)
                } label: {
                    Label("Inventar als LibreOffice (.ods) …", systemImage: "tablecells.badge.ellipsis")
                }
                Button {
                    vm.openExportDialog(format: .csv)
                } label: {
                    Label("Inventar als CSV exportieren …", systemImage: "tablecells")
                }
                Divider()
                Button {
                    vm.exportJSONBackupPanel()
                } label: {
                    Label("Backup sichern (JSON) …", systemImage: "externaldrive.badge.plus")
                }
                Button {
                    vm.importJSONBackupPanel()
                } label: {
                    Label("Backup wiederherstellen (JSON) …", systemImage: "arrow.down.doc")
                }
                Divider()
                Button {
                    vm.revealDataFolderInFinder()
                } label: {
                    Label("Datenbank im Finder zeigen", systemImage: "folder")
                }
                Button {
                    vm.checkForUpdates(userInitiated: true)
                } label: {
                    Label("Nach Updates suchen …", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(vm.isCheckingForUpdates || vm.isInstallingUpdate)
            } label: {
                Label("Export & Backup", systemImage: "square.and.arrow.up")
            }
            .help("Exportieren, Backup sichern oder Datenbank-Ordner öffnen")
        }
    }

    @ViewBuilder
    private var displayControls: some View {
        Picker("Ansicht", selection: $vm.displayMode) {
            Label("Regal", systemImage: "square.grid.2x2").tag(ViewDisplayMode.grid)
            Label("Liste", systemImage: "list.bullet").tag(ViewDisplayMode.list)
        }
        .pickerStyle(.segmented)
        .frame(width: 96)

        Picker("Sortierung", selection: $vm.sortOption) {
            ForEach(BookSortOption.allCases) { opt in
                Text(opt.rawValue).tag(opt)
            }
        }
        .frame(width: 155)
    }
}
