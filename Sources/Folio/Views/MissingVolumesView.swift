import SwiftUI

struct MissingVolumesView: View {
    @ObservedObject var vm: LibraryViewModel
    @State private var showTrailingVolumes: Bool = true
    @State private var expandedSeriesKeys: Set<String> = []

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

                Divider()
                    .frame(height: 16)

                HStack(spacing: 6) {
                    Text("Shop:")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Picker("Buchshop", selection: $vm.preferredBookStore) {
                        ForEach(BookOrderStore.allCases) { store in
                            Text(store.displayName).tag(store)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                    .controlSize(.small)
                    .help("Standard-Buchshop für Einzelband-Bestellungen per ISBN (direkte Links ohne Tracking)")
                }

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
                        let shownMissing = showTrailingVolumes ? group.allMissingVolumes : group.missingInRange
                        let gapEntries = group.missingGapEntries()
                        let trailingEntries = group.missingTrailingEntries()
                        let isExpanded = expandedSeriesKeys.contains(group.key)

                        Section {
                            // 1. Always list every true gap in red
                            ForEach(gapEntries) { entry in
                                MissingVolumeRowView(
                                    group: group,
                                    entry: entry,
                                    preferredStore: vm.preferredBookStore,
                                    resolvingIDs: vm.resolvingOrderVolumeIDs,
                                    resolvedISBNs: vm.resolvedMissingISBNs,
                                    onOrderVolume: { vol, store in
                                        vm.openOrderPage(for: group, volumeNumber: vol, store: store)
                                    },
                                    onAddVolume: { entry in
                                        vm.createMissingVolumePlaceholder(entry: entry)
                                    }
                                )
                            }

                            // 2. Trailing volumes after highest owned
                            if showTrailingVolumes && !trailingEntries.isEmpty {
                                if trailingEntries.count <= 10 || isExpanded {
                                    ForEach(trailingEntries) { entry in
                                        MissingVolumeRowView(
                                            group: group,
                                            entry: entry,
                                            preferredStore: vm.preferredBookStore,
                                            resolvingIDs: vm.resolvingOrderVolumeIDs,
                                            resolvedISBNs: vm.resolvedMissingISBNs,
                                            onOrderVolume: { vol, store in
                                                vm.openOrderPage(for: group, volumeNumber: vol, store: store)
                                            },
                                            onAddVolume: { entry in
                                                vm.createMissingVolumePlaceholder(entry: entry)
                                            }
                                        )
                                    }
                                    if trailingEntries.count > 10 {
                                        Button("Folgebände wieder kompakt zusammenfassen") {
                                            expandedSeriesKeys.remove(group.key)
                                        }
                                        .buttonStyle(.link)
                                        .font(.caption)
                                        .id("\(group.key)#collapse")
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
                                            expandedSeriesKeys.insert(group.key)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                    .padding(.vertical, 3)
                                    .id("\(group.key)#summary")
                                }
                            }
                        } header: {
                            HStack(spacing: 8) {
                                Text(group.name)
                                    .font(.headline)
                                CategoryBadge(category: vm.category(for: group.dominantCategoryID), compact: true)
                                Spacer()
                                Text("Fehlend: Bd. \(ExportService.formatVolumeRanges(shownMissing))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(group.missingInRange.isEmpty ? .orange : .red)
                            }
                        }
                        .id(group.key)
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Fehlende Bände")
        .navigationSubtitle("\(vm.missingEntries.count) offen")
    }
}

private struct MissingVolumeRowView: View {
    let group: SeriesGroup
    let entry: MissingVolumeEntry
    let preferredStore: BookOrderStore
    let resolvingIDs: Set<String>
    let resolvedISBNs: [String: String]
    let onOrderVolume: (Int, BookOrderStore) -> Void
    let onAddVolume: (MissingVolumeEntry) -> Void

    var body: some View {
        let vol = entry.volumeNumber
        let isGap = entry.isGapBetweenOwned
        let entryKey = entry.id
        let isResolving = resolvingIDs.contains(entryKey)
        let resolvedISBN = resolvedISBNs[entryKey]
        let fallbackQuery = BookOrderService.fallbackSearchQuery(
            seriesName: group.name,
            volumeNumber: vol,
            author: group.primaryAuthor,
            bookType: group.dominantType
        )

        HStack(spacing: 10) {
            Image(systemName: isGap ? "exclamationmark.triangle.fill" : "plus.circle.fill")
                .foregroundStyle(isGap ? .red : .orange)
                .font(.system(size: 14))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("\(group.name) – Band \(vol)")
                        .font(.system(size: 13.5, weight: .semibold))
                    if let isbn = resolvedISBN {
                        Text("ISBN \(ISBNUtils.formatted(isbn))")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.12))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }
                Text(isGap
                     ? "Fehlt mitten in deiner Sammlung (du besitzt bereits höhere Bände)"
                     : "Fehlender Folgeband (Gesamtanzahl: \(group.expectedTotalVolumes ?? vol))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 4) {
                Button {
                    onOrderVolume(vol, preferredStore)
                } label: {
                    if isResolving {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Suche ISBN …")
                        }
                    } else {
                        Label("Bei \(preferredStore.shortName)", systemImage: "cart")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isResolving)
                .help(
                    resolvedISBN.map { "Öffnet ISBN \($0) direkt bei \(preferredStore.displayName)" }
                    ?? "Ermittelt die Print-ISBN für Band \(vol) und öffnet sie bei \(preferredStore.displayName)"
                )

                Menu {
                    ForEach(BookOrderStore.allCases) { store in
                        Button {
                            onOrderVolume(vol, store)
                        } label: {
                            Label(store.displayName, systemImage: store.symbolName)
                        }
                    }
                    Divider()
                    if let isbn = resolvedISBN {
                        Button {
                            ExportService.copyToClipboard(isbn)
                        } label: {
                            Label("ISBN kopieren (\(isbn))", systemImage: "doc.on.doc")
                        }
                    } else {
                        Button {
                            ExportService.copyToClipboard(fallbackQuery)
                        } label: {
                            Label("Suchbegriff kopieren", systemImage: "doc.on.doc")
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
                .disabled(isResolving)
                .help("In anderem Buchshop suchen …")
            }

            Button("Manuell eintragen") {
                onAddVolume(entry)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 3)
        .contextMenu {
            ForEach(BookOrderStore.allCases) { store in
                Button {
                    onOrderVolume(vol, store)
                } label: {
                    Label("Bei \(store.displayName) bestellen", systemImage: store.symbolName)
                }
            }
            Divider()
            if let isbn = resolvedISBN {
                Button {
                    ExportService.copyToClipboard(isbn)
                } label: {
                    Label("ISBN kopieren (\(isbn))", systemImage: "doc.on.doc")
                }
            } else {
                Button {
                    ExportService.copyToClipboard(fallbackQuery)
                } label: {
                    Label("Suchbegriff kopieren", systemImage: "doc.on.doc")
                }
            }
            Button {
                onAddVolume(entry)
            } label: {
                Label("Manuell eintragen …", systemImage: "square.and.pencil")
            }
        }
    }
}
