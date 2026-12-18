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
                self?.onUpdate?()
            }
        }
    }

    /// One step is 1/16, like the hardware buttons. Returns what happened, for the log.
    @discardableResult
    func step(up: Bool) -> String {
        guard let slider = view?.subviews.compactMap({ $0 as? UISlider }).first else {
            return "volume: slider not available (open the app once)"
        }
        // The slider tracks the system volume itself; outputVolume can be stale while our audio
        // session is inactive, which would make every press ask for the same level.
        let current = slider.value
        let target = max(0, min(1, current + (up ? 0.0625 : -0.0625)))
        slider.setValue(target, animated: false)
        slider.sendActions(for: .valueChanged)
        percent = Int((target * 100).rounded())
        onUpdate?()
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
