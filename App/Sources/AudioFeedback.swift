import AVFoundation
import Foundation

/// Owns our audio session: voice prompts (which duck the music) and short clicks on every
/// handlebar action (which mix with it, like RoadSync's beeps). The session is released as soon
/// as we're quiet, so the music comes back to full volume and other apps get audio again.
@MainActor
final class AudioFeedback {
    static let shared = AudioFeedback()

    enum Click { case move, confirm, back }

    var clicksEnabled = UserDefaults.standard.object(forKey: "clickSounds") as? Bool ?? true {
        didSet { UserDefaults.standard.set(clicksEnabled, forKey: "clickSounds") }
    }
    var log: ((String) -> Void)?

    private var speaking = 0
    private var releaseTask: Task<Void, Never>?
    private lazy var players: [Click: AVAudioPlayer] = [
        .move: Self.player(ToneWAV.make([(1900, 0.022)])),
        .confirm: Self.player(ToneWAV.make([(1300, 0.04), (0, 0.03), (1900, 0.05)])),
        .back: Self.player(ToneWAV.make([(1900, 0.03), (0, 0.025), (1100, 0.045)])),
    ].compactMapValues { $0 }

    // MARK: Speech

    /// Before an utterance: duck the music.
    func speechWillStart() {
        speaking += 1
        releaseTask?.cancel()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
    }

    /// After an utterance finished or was cut off.
    func speechDidEnd() {
        speaking = max(0, speaking - 1)
        if speaking == 0 { releaseSoon() }
    }

    // MARK: Clicks

    func click(_ kind: Click) {
        guard clicksEnabled, let player = players[kind] else { return }
        if speaking == 0 {
            releaseTask?.cancel()
            let session = AVAudioSession.sharedInstance()
            // Mix, don't duck: a click must not dip the music.
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
        }
        player.currentTime = 0
        player.play()
        if speaking == 0 { releaseSoon(after: player.duration + 0.15) }
    }

    // MARK: Session release

    /// Deactivating right after audio stops often fails with "session busy", which left the
    /// music ducked. Wait a little and retry until it works.
    private func releaseSoon(after delay: TimeInterval = 0.25) {
        releaseTask?.cancel()
        releaseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            for attempt in 1...6 {
                guard let self, !Task.isCancelled, self.speaking == 0 else { return }
                do {
                    try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                    return
                } catch {
                    if attempt == 6 { self.log?("audio session not released: \(error.localizedDescription)") }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
        }
    }

    // MARK: Tones (generated, no sound files)

    private static func player(_ data: Data) -> AVAudioPlayer? {
        let p = try? AVAudioPlayer(data: data)
        p?.volume = 0.5
        p?.prepareToPlay()
        return p
    }
}
