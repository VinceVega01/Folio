import SwiftUI

struct BookSynopsisSheet: View {
    @ObservedObject var vm: LibraryViewModel
    let initialBook: Book
    @Environment(\.dismiss) private var dismiss

    @State private var isEditing: Bool = false
    @State private var draftText: String = ""

    init(vm: LibraryViewModel, book: Book) {
        self.vm = vm
        self.initialBook = book
        _draftText = State(initialValue: book.synopsis)
    }

    private var currentBook: Book {
        vm.books.first(where: { $0.id == initialBook.id }) ?? initialBook
    }

    private var currentSynopsis: String {
        currentBook.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var bookCategory: BookCategory {
        vm.category(for: currentBook.categoryID)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 14) {
                CoverImageView(
                    book: currentBook,
                    database: vm.database,
                    category: bookCategory,
                    width: 60,
                    height: 88,
                    cornerRadius: 7
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(currentBook.title)
                        .font(.title3.weight(.bold))
                        .lineLimit(2)

                    if !currentBook.subtitle.isEmpty {
                        Text(currentBook.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if !currentBook.authors.isEmpty {
                        Text(currentBook.authors)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        CategoryBadge(
                            category: bookCategory,
                            compact: true,
                            isLocked: currentBook.isCategoryLocked
                        )

                        if currentBook.isPartOfSeries {
                            let volText = currentBook.compactVolumeLabel.map { " · \($0)" } ?? ""
                            Text("\(currentBook.trimmedSeriesName)\(volText)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                        }
                    }
                }

                Spacer()
            }
            .padding(18)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Content
            Group {
                if isEditing {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Klappentext / Kurzbeschreibung bearbeiten")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)

                        TextEditor(text: $draftText)
                            .font(.system(size: 13))
                            .padding(6)
                            .background(Color(nsColor: .textBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                            )

                        HStack {
                            Spacer()
                            Button("Abbrechen") {
                                draftText = currentBook.synopsis
                                isEditing = false
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("Speichern") {
                                vm.saveSynopsis(draftText, for: currentBook.id)
                                isEditing = false
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(18)
                } else if vm.isFetchingSynopsis {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Suche Klappentext (DNB / Apple Books / Google Books) …")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
                } else if !currentSynopsis.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Worum es in diesem Buch geht", systemImage: "text.book.closed")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(.secondary)

                            Text(currentSynopsis)
                                .font(.system(size: 13.5))
                                .lineSpacing(4.5)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(16)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                        .padding(18)
                    }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "text.book.closed")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("Noch kein Klappentext vorhanden")
                            .font(.headline)
                        Text(vm.synopsisFetchError ?? "Lade die Kurzbeschreibung automatisch aus Online-Katalogen oder trage selbst eine kurze Inhaltsangabe ein.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 340)

                        HStack(spacing: 10) {
                            Button {
                                vm.fetchSynopsis(for: currentBook, force: true)
                            } label: {
                                Label("Online suchen", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button {
                                draftText = currentBook.synopsis
                                isEditing = true
                            } label: {
                                Label("Selbst schreiben", systemImage: "pencil")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
                }
            }

            Divider()

            // Footer
            HStack(spacing: 8) {
                Button {
                    isEditing = false
                    vm.fetchSynopsis(for: currentBook, force: true)
                } label: {
                    Label("Online neu laden", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vm.isFetchingSynopsis)

                if !isEditing {
                    Button {
                        draftText = currentBook.synopsis
                        isEditing = true
                    } label: {
                        Label("Bearbeiten", systemImage: "pencil")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if !currentSynopsis.isEmpty {
                    Button {
                        ExportService.copyToClipboard(currentSynopsis)
                    } label: {
                        Label("Kopieren", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                Button("Schließen") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
            }
            .padding(14)
        }
        .frame(width: 520, height: 460)
        .onChange(of: currentBook.synopsis) { _, newValue in
            if !isEditing {
                draftText = newValue
            }
        }
    }
}
