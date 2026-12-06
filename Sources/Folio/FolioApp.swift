import SwiftUI
import AppKit

final class FolioAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct FolioApp: App {
    @NSApplicationDelegateAdaptor(FolioAppDelegate.self) private var appDelegate
    @StateObject private var vm = LibraryViewModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Folio") {
            ContentView(vm: vm)
                .frame(minWidth: 920, minHeight: 620)
                .onAppear {
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Nach Updates suchen …") {
                    vm.checkForUpdates(userInitiated: true)
                }
                .disabled(vm.isCheckingForUpdates || vm.isInstallingUpdate)
            }

            CommandGroup(replacing: .appSettings) {
                Button("Einstellungen …") {
                    vm.selectedSection = .help
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button("Bücher online suchen …") {
                    vm.isShowingOnlineSearch = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Neues Buch manuell …") {
                    vm.isShowingAddManual = true
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Stapel-Import (Scanner & Listen) …") {
                    vm.isShowingBatchImport = true
                }
                .keyboardShortcut("i", modifiers: .command)

                Divider()

                Button("Inventar als Apple Numbers (.numbers) …") {
                    vm.openExportDialog(format: .numbers)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Button("Inventar als LibreOffice (.ods) …") {
                    vm.openExportDialog(format: .ods)
                }
                .keyboardShortcut("e", modifiers: [.command, .option])

                Button("Inventar als CSV exportieren …") {
                    vm.openExportDialog(format: .csv)
                }
                .keyboardShortcut("e", modifiers: .command)

                Divider()

                Button("Backup sichern (JSON) …") {
                    vm.exportJSONBackupPanel()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Button("Backup wiederherstellen (JSON) …") {
                    vm.importJSONBackupPanel()
                }
            }

            CommandMenu("Bücher") {
                Button("Favoriten anzeigen") {
                    vm.selectedSection = .favorites
                }

                Button("Alle Bücher anzeigen") {
                    vm.selectedSection = .allBooks
                }

                Divider()

                Button("Alle sichtbaren Bücher auswählen") {
                    let visible = vm.filteredBooks(for: vm.selectedSection)
                    vm.selectAllBooks(in: visible)
                }
                .disabled(
                    vm.selectedSection == .series
                        || vm.selectedSection == .missing
                        || vm.selectedSection == .statistics
                        || vm.selectedSection == .help
                        || vm.filteredBooks(for: vm.selectedSection).isEmpty
                )

                Button("Auswahl aufheben") {
                    vm.clearSelection()
                }
                .disabled(vm.selectedBookIDs.isEmpty)

                Button("Als Favorit markieren") {
                    vm.setFavorite(true, forBookIDs: vm.selectedBookIDs)
                }
                .disabled(vm.selectedBookIDs.isEmpty)

                Button("Aus Favoriten entfernen") {
                    vm.setFavorite(false, forBookIDs: vm.selectedBookIDs)
                }
                .disabled(vm.selectedBookIDs.isEmpty)

                Divider()

                Button("Ausgewählte Bücher löschen …") {
                    vm.requestDeleteSelectedBooks()
                }
                .disabled(vm.selectedBookIDs.isEmpty)
            }

            CommandMenu("Scanner") {
                Button("Scan-Eingabe fokussieren") {
                    NotificationCenter.default.post(name: .folioFocusScanner, object: nil)
                }
                .keyboardShortcut("l", modifiers: .command)

                Toggle("Dauer-Scan-Modus aktiv", isOn: $vm.isScannerArmed)
                Toggle("Scan-Töne aktiviert", isOn: $vm.soundEnabled)
                Toggle("Duplikate als Exemplar hochzählen", isOn: $vm.incrementOnDuplicate)

                Divider()

                Button("Fehlende Bände kopieren") {
                    vm.copyMissingVolumesList()
                }
            }

            CommandGroup(replacing: .help) {
                Button("Einstellungen & Scanner-Anleitung") {
                    vm.selectedSection = .help
                }
                .keyboardShortcut("?", modifiers: .command)

                Button("Datenbank-Ordner im Finder öffnen") {
                    vm.revealDataFolderInFinder()
                }
            }
        }
    }
}
