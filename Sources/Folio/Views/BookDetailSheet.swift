import SwiftUI
import AppKit

struct BookDetailSheet: View {
    @ObservedObject var vm: LibraryViewModel
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Book
    @State private var volumeStartText: String
    @State private var volumeEndText: String
    @State private var pageCountText: String
    @State private var isLoadingSynopsis: Bool = false
    @State private var synopsisStatusMessage: String?
    @State private var didManuallyToggleLock: Bool = false
    private let initialCategoryID: String

    init(vm: LibraryViewModel, book: Book, isNew: Bool) {
        self.vm = vm
        self.isNew = isNew
        self.initialCategoryID = book.categoryID
        _draft = State(initialValue: book)
        _volumeStartText = State(initialValue: book.volumeNumber.map(Book.formatNumber) ?? "")
        _volumeEndText = State(initialValue: book.volumeEndNumber.map(Book.formatNumber) ?? "")
        _pageCountText = State(initialValue: book.pageCount.map(String.init) ?? "")
    }

    private var parsedStartVolume: Double? {
        Double(volumeStartText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private var parsedEndVolume: Double? {
        Double(volumeEndText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private var volumePreviewBadge: String {
        guard let start = parsedStartVolume else { return "Einzelband" }
        let s = Book.formatNumber(start)
        if let end = parsedEndVolume, end > start {
            return "Band \(s)–\(Book.formatNumber(end)) (Sammelband)"
        }
        return "Band \(s)"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            let draftCategory = vm.category(for: draft.categoryID)
            HStack(spacing: 14) {
                CoverImageView(book: draft, database: vm.database, category: draftCategory, width: 64, height: 92, cornerRadius: 7)

                VStack(alignment: .leading, spacing: 5) {
                    Text(isNew ? "Neues Buch anlegen" : (draft.title.isEmpty ? "Buch bearbeiten" : draft.title))
                        .font(.title3.weight(.bold))
                        .lineLimit(2)

                    HStack(spacing: 8) {
                        CategoryBadge(category: draftCategory, isLocked: draft.isCategoryLocked)
                        if !draft.source.isEmpty {
                            Text("Quelle: \(draft.source)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            draft.isFavorite.toggle()
                        } label: {
                            Label(
                                draft.isFavorite ? "Favorit" : "Als Favorit",
                                systemImage: draft.isFavorite ? "star.fill" : "star"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(draft.isFavorite ? Color(red: 0.94, green: 0.65, blue: 0.10) : .secondary)

                        Button("Cover wählen …") {
                            chooseCoverImage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if !draft.isbn.isEmpty && !isNew {
                            Button {
                                vm.refreshMetadata(for: draft)
                                dismiss()
                            } label: {
                                Label("Online neu abrufen", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                Spacer()
            }
            .padding(20)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Scrollable cleanly laid-out macOS editor with visible bordered fields
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Section 1: Grunddaten
                    editorSection(title: "Grunddaten") {
                        labeledField("Titel") {
                            TextField("", text: $draft.title)
                                .textFieldStyle(.roundedBorder)
                        }
                        labeledField("Untertitel") {
                            TextField("", text: $draft.subtitle)
                                .textFieldStyle(.roundedBorder)
                        }
                        labeledField("Autor / Mangaka") {
                            TextField("", text: $draft.authors)
                                .textFieldStyle(.roundedBorder)
                        }
                        labeledField("Kategorie") {
                            HStack(spacing: 10) {
                                Picker("", selection: $draft.categoryID) {
                                    ForEach(vm.orderedCategories) { cat in
                                        Label(cat.name, systemImage: cat.symbolName).tag(cat.id)
                                    }
                                    if !vm.orderedCategories.contains(where: { $0.id == draft.categoryID }) {
                                        let missingCat = vm.category(for: draft.categoryID)
                                        Label(missingCat.name, systemImage: missingCat.symbolName).tag(missingCat.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .onChange(of: draft.categoryID) { _, newValue in
                                    let stdID = vm.standardCategoryID(for: draft)
                                    draft.isCategoryLocked = (newValue != stdID)
                                    didManuallyToggleLock = false
                                }

                                Toggle(isOn: Binding(
                                    get: { draft.isCategoryLocked },
                                    set: { newVal in
                                        didManuallyToggleLock = true
                                        draft.isCategoryLocked = newVal
                                    }
                                )) {
                                    Image(systemName: draft.isCategoryLocked ? "pin.fill" : "pin")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(draft.isCategoryLocked ? Color.accentColor : .secondary)
                                }
                                .toggleStyle(.checkbox)
                                .fixedSize()
                                .help(draft.isCategoryLocked
                                    ? "Kategorie angepinnt – wird bei automatischen Abrufen nicht geändert"
                                    : "Kategorie anpinnen, damit sie nicht automatisch geändert wird")
                            }
                        }

                        let standardID = vm.standardCategoryID(for: draft)
                        let standardCat = vm.category(for: standardID)
                        if draft.isCategoryLocked || draft.categoryID != standardID {
                            HStack {
                                Spacer()
                                Button {
                                    didManuallyToggleLock = true
                                    draft.categoryID = standardID
                                    draft.isCategoryLocked = false
                                } label: {
                                    Label("Standard wiederherstellen (\(standardCat.effectiveShortName))", systemImage: "arrow.uturn.backward")
                                        .font(.system(size: 11.5))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }

                    // Section 2: Reihe & Band (Von – Bis)
                    editorSection(title: "Reihe & Band") {
                        labeledField("Reihenname") {
                            HStack(spacing: 6) {
                                TextField("", text: $draft.seriesName)
                                    .textFieldStyle(.roundedBorder)
                                if !existingSeriesNames.isEmpty {
                                    Menu {
                                        ForEach(existingSeriesNames, id: \.self) { name in
                                            Button(name) {
                                                draft.seriesName = name
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "chevron.down.circle")
                                            .font(.system(size: 15, weight: .regular))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 24, height: 24)
                                            .contentShape(Rectangle())
                                    }
                                    .menuStyle(.borderlessButton)
                                    .menuIndicator(.hidden)
                                    .fixedSize()
                                    .help("Bestehende Reihe übernehmen")
                                }
                            }
                        }

                        // Explicit, clearly visible Von – Bis range boxes
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Band (Von)")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    HStack(spacing: 4) {
                                        TextField("", text: $volumeStartText)
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                            .frame(width: 84)
                                        Stepper("", value: Binding(
                                            get: { Int((parsedStartVolume ?? 0).rounded(.down)) },
                                            set: { newVal in
                                                volumeStartText = String(max(0, newVal))
                                            }
                                        ), in: 0...500)
                                        .labelsHidden()
                                    }
                                }

                                Text("–")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 18)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Bis Band (optional)")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    HStack(spacing: 4) {
                                        TextField("", text: $volumeEndText)
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                            .frame(width: 84)
                                        Stepper("", value: Binding(
                                            get: {
                                                let minVal = Int((parsedStartVolume ?? 1).rounded(.down))
                                                return Int((parsedEndVolume ?? Double(minVal)).rounded(.down))
                                            },
                                            set: { newVal in
                                                volumeEndText = String(max(1, newVal))
                                            }
                                        ), in: 1...500)
                                        .labelsHidden()
                                    }
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 4) {
                                    Text("Vorschau")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    HStack(spacing: 6) {
                                        Text(volumePreviewBadge)
                                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.accentColor.opacity(0.14))
                                            .foregroundStyle(Color.accentColor)
                                            .clipShape(Capsule())

                                        if !volumeStartText.isEmpty || !volumeEndText.isEmpty {
                                            Button {
                                                volumeStartText = ""
                                                volumeEndText = ""
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                            .help("Bandnummer zurücksetzen")
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.03))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            )

                            Text("Bei einzelnen Bänden nur „Band (Von)“ ausfüllen. Bei Doppel- oder Sammelbänden zusätzlich „Bis Band“ angeben — alle Bände dazwischen zählen dann als vorhanden.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // Section 3: Details & ISBN
                    editorSection(title: "Details & ISBN") {
                        HStack(spacing: 12) {
                            labeledField("ISBN") {
                                TextField("", text: $draft.isbn)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 13, design: .monospaced))
                            }
                            labeledField("Verlag") {
                                TextField("", text: $draft.publisher)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }

                        HStack(spacing: 12) {
                            labeledField("Jahr") {
                                TextField("", text: $draft.publishedYear)
                                    .textFieldStyle(.roundedBorder)
                            }
                            labeledField("Sprache") {
                                TextField("", text: $draft.language)
                                    .textFieldStyle(.roundedBorder)
                            }
                            labeledField("Seiten") {
                                TextField("", text: $pageCountText)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }

                        HStack {
                            Text("Exemplare im Regal:")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("\(draft.quantity)")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Stepper("", value: $draft.quantity, in: 1...99)
                                .labelsHidden()
                            Spacer()
                        }
                    }

                    // Section 4: Klappentext / Kurzbeschreibung
                    editorSection(title: "Klappentext / Kurzbeschreibung") {
                        HStack {
                            Text("Kurze Inhaltsangabe (wird bei Rechtsklick → „Klappentext anzeigen“ gezeigt)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                fetchSynopsisForDraft()
                            } label: {
                                HStack(spacing: 4) {
                                    if isLoadingSynopsis {
                                        ProgressView().controlSize(.small).scaleEffect(0.72)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                    }
                                    Text("Online laden")
                                }
                                .font(.system(size: 11.5))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isLoadingSynopsis || (draft.title.trimmingCharacters(in: .whitespaces).isEmpty && draft.isbn.trimmingCharacters(in: .whitespaces).isEmpty))
                        }

                        TextEditor(text: $draft.synopsis)
                            .font(.system(size: 12.5))
                            .frame(minHeight: 88, maxHeight: 140)
                            .padding(4)
                            .background(Color(nsColor: .textBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                            )

                        if let msg = synopsisStatusMessage {
                            Text(msg)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Section 5: Notiz
                    editorSection(title: "Notiz") {
                        TextField("", text: $draft.notes)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                .padding(20)
            }

            Divider()

            // Footer actions
            HStack {
                if !isNew {
                    Button(role: .destructive) {
                        vm.deleteBook(draft)
                        dismiss()
                    } label: {
                        Label("Löschen", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button("Abbrechen") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(isNew ? "Hinzufügen" : "Speichern") {
                    saveChanges()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 580, height: 650)
    }

    private func editorSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func labeledField<Content: View>(_ label: String, @ViewBuilder field: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            field()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var existingSeriesNames: [String] {
        vm.seriesGroups.map(\.name)
    }

    private func saveChanges() {
        var updated = draft
        updated.title = updated.title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.seriesName = VolumeParser.cleanSeriesName(updated.seriesName)

        let cleanISBN = ISBNUtils.normalize(updated.isbn) ?? updated.isbn.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.isbn = cleanISBN

        updated.volumeNumber = parsedStartVolume
        if let endVal = parsedEndVolume, let startVal = updated.volumeNumber, endVal > startVal {
            updated.volumeEndNumber = endVal
        } else {
            updated.volumeEndNumber = nil
        }

        updated.pageCount = Int(pageCountText.trimmingCharacters(in: .whitespaces))
        if updated.defaultCategoryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.defaultCategoryID = LibraryViewModel.inferredDefaultCategoryID(for: updated)
        }
        if updated.categoryID != initialCategoryID && !didManuallyToggleLock {
            updated.isCategoryLocked = (updated.categoryID != vm.standardCategoryID(for: updated))
        }
        updated.synopsis = updated.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated.lookupStatus == .needsReview || updated.lookupStatus == .pending {
            updated.lookupStatus = .manual
        }
        vm.saveBook(updated)

        if updated.isPartOfSeries {
            vm.scheduleAutoSeriesTotalIfNeeded(
                seriesName: updated.trimmedSeriesName,
                author: updated.authors,
                bookType: updated.bookType
            )
        }
    }

    private func fetchSynopsisForDraft() {
        isLoadingSynopsis = true
        synopsisStatusMessage = nil
        let isbn = draft.isbn
        let title = draft.title
        let author = draft.authors
        let language = draft.language
        let service = vm.synopsisService
        Task {
            let fetched = await service.fetchSynopsis(isbn: isbn, title: title, author: author, language: language)
            await MainActor.run {
                isLoadingSynopsis = false
                if let text = fetched, !text.isEmpty {
                    draft.synopsis = text
                    synopsisStatusMessage = "Klappentext geladen."
                } else {
                    synopsisStatusMessage = "Kein Klappentext online gefunden."
                }
            }
        }
    }

    private func chooseCoverImage() {
        let panel = NSOpenPanel()
        panel.title = "Cover-Bild auswählen"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            let key = draft.isbn.isEmpty ? draft.id.uuidString : draft.isbn
            if let filename = vm.database.saveCoverData(data, forISBN: key) {
                draft.coverFilename = filename
            }
        }
    }
}
