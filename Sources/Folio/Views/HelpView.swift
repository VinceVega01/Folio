import SwiftUI

struct HelpView: View {
    @ObservedObject var vm: LibraryViewModel
    @State private var storageSize: String = "…"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [.indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 52, height: 52)
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Einstellungen")
                            .font(.title2.weight(.bold))
                        Text("Scanner-Optionen, Online-Suche, Updates, Speicherort & Kurzanleitung für Folio.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                // 1. Allgemeine & Scanner-Einstellungen
                helpCard(
                    title: "Allgemein & Scanner",
                    icon: "slider.horizontal.3",
                    tint: .blue
                ) {
                    Toggle("Dauer-Scan-Modus beim Start aktivieren", isOn: $vm.isScannerArmed)
                        .font(.system(size: 13))
                    Text("Fängt Barcodes deines Handscanners direkt im Fenster ab, ohne vorher ins Suchfeld zu klicken.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Divider().padding(.vertical, 3)

                    Toggle("Bei doppelt gescannter ISBN die Exemplar-Anzahl automatisch erhöhen", isOn: $vm.incrementOnDuplicate)
                        .font(.system(size: 13))
                    Text("Ausgeschaltet (Standard): Folio warnt dich bei einem Duplikat, damit nichts doppelt gezählt wird. Eingeschaltet: Zählt 2×, 3× … hoch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Divider().padding(.vertical, 3)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Standard-Sprache der Online-Suche")
                                .font(.system(size: 13))
                            Text("Filtert Vorschläge in der Online-Suche (⌘K) direkt nach Sprache.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("Sprache", selection: $vm.onlineSearchLanguage) {
                            ForEach(OnlineSearchLanguageFilter.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    Divider().padding(.vertical, 3)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bevorzugter Buchshop (Fehlende Bände)")
                                .font(.system(size: 13))
                            Text("Ermittelt automatisch die passende Print-ISBN (DNB) und öffnet direkte Shop-Links ohne Affiliate-Tracking.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("Buchshop", selection: $vm.preferredBookStore) {
                            ForEach(BookOrderStore.allCases) { store in
                                Text(store.displayName).tag(store)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                    }
                }

                // 2. Akustisches Feedback (Sounds & eigene MP3s)
                helpCard(
                    title: "Akustisches Feedback (Sounds)",
                    icon: "speaker.wave.2.fill",
                    tint: .pink
                ) {
                    HStack(spacing: 10) {
                        Toggle("Akustisches Feedback aktiviert", isOn: $vm.soundEnabled)
                            .font(.system(size: 13, weight: .medium))

                        Spacer()

                        Button("Scanner-Profil") {
                            vm.applySoundProfile(.scannerDefault, label: "Piep · Doppelpiep · Tröte · Fehlerton")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Klassische Scanner-Töne: Einfaches Piep, Doppelpiep, Tröte & tiefer Fehlerton")

                        Button("macOS-Standard") {
                            vm.applySoundProfile(.macOSDefault, label: "Glass · Pop · Funk · Basso")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Klassische macOS-Systemtöne")
                    }

                    Divider().padding(.vertical, 4)

                    VStack(spacing: 10) {
                        ForEach(SoundFeedbackEvent.allCases) { event in
                            soundEventRow(for: event)
                        }
                    }
                    .opacity(vm.soundEnabled ? 1.0 : 0.48)
                    .disabled(!vm.soundEnabled)

                    Text("Du kannst für jedes Feedback entweder einen eingebauten Scanner-Ton, einen macOS-Systemton, Stumm oder deine eigene MP3-/WAV-/M4A-Datei wählen. Eigene Audiodateien werden sicher in Folio gespeichert.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }

                // 3. Automatisches Backup
                helpCard(
                    title: "Automatisches Backup",
                    icon: "externaldrive.badge.timemachine",
                    tint: .teal
                ) {
                    Toggle("Automatisches Backup aktiviert", isOn: $vm.autoBackupSettings.isEnabled)
                        .font(.system(size: 13, weight: .medium))

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Zielordner (z. B. iCloud Drive, NAS oder USB-Laufwerk)")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(
                                vm.autoBackupSettings.hasValidFolder
                                    ? vm.autoBackupSettings.folderPath
                                    : "Noch kein Ordner ausgewählt"
                            )
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(vm.autoBackupSettings.hasValidFolder ? Color.secondary : Color.orange)
                            .lineLimit(2)
                            .textSelection(.enabled)
                        }
                        Spacer()
                        if vm.autoBackupSettings.hasValidFolder {
                            Button("Öffnen") {
                                vm.revealAutoBackupFolder()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Button("Ordner wählen …") {
                            vm.chooseAutoBackupFolder()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.035))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(spacing: 8) {
                        HStack {
                            Text("Zeitpunkt / Häufigkeit")
                                .font(.system(size: 12.5))
                            Spacer()
                            Picker("", selection: $vm.autoBackupSettings.schedule) {
                                ForEach(AutoBackupSchedule.allCases) { opt in
                                    Text(opt.displayName).tag(opt)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 230)
                        }

                        HStack {
                            Text("Backup-Format")
                                .font(.system(size: 12.5))
                            Spacer()
                            Picker("", selection: $vm.autoBackupSettings.format) {
                                ForEach(AutoBackupFormat.allCases) { opt in
                                    Text(opt.displayName).tag(opt)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 230)
                        }

                        HStack {
                            Text("Aufbewahrung (Versionen)")
                                .font(.system(size: 12.5))
                            Spacer()
                            Picker("", selection: $vm.autoBackupSettings.keepHistoryCount) {
                                ForEach(AutoBackupSettings.historyChoices, id: \.self) { count in
                                    Text(count == 1 ? "Nur neuestes (1)" : "Letzte \(count) Backups").tag(count)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 230)
                        }

                        Toggle("Buchcover zusätzlich in Unterordner sichern (nur neue/geänderte)", isOn: $vm.autoBackupSettings.includeCovers)
                            .font(.system(size: 12.5))
                            .padding(.top, 2)
                    }
                    .opacity(vm.autoBackupSettings.isEnabled ? 1.0 : 0.55)

                    Divider().padding(.vertical, 3)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            if let last = vm.autoBackupSettings.lastBackupDate {
                                Text("Letztes Backup: \(last.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption.weight(.semibold))
                            } else {
                                Text("Noch kein automatisches Backup erstellt")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !vm.autoBackupSettings.lastBackupSummary.isEmpty {
                                Text(vm.autoBackupSettings.lastBackupSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            vm.runAutoBackupNow(userInitiated: true)
                        } label: {
                            if vm.isRunningAutoBackup {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("Jetzt sichern", systemImage: "arrow.clockwise.circle")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(!vm.autoBackupSettings.hasValidFolder || vm.isRunningAutoBackup)
                    }
                }

                // 2. App Version, Updates & Feedback
                helpCard(
                    title: "Updates & Über Folio",
                    icon: "arrow.triangle.2.circlepath",
                    tint: .indigo
                ) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Installierte Version: v\(AppUpdateService.currentVersion)")
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            Text(vm.lastUpdateCheckNote ?? "Folio prüft beim Start automatisch auf neue GitHub-Releases.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            if let url = URL(string: "https://forms.gle/VXrBhvydxaypX7k47") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Label("Feedback", systemImage: "paperplane")
                        }
                        .buttonStyle(.bordered)
                        .help("Feedback, Fehler oder Ideen über das Feedback-Formular senden")

                        Button {
                            NSWorkspace.shared.open(AppUpdateService.repositoryURL)
                        } label: {
                            Label("GitHub", systemImage: "safari")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            vm.checkForUpdates(userInitiated: true)
                        } label: {
                            if vm.isCheckingForUpdates {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("Nach Updates suchen", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(vm.isCheckingForUpdates || vm.isInstallingUpdate)
                    }

                    Divider().padding(.vertical, 4)

                    Text("Hinweis: Folio ist ein privates Open-Source-Hobbyprojekt, das mithilfe von KI erstellt wurde. Nutzung auf eigene Verantwortung — regelmäßige Backups werden empfohlen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 3. Storage & Export
                helpCard(
                    title: "Speicherort & Datensicherung",
                    icon: "externaldrive",
                    tint: .teal
                ) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Aktueller Speicherbedarf deiner Datenbank + Cover:")
                                .font(.system(size: 12.5))
                            Text(storageSize)
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                            Text(vm.database.appSupportDirectory.path)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Button("Im Finder zeigen") {
                            vm.revealDataFolderInFinder()
                        }
                        .buttonStyle(.bordered)
                    }
                    Text("Alle Cover werden platzsparend verkleinert (~30 KB pro Buch). Über „Export & Backup“ kannst du dein Inventar direkt als Apple Numbers (.numbers), LibreOffice-Tabelle (.ods) – jeweils mit 3 Tabellenblättern (Inventar, Reihen & Lücken, Fehlende Bände) – sowie als CSV oder JSON-Backup sichern und dabei optional deine Buchcover mit exportieren.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // 4. Shortcuts
                helpCard(
                    title: "Tastenkürzel",
                    icon: "keyboard",
                    tint: .orange
                ) {
                    shortcutRow("⌘K", "Bücher & Reihen online suchen und hinzufügen")
                    shortcutRow("⌘L", "Scan-Eingabefeld fokussieren")
                    shortcutRow("⌘I", "Stapel-Import öffnen (Scanner-Speicher & Listen)")
                    shortcutRow("⌘N", "Buch manuell anlegen")
                    shortcutRow("⌘F", "Lokale Bibliothek durchsuchen")
                    shortcutRow("⌘⇧E", "Inventar als Apple Numbers (.numbers) exportieren")
                    shortcutRow("⌘⌥E", "Inventar als LibreOffice-Tabelle (.ods) exportieren")
                    shortcutRow("⌘E", "Inventar als CSV exportieren")
                    shortcutRow("⌘⇧B", "JSON-Backup speichern")
                    shortcutRow("⌘,", "Einstellungen öffnen")
                    Divider().padding(.vertical, 3)
                    shortcutRow("⌘A", "Alle sichtbaren Bücher auswählen")
                    shortcutRow("⇧+Klick", "Bereich von Büchern markieren")
                    shortcutRow("⌘+Klick", "Einzelne Bücher zur Auswahl hinzufügen/entfernen")
                    shortcutRow("←↑↓→", "Zwischen Büchern navigieren (mit ⇧ erweitern)")
                    shortcutRow("⏎", "Ausgewähltes Buch bearbeiten")
                    shortcutRow("Leertaste", "Klappentext des ausgewählten Buchs anzeigen")
                    shortcutRow("⌫", "Ausgewählte Bücher löschen (mit Rückfrage)")
                    shortcutRow("Esc", "Auswahl aufheben")
                }

                // 5. Barcode Scanner Setup & Offline Mode
                helpCard(
                    title: "Scanner-Anleitung (USB, Funk & Bluetooth)",
                    icon: "barcode.viewfinder",
                    tint: .green
                ) {
                    bullet("Kompatibilität: Folio funktioniert mit praktisch jedem handelsüblichen Barcode-Scanner per USB-Kabel, 2,4-GHz-USB-Empfänger oder Bluetooth (z. B. Inateck BCST-42, Eyoyo, Tera, Netum u. v. m.).")
                    bullet("Sofort einsatzbereit: Standard-Handscanner arbeiten ab Werk im Tastatur-Modus und senden beim Scannen automatisch die 13-stellige ISBN gefolgt von Enter — ganz ohne Treiber oder Extra-Software.")
                    bullet("Automatische Korrektur: Typische Tastaturlayout-Eigenheiten (z. B. „ß“ statt Bindestrich) sowie 5-stellige EAN-Preis-Zusatzcodes filtert Folio automatisch heraus.")
                    bullet("Offline am Regal scannen: Unterstützt dein Scanner einen internen Speicher-/Inventur-Modus, kannst du zuerst alle Regale offline scannen, danach „Stapel-Import“ (⌘I) öffnen, ins Textfeld klicken und die gespeicherten Barcodes gesammelt übertragen.")
                }

                // 6. Series & Sources
                helpCard(
                    title: "Reihen, Lücken & Buchdaten",
                    icon: "square.stack.3d.up",
                    tint: .purple
                ) {
                    bullet("Folio erkennt die ISBN-Region automatisch und fragt passende DACH- & internationale Kataloge ab (DNB, ÖVK, Helveticat/Swisscovery, K10plus, HBZ, ÖNB, BnF, Library of Congress, openBD, KB NL, Libris, Bibsys, BN PL, Google Books & Open Library) sowie Wikidata und AniList — komplett kostenlos und ohne Account.")
                    bullet("Lücken dazwischen (z. B. fehlender Band 3) und offene Folgebände werden automatisch markiert und als Einkaufsliste bereitgestellt.")
                    bullet("Sammelbände („Band 1 bis 3“) kannst du in den Buchdetails eintragen; über das „…“-Menü einer Reihe lassen sich Gesamtbände setzen oder Reihen zusammenführen.")
                }
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .navigationTitle("Einstellungen")
        .onAppear {
            storageSize = vm.database.storageFootprintString()
        }
    }

    private func helpCard<Content: View>(
        title: String,
        icon: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 15, weight: .bold))
            }
            VStack(alignment: .leading, spacing: 7) {
                content()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shortcutRow(_ keys: String, _ desc: String) -> some View {
        HStack {
            Text(keys)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .frame(width: 82, alignment: .center)
            Text(desc)
                .font(.system(size: 12.5))
            Spacer()
        }
    }

    private func soundEventRow(for event: SoundFeedbackEvent) -> some View {
        let cfg = vm.soundSettings.config(for: event)
        let tint: Color = switch event {
        case .success: .green
        case .duplicate: .blue
        case .needsReview: .orange
        case .error: .red
        }

        let presetBinding = Binding<SoundPreset>(
            get: { vm.soundSettings.config(for: event).preset },
            set: { vm.setSoundPreset($0, for: event) }
        )

        return HStack(spacing: 10) {
            Image(systemName: event.symbolName)
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(event.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                if cfg.preset == .customFile, let customName = cfg.customDisplayName {
                    Text("Datei: \(customName)")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                } else {
                    Text(event.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Picker("", selection: presetBinding) {
                Section("Scanner-Töne") {
                    ForEach(SoundPreset.scannerPresets) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                Section("macOS-Töne") {
                    ForEach(SoundPreset.macOSPresets) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                Divider()
                Text(SoundPreset.customFile.displayName).tag(SoundPreset.customFile)
                Text(SoundPreset.silent.displayName).tag(SoundPreset.silent)
            }
            .labelsHidden()
            .frame(width: 225)

            Button {
                vm.pickCustomSoundFile(for: event)
            } label: {
                Label("MP3 …", systemImage: "music.note")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Eigene MP3-, WAV- oder M4A-Datei auswählen")

            Button {
                vm.previewSound(for: event)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 11))
                    .frame(width: 16, height: 14)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(cfg.preset == .silent)
            .help("Ton jetzt anhören")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.035))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
