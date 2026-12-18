import AVFoundation
import Foundation

/// Whether another app is playing audio (for the music page). No GPS, no timers of our own;
/// it is refreshed on Bluetooth events, which is all iOS wakes us for in the background.
final class RideState: ObservableObject {
    @Published private(set) var isAudioPlaying = false

    /// Public API: true while another app (Spotify, YouTube, Music…) is playing audio.
    func refresh() {
        let playing = AVAudioSession.sharedInstance().isOtherAudioPlaying
        if playing != isAudioPlaying { isAudioPlaying = playing }
    }
}
