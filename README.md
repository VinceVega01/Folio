# Folio

**Natives macOS-Bücher- & Manga-Inventar** (SwiftUI / SQLite3) mit Barcode-Scanner-Unterstützung, automatischer Reihen- & Lückenerkennung sowie Tabellen-Export für Apple Numbers, LibreOffice (`.ods`) und CSV.

> **Disclaimer:** Folio ist ein privates **Hobbyprojekt**, das **mithilfe von KI** erstellt wurde. Die App wird ohne Gewähr (*as-is*) bereitgestellt — regelmäßige JSON-Backups deiner Bibliothek werden empfohlen.

---

## Funktionen

- **Schnelles Barcode-Scannen (z. B. Inateck BCST-42):** Dauer-Scan-Modus (HID-Tastatur-Abfang ohne Klicken), akustisches Feedback, Duplikat-Schutz und Stapel-Import (`⌘I`) für den Offline-Speichermodus.
- **Kostenlose Metadaten ohne Account/API-Key:** Automatischer Abruf über **Deutsche Nationalbibliothek (DNB)** → **Google Books** → **Open Library**, ergänzt durch **Wikidata** (Reihen & Bandnummern auch für Romane) und **AniList** (Gesamtbandzahlen für Mangas & Light Novels).
- **Reihen-, Staffel- & Lückenerkennung:** Visuelle Band-Leiste (`1✓ 2✓ 3! 4✓`), Unterstützung für Sammelbände (`Band 1–3`), optionale Gesamtbände und eigene Einkaufsliste für fehlende Bände.
- **9 Buchtypen:** Manga, Roman, Fantasy & Sci-Fi, Krimi & Thriller, Comic & Graphic Novel, Light Novel, Sachbuch & Ratgeber, Biografie & Geschichte, Sonstiges.
- **Flexibler Export & Backup:**
  - **Apple Numbers (`.numbers`, `⌘⇧E`)** & **LibreOffice-Tabelle (`.ods`, `⌘⌥E`)** mit jeweils 3 formatierten Tabellenblättern (*Inventar*, *Reihen & Lücken*, *Fehlende Bände*) — **optional inkl. eingebetteter Buchcover**.
  - **CSV (`.csv`, `⌘E`)** — optional mit begleitendem Cover-Ordner.
  - **JSON-Backup & Restore (`⌘⇧B`)** für vollständige Datensicherung.
- **Automatische GitHub-Updates:** Prüft beim App-Start einmalig auf neue Releases auf GitHub, fragt vor dem Update nach und bietet zusätzlich einen manuellen **Update-Button** in der Toolbar, im App-Menü (*Folio → Nach Updates suchen …*) und unter *Hilfe*.

---

## Installation (macOS 14+ / Apple Silicon)

1. Lade im Bereich [**Releases**](https://github.com/VinceVega01/Folio/releases) die aktuelle Datei `Folio-vX.Y.Z-macOS-arm64.zip` herunter.
2. Entpacke das Archiv und ziehe `Folio.app` in deinen Ordner **Programme** (`/Applications`).
3. Da Folio als Hobbyprojekt ad-hoc signiert ist (ohne Apple-Developer-Notarisierung), entferne bei der ersten Warnung von macOS Gatekeeper einmalig das Quarantäne-Flag im Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Folio.app
   ```
   Danach startet Folio ganz normal per Doppelklick. Künftige In-App-Updates übernehmen das automatisch.

---

## Selbst bauen (ab macOS 14 & Xcode / Swift Toolchain)

```bash
git clone https://github.com/VinceVega01/Folio.git
cd Folio
swift test
./scripts/build_app.sh
```

Das Skript baut das native Release-Binary, generiert das App-Icon und installiert `Folio.app` direkt nach `/Applications/Folio.app`.

---

## Datenschutz & Speicherort

Alle Daten bleiben **lokal auf deinem Mac** unter `~/Library/Application Support/Folio/` (`folio.sqlite` + verkleinerte Cover in `covers/`). Netzwerkverbindungen erfolgen ausschließlich zum Abruf von Buch-Metadaten (DNB, Google Books, Open Library, Wikidata, AniList) sowie zur Update-Prüfung gegen GitHub Releases.

---

## Lizenz

[MIT License](LICENSE)
