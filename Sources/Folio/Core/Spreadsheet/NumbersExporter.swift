import Foundation
import AppKit
import UniformTypeIdentifiers

// MARK: - Apple Numbers (.numbers) Exporter

public enum NumbersExportError: LocalizedError {
    case numbersNotInstalled
    case scriptFailed(String)
    case outputMissing

    public var errorDescription: String? {
        switch self {
        case .numbersNotInstalled:
            return "Apple Numbers ist auf diesem Mac nicht installiert. Nutze stattdessen den LibreOffice- (.ods) oder CSV-Export."
        case .scriptFailed(let detail):
            return "Apple Numbers konnte die Datei nicht erzeugen: \(detail)"
        case .outputMissing:
            return "Die erzeugte .numbers-Datei wurde von Apple Numbers nicht gespeichert."
        }
    }
}

public enum NumbersExporter {
    /// Known Apple Numbers bundle identifiers (Numbers Creator Studio v16+ and classic Numbers v14).
    private static let knownAppleBundleIDs = [
        "com.apple.Numbers",
        "com.apple.iWork.Numbers"
    ]

    /// Finds the preferred installed Apple Numbers bundle ID on this Mac.
    public static func detectInstalledNumbersBundleID() -> String? {
        if let numbersType = UTType(filenameExtension: "numbers"),
           let defaultAppURL = NSWorkspace.shared.urlForApplication(toOpen: numbersType),
           let bundle = Bundle(url: defaultAppURL),
           let bundleID = bundle.bundleIdentifier,
           knownAppleBundleIDs.contains(bundleID) {
            return bundleID
        }
        for bundleID in knownAppleBundleIDs {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
                return bundleID
            }
        }
        return nil
    }

    /// Exports a workbook to a genuine native `.numbers` document by generating an intermediate
    /// styled multi-sheet `.xlsx` (including embedded covers if enabled) and converting it via Apple Numbers.
    public static func exportNumbers(workbook: SpreadsheetWorkbook, to destinationURL: URL) async throws {
        guard let bundleID = detectInstalledNumbersBundleID() else {
            throw NumbersExportError.numbersNotInstalled
        }

        let xlsxData = XLSXWriter.makeXLSX(workbook: workbook)
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("FolioNumbersExport-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let tempXLSX = tempDir.appendingPathComponent("Folio-Inventar.xlsx")
        try xlsxData.write(to: tempXLSX, options: .atomic)

        // Preserve any pre-existing file at destinationURL so a failed export never causes data loss.
        let backupURL = tempDir.appendingPathComponent("previous.numbers")
        var movedExisting = false
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.moveItem(at: destinationURL, to: backupURL)
            movedExisting = true
        }

        let wasAlreadyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty

        let script = """
        on run argv
            set srcPath to item 1 of argv
            set dstPath to item 2 of argv
            set appBundleId to item 3 of argv
            set shouldQuit to (item 4 of argv) is "1"
            set srcFile to POSIX file srcPath
            set dstFile to POSIX file dstPath
            with timeout of 45 seconds
                tell application id appBundleId
                    set initialCount to count of documents
                    open srcFile
                    set waitSteps to 0
                    repeat while (count of documents) <= initialCount and waitSteps < 75
                        delay 0.2
                        set waitSteps to waitSteps + 1
                    end repeat
                    if (count of documents) <= initialCount then
                        error "Numbers hat die importierte Tabelle nicht rechtzeitig geöffnet." number -1712
                    end if
                    set importedDoc to front document
                    save importedDoc in dstFile
                    close importedDoc saving no
                    if shouldQuit and (count of documents) is 0 then
                        quit
                    end if
                end tell
            end timeout
        end run
        """

        do {
            try await runOsascript(
                script: script,
                arguments: [
                    tempXLSX.path,
                    destinationURL.path,
                    bundleID,
                    wasAlreadyRunning ? "0" : "1"
                ]
            )

            guard fm.fileExists(atPath: destinationURL.path) else {
                throw NumbersExportError.outputMissing
            }
        } catch {
            if movedExisting && !fm.fileExists(atPath: destinationURL.path) && fm.fileExists(atPath: backupURL.path) {
                try? fm.moveItem(at: backupURL, to: destinationURL)
            }
            throw error
        }
    }

    private static func runOsascript(script: String, arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-"] + arguments

                let stdinPipe = Pipe()
                let stderrPipe = Pipe()
                let stdoutPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardError = stderrPipe
                process.standardOutput = stdoutPipe

                do {
                    try process.run()
                    if let data = script.data(using: .utf8) {
                        stdinPipe.fileHandleForWriting.write(data)
                    }
                    try? stdinPipe.fileHandleForWriting.close()

                    process.waitUntilExit()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let errText = String(data: errData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        let friendly: String
                        if errText.contains("-1743") || errText.localizedCaseInsensitiveContains("not authorized") {
                            friendly = "Folio hat keine Automatisierungs-Freigabe für Numbers. Bitte unter Systemeinstellungen → Datenschutz & Sicherheit → Automation erlauben."
                        } else if errText.contains("-1712") || errText.localizedCaseInsensitiveContains("timed out") || errText.localizedCaseInsensitiveContains("Zeitüberschreitung") {
                            friendly = "Apple Numbers hat nicht rechtzeitig geantwortet. Falls Numbers erstmals startet, schließe bitte das Willkommens-Fenster in Numbers und exportiere erneut."
                        } else {
                            friendly = errText.isEmpty ? "osascript Exit-Code \(process.terminationStatus)" : errText
                        }
                        continuation.resume(throwing: NumbersExportError.scriptFailed(friendly))
                    }
                } catch {
                    continuation.resume(throwing: NumbersExportError.scriptFailed(error.localizedDescription))
                }
            }
        }
    }
}
