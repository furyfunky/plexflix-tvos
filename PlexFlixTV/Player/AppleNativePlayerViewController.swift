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
    func applePlayerLog(event: String, detail: String)
}

// MARK: - Native tvOS AVPlayerViewController Wrapper (Zero-Control Overlay, Full Match Content & Hardware Sync)

final class AppleNativePlayerViewController: UIViewController, DisplayModeClient {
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

    private var desiredSpeed: Float = 1.0
    private var matchContentEnabled: Bool = true
    private var pendingDirectStartSec: Double = 0.0
    private var isCurrentItemHLS: Bool = false
    private var isShutDown: Bool = false
    private var isLoadingNewItem: Bool = false
    private(set) var isUserPaused: Bool = false
    private var didReportReadyForCurrentItem: Bool = false
    private var lastDetectedWidth: Int = 0
    private var lastDetectedHeight: Int = 0
    private var lastDetectedFPS: Double = 0

    /// What is on screen, kept so the stream can be opened again after the TV has changed mode.
    private struct Source {
        let url: URL
        let headers: [String: String]
        let isHLS: Bool
        let contentKey: String
    }

    /// What a stream says it needs from the TV.
    private enum Needs {
        case criteria(AVDisplayCriteria)
        case notSaid
        case unreadable
    }

    private let display = DisplayModeCoordinator.shared
    private var source: Source?
    private var prepareTask: Task<Void, Never>?
    private var displayLogTask: Task<Void, Never>?
    private var isPreparing: Bool = false        // the TV is moving to the film's mode; there is no item yet
    private var isHeldForDisplay: Bool = false   // the TV left the film's mode while the film was open
    private var isAway: Bool = false             // the app has been in the background since the item was opened
    private var resumeAtSec: Double = 0.0        // where the next item starts while one of these three is true
    private var reopenedAt: [CFTimeInterval] = []
    private var undescribedKey: String = ""      // a stream that does not say what it needs from the TV

    private var isWaitingForDisplay: Bool { isPreparing || isHeldForDisplay || isAway }
    /// Waiting for the TV or still on the way to the starting point: the player itself is silent about play and pause.
    private var isOpening: Bool { isWaitingForDisplay || pendingDirectStartSec > 0.5 }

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

        player.automaticallyWaitsToMinimizeStalling = true
        player.preventsDisplaySleepDuringVideoPlayback = true

        playerVC.player = player
        playerVC.showsPlaybackControls = false
        playerVC.appliesPreferredDisplayCriteriaAutomatically = false // DisplayModeCoordinator does it
        playerVC.videoGravity = .resizeAspect

        display.client = self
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
                guard let self, !self.isShutDown, !self.isOpening else { return }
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
                    if self.isLoadingNewItem && self.display.hasTrace { self.display.note("playing") }
                    self.isLoadingNewItem = false
                    self.isUserPaused = false
                    self.delegate?.applePlayerDidChangeBuffering(false)
                    self.delegate?.applePlayerDidChangePlayState(true)
                case .paused:
                    if self.isWaitingForDisplay && !self.isUserPaused { break } // stopped for the TV, not by the viewer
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
        ) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            let before = (note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)
                .map(Self.describe) ?? "?"
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                let now = Self.describe(AVAudioSession.sharedInstance().currentRoute)
                if now != before {
                    self.delegate?.applePlayerLog(event: "sound_route", detail: "reason=\(reason) \(before) -> \(now) "
                        + String(format: "raw=%.1f ", self.positionSec) + self.displayAndAudioRouteSummary())
                }
                if !self.isWaitingForDisplay { self.configureAudioSession() }
            }
        }
    }

    nonisolated private static func describe(_ route: AVAudioSessionRouteDescription) -> String {
        route.outputs.isEmpty ? "none" : route.outputs.map { "\($0.portType.rawValue):\($0.channels?.count ?? 0)ch" }.joined(separator: "+")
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

    /// - Parameters:
    ///   - contentKey: the same for every stream of one file, so that jumping around in it never waits for the TV.
    ///   - keepPauseState: leave a paused film paused instead of starting it.
    func loadURL(
        _ url: URL,
        startSeconds: Double,
        headers: [String: String] = [:],
        isHLS: Bool,
        initialInSessionSeekSec: Double = 0.0,
        contentKey: String,
        keepPauseState: Bool = false
    ) {
        guard !isShutDown else { return }
        open(Source(url: url, headers: headers, isHLS: isHLS, contentKey: contentKey),
             at: max(0.0, isHLS ? initialInSessionSeekSec : startSeconds),
             keepPauseState: keepPauseState)
    }

    /// A new stream is on its way: whatever is on screen now is not opened again.
    /// - Parameter refreshRate: when known, the TV moves to it while the server is still opening the stream.
    func expectStream(contentKey: String, refreshRate: Double?) {
        guard !isShutDown else { return }
        source = nil
        if let refreshRate, matchContentEnabled, let window = view.window {
            display.preset(refreshRate: refreshRate, key: contentKey, in: window)
        }
    }

    private func open(_ src: Source, at begin: Double, keepPauseState: Bool) {
        prepareTask?.cancel()
        clearItemObservers()
        source = src
        resumeAtSec = begin
        pendingDirectStartSec = 0.0
        didReportReadyForCurrentItem = false
        lastDetectedFPS = 0
        isLoadingNewItem = true
        if !keepPauseState { isUserPaused = false }
        isHeldForDisplay = false
        isPreparing = false
        isAway = UIApplication.shared.applicationState == .background
        if isAway { return } // appDidReturn opens it
        if matchContentEnabled ? display.isReady(for: src.contentKey) : !display.isUnsettled {
            startItem(makeAsset(src), of: src)
            return
        }
        isPreparing = true
        player.pause()
        prepareTask = Task { [weak self] in
            guard let asset = await self?.matchDisplay(to: src), let self, !Task.isCancelled, !self.isShutDown else { return }
            self.startItem(asset, of: src)
        }
    }

    private func makeAsset(_ src: Source) -> AVURLAsset {
        var options: [String: Any] = [
            AVURLAssetPreferPreciseDurationAndTimingKey: true
        ]
        if !src.headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = src.headers
        }
        return AVURLAsset(url: src.url, options: options)
    }

    /// Moves the TV to the film's own refresh rate and range, and waits until picture and sound have settled there.
    /// The player item is made afterwards: one that lives through the switch can keep picture and sound apart.
    private func matchDisplay(to src: Source) async -> AVURLAsset {
        var tries = 0
        while view.window == nil, tries < 20, !Task.isCancelled {
            tries += 1
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let asset = makeAsset(src)
        let switches = display.switchCount
        guard matchContentEnabled, let window = view.window else {
            playerVC.appliesPreferredDisplayCriteriaAutomatically = false
            await display.settle()
            return asset
        }
        let answer = src.contentKey == undescribedKey ? Needs.notSaid : await needs(of: asset)
        if Task.isCancelled { return asset }
        switch answer {
        case .criteria(let criteria):
            playerVC.appliesPreferredDisplayCriteriaAutomatically = false
            await display.match(criteria, key: src.contentKey, in: window)
        case .notSaid: // AVKit gets to decide
            undescribedKey = src.contentKey
            display.note("no criteria")
            await display.settle()
            playerVC.appliesPreferredDisplayCriteriaAutomatically = true
        case .unreadable: // most likely a stream the server has dropped: the item says so at once, no need to wait
            display.note("unreadable")
            playerVC.appliesPreferredDisplayCriteriaAutomatically = !display.isUnsettled
            return makeAsset(src)
        }
        return src.isHLS && display.switchCount != switches ? makeAsset(src) : asset
    }

    private func needs(of asset: AVURLAsset) async -> Needs {
        final class Answer {
            var needs: Needs?
        }
        let answer = Answer()
        let loading = Task { @MainActor in
            do {
                let criteria: AVDisplayCriteria? = try await asset.load(.preferredDisplayCriteria)
                answer.needs = criteria.map { .criteria($0) } ?? .notSaid
            } catch {
                answer.needs = .unreadable
            }
        }
        // The item needs the same data, so waiting for it costs nothing.
        let deadline = CACurrentMediaTime() + 12.0
        while answer.needs == nil, CACurrentMediaTime() < deadline, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        if answer.needs == nil { loading.cancel() }
        return answer.needs ?? .unreadable
    }

    private func startItem(_ asset: AVURLAsset, of src: Source) {
        isPreparing = false
        // Made before the TV is ready? Then it only shows whether the stream is alive; displayModeSettled opens it again.
        isHeldForDisplay = display.isUnsettled
        if isHeldForDisplay { display.callClientWhenSettled() }
        isLoadingNewItem = true
        isCurrentItemHLS = src.isHLS
        pendingDirectStartSec = resumeAtSec
        if !isHeldForDisplay { configureAudioSession() }

        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = src.isHLS ? 40.0 : 20.0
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

        if display.hasTrace { display.note(isHeldForDisplay ? "item held" : "item") }
        player.replaceCurrentItem(with: item)
        startClock()
        logDisplaySoon()
    }

    /// The only way to start playing: never while the TV changes mode, nor before the starting point is reached.
    private func startClock() {
        guard !isShutDown, !isUserPaused, !isOpening else { return }
        player.rate = desiredSpeed
    }

    // MARK: - The TV changes mode, the app leaves and comes back

    func displayModeSwitchStarted() {
        guard !isShutDown, !isWaitingForDisplay, player.currentItem != nil else { return }
        resumeAtSec = positionSec
        isHeldForDisplay = true
        player.pause()
    }

    func displayModeSettled() {
        guard !isShutDown, isHeldForDisplay, !isAway, let source else { return }
        let now = CACurrentMediaTime()
        reopenedAt = reopenedAt.filter { now - $0 < 60.0 }
        guard reopenedAt.count < 3 else { // a TV that keeps changing must not keep the film from playing
            isHeldForDisplay = false
            startClock()
            return
        }
        reopenedAt.append(now)
        display.note("reopen")
        open(source, at: resumeAtSec, keepPauseState: true)
    }

    /// tvOS now returns the TV to the Home Screen's mode and closes the sound output: this item has had its day.
    func appDidLeave() {
        guard !isShutDown else { return }
        if !isWaitingForDisplay { resumeAtSec = positionSec }
        prepareTask?.cancel()
        clearItemObservers() // it may still fail while the network is gone
        isPreparing = false
        isAway = true
        isUserPaused = true
        player.pause()
    }

    /// - Parameter reopen: false when the caller is about to open a new stream.
    func appDidReturn(reopen: Bool) {
        guard !isShutDown, isAway else { return }
        display.expectSwitch()
        if reopen, let source {
            open(source, at: resumeAtSec, keepPauseState: true)
        }
    }

    /// Position in the stream, also while there is no item or it is still on the way to its starting point.
    private var positionSec: Double {
        if isWaitingForDisplay { return resumeAtSec }
        if pendingDirectStartSec > 0.5 { return pendingDirectStartSec }
        let cur = CMTimeGetSeconds(player.currentTime())
        return cur.isFinite ? max(0.0, cur) : 0.0
    }

    /// What the TV did around this start goes to the server's log once the film has been running for a moment.
    private func logDisplaySoon() {
        displayLogTask?.cancel()
        guard display.hasTrace else { return }
        displayLogTask = Task { [weak self] in
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled, !self.isShutDown else { return }
                self.display.noteSound()
            }
            self?.logDisplay()
        }
    }

    private func logDisplay(_ prefix: String = "") {
        guard display.hasTrace else { return }
        delegate?.applePlayerLog(event: "display_mode", detail: prefix + display.takeTrace())
    }

    private func handleItemReady(_ item: AVPlayerItem) {
        guard item === player.currentItem, !didReportReadyForCurrentItem else { return }
        didReportReadyForCurrentItem = true

        let dur = CMTimeGetSeconds(item.duration)
        if dur.isFinite && dur > 1.0 {
            delegate?.applePlayerDidUpdateDuration(dur)
        }

        // Extract natural video dimensions and FPS asynchronously (tvOS 17 async API)
        let asset = item.asset
        Task { @MainActor [weak self] in
            guard let self, !self.isShutDown else { return }
            var w = 0
            var h = 0
            var fps = 0.0
            if let tracks = try? await asset.loadTracks(withMediaType: .video), let vt = tracks.first {
                if let size = try? await vt.load(.naturalSize) {
                    w = Int(abs(size.width).rounded())
                    h = Int(abs(size.height).rounded())
                }
                if let rate = try? await vt.load(.nominalFrameRate), rate >= 15.0 {
                    fps = Double(rate)
                }
            }
            guard self.player.currentItem === item, !self.isShutDown else { return }
            if w > 0 { self.lastDetectedWidth = w }
            if h > 0 { self.lastDetectedHeight = h }
            if fps >= 15.0 { self.lastDetectedFPS = fps }
            self.delegate?.applePlayerDidBecomeReady(width: w, height: h, fps: fps)
        }

        if pendingDirectStartSec > 0.5 {
            let target = CMTime(seconds: pendingDirectStartSec, preferredTimescale: 1000)
            let tol = CMTime(seconds: isCurrentItemHLS ? 0.25 : 0.5, preferredTimescale: 1000)
            player.seek(to: target, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isShutDown, self.player.currentItem === item else { return }
                    self.pendingDirectStartSec = 0.0
                    self.startClock()
                }
            }
        } else if player.timeControlStatus == .paused {
            startClock()
        }
    }

    func play() {
        guard !isShutDown else { return }
        isUserPaused = false
        if isOpening {
            delegate?.applePlayerDidChangePlayState(true)
            delegate?.applePlayerDidChangeBuffering(true)
        }
        startClock()
    }

    func pause() {
        guard !isShutDown else { return }
        isUserPaused = true
        isLoadingNewItem = false
        if isOpening {
            delegate?.applePlayerDidChangePlayState(false)
        }
        player.pause()
    }

    func togglePause() {
        guard !isShutDown else { return }
        let isOn = isOpening ? !isUserPaused
            : player.timeControlStatus == .playing || player.timeControlStatus == .waitingToPlayAtSpecifiedRate || player.rate > 0.01
        if isOn {
            pause()
        } else {
            play()
        }
    }

    func seek(to rawSeconds: Double, exact: Bool = false) {
        guard !isShutDown else { return }
        let clamped = max(0.0, rawSeconds)
        if isWaitingForDisplay {
            resumeAtSec = clamped
            return
        }
        if isOpening, player.currentItem?.status != .readyToPlay {
            pendingDirectStartSec = clamped
            return
        }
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
                guard let self, finished else { return }
                self.startClock()
            }
        }
    }

    var canMonitorPlaybackForStalls: Bool {
        player.currentItem?.status == .readyToPlay && !isUserPaused && !isWaitingForDisplay
            && (!isLoadingNewItem || player.timeControlStatus != .paused)
    }

    func recoverFromStall() {
        guard !isShutDown, !isUserPaused, !isOpening, player.currentItem != nil else { return }
        startClock()
        let cur = CMTimeGetSeconds(player.currentTime())
        guard cur.isFinite && cur >= 0 else { return }
        let nudgeTarget = CMTime(seconds: cur + 0.15, preferredTimescale: 1000)
        let tol = CMTime(seconds: 0.5, preferredTimescale: 1000)
        player.seek(to: nudgeTarget, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.startClock()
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
        guard enabled != matchContentEnabled else { return }
        matchContentEnabled = enabled
        if !enabled {
            display.release()
        } else if let source, player.currentItem != nil, !isWaitingForDisplay {
            open(source, at: positionSec, keepPauseState: true)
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
        let critStr = crit.map { DisplayModeCoordinator.describe($0) } ?? "none"
        let switching = dm?.isDisplayModeSwitchInProgress ?? false
        let itemFps = player.currentItem?.tracks
            .compactMap { $0.assetTrack?.mediaType == .video ? $0.currentVideoFrameRate : nil }
            .first ?? 0
        let session = AVAudioSession.sharedInstance()
        let port = session.currentRoute.outputs.first
        let portStr = port.map { "\($0.portType.rawValue):\($0.channels?.count ?? 0)ch" } ?? "none"
        // hdrOK=0 means tvOS runs SDR-only ("Enable HDR" not turned on): HDR-only streams cannot open.
        // hz = refresh rate actually sent over HDMI (24/25/50/60), hzNom = what the display link expects.
        return String(format: "dc=%@ sw=%@ swN=%ld fps=%.3f hz=%.2f hzNom=%.2f hdrOK=%@ outLat=%.0fms io=%.0fms route=%@ outCh=%ld sr=%.0f",
                      critStr, switching ? "1" : "0", display.switchCount, itemFps, measuredRefreshHz, nominalRefreshHz,
                      AVPlayer.eligibleForHDRPlayback ? "1" : "0",
                      session.outputLatency * 1000.0, session.ioBufferDuration * 1000.0, portStr,
                      session.outputNumberOfChannels, session.sampleRate)
    }

    // MARK: - Clean Shutdown

    func shutdown() {
        guard !isShutDown else { return }
        logDisplay("closed | ")
        isShutDown = true
        prepareTask?.cancel()
        displayLogTask?.cancel()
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
        if display.client === self {
            display.client = nil
            display.release()
        }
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
            display.noteRefresh(nominalRefreshHz)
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
