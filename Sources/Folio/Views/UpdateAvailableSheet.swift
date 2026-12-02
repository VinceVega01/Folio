import SwiftUI
import AppKit

struct UpdateAvailableSheet: View {
    @ObservedObject var vm: LibraryViewModel
    let release: AppReleaseInfo
    @Environment(\.dismiss) private var dismiss

    private var formattedLines: [PatchNoteBlock] {
        PatchNoteParser.parse(release.releaseNotes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 46, height: 46)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Neue Version verfügbar")
                        .font(.title3.weight(.bold))
                    HStack(spacing: 6) {
                        Text("v\(AppUpdateService.currentVersion)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("v\(release.version)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                        if let size = release.formattedAssetSize {
                            Text("· \(size)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let published = release.publishedAt {
                            Text("· \(published.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }

            Text("Möchtest du Folio jetzt direkt auf **\(release.tagName)** aktualisieren? Deine Bibliothek, Cover und Einstellungen bleiben vollständig erhalten.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)

            // Patchnotes box
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.plaintext")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("Patchnotes (\(release.tagName))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if formattedLines.isEmpty {
                            Text("Für dieses Release wurden keine ausführlichen Patchnotes hinterlegt.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(formattedLines) { block in
                                switch block.kind {
                                case .heading(let title):
                                    Text(inlineMarkdown(title))
                                        .font(.system(size: 12.5, weight: .bold))
                                        .padding(.top, block.index == 0 ? 0 : 6)
                                case .bullet(let text):
                                    HStack(alignment: .top, spacing: 7) {
                                        Text("•")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(Color.accentColor)
                                        Text(inlineMarkdown(text))
                                            .font(.system(size: 12))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                case .numbered(let prefix, let text):
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(prefix)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                        Text(inlineMarkdown(text))
                                            .font(.system(size: 12))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                case .quote(let text):
                                    Text(inlineMarkdown(text))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.primary.opacity(0.04))
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                case .paragraph(let text):
                                    Text(inlineMarkdown(text))
                                        .font(.system(size: 12))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(12)
                }
                .frame(minHeight: 130, maxHeight: 240)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                )
            }

            if vm.isInstallingUpdate {
                VStack(alignment: .leading, spacing: 6) {
                    if let progress = vm.updateInstallProgress {
                        ProgressView(value: progress, total: 1.0)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(vm.updateStatusMessage.isEmpty ? "Installiere Update …" : vm.updateStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let errorMessage = vm.updateInstallError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Divider()

            HStack {
                Button("Später") {
                    vm.availableUpdate = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(vm.isInstallingUpdate)

                Button("Auf GitHub ansehen") {
                    NSWorkspace.shared.open(release.htmlURL)
                }
                .disabled(vm.isInstallingUpdate)

                Spacer()

                if release.assetDownloadURL != nil {
                    Button {
                        vm.installAvailableUpdate(release)
                    } label: {
                        Label("Jetzt aktualisieren", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(vm.isInstallingUpdate)
                } else {
                    Button {
                        NSWorkspace.shared.open(release.htmlURL)
                        vm.availableUpdate = nil
                        dismiss()
                    } label: {
                        Label("Auf GitHub herunterladen", systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 530)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func inlineMarkdown(_ text: String) -> AttributedString {
        if let parsed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return parsed
        }
        return AttributedString(text)
    }
}

// MARK: - Lightweight Markdown Patchnotes Parser

private struct PatchNoteBlock: Identifiable {
    enum Kind {
        case heading(String)
        case bullet(String)
        case numbered(String, String)
        case quote(String)
        case paragraph(String)
    }

    let index: Int
    let kind: Kind
    var id: Int { index }
}

private enum PatchNoteParser {
    static func parse(_ raw: String) -> [PatchNoteBlock] {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var blocks: [PatchNoteBlock] = []
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line != "---" else { continue }

            let idx = blocks.count
            if line.hasPrefix("### ") {
                blocks.append(PatchNoteBlock(index: idx, kind: .heading(String(line.dropFirst(4)))))
            } else if line.hasPrefix("## ") {
                blocks.append(PatchNoteBlock(index: idx, kind: .heading(String(line.dropFirst(3)))))
            } else if line.hasPrefix("# ") {
                blocks.append(PatchNoteBlock(index: idx, kind: .heading(String(line.dropFirst(2)))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                blocks.append(PatchNoteBlock(index: idx, kind: .bullet(String(line.dropFirst(2)))))
            } else if line.hasPrefix("> ") {
                blocks.append(PatchNoteBlock(index: idx, kind: .quote(String(line.dropFirst(2)))))
            } else if let dotRange = line.range(of: ". "),
                      dotRange.lowerBound > line.startIndex,
                      line[..<dotRange.lowerBound].allSatisfy(\.isNumber) {
                let prefix = String(line[..<dotRange.upperBound]).trimmingCharacters(in: .whitespaces)
                let rest = String(line[dotRange.upperBound...])
                blocks.append(PatchNoteBlock(index: idx, kind: .numbered(prefix, rest)))
            } else {
                blocks.append(PatchNoteBlock(index: idx, kind: .paragraph(line)))
            }
        }
        return blocks
    }
}
