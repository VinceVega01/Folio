import SwiftUI
import AppKit

struct UpdateAvailableSheet: View {
    @ObservedObject var vm: LibraryViewModel
    let release: AppReleaseInfo
    @Environment(\.dismiss) private var dismiss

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
                    }
                }
                Spacer()
            }

            Text("Möchtest du Folio jetzt direkt auf **\(release.tagName)** aktualisieren? Deine Bibliothek und Cover bleiben vollständig erhalten.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)

            if !release.releaseNotes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Neuerungen in \(release.tagName)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView {
                        Text(release.releaseNotes)
                            .font(.system(size: 12))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(10)
                    }
                    .frame(minHeight: 90, maxHeight: 170)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                    )
                }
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
        .frame(width: 490)
        .fixedSize(horizontal: false, vertical: true)
    }
}
