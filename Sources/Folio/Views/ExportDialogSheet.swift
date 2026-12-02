import SwiftUI

struct ExportDialogSheet: View {
    @ObservedObject var vm: LibraryViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFormat: InventoryExportFormat
    @State private var includeCovers: Bool

    private let numbersAvailable: Bool
    private let localCoverCount: Int

    init(vm: LibraryViewModel, initialFormat: InventoryExportFormat) {
        self.vm = vm
        self._selectedFormat = State(initialValue: initialFormat)
        self._includeCovers = State(initialValue: vm.exportIncludeCovers)
        self.numbersAvailable = NumbersExporter.detectInstalledNumbersBundleID() != nil
        self.localCoverCount = vm.availableLocalCoverCount
    }

    private var canProceed: Bool {
        if selectedFormat == .numbers && !numbersAvailable {
            return false
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 42, height: 42)
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Inventar exportieren")
                        .font(.title3.weight(.bold))
                    Text("\(vm.books.count) Bücher · \(vm.seriesGroups.count) Reihen")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            // 1. Option: Export-Format
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Format wählen")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(spacing: 7) {
                    ForEach(InventoryExportFormat.allCases) { format in
                        formatRow(for: format)
                    }
                }
            }

            // 2. Option: Buchcover mit exportieren
            VStack(alignment: .leading, spacing: 8) {
                Text("2. Buchcover")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $includeCovers) {
                        HStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(includeCovers ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Buchcover mit exportieren")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text(coverCountLabel)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .toggleStyle(.switch)
                    .disabled(localCoverCount == 0)

                    Text(
                        includeCovers && localCoverCount > 0
                            ? selectedFormat.coverBehaviorDescription
                            : "Ohne Buchcover bleibt die Exportdatei besonders klein und schnell."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            includeCovers && localCoverCount > 0
                                ? Color.accentColor.opacity(0.45)
                                : Color.primary.opacity(0.09),
                            lineWidth: 1
                        )
                )
            }

            Divider()

            // Footer actions
            HStack {
                Button("Abbrechen") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    let chosenFormat = selectedFormat
                    let chosenCovers = includeCovers && localCoverCount > 0
                    vm.exportIncludeCovers = chosenCovers
                    dismiss()
                    DispatchQueue.main.async {
                        vm.runInventoryExport(format: chosenFormat, includeCovers: chosenCovers)
                    }
                } label: {
                    Label("Speicherort wählen …", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canProceed)
            }
        }
        .padding(20)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var coverCountLabel: String {
        if localCoverCount == 0 {
            return "Aktuell sind noch keine lokalen Buchcover gespeichert."
        }
        return "\(localCoverCount) von \(vm.books.count) Büchern haben ein lokales Cover."
    }

    private func formatRow(for format: InventoryExportFormat) -> some View {
        let isSelected = (selectedFormat == format)
        let isUnavailable = (format == .numbers && !numbersAvailable)

        return Button {
            selectedFormat = format
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .padding(.top, 1)

                Image(systemName: format.symbolName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 20)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(format.displayName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(isUnavailable ? .secondary : .primary)
                        if isUnavailable {
                            Text("Nicht installiert")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.18))
                                .foregroundStyle(.orange)
                                .clipShape(Capsule())
                        }
                    }
                    Text(format.formatSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.accentColor.opacity(0.09) : Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.09),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
