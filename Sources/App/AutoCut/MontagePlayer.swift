import AVKit
import SwiftUI

/// Plays a montage without writing a file first and keeps track of the rally on screen.
@MainActor
final class MontagePlayer: ObservableObject {
    /// The position changes many times a second, so only the views that draw it follow this.
    @MainActor
    final class Clock: ObservableObject {
        /// Seconds into the montage.
        @Published fileprivate(set) var time = 0.0
    }

    let player = AVPlayer()
    let clock = Clock()
    @Published private(set) var montage: Montage?
    @Published private(set) var currentPart: Montage.Part?
    @Published private(set) var isPlaying = false
    /// Before the video is open, and when every rally was removed.
    var isEmpty: Bool { montage?.parts.isEmpty ?? true }

    private var ticks: Any?
    private var status: NSKeyValueObservation?
    private var seekTarget: Double?
    /// The system player. It can outlive its time on screen for a moment.
    private weak var fullScreen: AVPlayerViewController?

    init() {
        // The sound of the ball matters here, so play it even when the phone is set to silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        ticks = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { if let self, self.seekTarget == nil, time.isNumeric { self.move(to: time.seconds) } }
        }
        status = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let isPlaying = player.timeControlStatus != .paused
            Task { @MainActor in if self?.isPlaying != isPlaying { self?.isPlaying = isPlaying } }
        }
    }

    deinit { if let ticks { player.removeTimeObserver(ticks) } }

    func show(_ montage: Montage, from time: Double) {
        self.montage = montage
        seekTarget = nil
        player.replaceCurrentItem(with: montage.parts.isEmpty ? nil : AVPlayerItem(asset: montage.composition))
        seek(to: time)
    }

    func toggle() {
        if isPlaying { return player.pause() }
        if let montage, clock.time >= montage.duration - 0.1 { seek(to: 0) }
        player.play()
    }

    func play(rally: Int) {
        guard let part = montage?.parts.first(where: { $0.rally == rally }) else { return }
        seek(to: part.start)
        player.play()
    }

    /// Dragging asks for many positions in a row. Only the newest matters, so wait for the player before asking again.
    func seek(to wanted: Double) {
        // Sent to the very end, AVPlayer may never answer. This is still on the last picture.
        let time = max(0, min(wanted, (montage?.duration ?? 0) - 0.05))
        move(to: time)
        let isBusy = seekTarget != nil
        seekTarget = time
        if !isBusy { followTarget() }
    }

    private func followTarget() {
        guard let target = seekTarget, let item = player.currentItem else { return seekTarget = nil }
        item.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in
                // A newer video has been sent to its own place.
                guard item === self.player.currentItem else { return }
                if self.seekTarget == target { self.seekTarget = nil } else { self.followTarget() }
            }
        }
    }

    private func move(to time: Double) {
        if clock.time != time { clock.time = time }
        let part = montage?.parts.last { $0.start <= time + 0.001 }
        if currentPart != part { currentPart = part }
    }

    /// The full screen covers the page too, but there playing goes on.
    func pageDisappeared() { if fullScreen?.presentingViewController == nil { player.pause() } }

    /// Hands the picture to the system player, with its own controls.
    func watchFullScreen() {
        guard !isEmpty else { return }
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        let screen = AVPlayerViewController()
        screen.player = player
        fullScreen = screen
        top?.present(screen, animated: true)
    }
}

/// The bare picture of a player.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        (view.layer as? AVPlayerLayer)?.player = player
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {}
}
