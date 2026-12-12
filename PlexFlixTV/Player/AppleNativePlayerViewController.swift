import Foundation
import UIKit
import SwiftUI
import AVFoundation
import AVKit
import CoreMedia

// MARK: - Playback Telemetry Stats (Single Perfected Apple Native Engine)

struct PlaybackStats: Equatable {
    var videoCodec: String = ""
    var width: Int = 0
    var height: Int = 0
    var fps: Double = 0
    var videoSync: String = ""
    var hwdec: String = ""
    var colorTrc: String = ""
    var audioCodec: String = ""
    var audioChannels: Int = 0
    var outputAudioChannels: Int = 0
    var sampleRate: Int = 0
    var cacheSeconds: Double = 0
    var droppedFrames: Int = 0
    var bitrateKbps: Int = 0
    var is4KFastPath: Bool = false
    var audioDriver: String = ""
    var matchFrameRateEnabled: Bool = false
    var displayCriteriaActive: Bool = false
    var videoCopied: Bool = true
    var audioCopied: Bool = true
    var outputLatencyMs: Double = 0
}

// MARK: - Apple Native AVPlayer Delegate (OS-Level Hardware Lip-Sync, Match Content & Dolby Atmos)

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
    private var audioRouteObserver: NSObjectProtocol?
    private var displayCriteriaFallbackTask: Task<Void, Never>?

    private var desiredSpeed: Float = 1.0
    private var matchContentEnabled: Bool = true
    private var pendingDirectStartSec: Double = 0.0
    private var isCurrentItemHLS: Bool = false
    private var isShutDown: Bool = false
    private var isLoadingNewItem: Bool = false
    private var isUserPaused: Bool = false
    private var didReportReadyForCurrentItem: Bool = false
    private var lastDetectedWidth: Int = 0
    private var lastDetectedHeight: Int = 0
    private var lastDetectedFPS: Double = 0

    // Refresh rate the Apple TV is actually sending to the TV (24/25/50/60 Hz), from a display link.
    private var refreshLink: CADisplayLink?
    private var refreshIntervals: [CFTimeInterval] = []
    private var lastRefreshTick: CFTimeInterval = 0
    private var nominalRefreshHz: Double = 0
    private(set) var measuredRefreshHz: Double = 0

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
        playerVC.appliesPreferredDisplayCriteriaAutomatically = matchContentEnabled
        playerVC.videoGravity = .resizeAspect

        startRefreshProbe()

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

    // MARK: - Audio Session (tvOS CoreAudio + Long-Form Video Policy + Dolby MAT Atmos / eARC Sync)

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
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

        audioRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                self.configureAudioSession()
            }
        }
    }

    private func clearItemObservers() {
        displayCriteriaFallbackTask?.cancel()
        displayCriteriaFallbackTask = nil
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
        configureAudioSession()
        didReportReadyForCurrentItem = false
        lastDetectedFPS = 0
        isLoadingNewItem = true
        isUserPaused = false
        isCurrentItemHLS = isHLS
        pendingDirectStartSec = isHLS ? max(0.0, initialInSessionSeekSec) : max(0.0, startSeconds)

        // Apply display criteria mode BEFORE replacing AVPlayerItem so tvOS negotiates Match Frame Rate / HDR cleanly at load
        playerVC.appliesPreferredDisplayCriteriaAutomatically = matchContentEnabled
        if !matchContentEnabled {
            view.window?.avDisplayManager.preferredDisplayCriteria = nil
        }

        var options: [String: Any] = [
            AVURLAssetPreferPreciseDurationAndTimingKey: true
        ]
        if !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = isHLS ? 40.0 : 20.0
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true

        itemStatusObserver = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                guard observedItem === self.player.currentItem else { return }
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
        guard item === player.currentItem, !didReportReadyForCurrentItem else { return }
        didReportReadyForCurrentItem = true

        let dur = CMTimeGetSeconds(item.duration)
        if dur.isFinite && dur > 1.0 {
            delegate?.applePlayerDidUpdateDuration(dur)
        }

        // Extract natural video dimensions, FPS, and formatDescription asynchronously (tvOS 17 async API)
        let asset = item.asset
        Task { @MainActor [weak self] in
            guard let self, !self.isShutDown else { return }
            var w = 0
            var h = 0
            var fps = 0.0
            var detectedFmtDesc: CMVideoFormatDescription? = nil
            if let tracks = try? await asset.loadTracks(withMediaType: .video), let vt = tracks.first {
                if let size = try? await vt.load(.naturalSize) {
                    w = Int(abs(size.width).rounded())
                    h = Int(abs(size.height).rounded())
                }
                if let rate = try? await vt.load(.nominalFrameRate), rate >= 15.0 {
                    fps = Double(rate)
                }
                if let descs = try? await vt.load(.formatDescriptions), let first = descs.first {
                    detectedFmtDesc = first
                }
            }
            guard self.player.currentItem === item, !self.isShutDown else { return }
            if w > 0 { self.lastDetectedWidth = w }
            if h > 0 { self.lastDetectedHeight = h }
            if fps >= 15.0 { self.lastDetectedFPS = fps }
            self.delegate?.applePlayerDidBecomeReady(width: w, height: h, fps: fps)

            // Safety fallback: if AVPlayerViewController (embedded as child VC) didn't push preferredDisplayCriteria
            // within 0.6s while Auto Hz is enabled, apply the track's exact native CMVideoFormatDescription directly!
            if self.matchContentEnabled, let fmtDesc = detectedFmtDesc {
                self.scheduleDisplayCriteriaFallback(fps: Float(self.lastDetectedFPS), formatDescription: fmtDesc)
            } else if self.matchContentEnabled {
                // HLS assets expose no tracks; their criteria come from FRAME-RATE/VIDEO-RANGE in the playlist.
                self.scheduleAssetDisplayCriteriaFallback(asset)
            }
        }

        if pendingDirectStartSec > 0.5 {
            let target = CMTime(seconds: pendingDirectStartSec, preferredTimescale: 1000)
            pendingDirectStartSec = 0.0
            let tol = CMTime(seconds: isCurrentItemHLS ? 0.25 : 0.5, preferredTimescale: 1000)
            player.seek(to: target, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isShutDown, self.player.currentItem === item else { return }
                    if !self.isUserPaused {
                        self.player.rate = self.desiredSpeed
                    }
                }
            }
        } else if !isUserPaused && player.timeControlStatus == .paused {
            player.rate = desiredSpeed
        }
    }

    private func scheduleDisplayCriteriaFallback(fps: Float, formatDescription: CMVideoFormatDescription) {
        displayCriteriaFallbackTask?.cancel()
        displayCriteriaFallbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard let self, !Task.isCancelled, !self.isShutDown, self.matchContentEnabled else { return }
            guard let window = self.view.window else { return }
            let dm = window.avDisplayManager
            guard dm.isDisplayCriteriaMatchingEnabled,
                  !dm.isDisplayModeSwitchInProgress,
                  dm.preferredDisplayCriteria == nil else {
                return
            }
            guard fps >= 15, fps <= 120 else { return }
            dm.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: fps, formatDescription: formatDescription)
        }
    }

    private func scheduleAssetDisplayCriteriaFallback(_ asset: AVAsset) {
        displayCriteriaFallbackTask?.cancel()
        displayCriteriaFallbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard let self, !Task.isCancelled, !self.isShutDown, self.matchContentEnabled else { return }
            guard let window = self.view.window, self.player.currentItem?.asset === asset else { return }
            let dm = window.avDisplayManager
            guard dm.isDisplayCriteriaMatchingEnabled,
                  !dm.isDisplayModeSwitchInProgress,
                  dm.preferredDisplayCriteria == nil,
                  let criteria = try? await asset.load(.preferredDisplayCriteria),
                  !Task.isCancelled, !self.isShutDown,
                  self.player.currentItem?.asset === asset,
                  dm.preferredDisplayCriteria == nil else {
                return
            }
            dm.preferredDisplayCriteria = criteria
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

    var canMonitorPlaybackForStalls: Bool {
        player.currentItem?.status == .readyToPlay && !isUserPaused
            && (!isLoadingNewItem || player.timeControlStatus != .paused)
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
        matchContentEnabled = enabled
        playerVC.appliesPreferredDisplayCriteriaAutomatically = enabled
        if !enabled {
            displayCriteriaFallbackTask?.cancel()
            displayCriteriaFallbackTask = nil
            view.window?.avDisplayManager.preferredDisplayCriteria = nil
        } else if let item = player.currentItem, item.status == .readyToPlay {
            let asset = item.asset
            let fpsSnapshot = Float(lastDetectedFPS)
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown, self.matchContentEnabled else { return }
                if let tracks = try? await asset.loadTracks(withMediaType: .video),
                   let vt = tracks.first,
                   let descs = try? await vt.load(.formatDescriptions),
                   let first = descs.first {
                    self.scheduleDisplayCriteriaFallback(fps: fpsSnapshot, formatDescription: first)
                }
            }
        }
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

    func queryStats(
        videoCodecHint: String,
        audioCodecHint: String,
        audioChannelsHint: Int,
        videoCopied: Bool = true,
        audioCopied: Bool = true
    ) -> PlaybackStats {
        let session = AVAudioSession.sharedInstance()
        var s = PlaybackStats()
        s.videoCodec = videoCodecHint
        s.width = lastDetectedWidth
        s.height = lastDetectedHeight
        s.fps = lastDetectedFPS
        s.videoSync = "apple-os-sync"
        s.hwdec = "Apple AVFoundation (VideoToolbox)"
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
        s.displayCriteriaActive = view.window?.avDisplayManager.preferredDisplayCriteria != nil
        s.videoCopied = videoCopied
        s.audioCopied = audioCopied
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
        let dm = view.window?.avDisplayManager
        let matchStr = dm.map { "match=\($0.isDisplayCriteriaMatchingEnabled) crit=\($0.preferredDisplayCriteria != nil)" } ?? "dm=nil"
        let curStr = cur.isFinite ? String(format: "%.2f", cur) : "nan"
        return "tcs=\(tcs) wait=\(waitReason) rate=\(player.rate) raw=\(curStr) buf=\(String(format: "%.2f", buf)) seekEnd=\(String(format: "%.2f", seekEnd)) st=\(itemStatus) \(matchStr) err=\(itemErr) errCode=(\(Self.errorChain(item?.error))) errLog=(\(errLogStr)) acc=(\(accStr)) dropped=\(accEvt?.numberOfDroppedVideoFrames ?? 0) \(displayAndAudioRouteSummary())"
    }

    /// "AVFoundationErrorDomain -11829 < CoreMediaErrorDomain -12927": the codes behind AVPlayer's one-word
    /// messages ("Không thể mở") are what tell HDR, codec and playlist problems apart.
    static func errorChain(_ error: Error?) -> String {
        var parts: [String] = []
        var current = error.map { $0 as NSError }
        while let e = current, parts.count < 4 {
            parts.append("\(e.domain) \(e.code)")
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return parts.isEmpty ? "nil" : parts.joined(separator: " < ")
    }

    /// What tvOS actually asked the TV for, the frame rate being decoded and the audio route.
    /// Needed to confirm refresh-rate matching and to explain A/V latency per room.
    func displayAndAudioRouteSummary() -> String {
        let dm = view.window?.avDisplayManager
        let crit = dm?.preferredDisplayCriteria
        // AVDisplayCriteria exposes no public getters; its description carries refresh rate and range.
        let critStr: String
        if let crit {
            critStr = String(String(describing: crit).filter { !$0.isWhitespace }.prefix(140))
        } else {
            critStr = "none"
        }
        let switching = dm?.isDisplayModeSwitchInProgress ?? false
        let itemFps = player.currentItem?.tracks
            .compactMap { $0.assetTrack?.mediaType == .video ? $0.currentVideoFrameRate : nil }
            .first ?? 0
        let session = AVAudioSession.sharedInstance()
        let port = session.currentRoute.outputs.first
        let portStr = port.map { "\($0.portType.rawValue):\($0.channels?.count ?? 0)ch" } ?? "none"
        // hdrOK=0 means tvOS runs SDR-only ("Enable HDR" not turned on): HDR-only streams cannot open.
        // hz = refresh rate actually sent over HDMI (24/25/50/60), hzNom = what the display link expects.
        return String(format: "dc=%@ sw=%@ fps=%.3f hz=%.2f hzNom=%.2f hdrOK=%@ outLat=%.0fms io=%.0fms route=%@ outCh=%ld sr=%.0f",
                      critStr, switching ? "1" : "0", itemFps, measuredRefreshHz, nominalRefreshHz,
                      AVPlayer.eligibleForHDRPlayback ? "1" : "0",
                      session.outputLatency * 1000.0, session.ioBufferDuration * 1000.0, portStr,
                      session.outputNumberOfChannels, session.sampleRate)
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
        if let routeObs = audioRouteObserver {
            NotificationCenter.default.removeObserver(routeObs)
            audioRouteObserver = nil
        }
        statusObserver?.invalidate()
        statusObserver = nil
        refreshLink?.invalidate()
        refreshLink = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        view.window?.avDisplayManager.preferredDisplayCriteria = nil
    }

    // MARK: - Output refresh rate probe

    private func startRefreshProbe() {
        guard refreshLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        refreshLink = link
    }

    fileprivate func recordRefreshTick(_ link: CADisplayLink) {
        let frame = link.targetTimestamp - link.timestamp
        if frame > 0.004 {
            nominalRefreshHz = 1.0 / frame
        }
        if lastRefreshTick > 0 {
            let dt = link.timestamp - lastRefreshTick
            if dt > 0.004 && dt < 0.25 {
                refreshIntervals.append(dt)
                if refreshIntervals.count > 60 {
                    refreshIntervals.removeFirst(refreshIntervals.count - 60)
                }
                // Median: a busy main thread occasionally skips a tick.
                measuredRefreshHz = 1.0 / refreshIntervals.sorted()[refreshIntervals.count / 2]
            }
        }
        lastRefreshTick = link.timestamp
    }
}

/// CADisplayLink retains its target; this keeps the player controller free to deallocate.
@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: AppleNativePlayerViewController?

    init(_ owner: AppleNativePlayerViewController) {
        self.owner = owner
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.recordRefreshTick(link)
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
