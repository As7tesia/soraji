import AVFoundation
import MediaPlayer

@Observable
class AudioManager {
    var currentTime: Double = 0
    var duration: Double = 0
    var isPlaying: Bool = false
    var currentTitle: String = ""
    var volume: Float = 1.0 {
        didSet { player?.volume = volume }
    }
    var rate: Float = 1.0 {
        didSet { if isPlaying { player?.rate = rate } }
    }

    private var player: AVPlayer?
    private var timeObserver: Any?

    func load(url: URL, title: String = "") {
        stop()
        currentTitle = title
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        player?.volume = volume

        Task { @MainActor in
            if let dur = try? await item.asset.load(.duration) {
                duration = dur.seconds.isNaN ? 0 : dur.seconds
                updateNowPlaying()
            }
        }

        timeObserver = player?.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            self.currentTime = time.seconds
            if let dur = self.player?.currentItem?.duration,
               !dur.seconds.isNaN,
               time.seconds >= dur.seconds - 0.1 {
                self.isPlaying = false
                self.updateNowPlaying()
            }
        }

        setupRemoteCommands()
        updateNowPlaying()
    }

    func play() {
        player?.rate = rate
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func seek(to time: Double) {
        let clamped = max(0, min(duration, time))
        player?.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                     toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(_ seconds: Double) {
        seek(to: currentTime + seconds)
    }

    func stop() {
        if let obs = timeObserver { player?.removeTimeObserver(obs) }
        player?.pause()
        player = nil
        timeObserver = nil
        currentTime = 0
        duration = 0
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Media keys

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.nextTrackCommand.removeTarget(nil)
        center.previousTrackCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)

        center.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayback(); return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.skip(5); return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.skip(-5); return .success }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            if let e = event as? MPChangePlaybackPositionCommandEvent {
                self?.seek(to: e.positionTime)
            }
            return .success
        }
    }

    private func updateNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: currentTitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
        ]
    }
}
