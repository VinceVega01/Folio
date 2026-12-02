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
                        Image(systemName: "books.vertical.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Folio – Hilfe & Scanner-Guide")
                            .font(.title2.weight(.bold))
                        Text("Alles Wichtige rund um deinen Inateck BCST-42, Lückenerkennung, Datenquellen & Backups.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                // 1. BCST-42 Setup
                helpCard(
                    title: "1. Inateck BCST-42 verbinden & direkt losscannen",
                    icon: "barcode.viewfinder",
                    tint: .green
                ) {
                    bullet("Empfohlen: Den 2,4-GHz-USB-Adapter in den Mac stecken (sofort einsatzbereit ohne Koppeln) oder den Scanner per Bluetooth mit macOS verbinden.")
                    bullet("Der BCST-42 arbeitet automatisch im Tastatur-Modus (HID): Er schickt beim Scannen die 13-stellige ISBN gefolgt von Enter.")
                    bullet("Dauer-Scan-Modus: Solange oben links „Scan-Modus aktiv“ grün leuchtet, fängt Folio deine Barcodes direkt im Fenster ab — du musst nicht jedes Mal ins Eingabefeld klicken.")
                    bullet("Scan-Töne helfen beim schnellen Durchscannen ohne auf den Bildschirm zu schauen: heller Ton = erkannt, kurzer Pop = Duplikat, Hinweis-Ton = unbekannt (wird trotzdem unter „Zu prüfen“ gespeichert).")
                    bullet("EAN-Preis-Zusatzcodes (die kleinen 5 Ziffern neben manchen Barcodes) filtert Folio automatisch heraus.")

                    Divider().padding(.vertical, 4)

                    Toggle("Bei doppelt gescannter ISBN die Exemplar-Anzahl automatisch erhöhen", isOn: $vm.incrementOnDuplicate)
                        .font(.system(size: 12.5))
                    Text("Ausgeschaltet (Standard): Folio warnt dich bei einem Duplikat, damit nichts doppelt gezählt wird. Eingeschaltet: Zählt 2×, 3× … hoch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // 2. BCST-42 Inventory / Memory Mode
                helpCard(
                    title: "2. Erst am Regal scannen, später übertragen (Speicher-Modus)",
                    icon: "tray.and.arrow.down",
                    tint: .blue
                ) {
                    bullet("Der BCST-42 besitzt einen internen Inventur-/Speicher-Modus (siehe beiliegende Konfigurationskarte des Scanners).")
                    bullet("Du kannst damit gemütlich alle Regale offline abklappern.")
                    bullet("Öffne danach in Folio oben rechts „Stapel-Import“ (⌘I), klicke ins große Textfeld und scanne am BCST-42 den Barcode „Daten hochladen“.")
                    bullet("Folio erkennt alle übertragenen ISBNs auf einmal, filtert Duplikate und ruft die Buchdaten vollautomatisch ab.")
                }

                // 3. Series & Gap Detection
                helpCard(
                    title: "3. Reihen, Staffeln & fehlende Bände erkennen",
                    icon: "square.stack.3d.up",
                    tint: .indigo
                ) {
                    bullet("Automatische Zuordnung: Folio liest Reihe und Bandnummer direkt aus den Katalogdaten (z. B. „One Piece · Band 4“).")
                    bullet("Lücken dazwischen: Wenn du Band 1, 2, 4 und 5 besitzt, markiert Folio Band 3 automatisch rot als fehlend — sowohl in der Reihen-Ansicht als auch im Tab „Fehlende Bände“.")
                    bullet("Gesamtbände festlegen: Über das „…“-Menü einer Reihe kannst du optional die Gesamtanzahl eintragen (z. B. 12 Bände). Dann zeigt Folio auch noch offene Folgebände (6–12) in Orange an.")
                    bullet("Sammelbände / Doppelbände: In den Buchdetails kannst du „Band 1 bis 3“ eintragen — Folio zählt dann automatisch Band 1, 2 und 3 als vorhanden.")
                    bullet("Reihen zusammenführen: Falls zwei Bände vom Verlag minimal unterschiedlich benannt wurden, kannst du sie über das „…“-Menü einer Reihe mit einem Klick zusammenlegen.")
                }

                // 4. Metadata Sources
                helpCard(
                    title: "4. Woher kommen Titel, Buchtypen & Cover?",
                    icon: "network",
                    tint: .purple
                ) {
                    bullet("Folio fragt kostenlos und ohne Account nacheinander ab: 1. Deutsche Nationalbibliothek (DNB) → 2. Google Books → 3. Open Library.")
                    bullet("Für Reihen, Bandnummern & Gesamtbände ergänzt Folio zusätzlich automatisch über Wikidata (auch bei Romanen ohne Nummer im Titel, z. B. Harry Potter oder Herr der Ringe) und AniList (für Mangas & Light Novels).")
                    bullet("Gerade bei deutschen Büchern und Mangas (Carlsen, Tokyopop, Egmont, Altraverse, Manga Cult, Crunchyroll, Panini, Heyne …) liefert die DNB extrem genaue Reihen- und Banddaten inkl. Cover.")
                    bullet("Wenn ein sehr altes Buch oder ein Sonderband einmal nicht gefunden wird, bricht dein Scan-Flow nicht ab: Folio legt es unter „Zu prüfen“ ab und du kannst es später bearbeiten oder online neu abrufen.")
                }

                // 5. Shortcuts
                helpCard(
                    title: "5. Nützliche Tastenkürzel",
                    icon: "keyboard",
                    tint: .orange
                ) {
                    shortcutRow("⌘L", "Scan-Eingabefeld fokussieren")
                    shortcutRow("⌘I", "Stapel-Import öffnen (BCST-42 Speicher-Modus)")
                    shortcutRow("⌘N", "Buch manuell anlegen")
                    shortcutRow("⌘F", "Bibliothek durchsuchen")
                    shortcutRow("⌘⇧E", "Inventar als Apple Numbers (.numbers) exportieren")
                    shortcutRow("⌘⌥E", "Inventar als LibreOffice-Tabelle (.ods) exportieren")
                    shortcutRow("⌘E", "Inventar als CSV exportieren")
                    shortcutRow("⌘⇧B", "JSON-Backup speichern")
                }

                // 6. Storage & Data Safety
                helpCard(
                    title: "6. Speicherort & Festplattenplatz",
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

                // 7. App Version, Updates & Hobby-Projekt-Hinweis
                helpCard(
                    title: "7. Updates & Über Folio",
                    icon: "arrow.triangle.2.circlepath",
                    tint: .blue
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
                            if let url = URL(string: "https://t.me/Vince_Vega01") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Label("Feedback", systemImage: "paperplane")
                        }
                        .buttonStyle(.bordered)
                        .help("Feedback oder Fragen über Telegram senden")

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

                    Text("Hinweis: Folio ist ein privates Open-Source-Hobbyprojekt, das mithilfe von KI erstellt wurde. Nutzung auf eigene Verantwortung — regelmäßige JSON-Backups werden empfohlen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .navigationTitle("Hilfe & Scanner")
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
                .frame(width: 68, alignment: .center)
            Text(desc)
                .font(.system(size: 12.5))
            Spacer()
        }
    }
}
