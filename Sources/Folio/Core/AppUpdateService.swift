import Foundation
import AppKit

public struct AppReleaseInfo: Identifiable, Equatable {
    public var id: String { tagName }
    public let tagName: String
    public let version: String
    public let title: String
    public let releaseNotes: String
    public let htmlURL: URL
    public let publishedAt: Date?
    public let assetName: String?
    public let assetDownloadURL: URL?
    public let assetSizeBytes: Int64?

    public var formattedAssetSize: String? {
        guard let bytes = assetSizeBytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

public enum UpdateCheckOutcome: Equatable {
    case updateAvailable(AppReleaseInfo)
    case upToDate(currentVersion: String, latestVersion: String)
    case failed(String)
}

public enum AppUpdateError: LocalizedError {
    case missingDownloadAsset
    case invalidHTTPStatus(Int)
    case extractionFailed(String)
    case appBundleNotFoundInArchive
    case targetNotWritable(String)

    public var errorDescription: String? {
        switch self {
        case .missingDownloadAsset:
            return "Dieses GitHub-Release enthält kein direkt installierbares macOS-Archiv (.zip). Bitte lade das Update manuell über GitHub herunter."
        case .invalidHTTPStatus(let code):
            return "Download fehlgeschlagen (HTTP \(code))."
        case .extractionFailed(let detail):
            return "Das Update-Archiv konnte nicht entpackt werden: \(detail)"
        case .appBundleNotFoundInArchive:
            return "Im heruntergeladenen Archiv wurde keine gültige Folio.app gefunden."
        case .targetNotWritable(let path):
            return "Folio kann am aktuellen Speicherort (\(path)) nicht automatisch ersetzt werden. Bitte lade das Update direkt über GitHub."
        }
    }
}

public enum AppUpdateService {
    public static let githubOwner = "VinceVega01"
    public static let githubRepo = "Folio"
    public static let releasesPageURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases")!
    public static let repositoryURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)")!
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(githubOwner)/\(githubRepo)/releases/latest")!

    /// Captured once at process launch so in-place bundle replacements cannot confuse the running version.
    /// Only trusts Info.plist when running inside an `.app` bundle (so `swift test` / `xctest` uses `AppVersion.current`).
    public static let currentVersion: String = {
        if Bundle.main.bundleURL.pathExtension == "app",
           let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return normalizedVersion(v)
        }
        return normalizedVersion(AppVersion.current)
    }()

    /// Strips leading `v`/`V` and trims whitespace.
    public static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// Compares semantic version strings like `"1.4.2"` vs `"1.4.1"`, `"1.10.0"` vs `"1.9.9"`,
    /// and prerelease tags like `"1.5.0"` (final) > `"1.5.0-dev"` (local dev build) > `"1.4.3"`.
    public static func isVersion(_ remote: String, newerThan local: String) -> Bool {
        let rParts = versionComponents(remote)
        let lParts = versionComponents(local)
        let count = max(rParts.count, lParts.count)
        guard count > 0 else { return false }

        for i in 0..<count {
            let rv = i < rParts.count ? rParts[i] : 0
            let lv = i < lParts.count ? lParts[i] : 0
            if rv != lv {
                return rv > lv
            }
        }

        // Same numeric core (e.g. 1.5.0 vs 1.5.0-dev): final release is newer than prerelease.
        let rIsPrerelease = isPrerelease(remote)
        let lIsPrerelease = isPrerelease(local)
        if lIsPrerelease && !rIsPrerelease {
            return true
        }
        return false
    }

    private static func isPrerelease(_ raw: String) -> Bool {
        let clean = normalizedVersion(raw)
        return clean.contains("-")
    }

    private static func versionComponents(_ raw: String) -> [Int] {
        let clean = normalizedVersion(raw)
            .split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        let core = clean
            .split(separator: "+", maxSplits: 1).first.map(String.init) ?? ""
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    // MARK: - GitHub API Check

    public static func checkLatestRelease(currentVersion: String = AppUpdateService.currentVersion) async -> UpdateCheckOutcome {
        var request = URLRequest(url: latestReleaseAPIURL)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Folio/\(currentVersion) (macOS)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed("Ungültige Serverantwort von GitHub.")
            }
            if http.statusCode == 404 {
                return .upToDate(currentVersion: currentVersion, latestVersion: currentVersion)
            }
            guard (200...299).contains(http.statusCode) else {
                return .failed("GitHub-Abfrage fehlgeschlagen (HTTP \(http.statusCode)).")
            }

            guard let release = parseLatestReleaseJSON(data: data) else {
                return .failed("GitHub-Release-Daten konnten nicht gelesen werden.")
            }

            if isVersion(release.version, newerThan: currentVersion) {
                return .updateAvailable(release)
            } else {
                return .upToDate(currentVersion: currentVersion, latestVersion: release.version)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public static func parseLatestReleaseJSON(data: Data) -> AppReleaseInfo? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = json["tag_name"] as? String,
              !tagName.isEmpty else {
            return nil
        }

        let version = normalizedVersion(tagName)
        let rawTitle = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (rawTitle?.isEmpty == false) ? rawTitle! : "Folio \(tagName)"
        let body = (json["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let htmlURL = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPageURL

        let iso = ISO8601DateFormatter()
        let publishedAt = (json["published_at"] as? String).flatMap { iso.date(from: $0) }

        var chosenName: String?
        var chosenURL: URL?
        var chosenSize: Int64?

        if let assets = json["assets"] as? [[String: Any]] {
            let macCompatibleZips = assets.filter { asset in
                let name = (asset["name"] as? String)?.lowercased() ?? ""
                guard name.hasSuffix(".zip") else { return false }
                let isOtherPlatform = name.contains("windows")
                    || name.contains("win32")
                    || name.contains("win64")
                    || name.contains("linux")
                    || name.contains("x86_64")
                    || name.contains("portable")
                return !isOtherPlatform
            }
            let preferred = macCompatibleZips.first { asset in
                let name = (asset["name"] as? String)?.lowercased() ?? ""
                return name.contains("folio") && (name.contains("macos") || name.contains("arm64") || name.contains("darwin") || name.contains("app"))
            } ?? macCompatibleZips.first { asset in
                let name = (asset["name"] as? String)?.lowercased() ?? ""
                return name.contains("macos") || name.contains("arm64") || name.contains("darwin")
            } ?? macCompatibleZips.first

            if let asset = preferred,
               let urlStr = asset["browser_download_url"] as? String,
               let url = URL(string: urlStr) {
                chosenName = asset["name"] as? String
                chosenURL = url
                if let sizeNum = asset["size"] as? NSNumber {
                    chosenSize = sizeNum.int64Value
                }
            }
        }

        return AppReleaseInfo(
            tagName: tagName,
            version: version,
            title: title,
            releaseNotes: body,
            htmlURL: htmlURL,
            publishedAt: publishedAt,
            assetName: chosenName,
            assetDownloadURL: chosenURL,
            assetSizeBytes: chosenSize
        )
    }

    // MARK: - Download & In-Place macOS App Update

    /// Downloads the release `.zip` at native speed, extracts `Folio.app`, stages a detached
    /// swap-and-relaunch script, cleanly exits the running app (even while a sheet is open),
    /// replaces `Folio.app`, and launches the updated version.
    public static func downloadAndInstall(
        release: AppReleaseInfo,
        onStatus: @escaping @Sendable (String, Double?) -> Void
    ) async throws {
        guard let downloadURL = release.assetDownloadURL else {
            throw AppUpdateError.missingDownloadAsset
        }

        let targetAppURL = resolveInstallTargetURL()
        let targetParent = targetAppURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: targetParent.path) else {
            throw AppUpdateError.targetNotWritable(targetAppURL.path)
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("FolioUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let zipURL = stagingDir.appendingPathComponent(release.assetName ?? "Folio-update.zip")
        let extractDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        // 1. Native fast download with progress
        onStatus("Lade Folio \(release.tagName) herunter …", 0.0)
        try await downloadFile(
            from: downloadURL,
            to: zipURL,
            expectedBytesHint: release.assetSizeBytes
        ) { fraction in
            onStatus("Lade Folio \(release.tagName) herunter …", fraction)
        }

        // 2. Extract archive via ditto (preserves macOS app bundle metadata & permissions)
        onStatus("Entpacke Update …", nil)
        try await runProcess(
            executable: "/usr/bin/ditto",
            arguments: ["-x", "-k", zipURL.path, extractDir.path]
        )

        guard let extractedApp = findAppBundle(in: extractDir) else {
            throw AppUpdateError.appBundleNotFoundInArchive
        }
        let binaryPath = extractedApp.appendingPathComponent("Contents/MacOS/Folio").path
        guard fm.isExecutableFile(atPath: binaryPath) else {
            throw AppUpdateError.appBundleNotFoundInArchive
        }

        // 3. Stage detached swap-and-relaunch script
        onStatus("Installiere Folio \(release.tagName) und starte neu …", nil)
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let updaterScriptURL = stagingDir.appendingPathComponent("apply_update.sh")
        let script = """
        #!/usr/bin/env bash
        set -euo pipefail
        OLD_PID="\(currentPID)"
        SRC_APP=\(shellQuote(extractedApp.path))
        DST_APP=\(shellQuote(targetAppURL.path))
        STAGING_DIR=\(shellQuote(stagingDir.path))
        BACKUP_APP="${DST_APP}.folio-backup-${OLD_PID}"

        # Wait cleanly for Folio to exit (up to 6s), then force-stop if a modal sheet held it open
        for _ in $(seq 1 24); do
            if ! kill -0 "${OLD_PID}" 2>/dev/null; then
                break
            fi
            sleep 0.25
        done
        if kill -0 "${OLD_PID}" 2>/dev/null; then
            kill -TERM "${OLD_PID}" 2>/dev/null || true
            sleep 0.6
        fi
        if kill -0 "${OLD_PID}" 2>/dev/null; then
            kill -KILL "${OLD_PID}" 2>/dev/null || true
            sleep 0.4
        fi

        if [[ -d "${DST_APP}" ]]; then
            mv "${DST_APP}" "${BACKUP_APP}"
        fi

        if /usr/bin/ditto "${SRC_APP}" "${DST_APP}"; then
            /usr/bin/xattr -dr com.apple.quarantine "${DST_APP}" 2>/dev/null || true
            rm -rf "${BACKUP_APP}" "${STAGING_DIR}"
            sleep 0.3
            /usr/bin/open -n "${DST_APP}"
        else
            rm -rf "${DST_APP}" 2>/dev/null || true
            if [[ -d "${BACKUP_APP}" ]]; then
                mv "${BACKUP_APP}" "${DST_APP}"
            fi
            rm -rf "${STAGING_DIR}"
            exit 1
        fi
        """
        try Data(script.utf8).write(to: updaterScriptURL, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: updaterScriptURL.path)

        // Launch fully detached from Folio's session via `nohup`
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        launcher.arguments = ["/bin/bash", updaterScriptURL.path]
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        launcher.standardInput = FileHandle.nullDevice
        try launcher.run()

        // IMPORTANT: On macOS AppKit, `NSApp.terminate(nil)` is blocked while a SwiftUI `.sheet` is open!
        // Close all sheets/windows first and exit cleanly so the detached script immediately swaps & relaunches.
        await MainActor.run {
            for window in NSApp.windows {
                for sheet in window.sheets {
                    window.endSheet(sheet)
                }
                window.orderOut(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                exit(0)
            }
        }
    }

    private static func downloadFile(
        from url: URL,
        to destinationURL: URL,
        expectedBytesHint: Int64?,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let delegate = FileDownloadDelegate(
            destinationURL: destinationURL,
            expectedBytesHint: expectedBytesHint,
            onProgress: onProgress
        )
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url)
        req.setValue("Folio/\(currentVersion) (macOS)", forHTTPHeaderField: "User-Agent")

        try await delegate.start(request: req, in: session)
    }

    private static func resolveInstallTargetURL() -> URL {
        let current = Bundle.main.bundleURL
        let path = current.path
        if current.pathExtension == "app",
           !path.contains("AppTranslocation"),
           FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) {
            return current
        }
        return URL(fileURLWithPath: "/Applications/Folio.app", isDirectory: true)
    }

    private static func findAppBundle(in directory: URL) -> URL? {
        let direct = directory.appendingPathComponent("Folio.app", isDirectory: true)
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for item in items {
            if item.pathExtension == "app" {
                return item
            }
            let nested = item.appendingPathComponent("Folio.app", isDirectory: true)
            if FileManager.default.fileExists(atPath: nested.path) {
                return nested
            }
        }
        return nil
    }

    private static func runProcess(executable: String, arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = FileHandle.nullDevice
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        continuation.resume(throwing: AppUpdateError.extractionFailed(errText.isEmpty ? "Exit-Code \(proc.terminationStatus)" : errText))
                    }
                } catch {
                    continuation.resume(throwing: AppUpdateError.extractionFailed(error.localizedDescription))
                }
            }
        }
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - Fast Native URLSession Download Delegate

private final class FileDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let expectedBytesHint: Int64?
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var lastFraction: Double = -1
    private var moveError: Error?

    init(destinationURL: URL, expectedBytesHint: Int64?, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destinationURL = destinationURL
        self.expectedBytesHint = expectedBytesHint
        self.onProgress = onProgress
    }

    func start(request: URLRequest, in session: URLSession) async throws {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (expectedBytesHint ?? -1)
        guard total > 0 else { return }
        let fraction = min(0.99, Double(totalBytesWritten) / Double(total))
        if fraction - lastFraction >= 0.02 {
            lastFraction = fraction
            onProgress(fraction)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            moveError = AppUpdateError.invalidHTTPStatus(http.statusCode)
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            onProgress(1.0)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let cont = continuation else { return }
        continuation = nil
        if let err = error ?? moveError {
            cont.resume(throwing: err)
        } else {
            cont.resume()
        }
    }
}
