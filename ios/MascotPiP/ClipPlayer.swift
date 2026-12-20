import AVFoundation
import Combine
import Foundation

/// モーションクリップの再生担当（docs/PIP_IOS.md 案A）。
/// idle をループ再生し続け、segment の motion に合わせてクリップを差し替える。
/// PiP の心臓部は「映像が流れ続けること」なので、再生は止めないのが原則。
@MainActor
final class ClipPlayer: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var currentClip: String = "idle"
    @Published private(set) var isPlaying: Bool = false

    /// PiPの一時停止を検知するためのコールバック（segment打ち切りに使う）。
    var onPausedByUser: (() -> Void)?

    private var endObserver: NSObjectProtocol?
    private var rateObserver: NSKeyValueObservation?
    private var looping = true
    /// 自分でクリップを切り替えた直後の一時停止誤検知を避けるための猶予。
    /// replaceCurrentItem の直後は rate が一時的に 0 になることがある。
    private var lastClipChangeAt = Date.distantPast

    init() {
        player.actionAtItemEnd = .none
        rateObserver = player.observe(\.rate, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = player.rate > 0
                guard player.rate == 0 else { return }
                // 切り替え直後の猶予期間はユーザーの一時停止とみなさない。
                guard Date().timeIntervalSince(self.lastClipChangeAt) > 1.0 else { return }
                // クリップ終端での rate 低下も一時停止ではない。
                if let item = player.currentItem {
                    let remaining = item.duration.seconds - player.currentTime().seconds
                    if remaining.isFinite, remaining < 0.5 { return }
                }
                self.onPausedByUser?()
            }
        }
    }

    func start() {
        configureAudioSession()
        playClip(named: "idle", loop: true)
    }

    /// クリップを切り替えて再生する。loop=false のクリップは再生後に idle へ戻る。
    func playClip(named name: String, loop: Bool) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "mp4") else {
            NSLog("[ClipPlayer] clip not found in bundle: \(name).mp4")
            return
        }
        looping = loop
        currentClip = name
        let item = AVPlayerItem(url: url)
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.looping {
                    self.lastClipChangeAt = Date()
                    self.player.seek(to: .zero)
                    self.player.play()
                } else {
                    self.playClip(named: "idle", loop: true)
                }
            }
        }
        lastClipChangeAt = Date()
        player.replaceCurrentItem(with: item)
        player.play()
    }

    func backToIdle() {
        if currentClip != "idle" {
            playClip(named: "idle", loop: true)
        } else if player.rate == 0 {
            lastClipChangeAt = Date()
            player.play()
        }
    }

    private func configureAudioSession() {
        // PiP再生とバックグラウンド継続の前提（Info.plist の UIBackgroundModes: audio と対）。
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            NSLog("[ClipPlayer] audio session error: \(error)")
        }
    }
}
