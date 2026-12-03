import Foundation

extension LibraryViewModel {
    // MARK: - GitHub Updates

    public func scheduleStartupUpdateCheck() {
        guard !didRunStartupUpdateCheck else { return }
        didRunStartupUpdateCheck = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.checkForUpdates(userInitiated: false)
        }
    }

    public func checkForUpdates(userInitiated: Bool) {
        guard !isCheckingForUpdates && !isInstallingUpdate else { return }
        isCheckingForUpdates = true
        updateInstallError = nil

        if userInitiated {
            showBanner(ScanBanner(
                kind: .loading,
                title: "Suche nach Updates …",
                subtitle: "Prüfe GitHub-Releases für Folio (aktuell v\(AppUpdateService.currentVersion))",
                bookID: nil
            ), autoDismissSeconds: 15)
        }

        Task {
            let outcome = await AppUpdateService.checkLatestRelease()
            await MainActor.run {
                self.isCheckingForUpdates = false
                switch outcome {
                case .updateAvailable(let release):
                    self.lastUpdateCheckNote = "Neue Version v\(release.version) verfügbar"
                    self.availableUpdate = release
                    if userInitiated {
                        self.dismissBanner()
                    }
                case .upToDate(let current, _):
                    self.lastUpdateCheckNote = "Aktuell (v\(current))"
                    if userInitiated {
                        self.showBanner(ScanBanner(
                            kind: .success,
                            title: "Folio ist auf dem neuesten Stand",
                            subtitle: "Installierte Version: v\(current)",
                            bookID: nil
                        ))
                    }
                case .failed(let message):
                    if userInitiated {
                        self.lastUpdateCheckNote = "Prüfung fehlgeschlagen"
                        self.showBanner(ScanBanner(
                            kind: .error,
                            title: "Update-Prüfung fehlgeschlagen",
                            subtitle: message,
                            bookID: nil
                        ))
                    }
                }
            }
        }
    }

    public func installAvailableUpdate(_ release: AppReleaseInfo) {
        guard !isInstallingUpdate else { return }
        isInstallingUpdate = true
        updateInstallError = nil
        updateInstallProgress = 0.0
        updateStatusMessage = "Bereite Download von \(release.tagName) vor …"

        Task {
            do {
                try await AppUpdateService.downloadAndInstall(release: release) { status, progress in
                    Task { @MainActor in
                        self.updateStatusMessage = status
                        self.updateInstallProgress = progress
                    }
                }
            } catch {
                await MainActor.run {
                    self.isInstallingUpdate = false
                    self.updateInstallProgress = nil
                    self.updateStatusMessage = ""
                    self.updateInstallError = error.localizedDescription
                }
            }
        }
    }
}
