import AppKit

public enum SoundFeedback {
    public static func playSuccess(enabled: Bool) {
        guard enabled else { return }
        NSSound(named: NSSound.Name("Glass"))?.play()
    }

    public static func playDuplicate(enabled: Bool) {
        guard enabled else { return }
        NSSound(named: NSSound.Name("Pop"))?.play()
    }

    public static func playNeedsReview(enabled: Bool) {
        guard enabled else { return }
        NSSound(named: NSSound.Name("Funk"))?.play()
    }

    public static func playError(enabled: Bool) {
        guard enabled else { return }
        NSSound(named: NSSound.Name("Basso"))?.play()
    }
}
