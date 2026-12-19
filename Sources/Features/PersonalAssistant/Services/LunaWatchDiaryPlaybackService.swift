import AVFoundation
import Foundation
import MediaPlayer

// MARK: - 手表日记音频播放与锁屏媒体控制（从 LunaWatchDiaryManager 拆出瘦身）

extension LunaWatchDiaryManager {
    func togglePlayback(for segment: WatchDiarySegment) {
        if playingSegmentId == segment.id, let player = audioPlayer {
            toggleExistingPlayer(player)
            return
        }
        stopPlayback()
        let url = existingAudioURL(for: segment)
        guard FileManager.default.fileExists(atPath: url.path) else {
            if segment.audioCleanedAt != nil || segment.status == .completed {
                lastError = nil
                statusBanner = "这段原录音已按设置自动清理，文字内容完整保留"
            } else {
                lastError = WatchDiaryError.audioFileMissing.localizedDescription
            }
            return
        }
        guard configurePlaybackAudioSession() else { return }
        startFreshPlayback(for: segment, url: url)
    }

    func seekPlayback(to seconds: TimeInterval) {
        guard let player = audioPlayer else { return }
        let clamped = min(max(0, seconds), max(playbackDuration, 0))
        playbackCurrentTime = clamped
        player.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        updateNowPlayingInfo()
    }

    func cyclePlaybackRate() {
        let rates: [Float] = [1.0, 1.25, 1.5, 2.0]
        if let idx = rates.firstIndex(where: { abs($0 - playbackRate) < 0.05 }) {
            playbackRate = rates[(idx + 1) % rates.count]
        } else {
            playbackRate = 1.0
        }
        if isPlayingAudio {
            audioPlayer?.rate = playbackRate
        }
        updateNowPlayingInfo()
    }

    func stopPlayback() {
        if let obs = playbackTimeObserver, let player = audioPlayer {
            player.removeTimeObserver(obs)
        }
        playbackTimeObserver = nil
        if let endObs = playbackEndObserver {
            NotificationCenter.default.removeObserver(endObs)
        }
        playbackEndObserver = nil
        audioPlayer?.pause()
        audioPlayer = nil
        playingSegmentId = nil
        isPlayingAudio = false
        playbackCurrentTime = 0
        playbackDuration = 0
        currentPlayingTitle = ""
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func toggleExistingPlayer(_ player: AVPlayer) {
        if isPlayingAudio {
            player.pause()
            isPlayingAudio = false
        } else {
            if playbackDuration > 0, playbackCurrentTime >= playbackDuration - 0.15 {
                player.seek(to: .zero)
                playbackCurrentTime = 0
            }
            player.playImmediately(atRate: playbackRate)
            isPlayingAudio = true
        }
        updateNowPlayingInfo()
    }

    private func configurePlaybackAudioSession() -> Bool {
        #if os(iOS)
            do {
                let s = AVAudioSession.sharedInstance()
                try s.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetoothA2DP, .allowAirPlay])
                try s.setActive(true)
            } catch {
                lastError = APIClient.friendlyErrorMessage(error, fallback: "音频播放暂不可用，请稍后重试。")
                return false
            }
        #endif
        return true
    }

    private func startFreshPlayback(for segment: WatchDiarySegment, url: URL) {
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        audioPlayer = player
        playingSegmentId = segment.id
        currentPlayingTitle = "语音日记 · \(LunaFormatters.hm.string(from: segment.startedAt))"
        playbackCurrentTime = 0
        playbackDuration = max(segment.duration, 1)
        isPlayingAudio = true
        lastError = nil

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        playbackTimeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if time.seconds.isFinite && time.seconds >= 0 { playbackCurrentTime = time.seconds }
                if let dur = audioPlayer?.currentItem?.duration.seconds, dur.isFinite,
                   dur > 0 { playbackDuration = dur }
                updateNowPlayingInfo()
            }
        }
        playbackEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                isPlayingAudio = false
                playbackCurrentTime = 0
                audioPlayer?.seek(to: .zero)
                updateNowPlayingInfo()
            }
        }
        registerRemoteCommandsIfNeeded()
        player.playImmediately(atRate: playbackRate)
        updateNowPlayingInfo()
    }

    private func registerRemoteCommandsIfNeeded() {
        guard !remoteCommandsRegistered else { return }
        remoteCommandsRegistered = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = audioPlayer else { return }
                player.playImmediately(atRate: playbackRate)
                isPlayingAudio = true
                updateNowPlayingInfo()
            }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                audioPlayer?.pause()
                isPlayingAudio = false
                updateNowPlayingInfo()
            }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = audioPlayer else { return }
                if isPlayingAudio {
                    player.pause()
                    isPlayingAudio = false
                } else {
                    player.playImmediately(atRate: playbackRate)
                    isPlayingAudio = true
                }
                updateNowPlayingInfo()
            }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = posEvent.positionTime
            Task { @MainActor [weak self] in
                self?.seekPlayback(to: target)
            }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard playingSegmentId != nil else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: currentPlayingTitle.isEmpty ? "Luna 语音日记" : currentPlayingTitle,
            MPMediaItemPropertyArtist: "Luna Agent",
            MPMediaItemPropertyPlaybackDuration: max(playbackDuration, 1),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playbackCurrentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlayingAudio ? playbackRate : 0.0,
        ]
    }
}
