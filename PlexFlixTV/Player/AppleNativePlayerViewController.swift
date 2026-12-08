import Foundation
import UIKit
import SwiftUI
import AVFoundation
import AVKit
import CoreMedia

// MARK: - Apple Native AVPlayer Delegate (OS-Level Hardware Lip-Sync, Wireless Audio Sync & Dolby Atmos)

@MainActor
protocol AppleNativePlayerDelegate: AnyObject {
    func applePlayerDidAttach(_ controller: AppleNativePlayerViewController)
    func applePlayerDidUpdateTime(_ rawSeconds: Double, bufferedEndSec: Double, seekableEndSec: Double)
    func applePlayerDidUpdateDuration(_ seconds: Double)
    func applePlayerDidChangePlayState(_ isPlaying: Bool)
    func applePlayerDidChangeBuffering(_ isBuffering: Bool)
    func applePlayerDidBecomeReady(width: Int, height: Int, fps: Double)
    func applePlayerDidStall()
    func applePlayerDidReachEOF()
    func applePlayerDidFail(message: String)
}

// MARK: - Native tvOS AVPlayerViewController Wrapper (Zero-Control Overlay, Full Match Content & Hardware Sync)

final class AppleNativePlayerViewController: UIViewController {
    weak var delegate: AppleNativePlayerDelegate?

    private let player = AVPlayer()
    private let playerVC = AVPlayerViewController()
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var itemStatusObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var stallObserver: NSObjectProtocol?

    private var desiredSpeed: Float = 1.0
    private var pendingDirectStartSec: Double = 0.0
    private var isCurrentItemHLS: Bool = false
    private var isShutDown: Bool = false
    private var isLoadingNewItem: Bool = false
    private var isUserPaused: Bool = false
    private var didReportReadyForCurrentItem: Bool = false
    private var lastDetectedWidth: Int = 0
    private var lastDetectedHeight: Int = 0
    private var lastDetectedFPS: Double = 23.976

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false

        configureAudioSession()

        player.automaticallyWaitsToMinimizeStalling = true
        player.preventsDisplaySleepDuringVideoPlayback = true

        playerVC.player = player
        playerVC.showsPlaybackControls = false
        playerVC.appliesPreferredDisplayCriteriaAutomatically = true
        playerVC.videoGravity = .resizeAspect

        addChild(playerVC)
        playerVC.view.frame = view.bounds
        playerVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerVC.view.backgroundColor = .black
        playerVC.view.isUserInteractionEnabled = false
        view.addSubview(playerVC.view)
        playerVC.didMove(toParent: self)

        installPlayerObservers()

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.delegate?.applePlayerDidAttach(self)
        }
    }

    // Idle timer ownership is centralized in PlayerViewModel + PlayerScreenView so
    // switching between Apple Native and MPV never races on UIApplication.shared.isIdleTimerDisabled.

    // MARK: - Audio Session (Let tvOS CoreAudio + Wireless Audio Sync + Dolby Atmos negotiate natively!)

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            // Non-fatal
        }
    }

    // MARK: - Observers

    private func installPlayerObservers() {
        let interval = CMTime(value: 1, timescale: 20) // 20Hz for smooth scrub bar & crisp subtitle timing
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            MainActor.assumeIsolated {
                guard let self, !self.isShutDown else { return }
                let sec = CMTimeGetSeconds(cmTime)
                guard sec.isFinite && sec >= 0 else { return }
                let bufEnd = self.currentBufferedEndSec()
                let seekEnd = max(bufEnd, self.currentSeekableEndSec())
                self.delegate?.applePlayerDidUpdateTime(sec, bufferedEndSec: bufEnd, seekableEndSec: seekEnd)
            }
        }

        statusObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] pl, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                switch pl.timeControlStatus {
                case .playing:
                    self.isLoadingNewItem = false
                    self.isUserPaused = false
                    self.delegate?.applePlayerDidChangeBuffering(false)
                    self.delegate?.applePlayerDidChangePlayState(true)
                case .paused:
                    self.delegate?.applePlayerDidChangeBuffering(false)
                    // Avoid false pause HUD flashes while AVPlayer replaces items during initial start or seek
                    if !self.isLoadingNewItem || self.isUserPaused {
                        self.delegate?.applePlayerDidChangePlayState(false)
                    }
                case .waitingToPlayAtSpecifiedRate:
                    self.delegate?.applePlayerDidChangeBuffering(true)
                @unknown default:
                    break
                }
            }
        }
    }

    private func clearItemObservers() {
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
            endObserver = nil
        }
        if let failObs = failObserver {
            NotificationCenter.default.removeObserver(failObs)
            failObserver = nil
        }
        if let stallObs = stallObserver {
            NotificationCenter.default.removeObserver(stallObs)
            stallObserver = nil
        }
    }

    // MARK: - Public Playback Controls

    func loadURL(
        _ url: URL,
        startSeconds: Double,
        headers: [String: String] = [:],
        isHLS: Bool,
        initialInSessionSeekSec: Double = 0.0
    ) {
        guard !isShutDown else { return }
        clearItemObservers()
        didReportReadyForCurrentItem = false
        isLoadingNewItem = true
        isUserPaused = false
        isCurrentItemHLS = isHLS
        pendingDirectStartSec = isHLS ? max(0.0, initialInSessionSeekSec) : max(0.0, startSeconds)

        let options: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = isHLS ? 40.0 : 20.0
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true

        itemStatusObserver = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.handleItemReady(observedItem)
                case .failed:
                    let msg = observedItem.error?.localizedDescription ?? "AVPlayer không phát được luồng media"
                    self.delegate?.applePlayerDidFail(message: msg)
                default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                self.delegate?.applePlayerDidReachEOF()
            }
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            let errMsg = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
                ?? "Luồng phát bị gián đoạn"
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                self.delegate?.applePlayerDidFail(message: errMsg)
            }
        }

        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                self.delegate?.applePlayerDidStall()
            }
        }

        player.replaceCurrentItem(with: item)
        if pendingDirectStartSec <= 0.5 {
            player.rate = desiredSpeed
        }
    }

    private func handleItemReady(_ item: AVPlayerItem) {
        guard !didReportReadyForCurrentItem else { return }
        didReportReadyForCurrentItem = true

        let dur = CMTimeGetSeconds(item.duration)
        if dur.isFinite && dur > 1.0 {
            delegate?.applePlayerDidUpdateDuration(dur)
        }

        // Extract natural video dimensions & FPS asynchronously (modern tvOS 17 async API)
        let asset = item.asset
        Task { @MainActor [weak self] in
            guard let self, !self.isShutDown else { return }
            var w = 0
            var h = 0
            var fps = 23.976
            if let tracks = try? await asset.loadTracks(withMediaType: .video), let vt = tracks.first {
                if let size = try? await vt.load(.naturalSize) {
                    w = Int(abs(size.width).rounded())
                    h = Int(abs(size.height).rounded())
                }
                if let rate = try? await vt.load(.nominalFrameRate), rate >= 15.0 {
                    fps = Double(rate)
                }
            }
            if w > 0 { self.lastDetectedWidth = w }
            if h > 0 { self.lastDetectedHeight = h }
            if fps >= 15.0 { self.lastDetectedFPS = fps }
            self.delegate?.applePlayerDidBecomeReady(width: w, height: h, fps: fps)
        }

        if pendingDirectStartSec > 0.5 {
            let target = CMTime(seconds: pendingDirectStartSec, preferredTimescale: 1000)
            pendingDirectStartSec = 0.0
            let tol = CMTime(seconds: isCurrentItemHLS ? 0.25 : 0.5, preferredTimescale: 1000)
            player.seek(to: target, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isShutDown else { return }
                    if !self.isUserPaused {
                        self.player.rate = self.desiredSpeed
                    }
                }
            }
        } else if !isUserPaused && player.timeControlStatus == .paused {
            player.rate = desiredSpeed
        }
    }

    func play() {
        guard !isShutDown else { return }
        isUserPaused = false
        player.rate = desiredSpeed
    }

    func pause() {
        guard !isShutDown else { return }
        isUserPaused = true
        isLoadingNewItem = false
        player.pause()
    }

    func togglePause() {
        guard !isShutDown else { return }
        if player.timeControlStatus == .playing || player.timeControlStatus == .waitingToPlayAtSpecifiedRate || player.rate > 0.01 {
            pause()
        } else {
            play()
        }
    }

    func seek(to rawSeconds: Double, exact: Bool = false) {
        guard !isShutDown else { return }
        let clamped = max(0.0, rawSeconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 1000)
        let tol: CMTime
        if isCurrentItemHLS {
            // Avoid `.zero` seek tolerance on fMP4 HLS (can stall tvOS decoder on long-GOP H.264/HEVC)
            tol = CMTime(seconds: exact ? 0.25 : 0.5, preferredTimescale: 1000)
        } else if exact {
            tol = .zero
        } else {
            tol = CMTime(seconds: 0.5, preferredTimescale: 1000)
        }
        player.seek(to: target, toleranceBefore: tol, toleranceAfter: tol) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                if finished && !self.isUserPaused {
                    self.player.rate = self.desiredSpeed
                }
            }
        }
    }

    func recoverFromStall() {
        guard !isShutDown, !isUserPaused, player.currentItem != nil else { return }
        player.rate = desiredSpeed
        let cur = CMTimeGetSeconds(player.currentTime())
        guard cur.isFinite && cur >= 0 else { return }
        let nudgeTarget = CMTime(seconds: cur + 0.15, preferredTimescale: 1000)
        let tol = CMTime(seconds: 0.5, preferredTimescale: 1000)
        player.seek(to: nudgeTarget, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                if !self.isUserPaused {
                    self.player.rate = self.desiredSpeed
                }
            }
        }
    }

    func setSpeed(_ speed: Double) {
        desiredSpeed = Float(max(0.5, min(2.0, speed)))
        if player.rate > 0.01 {
            player.rate = desiredSpeed
        }
    }

    func setAspectMode(_ mode: VideoAspectMode) {
        switch mode {
        case .fit:
            playerVC.videoGravity = .resizeAspect
        case .zoom:
            playerVC.videoGravity = .resizeAspectFill
        case .stretch:
            playerVC.videoGravity = .resize
        }
    }

    func setMatchContentEnabled(_ enabled: Bool) {
        playerVC.appliesPreferredDisplayCriteriaAutomatically = enabled
    }

    func currentBufferedEndSec() -> Double {
        guard let item = player.currentItem else { return 0.0 }
        var maxEnd = 0.0
        for val in item.loadedTimeRanges {
            let r = val.timeRangeValue
            let end = CMTimeGetSeconds(CMTimeAdd(r.start, r.duration))
            if end.isFinite && end > maxEnd {
                maxEnd = end
            }
        }
        return maxEnd
    }

    func currentSeekableEndSec() -> Double {
        guard let item = player.currentItem else { return 0.0 }
        var maxEnd = 0.0
        for val in item.seekableTimeRanges {
            let r = val.timeRangeValue
            let end = CMTimeGetSeconds(CMTimeAdd(r.start, r.duration))
            if end.isFinite && end > maxEnd {
                maxEnd = end
            }
        }
        return maxEnd
    }

    func queryStats(videoCodecHint: String, audioCodecHint: String, audioChannelsHint: Int) -> MPVPlaybackStats {
        let session = AVAudioSession.sharedInstance()
        var s = MPVPlaybackStats()
        s.videoCodec = videoCodecHint
        s.width = lastDetectedWidth
        s.height = lastDetectedHeight
        s.fps = lastDetectedFPS
        s.displayFps = Double(view.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond)
        s.videoSync = "apple-os-sync"
        s.interpolation = false
        s.hwdec = "Apple AVFoundation"
        s.audioCodec = audioCodecHint
        s.audioChannels = audioChannelsHint
        s.outputAudioChannels = session.outputNumberOfChannels
        s.sampleRate = Int(session.sampleRate.rounded())
        let cur = CMTimeGetSeconds(player.currentTime())
        let buf = currentBufferedEndSec()
        if cur.isFinite && buf > cur {
            s.cacheSeconds = buf - cur
        }
        if let log = player.currentItem?.accessLog()?.events.last {
            if log.indicatedBitrate > 0 {
                s.bitrateKbps = Int((log.indicatedBitrate / 1000.0).rounded())
            }
            s.droppedFrames = max(0, log.numberOfDroppedVideoFrames)
        }
        s.is4KFastPath = (lastDetectedWidth >= 2560 || lastDetectedHeight >= 1600)
        s.audioDriver = "AVFoundation Native"
        s.matchFrameRateEnabled = view.window?.avDisplayManager.isDisplayCriteriaMatchingEnabled ?? false
        s.avSyncMs = 0.0
        s.outputLatencyMs = session.outputLatency * 1000.0
        return s
    }

    func diagnosticSummary() -> String {
        let cur = CMTimeGetSeconds(player.currentTime())
        let buf = currentBufferedEndSec()
        let seekEnd = currentSeekableEndSec()
        let tcs: String = {
            switch player.timeControlStatus {
            case .playing: return "playing"
            case .paused: return "paused"
            case .waitingToPlayAtSpecifiedRate: return "waiting"
            @unknown default: return "unknown"
            }
        }()
        let waitReason = player.reasonForWaitingToPlay?.rawValue ?? "none"
        let item = player.currentItem
        let itemStatus = item?.status.rawValue ?? -1
        let itemErr = item?.error?.localizedDescription ?? "nil"
        let errEvt = item?.errorLog()?.events.last
        let errLogStr = errEvt.map { "code=\($0.errorStatusCode) dom=\($0.errorDomain) msg=\($0.errorComment ?? "")" } ?? "none"
        let accEvt = item?.accessLog()?.events.last
        let accStr = accEvt.map { evt -> String in
            let bps = evt.observedBitrate.isFinite ? Int(evt.observedBitrate.rounded()) : 0
            return "stalls=\(evt.numberOfStalls) segs=\(evt.numberOfMediaRequests) bps=\(bps)"
        } ?? "none"
        let curStr = cur.isFinite ? String(format: "%.2f", cur) : "nan"
        return "tcs=\(tcs) wait=\(waitReason) rate=\(player.rate) raw=\(curStr) buf=\(String(format: "%.2f", buf)) seekEnd=\(String(format: "%.2f", seekEnd)) st=\(itemStatus) err=\(itemErr) errLog=(\(errLogStr)) acc=(\(accStr))"
    }

    // MARK: - Clean Shutdown

    func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        clearItemObservers()
        if let obs = timeObserver {
            player.removeTimeObserver(obs)
            timeObserver = nil
        }
        statusObserver?.invalidate()
        statusObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

// MARK: - SwiftUI Bridge

struct AppleNativePlayerView: UIViewControllerRepresentable {
    let coordinator: PlayerViewModel

    func makeUIViewController(context: Context) -> AppleNativePlayerViewController {
        let vc = AppleNativePlayerViewController()
        vc.delegate = coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: AppleNativePlayerViewController, context: Context) {
        uiViewController.delegate = coordinator
    }

    static func dismantleUIViewController(_ uiViewController: AppleNativePlayerViewController, coordinator: Void) {
        uiViewController.shutdown()
    }
}
