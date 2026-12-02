import SwiftUI

struct OnlineSearchPopover: View {
    @ObservedObject var vm: LibraryViewModel
    @FocusState private var isSearchFocused: Bool

    private let exampleQueries = ["Harry Potter", "One Piece", "Der Name des Windes", "Dune"]

    var body: some View {
        VStack(spacing: 0) {
            // Header + Search input
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "globe.europe.africa")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("Bücher online suchen & hinzufügen")
                        .font(.system(size: 14, weight: .bold))
                    Spacer()
                    Text("⌘K")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Titel, Reihe, Autor oder ISBN (z. B. harrypotter) …", text: $vm.onlineSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .focused($isSearchFocused)
                        .onSubmit {
                            vm.triggerOnlineSearch(immediate: true)
                        }
                        .onChange(of: vm.onlineSearchQuery) { _, _ in
                            vm.triggerOnlineSearch(immediate: false)
                        }

                    if vm.isSearchingOnline {
                        ProgressView()
                            .controlSize(.small)
                    } else if !vm.onlineSearchQuery.isEmpty {
                        Button {
                            vm.onlineSearchQuery = ""
                            vm.onlineSearchResults = []
                            isSearchFocused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Suche leeren")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isSearchFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.14),
                            lineWidth: 1.2
                        )
                )

                HStack(spacing: 8) {
                    Text("Sprache:")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker("Sprache", selection: $vm.onlineSearchLanguage) {
                        ForEach(OnlineSearchLanguageFilter.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .onChange(of: vm.onlineSearchLanguage) { _, _ in
                        if !vm.onlineSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            vm.triggerOnlineSearch(immediate: true)
                        }
                    }
                }
            }
            .padding(14)

            Divider()

            // Results / Empty state
            Group {
                let trimmed = vm.onlineSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count < 2 {
                    emptyPromptView
                } else if vm.isSearchingOnline && vm.onlineSearchResults.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Suche in DNB, Apple Books & Open Library …")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if vm.onlineSearchResults.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "book.closed")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text("Keine Treffer für „\(trimmed)“")
                            .font(.headline)
                        Text("Versuche einen kürzeren Titel, den Autorennamen oder eine ISBN.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(vm.onlineSearchResults) { item in
                                OnlineSearchResultRow(vm: vm, item: item)
                            }
                        }
                        .padding(12)
                    }
                }
            }

            Divider()

            // Footer hint
            HStack {
                Text("Quellen: DNB · Apple Books · Open Library (+ Wikidata Reihen)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                if !vm.onlineSearchResults.isEmpty {
                    Text("\(vm.onlineSearchResults.count) Vorschläge")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
        .frame(width: 560, height: 520)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isSearchFocused = true
            }
        }
    }

    private var emptyPromptView: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 32))
                .foregroundStyle(Color.accentColor.opacity(0.8))
            Text("Online nach Büchern & Mangas suchen")
                .font(.headline)
            Text("Gib einfach einen Titel, eine Reihe oder eine ISBN ein — du kannst mehrere Treffer direkt hintereinander hinzufügen.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            HStack(spacing: 6) {
                ForEach(exampleQueries, id: \.self) { sample in
                    Button(sample) {
                        vm.onlineSearchQuery = sample
                        vm.triggerOnlineSearch(immediate: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct OnlineSearchResultRow: View {
    @ObservedObject var vm: LibraryViewModel
    let item: OnlineBookSearchResult

    private var existingBook: Book? {
        vm.matchingBookInLibrary(for: item)
    }

    private var isEnriching: Bool {
        vm.addingOnlineResultIDs.contains(item.id)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // Cover thumbnail
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(item.bookType.accentColor.opacity(0.12))
                if let url = URL(string: item.coverURL), !item.coverURL.isEmpty {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            Image(systemName: item.bookType.symbolName)
                                .font(.system(size: 16))
                                .foregroundStyle(item.bookType.accentColor)
                        }
                    }
                } else {
                    Image(systemName: item.bookType.symbolName)
                        .font(.system(size: 16))
                        .foregroundStyle(item.bookType.accentColor)
                }
            }
            .frame(width: 42, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
            )

            // Book info
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    if !item.authors.isEmpty {
                        Text(item.authors)
                            .lineLimit(1)
                    }
                    if !item.publisher.isEmpty {
                        Text("· \(item.publisher)")
                            .lineLimit(1)
                    }
                    if !item.publishedYear.isEmpty {
                        Text("(\(item.publishedYear))")
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

                HStack(spacing: 5) {
                    Text(item.bookType.shortName)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(item.bookType.accentColor.opacity(0.14))
                        .foregroundStyle(item.bookType.accentColor)
                        .clipShape(Capsule())

                    if let vol = item.formattedVolume {
                        Text(vol)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.indigo.opacity(0.14))
                            .foregroundStyle(.indigo)
                            .clipShape(Capsule())
                    }

                    if !item.isbn.isEmpty {
                        Text(ISBNUtils.formatted(item.isbn))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if !item.language.isEmpty {
                        Text(item.language)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.06))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    }

                    Text(item.source)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 8)

            // Add / Already in library action
            if let existing = existingBook {
                HStack(spacing: 6) {
                    if isEnriching {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(
                            existing.quantity > 1 ? "Im Regal (\(existing.quantity)×)" : "Im Regal",
                            systemImage: "checkmark.circle.fill"
                        )
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.green)
                    }

                    if vm.incrementOnDuplicate {
                        Button("+1") {
                            vm.addBookFromOnlineSearch(item)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Weiteres Exemplar hinzufügen")
                    }
                }
            } else {
                Button {
                    vm.addBookFromOnlineSearch(item)
                } label: {
                    Label("Hinzufügen", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    existingBook != nil ? Color.green.opacity(0.28) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
    }
}
