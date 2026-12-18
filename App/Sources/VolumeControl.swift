import AVFoundation
import MediaPlayer
import SwiftUI

/// System volume from the handlebar. iOS has no public setter: this moves the slider of a
/// (nearly invisible) MPVolumeView, which is best-effort. Another ADV160 fork saw it work for a
/// few presses and then stop, especially in the background. Experimental: check on the phone.
@MainActor
final class VolumeControl: ObservableObject {
    static let shared = VolumeControl()

    @Published private(set) var percent: Int?
    /// Muted from the handlebar; the level to come back to is kept.
    @Published private(set) var muted = false
    private var levelBeforeMute: Float?
    fileprivate weak var view: MPVolumeView?
    private var observation: NSKeyValueObservation?
    var onUpdate: (@MainActor () -> Void)?

    init() {
        let session = AVAudioSession.sharedInstance()
        percent = Int((session.outputVolume * 100).rounded())
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in
                self?.percent = Int((value * 100).rounded())
                // Turned up on the phone itself: no longer muted.
                if value > 0, self?.muted == true, self?.settingLevel == false { self?.muted = false }
                self?.onUpdate?()
            }
        }
    }

    private var settingLevel = false

    private var slider: UISlider? { view?.subviews.compactMap { $0 as? UISlider }.first }

    private func set(_ slider: UISlider, _ value: Float) {
        settingLevel = true
        slider.setValue(value, animated: false)
        slider.sendActions(for: .valueChanged)
        percent = Int((value * 100).rounded())
        Task { @MainActor in try? await Task.sleep(nanoseconds: 500_000_000); self.settingLevel = false }
        onUpdate?()
    }

    @discardableResult
    func mute() -> String {
        guard let slider else { return "mute: slider not available (open the app once)" }
        if !muted { levelBeforeMute = slider.value > 0 ? slider.value : levelBeforeMute }
        muted = true
        set(slider, 0)
        return "muted (was \(Int((levelBeforeMute ?? 0) * 100))%)"
    }

    @discardableResult
    func unmute() -> String {
        guard let slider else { return "unmute: slider not available (open the app once)" }
        let level = max(levelBeforeMute ?? 0.25, 0.0625)
        muted = false
        set(slider, level)
        return "unmuted → \(Int(level * 100))%"
    }

    /// One step is 1/16, like the hardware buttons. Returns what happened, for the log.
    @discardableResult
    func step(up: Bool) -> String {
        guard let slider else {
            return "volume: slider not available (open the app once)"
        }
        // The slider tracks the system volume itself; outputVolume can be stale while our audio
        // session is inactive, which would make every press ask for the same level.
        let current = slider.value
        let target = max(0, min(1, current + (up ? 0.0625 : -0.0625)))
        muted = false
        set(slider, target)
        return "volume \(Int(current * 100))% → \(Int(target * 100))% requested"
    }
}

/// Put this somewhere in the visible hierarchy: the slider only works while it is in a window.
struct HiddenVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: -100, y: -100, width: 10, height: 10))
        view.alpha = 0.011
        view.isUserInteractionEnabled = false
        VolumeControl.shared.view = view
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        VolumeControl.shared.view = view
    }
}
