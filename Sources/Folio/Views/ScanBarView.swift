import SwiftUI
import AppKit

/// Always-accessible macOS scan bar + background HID keyboard burst detector for standard barcode scanners.
struct ScanBarView: View {
    @ObservedObject var vm: LibraryViewModel
    @FocusState private var isScanFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // Scanner status badge
                Button {
                    vm.isScannerArmed.toggle()
                    if vm.isScannerArmed {
                        isScanFieldFocused = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(vm.isScannerArmed ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 8, height: 8)
                        Image(systemName: "barcode.viewfinder")
                            .font(.system(size: 13, weight: .semibold))
                        Text(vm.isScannerArmed ? "Scan-Modus aktiv" : "Scan-Modus aus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(vm.isScannerArmed ? Color.green.opacity(0.13) : Color.secondary.opacity(0.10))
                    .foregroundStyle(vm.isScannerArmed ? Color.green : Color.secondary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Im aktiven Scan-Modus fängt Folio Barcodes deines Handscanners direkt ab, auch ohne ins Feld zu klicken.")

                // Direct ISBN / Barcode input field
                HStack(spacing: 6) {
                    Image(systemName: "barcode")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 13))
                    TextField("ISBN scannen oder eintippen & Enter …", text: $vm.scanInputText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .focused($isScanFieldFocused)
                        .onSubmit {
                            vm.submitScanInput()
                            if vm.isScannerArmed {
                                isScanFieldFocused = true
                            }
                        }

                    if vm.activeLookupsCount > 0 {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else if !vm.scanInputText.isEmpty {
                        Button {
                            vm.scanInputText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isScanFieldFocused ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.12), lineWidth: 1)
                )

                Button("Hinzufügen") {
                    vm.submitScanInput()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(vm.scanInputText.trimmingCharacters(in: .whitespaces).isEmpty)

                Divider().frame(height: 18)

                // Sound toggle
                Button {
                    vm.soundEnabled.toggle()
                } label: {
                    Image(systemName: vm.soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(vm.soundEnabled ? Color.primary : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(vm.soundEnabled ? "Scan-Töne sind eingeschaltet" : "Scan-Töne sind stummgeschaltet")

                // Batch import button
                Button {
                    vm.isShowingBatchImport = true
                } label: {
                    Label("Stapel-Import", systemImage: "tray.and.arrow.down")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .help("Mehrere ISBNs auf einmal importieren (z. B. aus dem Speicher-Modus deines Scanners oder einer Textliste)")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            if let banner = vm.lastBanner {
                bannerRow(banner)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            Divider()
        }
        .animation(.easeInOut(duration: 0.2), value: vm.lastBanner?.id)
        .background(
            ScannerHIDInterceptor(isArmed: vm.isScannerArmed) { scannedCode in
                vm.handleScannedCode(scannedCode)
            }
        )
        .onReceive(NotificationCenter.default.publisher(for: .folioFocusScanner)) { _ in
            vm.isScannerArmed = true
            isScanFieldFocused = true
        }
    }

    @ViewBuilder
    private func bannerRow(_ banner: ScanBanner) -> some View {
        HStack(spacing: 10) {
            Group {
                switch banner.kind {
                case .loading:
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                case .success:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .duplicate:
                    Image(systemName: "doc.on.doc.fill").foregroundStyle(.orange)
                case .needsReview:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                case .error:
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                }
            }
            .font(.system(size: 14))

            VStack(alignment: .leading, spacing: 1) {
                Text(banner.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(banner.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if let bookID = banner.bookID, let book = vm.books.first(where: { $0.id == bookID }) {
                Button("Bearbeiten") {
                    vm.editingBook = book
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                vm.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(bannerTint(banner.kind).opacity(0.10))
    }

    private func bannerTint(_ kind: ScanBanner.Kind) -> Color {
        switch kind {
        case .loading: return .accentColor
        case .success: return .green
        case .duplicate: return .orange
        case .needsReview: return .yellow
        case .error: return .red
        }
    }
}

/// Captures rapid HID keyboard bursts from standard barcode scanners whenever the user is NOT actively typing in a TextField.
struct ScannerHIDInterceptor: NSViewRepresentable {
    var isArmed: Bool
    var onBarcodeScanned: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isArmed: isArmed, onBarcodeScanned: onBarcodeScanned)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.startMonitoring()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isArmed = isArmed
        context.coordinator.onBarcodeScanned = onBarcodeScanned
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopMonitoring()
    }

    final class Coordinator {
        var isArmed: Bool
        var onBarcodeScanned: (String) -> Void
        private var monitor: Any?
        private var buffer: String = ""
        private var lastKeyTime: TimeInterval = 0

        init(isArmed: Bool, onBarcodeScanned: @escaping (String) -> Void) {
            self.isArmed = isArmed
            self.onBarcodeScanned = onBarcodeScanned
        }

        func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self, self.isArmed else { return event }
                return self.handle(event: event)
            }
        }

        func stopMonitoring() {
            if let monitor = monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handle(event: NSEvent) -> NSEvent? {
            // Never interfere with Cmd/Ctrl/Option shortcuts
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            if !mods.isEmpty { return event }

            // Never steal keystrokes while a TextField / TextView has focus (or modal sheet is active)
            if let window = event.window {
                if window.attachedSheet != nil { return event }
                if window.firstResponder is NSTextView { return event }
            }

            let now = ProcessInfo.processInfo.systemUptime
            let delta = now - lastKeyTime

            // Return / Enter finishes a barcode burst
            if event.keyCode == 36 || event.keyCode == 76 {
                let digitCount = buffer.filter { ($0.isASCII && $0.isNumber) || $0 == "x" || $0 == "X" }.count
                if digitCount >= 10 && delta < 0.25 {
                    let scanned = buffer
                    buffer = ""
                    lastKeyTime = 0
                    DispatchQueue.main.async {
                        self.onBarcodeScanned(scanned)
                    }
                    return nil
                }
                buffer = ""
                return event
            }

            guard let chars = event.charactersIgnoringModifiers, chars.count == 1, let ch = chars.first else {
                return event
            }

            // Valid barcode scan characters (digits, X, dashes, spaces inside bursts, German layout ß, and ISBN/EAN prefix letters)
            let hasActiveBurst = !buffer.isEmpty && delta <= 0.18
            let isPrefixLetter = "ISBNEAisbnea".contains(ch)
            let isSeparator = "-ß–—−/_:?".contains(ch) || (ch == " " && hasActiveBurst)
            let isBarcodeChar = (ch.isASCII && ch.isNumber) || ch == "x" || ch == "X" || isSeparator || isPrefixLetter
            if isBarcodeChar {
                if delta > 0.18 {
                    buffer = ""
                }
                buffer.append(ch)
                lastKeyTime = now
                // Swallow once it looks like a scanner burst (>= 2 rapid characters)
                return buffer.count >= 2 ? nil : event
            } else {
                buffer = ""
                return event
            }
        }
    }
}

extension Notification.Name {
    static let folioFocusScanner = Notification.Name("folioFocusScanner")
}
