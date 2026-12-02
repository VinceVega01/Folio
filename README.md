# Folio

**Natives macOS-Bücher- & Manga-Inventar** (SwiftUI / SQLite3) mit Barcode-Scanner-Unterstützung, automatischer Reihen- & Lückenerkennung sowie Tabellen-Export für Apple Numbers, LibreOffice (`.ods`) und CSV.

> **Disclaimer:** Folio ist ein privates **Hobbyprojekt**, das **mithilfe von KI** erstellt wurde. Die App wird ohne Gewähr (*as-is*) bereitgestellt — regelmäßige JSON-Backups deiner Bibliothek werden empfohlen.

---

## Installation (am einfachsten — macOS 14+ / Apple Silicon)

1. **ZIP herunterladen:** Öffne das [**neueste Release**](https://github.com/VinceVega01/Folio/releases/latest) und lade dort unter **Assets** die Datei `Folio-vX.Y.Z-macOS-arm64.zip` herunter.
2. **In „Programme“ schieben:** Entpacke die `.zip`-Datei per Doppelklick und ziehe **`Folio.app`** in deinen Ordner **Programme** (`/Applications`).
3. **Starten:** Öffne Folio aus dem Programme-Ordner.
   - Falls macOS beim allerersten Start wegen der fehlenden Apple-Notarisierung warnt, kannst du die App einmalig unter **Systemeinstellungen → Datenschutz & Sicherheit** (*„Dennoch öffnen“*) freigeben — oder alternativ im Terminal ausführen:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Folio.app
     ```
   - Danach startet Folio immer direkt per Doppelklick, und künftige Updates lassen sich auf Wunsch mit einem Klick direkt in der App installieren.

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

## Datenschutz & Speicherort

Alle Daten bleiben **lokal auf deinem Mac** unter `~/Library/Application Support/Folio/` (`folio.sqlite` + verkleinerte Cover in `covers/`). Netzwerkverbindungen erfolgen ausschließlich zum Abruf von Buch-Metadaten (DNB, Google Books, Open Library, Wikidata, AniList) sowie zur Update-Prüfung gegen GitHub Releases.

---

## Für Entwickler: Selbst bauen (ab macOS 14 & Xcode / Swift Toolchain)

```bash
git clone https://github.com/VinceVega01/Folio.git
cd Folio
swift test
./scripts/build_app.sh
```

Das Skript baut das native Release-Binary, generiert das App-Icon und installiert `Folio.app` direkt nach `/Applications/Folio.app`.

---

## Lizenz

[MIT License](LICENSE)
