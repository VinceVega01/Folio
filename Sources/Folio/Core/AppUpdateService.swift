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

    /// Current app version from Info.plist (with fallback for `swift run` / unit tests).
    public static var currentVersion: String {
        if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return normalizedVersion(v)
        }
        return "1.4.0"
    }

    /// Strips leading `v`/`V` and trims whitespace.
    public static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// Compares semantic version strings like `"1.4.0"` vs `"1.3.1"` or `"1.10.0"` vs `"1.9.9"`.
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
        return false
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
            let zipAssets = assets.filter { asset in
                let name = (asset["name"] as? String)?.lowercased() ?? ""
                return name.hasSuffix(".zip")
            }
            let preferred = zipAssets.first { asset in
                let name = (asset["name"] as? String)?.lowercased() ?? ""
                return name.contains("folio") && (name.contains("macos") || name.contains("arm64") || name.contains("app"))
            } ?? zipAssets.first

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

    /// Downloads the release `.zip`, extracts `Folio.app`, stages a safe detached swap script,
    /// and restarts Folio into the new version.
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

        // 1. Stream download with progress
        onStatus("Lade Folio \(release.tagName) herunter …", 0.0)

        var req = URLRequest(url: downloadURL)
        req.timeoutInterval = 120
        req.setValue("Folio/\(currentVersion) (macOS)", forHTTPHeaderField: "User-Agent")

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.invalidHTTPStatus(0)
        }
        guard (200...299).contains(http.statusCode) else {
            throw AppUpdateError.invalidHTTPStatus(http.statusCode)
        }

        let expectedBytes = http.expectedContentLength > 0 ? http.expectedContentLength : (release.assetSizeBytes ?? -1)
        fm.createFile(atPath: zipURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: zipURL)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var receivedBytes: Int64 = 0
        var lastReportedFraction: Double = -1

        for try await byte in asyncBytes {
            buffer.append(byte)
            if buffer.count >= 65_536 {
                handle.write(buffer)
                receivedBytes += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expectedBytes > 0 {
                    let fraction = min(0.99, Double(receivedBytes) / Double(expectedBytes))
                    if fraction - lastReportedFraction >= 0.02 {
                        lastReportedFraction = fraction
                        onStatus("Lade Folio \(release.tagName) herunter …", fraction)
                    }
                }
            }
        }
        if !buffer.isEmpty {
            handle.write(buffer)
            receivedBytes += Int64(buffer.count)
        }
        try handle.close()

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

        for _ in $(seq 1 60); do
            if ! kill -0 "${OLD_PID}" 2>/dev/null; then
                break
            fi
            sleep 0.25
        done

        if [[ -d "${DST_APP}" ]]; then
            mv "${DST_APP}" "${BACKUP_APP}"
        fi

        if /usr/bin/ditto "${SRC_APP}" "${DST_APP}"; then
            /usr/bin/xattr -dr com.apple.quarantine "${DST_APP}" 2>/dev/null || true
            rm -rf "${BACKUP_APP}" "${STAGING_DIR}"
            /usr/bin/open -a "${DST_APP}"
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

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        launcher.arguments = ["/bin/bash", updaterScriptURL.path]
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        launcher.standardInput = FileHandle.nullDevice
        try launcher.run()

        // Gracefully quit current instance so the detached script replaces & relaunches Folio
        await MainActor.run {
            NSApp.terminate(nil)
        }
    }

    private static func resolveInstallTargetURL() -> URL {
        let current = Bundle.main.bundleURL
        if current.pathExtension == "app" && current.path.hasPrefix("/Applications/") {
            return current
        }
        if current.pathExtension == "app" && FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) {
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
