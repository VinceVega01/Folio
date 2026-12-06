import Foundation
import AppKit
import UniformTypeIdentifiers

extension LibraryViewModel {
    // MARK: - Sound Feedback Customization

    public func setSoundPreset(_ preset: SoundPreset, for event: SoundFeedbackEvent) {
        var cfg = soundSettings.config(for: event)
        if preset == .customFile && SoundFeedback.customSoundURL(storedFilename: cfg.customStoredFilename) == nil {
            pickCustomSoundFile(for: event)
            return
        }
        cfg.preset = preset
        soundSettings.configs[event] = cfg
        if soundEnabled && preset != .silent {
            SoundFeedback.play(config: cfg)
        }
    }

    public func pickCustomSoundFile(for event: SoundFeedbackEvent) {
        let panel = NSOpenPanel()
        panel.title = "Eigene Audiodatei für „\(event.displayName)“ wählen"
        panel.allowedContentTypes = [.mp3, .wav, .mpeg4Audio, .aiff, .audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let imported = try SoundFeedback.importCustomSound(from: url, for: event)
            let cfg = EventSoundConfig(
                preset: .customFile,
                customStoredFilename: imported.storedFilename,
                customDisplayName: imported.displayName
            )
            soundSettings.configs[event] = cfg
            SoundFeedback.play(config: cfg)
            showBanner(ScanBanner(
                kind: .success,
                title: "Eigener Sound gespeichert",
                subtitle: "\(event.displayName): \(imported.displayName)",
                bookID: nil
            ))
        } catch {
            showBanner(ScanBanner(
                kind: .error,
                title: "Audiodatei konnte nicht importiert werden",
                subtitle: error.localizedDescription,
                bookID: nil
            ))
        }
    }

    public func clearCustomSound(for event: SoundFeedbackEvent) {
        let cfg = EventSoundConfig(preset: event.defaultScannerPreset)
        soundSettings.configs[event] = cfg
    }

    public func applySoundProfile(_ profile: SoundFeedbackSettings, label: String) {
        soundSettings = profile
        if soundEnabled {
            SoundFeedback.play(.success, enabled: true, settings: profile)
        }
        showBanner(ScanBanner(
            kind: .success,
            title: "Sound-Profil übernommen",
            subtitle: label,
            bookID: nil
        ))
    }

    public func previewSound(for event: SoundFeedbackEvent) {
        SoundFeedback.play(config: soundSettings.config(for: event))
    }

    // MARK: - Automatic Backup

    public func chooseAutoBackupFolder() {
        let panel = NSOpenPanel()
        panel.title = "Ordner für automatische Folio-Backups wählen"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let existing = autoBackupSettings.folderURL,
           FileManager.default.fileExists(atPath: existing.path) {
            panel.directoryURL = existing
        }
        if panel.runModal() == .OK, let url = panel.url {
            autoBackupSettings.folderPath = url.path
            if !autoBackupSettings.isEnabled {
                autoBackupSettings.isEnabled = true
            }
            showBanner(ScanBanner(
                kind: .success,
                title: "Backup-Ordner festgelegt",
                subtitle: url.path,
                bookID: nil
            ))
        }
    }

    public func revealAutoBackupFolder() {
        guard let url = autoBackupSettings.folderURL else { return }
        NSWorkspace.shared.open(url)
    }

    public func runAutoBackupNow(userInitiated: Bool) {
        guard !isRunningAutoBackup else { return }
        guard autoBackupSettings.hasValidFolder else {
            if userInitiated {
                showBanner(ScanBanner(
                    kind: .error,
                    title: "Kein Backup-Ordner gewählt",
                    subtitle: "Wähle zuerst einen Zielordner unter Einstellungen → Automatisches Backup.",
                    bookID: nil
                ))
            }
            return
        }

        isRunningAutoBackup = true
        hasPendingAutoBackupChange = false
        let snapshotBooks = books
        let snapshotMeta = Array(seriesMeta.values)
        let snapshotGroups = seriesGroups
        let snapshotCategories = categories
        let snapshotDeletedIDs = deletedBuiltInCategories.map(\.id)
        let coversDir = database.coversDirectory
        let currentSettings = autoBackupSettings

        Task.detached(priority: .utility) {
            do {
                let result = try AutoBackupService.performBackup(
                    books: snapshotBooks,
                    seriesMeta: snapshotMeta,
                    seriesGroups: snapshotGroups,
                    coversDirectory: coversDir,
                    settings: currentSettings,
                    categories: snapshotCategories,
                    deletedBuiltInCategoryIDs: snapshotDeletedIDs
                )
                await MainActor.run {
                    self.isRunningAutoBackup = false
                    var updated = self.autoBackupSettings
                    updated.lastBackupDate = result.timestamp
                    let coverSuffix = result.syncedCoverCount > 0 ? " · +\(result.syncedCoverCount) Cover" : ""
                    updated.lastBackupSummary = "\(result.bookCount) Bücher (\(result.writtenFiles.count) \(result.writtenFiles.count == 1 ? "Datei" : "Dateien")\(coverSuffix))"
                    self.autoBackupSettings = updated
                    if userInitiated {
                        self.showBanner(ScanBanner(
                            kind: .success,
                            title: "Automatisches Backup gespeichert",
                            subtitle: updated.lastBackupSummary,
                            bookID: nil
                        ))
                    }
                }
            } catch {
                await MainActor.run {
                    self.isRunningAutoBackup = false
                    var updated = self.autoBackupSettings
                    updated.lastBackupSummary = "Fehler: \(error.localizedDescription)"
                    self.autoBackupSettings = updated
                    if userInitiated {
                        self.showBanner(ScanBanner(
                            kind: .error,
                            title: "Backup fehlgeschlagen",
                            subtitle: error.localizedDescription,
                            bookID: nil
                        ))
                    }
                }
            }
        }
    }

    public func scheduleAutoBackupIfNeeded(reason: AutoBackupTriggerReason) {
        guard AutoBackupService.shouldRunBackup(settings: autoBackupSettings, reason: reason) else {
            return
        }
        if reason == .dataChanged {
            hasPendingAutoBackupChange = true
            autoBackupDebounceTask?.cancel()
            autoBackupDebounceTask = Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                self.runAutoBackupNow(userInitiated: false)
            }
        } else {
            runAutoBackupNow(userInitiated: false)
        }
    }

    func installTerminationBackupObserver() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let shouldFlush = self.hasPendingAutoBackupChange
                    || AutoBackupService.shouldRunBackup(settings: self.autoBackupSettings, reason: .appWillTerminate)
                guard shouldFlush, self.autoBackupSettings.isEnabled, self.autoBackupSettings.hasValidFolder else { return }
                self.autoBackupDebounceTask?.cancel()
                if let result = try? AutoBackupService.performBackup(
                    books: self.books,
                    seriesMeta: Array(self.seriesMeta.values),
                    seriesGroups: self.seriesGroups,
                    coversDirectory: self.database.coversDirectory,
                    settings: self.autoBackupSettings,
                    categories: self.categories,
                    deletedBuiltInCategoryIDs: self.deletedBuiltInCategories.map(\.id)
                ) {
                    var updated = self.autoBackupSettings
                    updated.lastBackupDate = result.timestamp
                    updated.lastBackupSummary = "\(result.bookCount) Bücher (beim Beenden gesichert)"
                    self.autoBackupSettings = updated
                }
            }
        }
    }
}
