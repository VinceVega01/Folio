import SwiftUI

struct MissingVolumesView: View {
    @ObservedObject var vm: LibraryViewModel
    @State private var showTrailingVolumes: Bool = true

    var body: some View {
        let missingGroups = vm.seriesGroups.filter { group in
            let relevant = showTrailingVolumes ? group.hasMissingVolumes : !group.missingInRange.isEmpty
            guard relevant else { return false }
            let q = vm.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return true }
            return group.name.lowercased().contains(q) || group.primaryAuthor.lowercased().contains(q)
        }

        let totalGapCount = vm.seriesGroups.reduce(0) { $0 + $1.missingInRange.count }
        let totalTrailingCount = vm.seriesGroups.reduce(0) { $0 + $1.missingAfterHighest.count }

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if totalGapCount > 0 || totalTrailingCount > 0 {
                    Image(systemName: "cart")
                        .foregroundStyle(totalGapCount > 0 ? .red : .orange)
                    Text("\(totalGapCount) Lücken · \(totalTrailingCount) offene Folgebände")
                        .font(.system(size: 12.5, weight: .semibold))
                }

                Toggle("Offene Folgebände anzeigen", isOn: $showTrailingVolumes)
                    .toggleStyle(.switch)
                    .controlSize(.small)

                Spacer()

                if !missingGroups.isEmpty {
                    Button {
                        vm.copyMissingVolumesList()
                    } label: {
                        Label("Einkaufsliste kopieren", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        vm.exportMissingVolumesPanel()
                    } label: {
                        Label("Als .txt speichern", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            if missingGroups.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(.green)
                    Text("Keine fehlenden Bände gefunden")
                        .font(.title3.weight(.semibold))
                    Text("Sobald in einer gescannten Reihe ein Band dazwischen fehlt (z. B. Band 3 bei Band 1–5) oder offene Folgebände erkannt werden, erscheinen sie automatisch hier.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            } else {
                List {
                    ForEach(missingGroups) { group in
                        MissingSeriesSectionView(
                            group: group,
                            category: vm.category(for: group.dominantCategoryID),
                            showTrailing: showTrailingVolumes,
                            onAddVolume: { vol, isGap in
                                let entry = MissingVolumeEntry(
                                    seriesKey: group.key,
                                    seriesName: group.name,
                                    categoryID: group.dominantCategoryID,
                                    bookType: group.dominantType,
                                    author: group.primaryAuthor,
                                    volumeNumber: vol,
                                    isGapBetweenOwned: isGap
                                )
                                vm.createMissingVolumePlaceholder(entry: entry)
                            }
                        )
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Fehlende Bände")
        .navigationSubtitle("\(vm.missingEntries.count) offen")
    }
}

private struct MissingSeriesSectionView: View {
    let group: SeriesGroup
    let category: BookCategory
    let showTrailing: Bool
    let onAddVolume: (Int, Bool) -> Void

    @State private var expandManyTrailing = false

    var body: some View {
        Section {
            // 1. Always list every true gap in red
            ForEach(group.missingInRange, id: \.self) { vol in
                missingRow(vol: vol, isGap: true)
            }

            // 2. Trailing volumes after highest owned
            if showTrailing && !group.missingAfterHighest.isEmpty {
                if group.missingAfterHighest.count <= 10 || expandManyTrailing {
                    ForEach(group.missingAfterHighest, id: \.self) { vol in
                        missingRow(vol: vol, isGap: false)
                    }
                    if group.missingAfterHighest.count > 10 {
                        Button("Folgebände wieder kompakt zusammenfassen") {
                            expandManyTrailing = false
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(.orange)
                            .font(.system(size: 14))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(group.name) – Band \(ExportService.formatVolumeRanges(group.missingAfterHighest))")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("\(group.missingAfterHighest.count) weitere erschienene Folgebände (bis Band \(group.expectedTotalVolumes ?? group.targetVolumeCount))")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Alle einzeln anzeigen") {
                            expandManyTrailing = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 3)
                }
            }
        } header: {
            HStack(spacing: 8) {
                Text(group.name)
                    .font(.headline)
                CategoryBadge(category: category, compact: true)
                Spacer()
                let shownMissing = showTrailing ? group.allMissingVolumes : group.missingInRange
                Text("Fehlend: Bd. \(ExportService.formatVolumeRanges(shownMissing))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(group.missingInRange.isEmpty ? .orange : .red)
            }
        }
    }

    private func missingRow(vol: Int, isGap: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isGap ? "exclamationmark.triangle.fill" : "plus.circle.fill")
                .foregroundStyle(isGap ? .red : .orange)
                .font(.system(size: 14))

            VStack(alignment: .leading, spacing: 2) {
                Text("\(group.name) – Band \(vol)")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(isGap
                     ? "Fehlt mitten in deiner Sammlung (du besitzt bereits höhere Bände)"
                     : "Fehlender Folgeband (Gesamtanzahl: \(group.expectedTotalVolumes ?? vol))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Manuell eintragen") {
                onAddVolume(vol, isGap)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 3)
    }
}
