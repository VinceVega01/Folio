import Foundation
import AppKit

// MARK: - Feedback Events & Presets

public enum SoundFeedbackEvent: String, CaseIterable, Identifiable, Codable {
    case success = "success"
    case duplicate = "duplicate"
    case needsReview = "needs_review"
    case error = "error"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .success: return "Akzeptiert / Erkannt"
        case .duplicate: return "Duplikat"
        case .needsReview: return "Nicht gefunden (Prüfen)"
        case .error: return "Fehler / Ungültiger Code"
        }
    }

    public var description: String {
        switch self {
        case .success: return "Buch wurde erkannt oder hinzugefügt"
        case .duplicate: return "ISBN ist bereits im Regal vorhanden"
        case .needsReview: return "ISBN online nicht gefunden"
        case .error: return "Barcode ist keine gültige ISBN"
        }
    }

    public var symbolName: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .duplicate: return "doc.on.doc.fill"
        case .needsReview: return "questionmark.circle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    public var defaultScannerPreset: SoundPreset {
        switch self {
        case .success: return .beep
        case .duplicate: return .doubleBeep
        case .needsReview: return .honk
        case .error: return .descendingError
        }
    }

    public var defaultMacOSPreset: SoundPreset {
        switch self {
        case .success: return .macGlass
        case .duplicate: return .macPop
        case .needsReview: return .macFunk
        case .error: return .macBasso
        }
    }
}

public enum SoundPreset: String, CaseIterable, Identifiable, Codable {
    // Synthesized Scanner Sounds
    case beep = "synth_beep"
    case chime = "synth_chime"
    case doubleBeep = "synth_double_beep"
    case tripleBeep = "synth_triple_beep"
    case honk = "synth_honk"
    case descendingError = "synth_descending_error"

    // macOS System Sounds
    case macGlass = "mac_Glass"
    case macPop = "mac_Pop"
    case macFunk = "mac_Funk"
    case macBasso = "mac_Basso"
    case macPing = "mac_Ping"
    case macHero = "mac_Hero"
    case macPurr = "mac_Purr"
    case macSosumi = "mac_Sosumi"

    // Special
    case customFile = "custom_file"
    case silent = "silent"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .beep: return "Einfaches Piep (Scanner)"
        case .chime: return "Helles Ping (Bestätigung)"
        case .doubleBeep: return "Doppelpiep"
        case .tripleBeep: return "Dreifach-Piep"
        case .honk: return "Tröte / Hupe"
        case .descendingError: return "Tiefer Fehlerton (Absteigend)"
        case .macGlass: return "macOS: Glass"
        case .macPop: return "macOS: Pop"
        case .macFunk: return "macOS: Funk"
        case .macBasso: return "macOS: Basso"
        case .macPing: return "macOS: Ping"
        case .macHero: return "macOS: Hero"
        case .macPurr: return "macOS: Purr"
        case .macSosumi: return "macOS: Sosumi"
        case .customFile: return "Eigene MP3 / Audiodatei"
        case .silent: return "Stumm (kein Ton)"
        }
    }

    public var systemSoundName: String? {
        guard rawValue.hasPrefix("mac_") else { return nil }
        return String(rawValue.dropFirst(4))
    }

    public static var scannerPresets: [SoundPreset] {
        [.beep, .chime, .doubleBeep, .tripleBeep, .honk, .descendingError]
    }

    public static var macOSPresets: [SoundPreset] {
        [.macGlass, .macPop, .macFunk, .macBasso, .macPing, .macHero, .macPurr, .macSosumi]
    }
}

public struct EventSoundConfig: Equatable, Codable {
    public var preset: SoundPreset
    /// Filename stored inside `~/Library/Application Support/Folio/sounds/`
    public var customStoredFilename: String?
    /// Human-readable original filename (e.g. "kasse.mp3")
    public var customDisplayName: String?

    public init(
        preset: SoundPreset,
        customStoredFilename: String? = nil,
        customDisplayName: String? = nil
    ) {
        self.preset = preset
        self.customStoredFilename = customStoredFilename
        self.customDisplayName = customDisplayName
    }
}

public struct SoundFeedbackSettings: Equatable, Codable {
    public var configs: [SoundFeedbackEvent: EventSoundConfig]

    public init(configs: [SoundFeedbackEvent: EventSoundConfig]) {
        self.configs = configs
    }

    public static var scannerDefault: SoundFeedbackSettings {
        var map: [SoundFeedbackEvent: EventSoundConfig] = [:]
        for ev in SoundFeedbackEvent.allCases {
            map[ev] = EventSoundConfig(preset: ev.defaultScannerPreset)
        }
        return SoundFeedbackSettings(configs: map)
    }

    public static var macOSDefault: SoundFeedbackSettings {
        var map: [SoundFeedbackEvent: EventSoundConfig] = [:]
        for ev in SoundFeedbackEvent.allCases {
            map[ev] = EventSoundConfig(preset: ev.defaultMacOSPreset)
        }
        return SoundFeedbackSettings(configs: map)
    }

    public func config(for event: SoundFeedbackEvent) -> EventSoundConfig {
        configs[event] ?? EventSoundConfig(preset: event.defaultScannerPreset)
    }
}

// MARK: - Sound Player & Synthesizer

public enum SoundFeedback {
    private static let prefsKey = "folio.pref.soundFeedbackSettings.v1"
    private static var synthCache: [SoundPreset: Data] = [:]
    private static var activeSounds: [NSSound] = []
    private static let lock = NSLock()

    public static var soundsDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Folio/sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func loadSettings() -> SoundFeedbackSettings {
        guard let data = UserDefaults.standard.data(forKey: prefsKey),
              let decoded = try? JSONDecoder().decode(SoundFeedbackSettings.self, from: data) else {
            return .scannerDefault
        }
        return decoded
    }

    public static func saveSettings(_ settings: SoundFeedbackSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: prefsKey)
        }
    }

    /// Copies a user-selected audio file (MP3, WAV, M4A, AIFF, CAF) into Folio's own sounds folder
    /// so it keeps working even if the original file is moved or deleted later.
    public static func importCustomSound(from sourceURL: URL, for event: SoundFeedbackEvent) throws -> (storedFilename: String, displayName: String) {
        let fm = FileManager.default
        let dir = soundsDirectory
        let ext = sourceURL.pathExtension.isEmpty ? "mp3" : sourceURL.pathExtension.lowercased()
        let storedFilename = "custom_\(event.rawValue).\(ext)"
        let targetURL = dir.appendingPathComponent(storedFilename)

        // Remove any previous custom audio files for this event with different extensions
        if let existing = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for file in existing where file.lastPathComponent.hasPrefix("custom_\(event.rawValue).") {
                try? fm.removeItem(at: file)
            }
        }
        try fm.copyItem(at: sourceURL, to: targetURL)
        return (storedFilename, sourceURL.lastPathComponent)
    }

    public static func customSoundURL(storedFilename: String?) -> URL? {
        guard let name = storedFilename, !name.isEmpty else { return nil }
        let url = soundsDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Playback API

    public static func playSuccess(enabled: Bool, settings: SoundFeedbackSettings? = nil) {
        play(.success, enabled: enabled, settings: settings)
    }

    public static func playDuplicate(enabled: Bool, settings: SoundFeedbackSettings? = nil) {
        play(.duplicate, enabled: enabled, settings: settings)
    }

    public static func playNeedsReview(enabled: Bool, settings: SoundFeedbackSettings? = nil) {
        play(.needsReview, enabled: enabled, settings: settings)
    }

    public static func playError(enabled: Bool, settings: SoundFeedbackSettings? = nil) {
        play(.error, enabled: enabled, settings: settings)
    }

    public static func play(_ event: SoundFeedbackEvent, enabled: Bool, settings: SoundFeedbackSettings? = nil) {
        guard enabled else { return }
        let activeSettings = settings ?? loadSettings()
        let cfg = activeSettings.config(for: event)
        play(config: cfg)
    }

    public static func play(config: EventSoundConfig) {
        switch config.preset {
        case .silent:
            return
        case .customFile:
            if let url = customSoundURL(storedFilename: config.customStoredFilename),
               let sound = NSSound(contentsOf: url, byReference: false) {
                playSoundRetained(sound)
            } else {
                // Fallback beep if custom file missing
                play(config: EventSoundConfig(preset: .beep))
            }
        case .macGlass, .macPop, .macFunk, .macBasso, .macPing, .macHero, .macPurr, .macSosumi:
            if let name = config.preset.systemSoundName,
               let sound = NSSound(named: NSSound.Name(name)) {
                playSoundRetained(sound)
            }
        case .beep, .chime, .doubleBeep, .tripleBeep, .honk, .descendingError:
            let wavData = synthesizedWAV(for: config.preset)
            if let sound = NSSound(data: wavData) {
                playSoundRetained(sound)
            }
        }
    }

    private static func playSoundRetained(_ sound: NSSound) {
        DispatchQueue.main.async {
            // Stop finished sounds and keep active sounds alive until completion
            activeSounds.removeAll { !$0.isPlaying }
            if activeSounds.count > 6 {
                activeSounds.removeFirst(activeSounds.count - 6)
            }
            sound.stop()
            activeSounds.append(sound)
            sound.play()
        }
    }

    // MARK: - Pure-Swift PCM WAV Synthesizer (44.1 kHz, 16-bit mono)

    public static func synthesizedWAV(for preset: SoundPreset) -> Data {
        lock.lock()
        if let cached = synthCache[preset] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let samples: [Int16]
        switch preset {
        case .beep:
            // Classic crisp barcode scanner single beep
            samples = synthTone(frequency: 1680, duration: 0.115, waveform: .sine, amplitude: 0.42)
        case .chime:
            // Pleasant rising two-note confirmation chime (C6 -> E6)
            samples = synthTone(frequency: 1046.5, duration: 0.085, waveform: .sine, amplitude: 0.38)
                + synthSilence(duration: 0.020)
                + synthTone(frequency: 1318.5, duration: 0.145, waveform: .sine, amplitude: 0.42)
        case .doubleBeep:
            // Distinct double-beep for duplicate scans
            samples = synthTone(frequency: 1240, duration: 0.080, waveform: .sine, amplitude: 0.42)
                + synthSilence(duration: 0.055)
                + synthTone(frequency: 1240, duration: 0.085, waveform: .sine, amplitude: 0.42)
        case .tripleBeep:
            // Fast triple-beep alert
            samples = synthTone(frequency: 1120, duration: 0.060, waveform: .sine, amplitude: 0.40)
                + synthSilence(duration: 0.040)
                + synthTone(frequency: 1120, duration: 0.060, waveform: .sine, amplitude: 0.40)
                + synthSilence(duration: 0.040)
                + synthTone(frequency: 1120, duration: 0.070, waveform: .sine, amplitude: 0.40)
        case .honk:
            // Playful warm horn / "Tröte" (layered warm brassy harmonics)
            samples = synthHorn(baseFreq: 215, duration: 0.27, amplitude: 0.40)
        case .descendingError:
            // Classic descending error "uh-oh"
            samples = synthTone(frequency: 440, duration: 0.115, waveform: .triangle, amplitude: 0.42)
                + synthSilence(duration: 0.030)
                + synthTone(frequency: 270, duration: 0.210, waveform: .triangle, amplitude: 0.44)
        default:
            samples = synthTone(frequency: 1400, duration: 0.10, waveform: .sine, amplitude: 0.35)
        }

        let wav = encodePCM16WAV(samples: samples, sampleRate: 44_100)
        lock.lock()
        synthCache[preset] = wav
        lock.unlock()
        return wav
    }

    private enum Waveform {
        case sine
        case triangle
    }

    private static func synthTone(
        frequency: Double,
        duration: Double,
        waveform: Waveform,
        amplitude: Double,
        sampleRate: Double = 44_100
    ) -> [Int16] {
        let count = Int(duration * sampleRate)
        guard count > 0 else { return [] }
        let fadeSamples = min(count / 4, Int(0.008 * sampleRate))
        var out = [Int16](repeating: 0, count: count)

        for i in 0..<count {
            let t = Double(i) / sampleRate
            let phase = frequency * t
            let raw: Double
            switch waveform {
            case .sine:
                raw = sin(2.0 * .pi * phase)
            case .triangle:
                let frac = phase - floor(phase)
                raw = 4.0 * abs(frac - 0.5) - 1.0
            }

            var env = 1.0
            if i < fadeSamples {
                env = Double(i) / Double(max(1, fadeSamples))
            } else if i > count - fadeSamples {
                env = Double(count - i) / Double(max(1, fadeSamples))
            }

            let val = max(-1.0, min(1.0, raw * amplitude * env))
            out[i] = Int16(val * Double(Int16.max))
        }
        return out
    }

    /// Synthesizes a warm, unmistakable "Tröte" / horn sound using soft additive brass harmonics.
    private static func synthHorn(
        baseFreq: Double,
        duration: Double,
        amplitude: Double,
        sampleRate: Double = 44_100
    ) -> [Int16] {
        let count = Int(duration * sampleRate)
        guard count > 0 else { return [] }
        let attack = Int(0.014 * sampleRate)
        let release = Int(0.045 * sampleRate)
        var out = [Int16](repeating: 0, count: count)

        for i in 0..<count {
            let t = Double(i) / sampleRate
            // Slight downward pitch droop gives it that classic "Tröte" character
            let f1 = baseFreq * (1.0 - 0.04 * (t / duration))
            let f2 = f1 * 1.18 // Minor-ish brass buzz interval
            let s1 = 0.55 * sin(2.0 * .pi * f1 * t)
                + 0.30 * sin(2.0 * .pi * (f1 * 2.0) * t)
                + 0.18 * sin(2.0 * .pi * (f1 * 3.0) * t)
                + 0.10 * sin(2.0 * .pi * (f1 * 4.0) * t)
            let s2 = 0.40 * sin(2.0 * .pi * f2 * t)
                + 0.22 * sin(2.0 * .pi * (f2 * 2.0) * t)
                + 0.12 * sin(2.0 * .pi * (f2 * 3.0) * t)
            let raw = (s1 + s2) * 0.52

            var env = 1.0
            if i < attack {
                env = Double(i) / Double(max(1, attack))
            } else if i > count - release {
                env = Double(count - i) / Double(max(1, release))
            }

            let val = max(-1.0, min(1.0, raw * amplitude * env))
            out[i] = Int16(val * Double(Int16.max))
        }
        return out
    }

    private static func synthSilence(duration: Double, sampleRate: Double = 44_100) -> [Int16] {
        [Int16](repeating: 0, count: max(0, Int(duration * sampleRate)))
    }

    private static func encodePCM16WAV(samples: [Int16], sampleRate: UInt32) -> Data {
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize
        let byteRate = sampleRate * 2
        let blockAlign: UInt16 = 2
        let bitsPerSample: UInt16 = 16

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(&data, chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(&data, UInt32(16))       // PCM subchunk size
        appendLE(&data, UInt16(1))        // AudioFormat = PCM
        appendLE(&data, UInt16(1))        // Mono
        appendLE(&data, sampleRate)
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(&data, dataSize)

        samples.withUnsafeBytes { raw in
            data.append(contentsOf: raw)
        }
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
