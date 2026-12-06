import SwiftUI

struct CategoryEditorSheet: View {
    @ObservedObject var vm: LibraryViewModel
    let editing: BookCategory?
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var symbolName: String
    @State private var colorKey: CategoryColorKey

    init(vm: LibraryViewModel, editing: BookCategory?) {
        self.vm = vm
        self.editing = editing
        _name = State(initialValue: editing?.name ?? "")
        _symbolName = State(initialValue: editing?.symbolName ?? "star.fill")
        _colorKey = State(initialValue: editing?.colorKey ?? .blue)
    }

    private var previewCategory: BookCategory {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return BookCategory(
            id: editing?.id ?? "preview",
            name: trimmed.isEmpty ? "Neue Kategorie" : trimmed,
            shortName: trimmed.isEmpty ? "Neue Kategorie" : trimmed,
            symbolName: symbolName,
            colorKey: colorKey,
            isBuiltIn: editing?.isBuiltIn ?? false
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(editing == nil ? "Eigene Kategorie hinzufügen" : "Kategorie bearbeiten")
                        .font(.title3.weight(.bold))
                    Text("Wähle Name, Farbe und Symbol für die Seitenleiste.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                CategoryBadge(category: previewCategory)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("z. B. Artbooks, Fachbücher, Favoriten …", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Farbe")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                    ForEach(CategoryColorKey.allCases) { key in
                        Button {
                            colorKey = key
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(key.color)
                                    .frame(width: 12, height: 12)
                                Text(key.displayName)
                                    .font(.system(size: 11, weight: colorKey == key ? .bold : .regular))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 6)
                            .background(colorKey == key ? key.color.opacity(0.16) : Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(colorKey == key ? key.color : Color.clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Symbol")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 8), count: 8), spacing: 8) {
                    ForEach(BookCategory.curatedSymbols, id: \.self) { sym in
                        Button {
                            symbolName = sym
                        } label: {
                            Image(systemName: sym)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(symbolName == sym ? colorKey.color : .secondary)
                                .frame(width: 34, height: 30)
                                .background(symbolName == sym ? colorKey.color.opacity(0.16) : Color.primary.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(symbolName == sym ? colorKey.color : Color.clear, lineWidth: 1.5)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Abbrechen") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(editing == nil ? "Hinzufügen" : "Speichern") {
                    if var existing = editing {
                        existing.name = name
                        existing.symbolName = symbolName
                        existing.colorKey = colorKey
                        vm.updateCategory(existing)
                    } else {
                        vm.addCustomCategory(name: name, symbolName: symbolName, colorKey: colorKey)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct DeleteCategorySheet: View {
    @ObservedObject var vm: LibraryViewModel
    let category: BookCategory
    @Environment(\.dismiss) private var dismiss

    @State private var replacementCategoryID: String = ""

    private var remainingCategories: [BookCategory] {
        vm.orderedCategories.filter { $0.id != category.id }
    }

    private var affectedCount: Int {
        vm.count(forCategoryID: category.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Kategorie „\(category.name)“ löschen?")
                        .font(.title3.weight(.bold))
                    Text(affectedCount == 0
                         ? "Diese Kategorie enthält aktuell keine Bücher."
                         : "\(affectedCount) \(affectedCount == 1 ? "Buch wird" : "Bücher werden") automatisch in eine andere Kategorie verschoben.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if affectedCount > 0 && !remainingCategories.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Betroffene Bücher verschieben nach:")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Picker("Zielkategorie", selection: $replacementCategoryID) {
                        ForEach(remainingCategories) { target in
                            Label(target.name, systemImage: target.symbolName).tag(target.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if category.isBuiltIn {
                Text("Hinweis: Standard-Kategorien kannst du jederzeit wieder über das Buchtypen-Menü in der Seitenleiste herstellen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Spacer()
                Button("Abbrechen") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Löschen", role: .destructive) {
                    vm.deleteCategory(id: category.id, moveBooksTo: replacementCategoryID)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(remainingCategories.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if remainingCategories.contains(where: { $0.id == BookCategory.fallbackID }) {
                replacementCategoryID = BookCategory.fallbackID
            } else {
                replacementCategoryID = remainingCategories.first?.id ?? ""
            }
        }
    }
}
