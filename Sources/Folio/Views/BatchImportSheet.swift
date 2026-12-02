import SwiftUI

struct BatchImportSheet: View {
    @ObservedObject var vm: LibraryViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var rawInput: String = ""

    private var detectedCount: Int {
        ISBNUtils.extractAllISBNs(from: rawInput).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Stapel-Import (BCST-42 Speicher-Modus & Listen)")
                        .font(.title3.weight(.bold))
                    Text("Füge hier mehrere ISBNs ein oder übertrage alle gespeicherten Scans aus deinem Inateck BCST-42 direkt in dieses Feld.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !vm.batchProgress.isRunning && vm.batchProgress.logLines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $rawInput)
                        .font(.system(size: 13, design: .monospaced))
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        )
                        .frame(minHeight: 220)

                    HStack {
                        Label(
                            detectedCount == 1
                                ? "1 gültige ISBN erkannt"
                                : "\(detectedCount) gültige ISBNs erkannt",
                            systemImage: detectedCount > 0 ? "checkmark.circle.fill" : "barcode"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(detectedCount > 0 ? .green : .secondary)

                        Spacer()

                        Button("Beispiel einfügen (Test)") {
                            rawInput = """
                            9783551745811
                            9783551745828
                            9783551745842
                            9783551745859
                            """
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if vm.batchProgress.total > 0 {
                        HStack {
                            Text(vm.batchProgress.isRunning
                                 ? "Verarbeite \(vm.batchProgress.completed) von \(vm.batchProgress.total) …"
                                 : "Import abgeschlossen (\(vm.batchProgress.completed) / \(vm.batchProgress.total))")
                                .font(.headline)
                            Spacer()
                            HStack(spacing: 10) {
                                Label("\(vm.batchProgress.added)", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                Label("\(vm.batchProgress.needsReview)", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Label("\(vm.batchProgress.duplicates)", systemImage: "doc.on.doc.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption.weight(.semibold))
                        }

                        ProgressView(value: Double(vm.batchProgress.completed), total: Double(max(1, vm.batchProgress.total)))
                    }

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(vm.batchProgress.logLines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 12, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                    }
                    .frame(minHeight: 210)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    )
                }
            }

            HStack {
                if !vm.batchProgress.logLines.isEmpty && !vm.batchProgress.isRunning {
                    Button("Neuer Stapel") {
                        rawInput = ""
                        vm.batchProgress = BatchProgress()
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button(vm.batchProgress.isRunning ? "Im Hintergrund weiterlaufen" : "Schließen") {
                    if !vm.batchProgress.isRunning {
                        vm.batchProgress = BatchProgress()
                    }
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                if vm.batchProgress.logLines.isEmpty {
                    Button("Import starten (\(detectedCount))") {
                        vm.runBatchImport(rawText: rawInput)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(detectedCount == 0)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 560, height: 420)
    }
}
