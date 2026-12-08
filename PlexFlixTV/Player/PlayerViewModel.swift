import Foundation
import SwiftUI
import UIKit
import Combine

// MARK: - Player Sheet & Resolved Track Models

enum PlayerActiveSheet: String, Identifiable, Equatable {
    case subtitles
    case audio
    case episodes
    case options
    case subtitleStyle

    var id: String { rawValue }
}

struct ResolvedAudioOption: Identifiable, Hashable {
    let id: String
    let versionIndex: Int
    let ordinal: Int
    let mpvTrackId: Int?
    let plexStream: AudioStreamInfo?
    let label: String
    let detailBadge: String
    let langCode: String
    let codec: String
    let isVietnameseDub: Bool
    let requiresVersionSwitch: Bool
    let isSelected: Bool
}

struct ResolvedSubtitleOption: Identifiable, Hashable {
    let id: String // stable key: "ext:<plexId>" | "emb:<plexId>" | "mpv:<id>"
    let mpvTrackId: Int
    let plexStream: SubtitleStreamInfo?
    let label: String
    let badge: String
    let langCode: String
    let isExternal: Bool
    let isForced: Bool
    let isVietnamese: Bool
    let isEnglish: Bool
    let isSelected: Bool
}

private struct EffectiveTrackPrefs {
    var scopeKey: String = ""
    var audioLang: String = ""
    var audioTitleHint: String = ""
    var audioCodec: String = ""
    var audioOrdinal: Int = -1
    var subSet: Bool = false
    var subDisabled: Bool = false
    var subLang: String = ""
    var subTitleHint: String = ""
    var subForced: Bool = false

    init() {}

    init(from saved: SavedTrackPrefs) {
        self.scopeKey = saved.scopeKey
        self.audioLang = saved.audioLang
        self.audioTitleHint = saved.audioTitleHint
        self.audioCodec = saved.audioCodec
        self.audioOrdinal = saved.audioOrdinal
        self.subSet = saved.subSet
        self.subDisabled = saved.subDisabled
        self.subLang = saved.subLang
        self.subTitleHint = saved.subTitleHint
        self.subForced = saved.subForced
    }
}

// MARK: - Player ViewModel (3-Layer Cinema OSD, Dual-Mode Seek, Track Memory, Plex Sync)

@MainActor
final class PlayerViewModel: ObservableObject, MPVPlayerDelegate, AppleNativePlayerDelegate {

    // MARK: - Presets

    static let subPosPresets: [(pct: Double, label: String)] = [
        (1.0, "Sát đáy (1%)"),
        (4.0, "Thấp (4%)"),
        (8.0, "Vừa (8%)"),
        (14.0, "Cao (14%)"),
        (20.0, "Rất cao (20%)")
    ]

    static let subScalePresets: [(scale: Double, label: String)] = [
        (0.8, "0.8x"),
        (1.0, "1.0x"),
        (1.25, "1.25x"),
        (1.55, "1.55x"),
        (1.8, "1.8x")
    ]

    static let subColorPresets: [(hex: String, label: String)] = [
        ("#FFFFFF", "Trắng"),
        ("#FDE047", "Vàng dịu"),
        ("#BAE6FD", "Xanh nhạt"),
        ("#E2E8F0", "Xám sáng")
    ]

    static let subBgOpacityPresets: [(opacity: Double, label: String)] = [
        (0.0, "0%"),
        (0.35, "35%"),
        (0.65, "65%"),
        (0.85, "85%")
    ]

    static let subEdgePresets: [(style: String, label: String)] = [
        ("outline", "Viền đen"),
        ("shadow", "Đổ bóng"),
        ("none", "Không viền")
    ]

    static let speedPresets: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    static let seekBackPresets: [Int] = [5, 10, 15, 30, 60]
    static let seekFwdPresets: [Int] = [5, 10, 15, 30, 60, 90]

    // MARK: - Published Playback State

    @Published var playbackInfo: PlaybackInfo
    @Published var activeVersionIndex: Int = 0
    @Published var preferredEngine: PlaybackEngineChoice = .appleNative
    @Published var activeEngine: PlaybackEngineChoice = .appleNative
    @Published var didFallbackToMPVForCurrentFile: Bool = false
    @Published var activeSubtitleText: String? = nil
    @Published var activeBitmapSubtitle: ActiveBitmapSubtitle? = nil
    @Published var displayMode: PlaybackDisplayMode = .lock60Hz
    @Published var videoQualityProfile: VideoQualityProfile = .infuseSmooth
    @Published var useProxyFallback: Bool = false
    @Published var useCompatRemuxFallback: Bool = false
    @Published var remuxStartOffsetSec: Double = 0.0

    @Published var isPlaying: Bool = true
    @Published var isBuffering: Bool = false
    @Published var currentTimeSec: Double = 0.0
    @Published var durationSec: Double = 1.0
    @Published var errorMessage: String? = nil
    @Published var toastMessage: String? = nil

    // 3-Layer Cinema OSD State
    @Published var showTopBanner: Bool = true
    @Published var showScrubStrip: Bool = false
    @Published var showControlMenu: Bool = false
    @Published var playPulseIcon: String? = nil
    @Published var activeSheet: PlayerActiveSheet? = nil

    // Dual-Mode Seek State
    @Published var quickSeekBadgeText: String? = nil
    @Published var isPausedScrubbing: Bool = false
    @Published var scrubTargetSec: Double = 0.0
    @Published var scrubDeltaText: String? = nil
    @Published var scrubThumbImage: UIImage? = nil
    @Published var scrubThumbLoading: Bool = false
    @Published var scrubThumbRefining: Bool = false
    @Published var scrubChapterTitle: String? = nil

    // Tracks
    @Published var mpvTracks: [MPVTrackItem] = []
    @Published var selectedAudioOrdinal: Int = 0
    @Published var selectedSubtitleKey: String = "off"
    @Published var resolvedAudioTracks: [ResolvedAudioOption] = []
    @Published var resolvedSubtitleTracks: [ResolvedSubtitleOption] = []

    // Subtitle Style, Delay, Audio Sync, Speed, Aspect, Seek Steps
    @Published var subStyle: SubtitleStylePrefs = .default
    @Published var subOffsetSec: Double = 0.0
    @Published var audioOffsetSec: Double = 0.0
    @Published var appleAudioOffsetSec: Double = 0.0
    @Published var currentSpeed: Double = 1.0
    @Published var aspectMode: VideoAspectMode = .fit
    @Published var seekBackSec: Int = 10
    @Published var seekFwdSec: Int = 30

    // Markers, Next Episode & Stats for Nerds
    @Published var activeSkipMarker: MarkerInfo? = nil
    @Published var showNextEpisodeCountdown: Bool = false
    @Published var nextEpisodeCountdownSec: Int = 10
    @Published var showStats: Bool = false
    @Published var stats: MPVPlaybackStats = MPVPlaybackStats()
    @Published var lastSyncLabel: String = "Đang đồng bộ Plex…"
    @Published var activeStreamRouteLabel: String = "Direct"

    // MARK: - Computed Properties

    var currentVersion: MediaVersionInfo? {
        guard !playbackInfo.mediaVersions.isEmpty else { return nil }
        let idx = max(0, min(activeVersionIndex, playbackInfo.mediaVersions.count - 1))
        return playbackInfo.mediaVersions[idx]
    }

    var audioStreams: [AudioStreamInfo] {
        currentVersion?.audioStreams ?? []
    }

    var subtitleStreams: [SubtitleStreamInfo] {
        currentVersion?.subtitleStreams ?? []
    }

    var isServerRemuxActive: Bool {
        guard let v = currentVersion, !v.remuxUrl.isEmpty else { return false }
        return useCompatRemuxFallback || displayMode == .smooth60fps
    }

    var is4KContent: Bool {
        if detectedVideoWidth >= 2560 || detectedVideoHeight >= 1600 { return true }
        if stats.width >= 2560 || stats.height >= 1600 { return true }
        guard let v = currentVersion else { return false }
        if v.is4k { return true }
        let res = v.resolution.lowercased()
        if res.contains("4k") || res.contains("2160") { return true }
        if let vs = v.videoStreams.first, vs.width >= 2560 || vs.height >= 1600 { return true }
        return false
    }

    var hdrBadgeLabel: String? {
        guard displayMode != .smooth60fps && !useCompatRemuxFallback else { return nil }
        guard let v = currentVersion else { return nil }
        if v.videoStreams.first?.dovi == true { return "DoVi" }
        if v.isHdr || v.videoStreams.first?.hdr == true { return "HDR" }
        let trc = stats.colorTrc.lowercased()
        if trc.contains("pq") || trc.contains("2084") || trc.contains("hlg") { return "HDR" }
        return nil
    }

    var sourceFPS: Double {
        if detectedVideoFPS >= 15.0 { return detectedVideoFPS }
        if stats.fps >= 15.0 { return stats.fps }
        let meta = currentVersion?.videoStreams.first?.frameRate ?? 23.976
        return meta >= 15.0 ? meta : 23.976
    }

    var isHDRContent: Bool {
        hdrBadgeLabel != nil
    }

    var showSubtitleStyleOverlay: Bool {
        activeSheet == .subtitleStyle
    }

    var effectiveDisplayTimeSec: Double {
        if isPausedScrubbing { return scrubTargetSec }
        if let committed = lastCommittedSeekSec,
           Date().timeIntervalSince(lastCommittedSeekDate) < 0.9,
           abs(currentTimeSec - committed) > 2.5 {
            return committed
        }
        return currentTimeSec
    }

    var currentSubtitleHudLiftPct: Double {
        if showSubtitleStyleOverlay {
            return 0.0
        }
        if showControlMenu {
            return 20.0
        }
        if showScrubStrip || !isPlaying || isPausedScrubbing {
            return 14.0
        }
        return 0.0
    }

    var effectiveVideoAspectRatio: Double {
        if detectedVideoWidth > 0 && detectedVideoHeight > 0 {
            return Double(detectedVideoWidth) / Double(detectedVideoHeight)
        }
        return 16.0 / 9.0
    }

    var subtitleStyleSummary: String {
        let posStr = "\(Int(subStyle.posPct.rounded()))%"
        let scaleStr = String(format: "%.2gx", subStyle.scale)
        let offStr = formattedOffset(subOffsetSec)
        return "\(posStr) · \(scaleStr) · \(offStr)"
    }

    // MARK: - Private Runtime State

    private weak var controller: MPVMetalViewController?
    private weak var appleController: AppleNativePlayerViewController?
    private let startFromZeroInitial: Bool
    private var hasStartedInitialLoad: Bool = false
    private var isStoppedOrExited: Bool = false
    private var wasUserPaused: Bool = false
    private var didUserPickAudioManually: Bool = false
    private var didUserPickSubManually: Bool = false
    private var didAutoSelectSubForCurrentFile: Bool = false
    private var pendingSubtitleKey: String? = nil
    private var sideloadedSubs: [SubtitleStreamInfo] = []
    private var didSideloadForCurrentFile: Bool = false
    private var trackPrefsMemory: EffectiveTrackPrefs = EffectiveTrackPrefs()

    // Apple Native AVPlayer + Zero-Transcode fMP4 HLS & WebVTT/Bitmap Runtime State
    private var appleHLSSessionId: String? = nil
    private var appleHLSStartOffsetSec: Double = 0.0
    private var appleHLSIsActive: Bool = false
    private var appleHLSBufferedEndSec: Double = 0.0
    private var appleHLSSeekableEndSec: Double = 0.0
    private var appleHLSEmbeddedSubs: [String: String] = [:]
    private var appleHLSEmbeddedBitmapSubs: [String: String] = [:]
    private var appleHLSSubTimeBaseAbsolute: Bool = true
    private var appleRawTimeSec: Double = 0.0
    private var appleNativeVideoCodecLabel: String = ""
    private var appleNativeAudioCodecLabel: String = ""
    private var appleNativeAudioChannels: Int = 0
    private var vttCues: [VTTCue] = []
    private var vttIsSessionRelative: Bool = false
    private var vttPartialWindowStartSec: Double = 0.0
    private var vttPartialWindowEndSec: Double = 0.0
    private var bitmapCues: [BitmapSubCue] = []
    private var bitmapCueIndexMap: [Int: Int] = [:]
    private var bitmapDecodedCache: (index: Int, image: UIImage)? = nil
    private var bitmapPartialWindowStartSec: Double = 0.0
    private var bitmapPartialWindowEndSec: Double = 0.0
    private var activeSubtitleOptionForPartialRefresh: ResolvedSubtitleOption? = nil
    private var lastPartialRefreshTargetSec: Double = -999.0
    private var pendingEngineSwitchStartSec: Double? = nil
    private var pendingKeepManualAudioOrdinal: Bool = false
    private var streamGeneration: Int = 0
    private let hlsClientKey: String = APIClient.shared.deviceClientKey

    // Stall Watchdog & Premature-EOF Self-Healing State (Apple Native + MPV)
    private var isStartingAppleHLS: Bool = false
    private var lastMediaAdvanceDate: Date = Date()
    private var lastObservedMediaSec: Double = -1.0
    private var stallRecoveryStage: Int = 0
    private var recoveryAnchorSec: Double = -1.0
    private var lastStallNudgeDate: Date = .distantPast
    private var prematureEOFRestarts: Int = 0

    // Quick-Seek (Playing) burst state
    private var isQuickSeeking: Bool = false
    private var quickSeekTargetSec: Double = 0.0
    private var quickSeekAccumSec: Int = 0
    private var quickSeekRepeatCount: Int = 0
    private var quickSeekLastDate: Date = .distantPast
    private var quickSeekLastDir: Int = 0

    // Paused Scrub & Continuous Touchpad state
    private var scrubRepeatCount: Int = 0
    private var scrubLastDate: Date = .distantPast
    private var scrubLastDir: Int = 0
    private var scrubPanAnchorSec: Double = 0.0
    private var isTouchpadPanActive: Bool = false
    private var lastCommittedSeekSec: Double? = nil
    private var lastCommittedSeekDate: Date = .distantPast

    // Live detected video geometry/fps (from mpv FILE_LOADED / VIDEO_RECONFIG)
    private var detectedVideoWidth: Int = 0
    private var detectedVideoHeight: Int = 0
    private var detectedVideoFPS: Double = 0.0

    // Skip marker anti-flicker & double-OK cooldown
    private var dismissedMarkerIds: Set<String> = []
    private var lastSkipMarkerDate: Date = .distantPast

    // Progress Sync throttling & once-per-playback auto-scrobble guard
    private var lastProgressSyncDate: Date = .distantPast
    private var didAutoScrobbleCurrentMedia: Bool = false

    // Netflix-grade Trickplay Store (compressed JPEGs in RAM for whole video + 180-slot decoded UIImage LRU)
    private let thumbCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 180
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()
    private let thumbSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12.0
        cfg.timeoutIntervalForResource = 16.0
        cfg.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: cfg)
    }()
    private let trickplaySession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 16.0
        cfg.timeoutIntervalForResource = 28.0
        cfg.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: cfg)
    }()
    private var activeThumbPrefix: String = ""
    private var thumbDataByBucket: [Int: Data] = [:]
    private var cachedThumbBuckets: Set<Int> = []
    private var currentWantedThumbBucket: Int = -1
    private var displayedThumbBucket: Int = -1
    private var inflightLiveThumbBucket: Int = -1
    private var inflightLiveThumbStartedAt: Date = .distantPast
    private var lastThumbDispatchDate: Date = .distantPast
    private var didPrewarmThumbs: Bool = false
    private var trickplaySeq: Int = 0
    private var trickplayComplete: Bool = false

    // Cancellable Tasks
    private var tickerTask: Task<Void, Never>?
    private var bufferingDelayTask: Task<Void, Never>?
    private var topBannerHideTask: Task<Void, Never>?
    private var controlMenuHideTask: Task<Void, Never>?
    private var playPulseHideTask: Task<Void, Never>?
    private var quickSeekCommitTask: Task<Void, Never>?
    private var quickSeekBadgeHideTask: Task<Void, Never>?
    private var scrubCommitTask: Task<Void, Never>?
    private var trailingThumbTask: Task<Void, Never>?
    private var activeLiveThumbTask: Task<Void, Never>?
    private var trickplaySyncTask: Task<Void, Never>?
    private var nextEpisodeTask: Task<Void, Never>?
    private var toastHideTask: Task<Void, Never>?
    private var appleHLSStartTask: Task<Void, Never>?
    private var appleAudioOffsetRestartTask: Task<Void, Never>?
    private var vttPollTask: Task<Void, Never>?
    private var idlePauseStartDate: Date?

    // UserDefaults Keys (shared with SettingsView via PFPrefsKey)
    private static let udDisplayModeKey = PFPrefsKey.displayMode
    private static let udSubStyleKey = PFPrefsKey.subStyle
    private static let udSeekBackKey = PFPrefsKey.seekBackSec
    private static let udSeekFwdKey = PFPrefsKey.seekFwdSec
    private static let udSubOffsetPrefix = "plexflix_tvos_sub_offset_"
    private static let appleNativeVideoCodecs: Set<String> = ["hevc", "h265", "h264", "avc", "avc1"]

    // MARK: - Init & Deinit

    init(launch: ActivePlaybackLaunch) {
        self.playbackInfo = launch.info
        self.startFromZeroInitial = launch.startFromZero
        self.durationSec = max(1.0, Double(launch.info.durationMs) / 1000.0)
        if let saved = launch.info.savedTrackPrefs {
            self.trackPrefsMemory = EffectiveTrackPrefs(from: saved)
        }
        loadPreferences()
        self.activeVersionIndex = Self.pickInitialVersionIndex(for: launch.info, memory: self.trackPrefsMemory)
        self.activeEngine = computeEffectiveEngine()
        loadSubtitleOffsetForCurrentMedia()
        rebuildResolvedTrackLists()
        startTicker()
        refreshIdleTimer()
    }

    deinit {
        tickerTask?.cancel()
        bufferingDelayTask?.cancel()
        topBannerHideTask?.cancel()
        controlMenuHideTask?.cancel()
        playPulseHideTask?.cancel()
        quickSeekCommitTask?.cancel()
        quickSeekBadgeHideTask?.cancel()
        scrubCommitTask?.cancel()
        trailingThumbTask?.cancel()
        activeLiveThumbTask?.cancel()
        trickplaySyncTask?.cancel()
        nextEpisodeTask?.cancel()
        toastHideTask?.cancel()
        appleHLSStartTask?.cancel()
        vttPollTask?.cancel()
    }

    // MARK: - Playback Engine Selection

    private func isAppleNativeVideoCompatible(_ version: MediaVersionInfo?) -> Bool {
        guard let version else { return false }
        let raw = (version.videoStreams.first?.codec.isEmpty == false
            ? (version.videoStreams.first?.codec ?? "")
            : version.videoCodec).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return true }
        return Self.appleNativeVideoCodecs.contains(raw)
    }

    private static func scoreSavedSubtitleMatch(
        title: String,
        langCode: String,
        isForced: Bool,
        prefs: EffectiveTrackPrefs
    ) -> Int {
        let wantLang = normalizeAscii(prefs.subLang)
        let wantHint = normalizeAscii(prefs.subTitleHint)
        let cLang = normalizeAscii(langCode)
        let cTitle = normalizeAscii(title)
        var sc = 0
        if !wantHint.isEmpty && cTitle == wantHint { sc += 100 }
        if !wantLang.isEmpty && !cLang.isEmpty {
            let c2 = canonicalLang2(cLang)
            let w2 = canonicalLang2(wantLang)
            if cLang == wantLang || (!c2.isEmpty && c2 == w2) {
                sc += 50
            }
        }
        if isForced == prefs.subForced { sc += 10 }
        return sc
    }

    /// Predict which embedded subtitle stream ID the user will want in Apple Native so the HLS ffmpeg
    /// pass prioritizes it (guarantees instant zero-extra-download loading even on 40-track MKVs & PGS/VobSub).
    private func preferredSubStreamIdForAppleHLS(for version: MediaVersionInfo?) -> String {
        guard let streams = version?.subtitleStreams, !streams.isEmpty else { return "" }
        let wantedKeys = [pendingSubtitleKey, didUserPickSubManually ? selectedSubtitleKey : nil].compactMap { $0 }
        for wanted in wantedKeys {
            if wanted == "off" { return "" }
            let wantedStreamId = wanted.contains(":") ? String(wanted.split(separator: ":").last ?? "") : ""
            if !wantedStreamId.isEmpty,
               let matched = streams.first(where: { $0.id == wantedStreamId && !$0.external }) {
                return matched.id
            }
        }
        let prefs = trackPrefsMemory
        if prefs.subSet {
            if prefs.subDisabled { return "" }
            var bestStream: SubtitleStreamInfo?
            var bestScore = 0
            for cand in streams where !cand.external {
                let title = cand.displayTitle.isEmpty ? cand.title : cand.displayTitle
                let lang = !cand.languageCode.isEmpty ? cand.languageCode : (cand.languageTag ?? cand.language)
                let sc = Self.scoreSavedSubtitleMatch(title: title, langCode: lang, isForced: cand.forced, prefs: prefs)
                if sc > bestScore {
                    bestScore = sc
                    bestStream = cand
                }
            }
            if bestScore >= 40, let bestStream {
                return bestStream.id
            }
        }
        // Smart default: non-forced Vietnamese > forced Vietnamese > non-forced English > forced English
        let embedded = streams.filter { !$0.external }
        func isVi(_ s: SubtitleStreamInfo) -> Bool {
            let l = !s.languageCode.isEmpty ? s.languageCode : (s.languageTag ?? "")
            return Self.isVietnamese(langCode: l, lang: s.language, title: s.title, displayTitle: s.displayTitle)
        }
        func isEn(_ s: SubtitleStreamInfo) -> Bool {
            let l = !s.languageCode.isEmpty ? s.languageCode : (s.languageTag ?? "")
            return Self.isEnglish(langCode: l, lang: s.language, title: s.title, displayTitle: s.displayTitle)
        }
        func isForc(_ s: SubtitleStreamInfo) -> Bool {
            s.forced || Self.hasForcedKeyword(s.title, s.displayTitle)
        }
        let pick = embedded.first(where: { isVi($0) && !isForc($0) })
            ?? embedded.first(where: { isVi($0) && isForc($0) })
            ?? embedded.first(where: { isEn($0) && !isForc($0) })
            ?? embedded.first(where: { isEn($0) && isForc($0) })
        return pick?.id ?? ""
    }

    private func computeEffectiveEngine() -> PlaybackEngineChoice {
        if preferredEngine == .mpv { return .mpv }
        if isServerRemuxActive { return .mpv }
        if didFallbackToMPVForCurrentFile { return .mpv }
        if !isAppleNativeVideoCompatible(currentVersion) { return .mpv }
        return .appleNative
    }

    private func clearAppleSubtitleState() {
        vttPollTask?.cancel()
        vttPollTask = nil
        vttCues = []
        vttPartialWindowStartSec = 0.0
        vttPartialWindowEndSec = 0.0
        bitmapCues = []
        bitmapCueIndexMap = [:]
        bitmapDecodedCache = nil
        bitmapPartialWindowStartSec = 0.0
        bitmapPartialWindowEndSec = 0.0
        activeSubtitleOptionForPartialRefresh = nil
        lastPartialRefreshTargetSec = -999.0
        activeSubtitleText = nil
        activeBitmapSubtitle = nil
    }

    private func stopCurrentAppleHLSSession() {
        appleHLSStartTask?.cancel()
        appleHLSStartTask = nil
        appleAudioOffsetRestartTask?.cancel()
        appleAudioOffsetRestartTask = nil
        isStartingAppleHLS = false
        if let sid = appleHLSSessionId, !sid.isEmpty {
            appleHLSSessionId = nil
            Task {
                await APIClient.shared.stopAppleHLS(sessionId: sid)
            }
        }
        appleHLSIsActive = false
        appleHLSBufferedEndSec = 0.0
        appleHLSSeekableEndSec = 0.0
        appleHLSEmbeddedSubs = [:]
        appleHLSEmbeddedBitmapSubs = [:]
        appleHLSSubTimeBaseAbsolute = true
    }

    // MARK: - AppleNativePlayerDelegate (Infuse-Grade OS Hardware A/V Sync)

    func applePlayerDidAttach(_ controller: AppleNativePlayerViewController) {
        self.appleController = controller
        guard !isStoppedOrExited, activeEngine == .appleNative else { return }
        if let pendingStart = pendingEngineSwitchStartSec {
            let keepAudio = pendingKeepManualAudioOrdinal
            pendingEngineSwitchStartSec = nil
            pendingKeepManualAudioOrdinal = false
            hasStartedInitialLoad = true
            startStream(startSeconds: pendingStart, keepManualAudioOrdinal: keepAudio)
            return
        }
        guard !hasStartedInitialLoad else { return }
        hasStartedInitialLoad = true
        let initialStart = startFromZeroInitial ? 0.0 : max(0.0, Double(playbackInfo.viewOffsetMs) / 1000.0)
        startStream(startSeconds: initialStart)
    }

    private func noteMediaClockAdvanced(to absolute: Double) {
        if lastObservedMediaSec < 0 || abs(absolute - lastObservedMediaSec) > 0.05 {
            lastObservedMediaSec = absolute
            lastMediaAdvanceDate = Date()
            if (stallRecoveryStage > 0 || prematureEOFRestarts > 0),
               recoveryAnchorSec >= 0,
               (absolute - recoveryAnchorSec) >= 4.0 {
                stallRecoveryStage = 0
                prematureEOFRestarts = 0
                recoveryAnchorSec = -1.0
            }
        }
    }

    func applePlayerDidUpdateTime(_ rawSeconds: Double, bufferedEndSec: Double, seekableEndSec: Double) {
        guard !isStoppedOrExited, activeEngine == .appleNative else { return }
        appleRawTimeSec = rawSeconds
        appleHLSBufferedEndSec = bufferedEndSec
        appleHLSSeekableEndSec = seekableEndSec

        let absolute = max(0.0, appleHLSIsActive ? (appleHLSStartOffsetSec + rawSeconds) : rawSeconds)
        noteMediaClockAdvanced(to: absolute)
        if let committed = lastCommittedSeekSec {
            let elapsed = Date().timeIntervalSince(lastCommittedSeekDate)
            if abs(absolute - committed) <= 3.0 {
                lastCommittedSeekSec = nil
                currentTimeSec = absolute
            } else if elapsed < 1.5 {
                updateActiveVTTSubtitle()
                return
            } else {
                lastCommittedSeekSec = nil
                currentTimeSec = absolute
            }
        } else {
            currentTimeSec = absolute
        }
        updateActiveVTTSubtitle()
    }

    func applePlayerDidUpdateDuration(_ seconds: Double) {
        guard !isStoppedOrExited, activeEngine == .appleNative else { return }
        let metaDur = Double(playbackInfo.durationMs) / 1000.0
        let eff = appleHLSIsActive ? (appleHLSStartOffsetSec + seconds) : seconds
        durationSec = max(eff, metaDur, 1.0)
    }

    func applePlayerDidChangePlayState(_ isPlayingNow: Bool) {
        guard !isStoppedOrExited, activeEngine == .appleNative else { return }
        handlePlayStateChanged(isPaused: !isPlayingNow)
    }

    func applePlayerDidChangeBuffering(_ buffering: Bool) {
        guard !isStoppedOrExited, activeEngine == .appleNative else { return }
        scheduleBufferingState(buffering)
    }

    func applePlayerDidBecomeReady(width: Int, height: Int, fps: Double) {
        guard !isStoppedOrExited, activeEngine == .appleNative else { return }
        bufferingDelayTask?.cancel()
        isBuffering = false
        errorMessage = nil
        lastMediaAdvanceDate = Date()

        if width > 0 { detectedVideoWidth = width }
        if height > 0 { detectedVideoHeight = height }
        if fps >= 15.0 { detectedVideoFPS = fps }

        appleController?.setSpeed(currentSpeed)
        appleController?.setAspectMode(aspectMode)
        appleController?.setMatchContentEnabled(displayMode != .lock60Hz)

        rebuildResolvedTrackLists()
        if !didAutoSelectSubForCurrentFile {
            maybeAutoSelectAppleNativeSubtitle()
        }

        if !didPrewarmThumbs {
            didPrewarmThumbs = true
            prewarmScrubThumbs()
        }
    }

    func applePlayerDidStall() {
        guard !isStoppedOrExited, activeEngine == .appleNative, isPlaying else { return }
        let now = Date()
        if now.timeIntervalSince(lastStallNudgeDate) >= 4.0 {
            lastStallNudgeDate = now
            appleController?.recoverFromStall()
        }
    }

    func applePlayerDidReachEOF() {
        guard !isStoppedOrExited, activeEngine == .appleNative else { return }
        // Guard against premature upstream truncation on remote HLS remuxes: seamlessly continue instead of ending early!
        if appleHLSIsActive && durationSec > 60.0 && currentTimeSec < (durationSec - 25.0) && prematureEOFRestarts < 2 {
            prematureEOFRestarts += 1
            recoveryAnchorSec = currentTimeSec
            lastMediaAdvanceDate = Date()
            pendingSubtitleKey = selectedSubtitleKey
            showPlayerToast("Đang nối lại luồng phát…")
            let resumeAt = min(max(0.0, durationSec - 2.0), currentTimeSec + 0.5)
            startStream(startSeconds: resumeAt, keepManualAudioOrdinal: true)
            return
        }
        bufferingDelayTask?.cancel()
        isBuffering = false
        isPlaying = false
        reportDualProgress(state: "stopped", timeOverrideSec: durationSec, force: true)
        maybeStartNextEpisodeCountdown()
    }

    func applePlayerDidFail(message: String) {
        guard !isStoppedOrExited, activeEngine == .appleNative else { return }
        bufferingDelayTask?.cancel()
        isBuffering = false
        stopCurrentAppleHLSSession()

        didFallbackToMPVForCurrentFile = true
        stallRecoveryStage = 0
        prematureEOFRestarts = 0
        recoveryAnchorSec = -1.0
        lastMediaAdvanceDate = Date()
        pendingSubtitleKey = selectedSubtitleKey
        showPlayerToast("Đang chuyển sang MPV cho nguồn này…")
        startStream(startSeconds: currentTimeSec, keepManualAudioOrdinal: true)
    }

    // MARK: - MPVPlayerDelegate

    func mpvDidAttachController(_ controller: MPVMetalViewController) {
        self.controller = controller
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        if let pendingStart = pendingEngineSwitchStartSec {
            let keepAudio = pendingKeepManualAudioOrdinal
            pendingEngineSwitchStartSec = nil
            pendingKeepManualAudioOrdinal = false
            hasStartedInitialLoad = true
            startStream(startSeconds: pendingStart, keepManualAudioOrdinal: keepAudio)
            return
        }
        guard !hasStartedInitialLoad else { return }
        hasStartedInitialLoad = true
        let initialStart = startFromZeroInitial ? 0.0 : max(0.0, Double(playbackInfo.viewOffsetMs) / 1000.0)
        startStream(startSeconds: initialStart)
    }

    func mpvDidUpdateTime(_ seconds: Double) {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        let absolute = max(0.0, isServerRemuxActive ? (remuxStartOffsetSec + seconds) : seconds)
        noteMediaClockAdvanced(to: absolute)
        if let committed = lastCommittedSeekSec {
            let elapsed = Date().timeIntervalSince(lastCommittedSeekDate)
            if abs(absolute - committed) <= 3.0 {
                lastCommittedSeekSec = nil
                currentTimeSec = absolute
            } else if elapsed < 1.5 {
                // Ignore stale pre-seek time-pos callbacks while mpv seeks to the target frame
                return
            } else {
                lastCommittedSeekSec = nil
                currentTimeSec = absolute
            }
        } else {
            currentTimeSec = absolute
        }
    }

    func mpvDidUpdateDuration(_ seconds: Double) {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        let metaDur = Double(playbackInfo.durationMs) / 1000.0
        durationSec = max(seconds, metaDur, 1.0)
    }

    func mpvDidChangePause(_ isPaused: Bool) {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        handlePlayStateChanged(isPaused: isPaused)
    }

    private func handlePlayStateChanged(isPaused: Bool) {
        let nowPlaying = !isPaused
        let shouldPulsePlay = nowPlaying && wasUserPaused
        wasUserPaused = isPaused
        isPlaying = nowPlaying

        if isPaused {
            bufferingDelayTask?.cancel()
            isBuffering = false
            quickSeekBadgeHideTask?.cancel()
            quickSeekBadgeText = nil
            topBannerHideTask?.cancel()
            controlMenuHideTask?.cancel()
            playPulseHideTask?.cancel()
            playPulseIcon = nil

            showTopBanner = true
            showScrubStrip = true
            pushSubtitleStyleToMPV()
            reportDualProgress(state: "paused", force: true)
        } else {
            isPausedScrubbing = false
            lastMediaAdvanceDate = Date()
            if !showControlMenu {
                showScrubStrip = false
                if shouldPulsePlay {
                    topBannerHideTask?.cancel()
                    showTopBanner = false
                    triggerPlayPulse()
                }
            } else {
                scheduleControlMenuAutoHide()
            }
            pushSubtitleStyleToMPV()
            reportDualProgress(state: "playing", force: true)
        }
        refreshIdleTimer()
    }

    func mpvDidChangeBuffering(_ buffering: Bool) {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        scheduleBufferingState(buffering)
    }

    private func scheduleBufferingState(_ buffering: Bool) {
        bufferingDelayTask?.cancel()
        if buffering && isPlaying {
            // 700ms delayed spinner so rapid seeks NEVER flash a loading spinner
            bufferingDelayTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.isPlaying {
                    self.isBuffering = true
                }
            }
        } else {
            isBuffering = false
        }
    }

    func mpvDidLoadFile() {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        bufferingDelayTask?.cancel()
        isBuffering = false
        errorMessage = nil
        lastMediaAdvanceDate = Date()

        // Apply cinema subtitle style, delay, audio sync, speed, aspect ratio, quality profile (4K Fast Path aware), and display criteria
        pushSubtitleStyleToMPV()
        controller?.setSubtitleDelay(isServerRemuxActive ? 0.0 : subOffsetSec)
        controller?.setAudioDelay(audioOffsetSec)
        controller?.setSpeed(currentSpeed)
        controller?.setAspectMode(aspectMode)
        controller?.applyVideoQualityProfile(videoQualityProfile, is4K: is4KContent)
        controller?.applyDisplayCriteria(mode: displayMode, fps: sourceFPS, isHDR: isHDRContent)

        // Sideload external text subtitles (and all text subs in server-remux/smooth60 mode)
        if !didSideloadForCurrentFile {
            didSideloadForCurrentFile = true
            sideloadExternalSubtitles()
        }

        // Pre-warm scrub thumbnails (cur / cur+30 / cur+60)
        if !didPrewarmThumbs {
            didPrewarmThumbs = true
            prewarmScrubThumbs()
        }
    }

    func mpvDidReconfigVideo(width: Int, height: Int, fps: Double) {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        let prev4K = is4KContent
        let prevFps = sourceFPS
        if width > 0 { detectedVideoWidth = width }
        if height > 0 { detectedVideoHeight = height }
        if fps >= 15.0 { detectedVideoFPS = fps }

        if is4KContent != prev4K || detectedVideoWidth >= 2560 || detectedVideoHeight >= 1600 {
            controller?.applyVideoQualityProfile(videoQualityProfile, is4K: is4KContent)
        }
        if abs(sourceFPS - prevFps) > 0.25 {
            controller?.applyDisplayCriteria(mode: displayMode, fps: sourceFPS, isHDR: isHDRContent)
        }
    }

    func mpvDidUpdateTracks(_ tracks: [MPVTrackItem]) {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        mpvTracks = tracks
        rebuildResolvedTrackLists()
        maybeAutoSelectAudio()
        maybeAutoSelectSubtitle()
    }

    func mpvDidReachEOF() {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        bufferingDelayTask?.cancel()
        isBuffering = false
        isPlaying = false
        reportDualProgress(state: "stopped", timeOverrideSec: durationSec, force: true)
        maybeStartNextEpisodeCountdown()
    }

    func mpvDidFail(message: String) {
        guard !isStoppedOrExited, activeEngine == .mpv else { return }
        bufferingDelayTask?.cancel()
        isBuffering = false

        let resumePos = currentTimeSec
        let version = currentVersion

        // Cascade Step 1: Primary (Direct/Proxy) -> Alternate (Proxy/Direct)
        if !useProxyFallback && !useCompatRemuxFallback,
           let v = version, !v.proxyUrl.isEmpty, !v.directUrl.isEmpty {
            useProxyFallback = true
            pendingSubtitleKey = selectedSubtitleKey
            showPlayerToast("Đang chuyển sang đường truyền dự phòng…")
            startStream(startSeconds: resumePos)
            return
        }

        // Cascade Step 2: Fallback to 1080p H.264 compat remux stream
        if !useCompatRemuxFallback, let v = version, !v.remuxUrl.isEmpty {
            useCompatRemuxFallback = true
            pendingSubtitleKey = selectedSubtitleKey
            showPlayerToast("Đang chuyển luồng tương thích 1080p H.264…")
            startStream(startSeconds: resumePos)
            return
        }

        // Cascade Step 3: Surface friendly error with recovery actions
        errorMessage = "Không thể phát nguồn video này (\(message)). Hãy thử lại hoặc đổi nguồn trong Tuỳ chọn."
        showTopBanner = true
    }

    // MARK: - Stream Startup & Dual-Engine Routing

    func retryCurrentStream() {
        errorMessage = nil
        didFallbackToMPVForCurrentFile = false
        stallRecoveryStage = 0
        prematureEOFRestarts = 0
        recoveryAnchorSec = -1.0
        pendingSubtitleKey = selectedSubtitleKey
        startStream(startSeconds: currentTimeSec, keepManualAudioOrdinal: true)
    }

    private func startStream(startSeconds: Double, keepManualAudioOrdinal: Bool = false) {
        guard let version = currentVersion else {
            errorMessage = "Không tìm thấy phiên bản media hợp lệ trên máy chủ Plex."
            return
        }

        streamGeneration += 1
        let gen = streamGeneration

        cancelSeekTasks()
        clearAppleSubtitleState()

        let targetEngine = computeEffectiveEngine()
        if targetEngine != activeEngine {
            if activeEngine == .appleNative {
                stopCurrentAppleHLSSession()
                appleController?.shutdown()
                appleController = nil
            } else {
                controller?.shutdown()
                controller = nil
            }
            pendingEngineSwitchStartSec = max(0.0, startSeconds)
            pendingKeepManualAudioOrdinal = keepManualAudioOrdinal
            activeEngine = targetEngine
            rebuildResolvedTrackLists()
            return
        }

        errorMessage = nil
        didSideloadForCurrentFile = false
        didAutoSelectSubForCurrentFile = false
        if !keepManualAudioOrdinal {
            didUserPickAudioManually = false
        }
        didUserPickSubManually = false
        sideloadedSubs = []
        mpvTracks = []
        detectedVideoWidth = 0
        detectedVideoHeight = 0
        detectedVideoFPS = 0.0
        dismissedMarkerIds = []
        bufferingDelayTask?.cancel()
        isBuffering = false
        wasUserPaused = false
        isPlaying = true
        lastMediaAdvanceDate = Date()
        lastObservedMediaSec = -1.0
        durationSec = max(1.0, Double(playbackInfo.durationMs) / 1000.0)
        currentTimeSec = max(0.0, startSeconds)

        if !didPrewarmThumbs {
            didPrewarmThumbs = true
            prewarmScrubThumbs()
        }

        if activeEngine == .appleNative {
            guard let appleController else {
                pendingEngineSwitchStartSec = max(0.0, startSeconds)
                pendingKeepManualAudioOrdinal = keepManualAudioOrdinal
                return
            }

            stopCurrentAppleHLSSession()

            if !keepManualAudioOrdinal {
                selectedAudioOrdinal = resolvePreferredAudioOrdinal()
            } else if !audioStreams.isEmpty {
                selectedAudioOrdinal = max(0, min(selectedAudioOrdinal, audioStreams.count - 1))
            }

            let containerLow = version.container.lowercased()
            let isNativeContainer = ["mp4", "m4v", "mov"].contains(containerLow)
            let chosenAudioCodec = (selectedAudioOrdinal < audioStreams.count
                ? audioStreams[selectedAudioOrdinal].codec
                : version.audioCodec).lowercased()
            let isNativeAudioCopy = ["aac", "ac3", "ac-3", "eac3", "ec-3", "alac"].contains(chosenAudioCodec)
            let hasEmbeddedSubs = version.subtitleStreams.contains { !$0.external }
            let canPlayDirectProxyMP4 = isNativeContainer
                && isNativeAudioCopy
                && audioStreams.count <= 1
                && !hasEmbeddedSubs
                && abs(appleAudioOffsetSec) < 0.001
                && !version.proxyUrl.isEmpty

            hideOverlaysForCleanStart()
            flashTopBanner(durationSec: 2.5)
            appleController.setSpeed(currentSpeed)
            appleController.setAspectMode(aspectMode)
            appleController.setMatchContentEnabled(displayMode != .lock60Hz)

            if canPlayDirectProxyMP4, let proxyURL = APIClient.shared.resolveURL(version.proxyUrl) {
                appleHLSIsActive = false
                appleHLSStartOffsetSec = 0.0
                appleHLSEmbeddedSubs = [:]
                appleHLSEmbeddedBitmapSubs = [:]
                appleHLSSubTimeBaseAbsolute = true
                appleRawTimeSec = max(0.0, startSeconds)
                appleNativeVideoCodecLabel = version.videoCodec
                appleNativeAudioCodecLabel = chosenAudioCodec.isEmpty ? version.audioCodec : chosenAudioCodec
                appleNativeAudioChannels = (selectedAudioOrdinal < audioStreams.count
                    ? audioStreams[selectedAudioOrdinal].channels
                    : version.audioChannels)
                activeStreamRouteLabel = "Apple Native"
                rebuildResolvedTrackLists()
                maybeAutoSelectAppleNativeSubtitle()
                appleController.loadURL(proxyURL, startSeconds: max(0.0, startSeconds), headers: [:], isHLS: false)
                return
            }

            // Zero-Transcode fMP4 HLS Remux for MKV / Multi-Audio / HDR10 / DoVi / Dolby Atmos
            appleHLSIsActive = true
            appleHLSStartOffsetSec = max(0.0, startSeconds)
            appleHLSBufferedEndSec = 0.0
            appleHLSSeekableEndSec = 0.0
            appleHLSEmbeddedSubs = [:]
            appleHLSEmbeddedBitmapSubs = [:]
            appleHLSSubTimeBaseAbsolute = true
            appleRawTimeSec = 0.0
            activeStreamRouteLabel = "Apple Native"
            scheduleBufferingState(true)

            let sid = playbackInfo.serverId
            let rk = playbackInfo.ratingKey
            let partId = version.partId
            let audioOrd = selectedAudioOrdinal
            let clientKey = hlsClientKey
            let requestedStart = max(0.0, startSeconds)
            let preferredSubId = preferredSubStreamIdForAppleHLS(for: version)
            let reqAudioOffsetMs = Int((appleAudioOffsetSec * 1000.0).rounded())
            isStartingAppleHLS = true

            appleHLSStartTask = Task { [weak self] in
                do {
                    let res = try await APIClient.shared.startAppleHLS(
                        serverId: sid,
                        ratingKey: rk,
                        partId: partId,
                        start: requestedStart,
                        audioOrdinal: audioOrd,
                        clientKey: clientKey,
                        subStreamId: preferredSubId,
                        audioOffsetMs: reqAudioOffsetMs
                    )
                    guard let self else {
                        if let createdSid = res.sessionId, !createdSid.isEmpty {
                            await APIClient.shared.stopAppleHLS(sessionId: createdSid)
                        }
                        return
                    }
                    if self.streamGeneration == gen {
                        self.isStartingAppleHLS = false
                    }
                    guard !Task.isCancelled, !self.isStoppedOrExited, self.streamGeneration == gen, self.activeEngine == .appleNative else {
                        if let createdSid = res.sessionId, !createdSid.isEmpty {
                            await APIClient.shared.stopAppleHLS(sessionId: createdSid)
                        }
                        return
                    }

                    if res.ok,
                       res.fallbackMpv != true,
                       let relPlaylist = res.playlistUrl,
                       let playlistURL = APIClient.shared.resolveURL(relPlaylist),
                       let activeController = self.appleController {
                        let actualStart = res.startSec ?? requestedStart
                        let gopBackShift = requestedStart - actualStart
                        let inSessionFineSeek = (gopBackShift > 1.2 && gopBackShift <= 15.0) ? gopBackShift : 0.0
                        self.appleHLSSessionId = res.sessionId
                        self.appleHLSStartOffsetSec = actualStart
                        self.currentTimeSec = actualStart + inSessionFineSeek
                        self.lastMediaAdvanceDate = Date()
                        self.lastObservedMediaSec = -1.0
                        if inSessionFineSeek > 0.0 {
                            self.lastCommittedSeekSec = requestedStart
                            self.lastCommittedSeekDate = Date()
                        } else {
                            self.lastCommittedSeekSec = nil
                        }
                        self.appleHLSSubTimeBaseAbsolute = (res.subTimeBase == "absolute")
                        self.appleHLSEmbeddedSubs = res.embeddedSubs ?? [:]
                        self.appleHLSEmbeddedBitmapSubs = res.embeddedBitmapSubs ?? [:]
                        self.appleNativeVideoCodecLabel = res.videoCodec ?? version.videoCodec
                        self.appleNativeAudioCodecLabel = res.audioCodec ?? version.audioCodec
                        self.appleNativeAudioChannels = res.audioChannels ?? version.audioChannels
                        self.activeStreamRouteLabel = (res.audioCopied == false) ? "Apple Native (5.1)" : "Apple Native"
                        self.rebuildResolvedTrackLists()
                        self.maybeAutoSelectAppleNativeSubtitle()
                        activeController.loadURL(
                            playlistURL,
                            startSeconds: 0.0,
                            headers: [:],
                            isHLS: true,
                            initialInSessionSeekSec: inSessionFineSeek
                        )
                    } else {
                        self.didFallbackToMPVForCurrentFile = true
                        self.pendingSubtitleKey = self.selectedSubtitleKey
                        self.showPlayerToast("Đang chuyển sang MPV cho nguồn này…")
                        self.startStream(startSeconds: requestedStart, keepManualAudioOrdinal: keepManualAudioOrdinal)
                    }
                } catch {
                    guard let self else { return }
                    if self.streamGeneration == gen {
                        self.isStartingAppleHLS = false
                    }
                    guard !Task.isCancelled, !self.isStoppedOrExited, self.streamGeneration == gen, self.activeEngine == .appleNative else {
                        return
                    }
                    self.didFallbackToMPVForCurrentFile = true
                    self.pendingSubtitleKey = self.selectedSubtitleKey
                    self.showPlayerToast("Đang chuyển sang MPV cho nguồn này…")
                    self.startStream(startSeconds: requestedStart, keepManualAudioOrdinal: keepManualAudioOrdinal)
                }
            }
            return
        }

        // Secondary Engine: libmpv (AV1/VP9, PGS image subtitles, VAAPI 60fps, or user selection)
        guard let controller else {
            pendingEngineSwitchStartSec = max(0.0, startSeconds)
            pendingKeepManualAudioOrdinal = keepManualAudioOrdinal
            return
        }

        // Apply saved audio ordinal hint BEFORE building server-remux URL so ffmpeg muxes the right track!
        if isServerRemuxActive && !keepManualAudioOrdinal {
            selectedAudioOrdinal = resolvePreferredAudioOrdinal()
        }

        let isCompatRemux = useCompatRemuxFallback && !version.remuxUrl.isEmpty
        let isSmooth60 = !isCompatRemux && displayMode == .smooth60fps && !version.remuxUrl.isEmpty
        let isServerRemux = isCompatRemux || isSmooth60
        remuxStartOffsetSec = isServerRemux ? max(0.0, startSeconds) : 0.0

        let direct = version.directUrl
        let isLanDirect = direct.contains("://192.168.")
            || direct.contains("://10.")
            || direct.contains("://127.")
            || direct.contains("://192-168-")
            || direct.contains("://10-")
        let isRemoteServer = !direct.isEmpty && !isLanDirect
        let preferResilientProxy = isRemoteServer && !version.proxyUrl.isEmpty

        let targetURL: URL?
        if isCompatRemux {
            activeStreamRouteLabel = "Compat 1080p"
            targetURL = APIClient.shared.resolveURL(
                "\(version.remuxUrl)?start=\(Int(remuxStartOffsetSec))&audio_ordinal=\(selectedAudioOrdinal)&compat=1"
            )
        } else if isSmooth60 {
            activeStreamRouteLabel = "VAAPI 60fps"
            targetURL = APIClient.shared.resolveURL(
                "\(version.remuxUrl)?smooth60=1&start=\(Int(remuxStartOffsetSec))&audio_ordinal=\(selectedAudioOrdinal)"
            )
        } else if preferResilientProxy && !useProxyFallback {
            activeStreamRouteLabel = "MPV · Proxy LAN"
            targetURL = APIClient.shared.resolveURL(version.proxyUrl)
        } else if !preferResilientProxy && !useProxyFallback && !direct.isEmpty {
            activeStreamRouteLabel = "MPV · Direct LAN"
            targetURL = URL(string: direct)
        } else if preferResilientProxy && useProxyFallback && !direct.isEmpty {
            activeStreamRouteLabel = "MPV · Direct"
            targetURL = URL(string: direct)
        } else {
            activeStreamRouteLabel = "MPV · Proxy"
            targetURL = APIClient.shared.resolveURL(version.proxyUrl)
        }

        guard let streamURL = targetURL else {
            errorMessage = "Địa chỉ luồng phát không hợp lệ."
            return
        }

        // Clean cinema start: NEVER auto-open control menu; show subtle top banner for 2.5s
        hideOverlaysForCleanStart()
        flashTopBanner(durationSec: 2.5)

        controller.applyVideoQualityProfile(videoQualityProfile, is4K: is4KContent)
        controller.applyDisplayCriteria(mode: displayMode, fps: sourceFPS, isHDR: isHDRContent)
        controller.applySubtitleStyle(subStyle, hudLiftPct: currentSubtitleHudLiftPct)
        controller.setAudioDelay(audioOffsetSec)
        controller.setSpeed(currentSpeed)
        controller.setAspectMode(aspectMode)

        let mpvStartSec = isServerRemux ? 0.0 : max(0.0, startSeconds)
        var extraHeaders: [String] = []
        if let token = playbackInfo.plexSync?.token, !token.isEmpty {
            extraHeaders.append("X-Plex-Token: \(token)")
        }
        controller.loadURL(streamURL, startSeconds: mpvStartSec, headers: extraHeaders)
    }

    // MARK: - 3-Layer Cinema OSD Actions

    private func hideOverlaysForCleanStart() {
        controlMenuHideTask?.cancel()
        playPulseHideTask?.cancel()
        showControlMenu = false
        showScrubStrip = false
        activeSheet = nil
        playPulseIcon = nil
        quickSeekBadgeText = nil
        isPausedScrubbing = false
        showNextEpisodeCountdown = false
        nextEpisodeTask?.cancel()
        pushSubtitleStyleToMPV()
    }

    func flashTopBanner(durationSec: Double = 2.5) {
        topBannerHideTask?.cancel()
        showTopBanner = true
        guard !showControlMenu && isPlaying else { return }
        topBannerHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(durationSec * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            if !self.showControlMenu && self.isPlaying {
                self.showTopBanner = false
            }
        }
    }

    func openControlMenu() {
        if isPausedScrubbing {
            cancelPausedScrub()
        }
        topBannerHideTask?.cancel()
        playPulseHideTask?.cancel()
        playPulseIcon = nil
        showTopBanner = true
        showScrubStrip = true
        showControlMenu = true
        pushSubtitleStyleToMPV()
        scheduleControlMenuAutoHide()
    }

    func closeControlMenu() {
        guard showControlMenu else { return }
        controlMenuHideTask?.cancel()
        showControlMenu = false
        activeSheet = nil

        if !isPlaying {
            // Stay in clean pause mode: timeline strip + top title + crisp pause icon, ZERO full-screen dim
            showTopBanner = true
            showScrubStrip = true
        } else {
            showTopBanner = false
            if !isPausedScrubbing {
                showScrubStrip = false
            }
        }
        pushSubtitleStyleToMPV()
    }

    func scheduleControlMenuAutoHide() {
        controlMenuHideTask?.cancel()
        guard showControlMenu && activeSheet == nil && isPlaying else { return }
        controlMenuHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.showControlMenu && self.activeSheet == nil && self.isPlaying {
                self.closeControlMenu()
            }
        }
    }

    func openSheet(_ sheet: PlayerActiveSheet) {
        controlMenuHideTask?.cancel()
        activeSheet = sheet
        pushSubtitleStyleToMPV()
    }

    func closeActiveSheet() {
        activeSheet = nil
        pushSubtitleStyleToMPV()
        if showControlMenu {
            scheduleControlMenuAutoHide()
        }
    }

    func togglePlayPause() {
        // Prevent accidental pause when user double-taps OK right after Skip Intro
        if Date().timeIntervalSince(lastSkipMarkerDate) < 0.42 {
            return
        }
        if isPausedScrubbing {
            commitPausedScrub(andResume: true)
            return
        }
        if isQuickSeeking {
            commitQuickSeekNow()
        }
        if activeEngine == .appleNative {
            appleController?.togglePause()
        } else {
            controller?.togglePause()
        }
    }

    private func triggerPlayPulse() {
        playPulseHideTask?.cancel()
        playPulseIcon = "play.fill"
        playPulseHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            self.playPulseIcon = nil
        }
    }

    // MARK: - Dual-Mode Seek (Playing Quick-Seek vs Paused Scrub + Thumbnails)

    func handleHorizontalSeek(forward: Bool) {
        if isPlaying {
            stepQuickSeekWhilePlaying(direction: forward ? 1 : -1)
        } else {
            stepPausedScrub(direction: forward ? 1 : -1)
        }
    }

    private func stepQuickSeekWhilePlaying(direction: Int) {
        let now = Date()
        let dur = max(1.0, durationSec)

        let sameDirBurst = quickSeekLastDir == direction && now.timeIntervalSince(quickSeekLastDate) < 0.9
        if !sameDirBurst {
            quickSeekRepeatCount = 0
            quickSeekAccumSec = 0
        }
        quickSeekRepeatCount += 1
        quickSeekLastDate = now
        quickSeekLastDir = direction

        let baseSec = Double(direction < 0 ? seekBackSec : seekFwdSec)
        let stepSec: Double
        switch quickSeekRepeatCount {
        case 1...2: stepSec = baseSec
        case 3...5: stepSec = max(baseSec, 30.0)
        case 6...10: stepSec = max(baseSec, 60.0)
        default: stepSec = 120.0
        }

        if !isQuickSeeking {
            let basePos: Double
            if let committed = lastCommittedSeekSec, now.timeIntervalSince(lastCommittedSeekDate) < 1.0 {
                basePos = committed
            } else {
                basePos = currentTimeSec
            }
            quickSeekTargetSec = min(dur, max(0.0, basePos))
            isQuickSeeking = true
        }

        quickSeekTargetSec = min(dur, max(0.0, quickSeekTargetSec + Double(direction) * stepSec))
        quickSeekAccumSec += max(1, Int(stepSec.rounded()))

        // Distraction-free pill ONLY — NEVER pop up scrubStrip or lift subtitles!
        quickSeekBadgeText = direction < 0 ? "« -\(quickSeekAccumSec)s" : "+\(quickSeekAccumSec)s »"

        quickSeekBadgeHideTask?.cancel()
        quickSeekBadgeHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard let self, !Task.isCancelled else { return }
            self.quickSeekBadgeText = nil
        }

        quickSeekCommitTask?.cancel()
        quickSeekCommitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard let self, !Task.isCancelled else { return }
            self.commitQuickSeekNow()
        }
    }

    private func commitQuickSeekNow() {
        guard isQuickSeeking else { return }
        quickSeekCommitTask?.cancel()
        let target = min(durationSec, max(0.0, quickSeekTargetSec))
        isQuickSeeking = false
        commitSeek(to: target, exact: true)
    }

    // MARK: - Continuous Analog Siri Remote Touchpad Scrub (Paused Mode — Apple TV+ / Infuse Feel)

    func beginTouchpadScrub() {
        guard !isPlaying else { return }
        scrubCommitTask?.cancel()
        isTouchpadPanActive = true

        let dur = max(1.0, durationSec)
        let enteredFresh = !isPausedScrubbing
        if enteredFresh {
            let basePos: Double
            if let committed = lastCommittedSeekSec, Date().timeIntervalSince(lastCommittedSeekDate) < 1.2 {
                basePos = committed
            } else {
                basePos = currentTimeSec
            }
            scrubTargetSec = min(dur, max(0.0, basePos))
            isPausedScrubbing = true
            showScrubStrip = true
            pushSubtitleStyleToMPV()
        }
        scrubPanAnchorSec = scrubTargetSec
        updateScrubDeltaText()
        scrubChapterTitle = findChapterTitle(at: scrubTargetSec)
        requestScrubThumbnail(for: scrubTargetSec, immediate: true)
    }

    func updateTouchpadScrub(translationX: CGFloat, velocityX: CGFloat) {
        guard !isPlaying else { return }
        if !isTouchpadPanActive {
            beginTouchpadScrub()
        }
        scrubCommitTask?.cancel()

        let dur = max(1.0, durationSec)
        // Siri Remote touchpad virtual travel is ~900pt end-to-end.
        // Smooth velocity-adaptive sensitivity: gentle slide = precise ~45s sweep, brisk slide = scales cleanly up to ~10% of duration.
        let absVel = Double(abs(velocityX))
        let baseSweepSec = min(max(dur * 0.045, 45.0), 300.0)
        let velBoost = 1.0 + min(2.4, absVel / 1800.0)
        let secPerPoint = (baseSweepSec * velBoost) / 900.0
        let deltaSec = Double(translationX) * secPerPoint

        scrubTargetSec = min(dur, max(0.0, scrubPanAnchorSec + deltaSec))
        updateScrubDeltaText()
        scrubChapterTitle = findChapterTitle(at: scrubTargetSec)
        requestScrubThumbnail(for: scrubTargetSec, immediate: false)
    }

    func endTouchpadScrub(velocityX: CGFloat) {
        guard isTouchpadPanActive else { return }
        isTouchpadPanActive = false

        let dur = max(1.0, durationSec)
        // Subtle inertia carry-through on fast flick so scrubbing feels native & fluid
        if abs(velocityX) > 700 {
            let inertiaSec = max(-90.0, min(90.0, Double(velocityX) * 0.018))
            scrubTargetSec = min(dur, max(0.0, scrubTargetSec + inertiaSec))
            updateScrubDeltaText()
            scrubChapterTitle = findChapterTitle(at: scrubTargetSec)
        }
        // Immediately lock in the exact frame where the thumb parked (cancels any older scroll fetches!)
        requestScrubThumbnail(for: scrubTargetSec, immediate: true)

        // Plex / Netflix / Apple TV+ paused-scrub behavior:
        // NEVER auto-seek when thumb lifts — stay parked at the previewed timestamp until user presses OK/Play to jump,
        // or presses Back (Menu) to cancel and snap cleanly back to the original paused position!
        scrubCommitTask?.cancel()
    }

    private func updateScrubDeltaText() {
        let delta = Int((scrubTargetSec - currentTimeSec).rounded())
        if abs(delta) < 2 {
            scrubDeltaText = nil
        } else {
            let sign = delta > 0 ? "+" : "-"
            scrubDeltaText = "\(sign)\(PFFormat.clock(Double(abs(delta))))"
        }
    }

    private func stepPausedScrub(direction: Int) {
        let now = Date()
        let dur = max(1.0, durationSec)

        if now.timeIntervalSince(scrubLastDate) > 0.9 || (scrubLastDir != 0 && scrubLastDir != direction) {
            scrubRepeatCount = 0
        }
        scrubRepeatCount += 1
        scrubLastDate = now
        scrubLastDir = direction

        let stepSec: Double
        switch scrubRepeatCount {
        case 1...2: stepSec = 10.0
        case 3...5: stepSec = 20.0
        case 6...10: stepSec = 30.0
        case 11...16: stepSec = 60.0
        default: stepSec = 120.0
        }

        let enteredFresh = !isPausedScrubbing
        if enteredFresh {
            let basePos: Double
            if let committed = lastCommittedSeekSec, now.timeIntervalSince(lastCommittedSeekDate) < 1.2 {
                basePos = committed
            } else {
                basePos = currentTimeSec
            }
            scrubTargetSec = min(dur, max(0.0, basePos))
            isPausedScrubbing = true
            showScrubStrip = true
            pushSubtitleStyleToMPV()
        }

        scrubTargetSec = min(dur, max(0.0, scrubTargetSec + Double(direction) * stepSec))
        updateScrubDeltaText()
        scrubChapterTitle = findChapterTitle(at: scrubTargetSec)

        requestScrubThumbnail(for: scrubTargetSec, immediate: true)

        // Stay in paused scrub preview until explicit OK/Play (commit) or Back (cancel back to original position)
        scrubCommitTask?.cancel()
    }

    func cancelPausedScrub() {
        isTouchpadPanActive = false
        scrubCommitTask?.cancel()
        trailingThumbTask?.cancel()
        activeLiveThumbTask?.cancel()
        activeLiveThumbTask = nil
        inflightLiveThumbBucket = -1
        scrubThumbLoading = false
        scrubThumbRefining = false
        guard isPausedScrubbing else { return }
        isPausedScrubbing = false
        scrubTargetSec = currentTimeSec
        scrubDeltaText = nil
        scrubChapterTitle = nil
        scrubRepeatCount = 0
        scrubLastDir = 0
    }

    func commitPausedScrub(andResume: Bool) {
        isTouchpadPanActive = false
        trailingThumbTask?.cancel()
        activeLiveThumbTask?.cancel()
        activeLiveThumbTask = nil
        inflightLiveThumbBucket = -1
        scrubThumbLoading = false
        scrubThumbRefining = false
        guard isPausedScrubbing else {
            if andResume {
                if activeEngine == .appleNative {
                    appleController?.play()
                } else {
                    controller?.play()
                }
            }
            return
        }
        scrubCommitTask?.cancel()
        let target = min(durationSec, max(0.0, scrubTargetSec))
        isPausedScrubbing = false
        scrubDeltaText = nil
        scrubRepeatCount = 0
        scrubLastDir = 0
        let restarted = commitSeek(to: target, exact: true)

        if andResume && !restarted {
            if activeEngine == .appleNative {
                appleController?.play()
            } else {
                controller?.play()
            }
        }
    }

    @discardableResult
    func commitSeek(to targetSec: Double, exact: Bool = false) -> Bool {
        let clamped = min(max(0.0, targetSec), max(1.0, durationSec))
        lastCommittedSeekSec = clamped
        lastCommittedSeekDate = Date()
        lastMediaAdvanceDate = Date()
        lastObservedMediaSec = -1.0
        currentTimeSec = clamped

        var didRestart = false
        if activeEngine == .appleNative {
            if !appleHLSIsActive {
                appleRawTimeSec = clamped
                appleController?.seek(to: clamped, exact: exact)
                updateActiveVTTSubtitle()
            } else {
                let rel = clamped - appleHLSStartOffsetSec
                if rel >= 0.0 && rel <= max(0.0, appleHLSSeekableEndSec - 2.0) {
                    // Instant in-session seek inside already-remuxed HLS window!
                    appleRawTimeSec = rel
                    appleController?.seek(to: rel, exact: exact)
                    updateActiveVTTSubtitle()
                } else {
                    // Outside current HLS window -> smoothly restart zero-transcode HLS at exact target
                    pendingSubtitleKey = selectedSubtitleKey
                    startStream(startSeconds: clamped, keepManualAudioOrdinal: true)
                    didRestart = true
                }
            }
        } else if isServerRemuxActive {
            pendingSubtitleKey = selectedSubtitleKey
            startStream(startSeconds: clamped, keepManualAudioOrdinal: true)
            didRestart = true
        } else if exact {
            controller?.seekExact(to: clamped)
        } else {
            controller?.seek(to: clamped)
        }
        reportDualProgress(state: isPlaying ? "playing" : "paused", timeOverrideSec: clamped, force: true)
        return didRestart
    }

    private func cancelSeekTasks() {
        quickSeekCommitTask?.cancel()
        quickSeekBadgeHideTask?.cancel()
        scrubCommitTask?.cancel()
        trailingThumbTask?.cancel()
        activeLiveThumbTask?.cancel()
        activeLiveThumbTask = nil
        inflightLiveThumbBucket = -1
        isQuickSeeking = false
        quickSeekRepeatCount = 0
        quickSeekAccumSec = 0
        quickSeekLastDir = 0
        isPausedScrubbing = false
        isTouchpadPanActive = false
        scrubDeltaText = nil
        scrubThumbLoading = false
        scrubThumbRefining = false
        scrubRepeatCount = 0
        scrubLastDir = 0
    }

    // MARK: - Netflix-Grade Trickplay Sync & Latest-Wins Live Scrub Thumbnails

    private func ensureThumbPrefix(_ prefix: String) {
        if activeThumbPrefix != prefix {
            activeThumbPrefix = prefix
            trickplaySyncTask?.cancel()
            trickplaySyncTask = nil
            activeLiveThumbTask?.cancel()
            activeLiveThumbTask = nil
            trailingThumbTask?.cancel()
            trailingThumbTask = nil
            thumbDataByBucket.removeAll()
            cachedThumbBuckets.removeAll()
            trickplaySeq = 0
            trickplayComplete = false
            displayedThumbBucket = -1
            currentWantedThumbBucket = -1
            inflightLiveThumbBucket = -1
            inflightLiveThumbStartedAt = .distantPast
            lastThumbDispatchDate = .distantPast
            scrubThumbImage = nil
            scrubThumbLoading = false
            scrubThumbRefining = false
        }
    }

    private func prewarmScrubThumbs() {
        guard let version = currentVersion, !version.partId.isEmpty else { return }
        let sid = playbackInfo.serverId
        let rk = playbackInfo.ratingKey
        let partId = version.partId
        guard !sid.isEmpty, !rk.isEmpty else { return }

        let prefix = "\(sid):\(rk):\(partId):"
        ensureThumbPrefix(prefix)
        startTrickplaySync(prefix: prefix, serverId: sid, ratingKey: rk, partId: partId)
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> Int {
        let i = data.startIndex + offset
        return Int(data[i]) | (Int(data[i + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> Int {
        let i = data.startIndex + offset
        return Int(data[i])
            | (Int(data[i + 1]) << 8)
            | (Int(data[i + 2]) << 16)
            | (Int(data[i + 3]) << 24)
    }

    private static func parsePFTPBundle(_ data: Data) -> (complete: Bool, frames: [(Int, Data)])? {
        guard data.count >= 16 else { return nil }
        let s = data.startIndex
        guard data[s] == 0x50, data[s + 1] == 0x46, data[s + 2] == 0x54, data[s + 3] == 0x50 else {
            return nil
        }
        let ver = readUInt16LE(data, at: 4)
        guard ver == 1 else { return nil }
        let complete = readUInt16LE(data, at: 10) != 0
        let count = readUInt32LE(data, at: 12)
        guard count >= 0, count <= 10000 else { return nil }

        var frames: [(Int, Data)] = []
        frames.reserveCapacity(count)
        var pos = 16
        for _ in 0..<count {
            guard pos + 8 <= data.count else { break }
            let bucketSec = readUInt32LE(data, at: pos)
            let jpgLen = readUInt32LE(data, at: pos + 4)
            pos += 8
            guard jpgLen > 400, pos + jpgLen <= data.count else {
                pos += max(0, jpgLen)
                continue
            }
            let slice = data.subdata(in: (s + pos)..<(s + pos + jpgLen))
            frames.append((bucketSec, slice))
            pos += jpgLen
        }
        return (complete, frames)
    }

    private func startTrickplaySync(prefix: String, serverId: String, ratingKey: String, partId: String) {
        trickplaySyncTask?.cancel()
        let encSid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let encRk = ratingKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ratingKey
        let encPart = partId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? partId

        trickplaySyncTask = Task { [weak self] in
            var emptyPolls = 0
            for pollIdx in 0..<600 {
                guard let self, !Task.isCancelled, !self.isStoppedOrExited else { return }
                guard self.activeThumbPrefix == prefix else { return }
                if self.trickplayComplete {
                    self.trickplaySyncTask = nil
                    return
                }

                let since = self.trickplaySeq
                let startSecInt = Int(max(0.0, self.currentTimeSec).rounded())
                guard let url = APIClient.shared.resolveURL(
                    "/api/trickplay/\(encSid)/\(encRk)/\(encPart)?since_seq=\(since)&start_sec=\(startSecInt)"
                ) else {
                    self.trickplaySyncTask = nil
                    return
                }

                do {
                    let (data, response) = try await self.trickplaySession.data(from: url)
                    guard !Task.isCancelled, !self.isStoppedOrExited, self.activeThumbPrefix == prefix else { return }

                    if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                       let parsed = Self.parsePFTPBundle(data) {
                        if let seqStr = http.value(forHTTPHeaderField: "X-Trickplay-Seq"),
                           let nextSeq = Int(seqStr), nextSeq > self.trickplaySeq {
                            self.trickplaySeq = nextSeq
                        }
                        if parsed.complete || http.value(forHTTPHeaderField: "X-Trickplay-Complete") == "1" {
                            self.trickplayComplete = true
                        }

                        if !parsed.frames.isEmpty {
                            emptyPolls = 0
                            for (bucket, rawJpeg) in parsed.frames {
                                self.thumbDataByBucket[bucket] = rawJpeg
                                self.cachedThumbBuckets.insert(bucket)
                            }
                            self.refreshDisplayedThumbFromLocalStoreIfBetter(prefix: prefix)
                        } else if !self.isPausedScrubbing {
                            // Never penalize empty polls while live scrubbing pauses background warming
                            emptyPolls += 1
                            if emptyPolls >= 30 {
                                self.trickplaySyncTask = nil
                                return
                            }
                        }

                        if self.trickplayComplete {
                            self.trickplaySyncTask = nil
                            return
                        }
                    }
                } catch {
                    emptyPolls += 1
                    if emptyPolls >= 12 {
                        self.trickplaySyncTask = nil
                        return
                    }
                }

                // Pull aggressively early (1.0s) for Pass 1 neighborhood + Pass 2 180s skeleton, then relax politely
                let delayNs: UInt64 = pollIdx < 8 ? 1_000_000_000 : (pollIdx < 24 ? 2_000_000_000 : 3_000_000_000)
                try? await Task.sleep(nanoseconds: delayNs)
            }
            self?.trickplaySyncTask = nil
        }
    }

    private func decodedThumb(prefix: String, bucket: Int) -> UIImage? {
        let cacheKey = "\(prefix)\(bucket)" as NSString
        if let hit = thumbCache.object(forKey: cacheKey) {
            return hit
        }
        guard let raw = thumbDataByBucket[bucket], let img = UIImage(data: raw) else {
            return nil
        }
        let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
        thumbCache.setObject(img, forKey: cacheKey, cost: max(1, cost))
        return img
    }

    private func refreshDisplayedThumbFromLocalStoreIfBetter(prefix: String) {
        guard isPausedScrubbing, activeThumbPrefix == prefix else { return }
        let wanted = currentWantedThumbBucket
        guard wanted >= 0 else { return }

        if let exact = decodedThumb(prefix: prefix, bucket: wanted) {
            scrubThumbImage = exact
            displayedThumbBucket = wanted
            scrubThumbLoading = false
            scrubThumbRefining = false
            return
        }
        if let nearest = findNearestCachedThumb(prefix: prefix, targetBucket: wanted, maxDistanceSec: 60)
            ?? findNearestCachedThumb(prefix: prefix, targetBucket: wanted, maxDistanceSec: 240) {
            let curDist = (scrubThumbImage != nil && displayedThumbBucket >= 0) ? abs(displayedThumbBucket - wanted) : Int.max
            if abs(nearest.bucket - wanted) < curDist {
                scrubThumbImage = nearest.image
                displayedThumbBucket = nearest.bucket
                scrubThumbLoading = false
                scrubThumbRefining = true
            }
        }
    }

    private func requestScrubThumbnail(for targetSec: Double, immediate: Bool = false) {
        guard let version = currentVersion, !version.partId.isEmpty else { return }
        let sid = playbackInfo.serverId
        let rk = playbackInfo.ratingKey
        let partId = version.partId
        guard !sid.isEmpty, !rk.isEmpty else { return }

        let prefix = "\(sid):\(rk):\(partId):"
        ensureThumbPrefix(prefix)

        // Ensure background Trickplay sync is alive if it stopped earlier before completion
        if !trickplayComplete && trickplaySyncTask == nil {
            startTrickplaySync(prefix: prefix, serverId: sid, ratingKey: rk, partId: partId)
        }

        let bucket = Int(((max(0.0, targetSec) + 5.0) / 10.0).rounded(.down)) * 10
        currentWantedThumbBucket = bucket

        // 1. Exact local RAM/Trickplay hit -> 0.00ms synchronous 60fps Netflix scrub!
        if let exact = decodedThumb(prefix: prefix, bucket: bucket) {
            trailingThumbTask?.cancel()
            activeLiveThumbTask?.cancel()
            activeLiveThumbTask = nil
            inflightLiveThumbBucket = -1
            scrubThumbImage = exact
            displayedThumbBucket = bucket
            scrubThumbLoading = false
            scrubThumbRefining = false
            return
        }

        // 2. Two-tier instant local fallback (<= 60s preferred, <= 240s coarse Pass-2 skeleton) -> NEVER blank card!
        if let nearest = findNearestCachedThumb(prefix: prefix, targetBucket: bucket, maxDistanceSec: 60)
            ?? findNearestCachedThumb(prefix: prefix, targetBucket: bucket, maxDistanceSec: 240) {
            scrubThumbImage = nearest.image
            displayedThumbBucket = nearest.bucket
            scrubThumbLoading = false
            scrubThumbRefining = true
        } else {
            scrubThumbImage = nil
            displayedThumbBucket = -1
            scrubThumbLoading = true
            scrubThumbRefining = false
        }

        // 3. Anti-thrash live priority fetch (prevents cancelling slow VIPLEX 1 / PLEXVN2 WAN fetches every 140ms!)
        trailingThumbTask?.cancel()
        let now = Date()
        if inflightLiveThumbBucket == bucket && activeLiveThumbTask != nil {
            return
        }

        if !immediate, inflightLiveThumbBucket >= 0, activeLiveThumbTask != nil {
            let age = now.timeIntervalSince(inflightLiveThumbStartedAt)
            let dist = abs(inflightLiveThumbBucket - bucket)
            let shouldLetInflightFinish = (scrubThumbImage == nil && age < 2.5) || (dist <= 120 && age < 1.8)
            if shouldLetInflightFinish {
                // Keep the in-flight WAN request alive so a real frame lands immediately, while scheduling trailing refinement
                trailingThumbTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    guard let self, !Task.isCancelled else { return }
                    if self.activeThumbPrefix == prefix &&
                        self.currentWantedThumbBucket == bucket &&
                        self.thumbDataByBucket[bucket] == nil &&
                        self.inflightLiveThumbBucket != bucket &&
                        (self.activeLiveThumbTask == nil || Date().timeIntervalSince(self.inflightLiveThumbStartedAt) >= 1.8) {
                        self.lastThumbDispatchDate = Date()
                        self.fetchLiveScrubThumb(prefix: prefix, serverId: sid, ratingKey: rk, partId: partId, bucket: bucket)
                    }
                }
                return
            }
        }

        if immediate || now.timeIntervalSince(lastThumbDispatchDate) >= 0.20 {
            lastThumbDispatchDate = now
            fetchLiveScrubThumb(prefix: prefix, serverId: sid, ratingKey: rk, partId: partId, bucket: bucket)
        } else {
            trailingThumbTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 110_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.activeThumbPrefix == prefix &&
                    self.currentWantedThumbBucket == bucket &&
                    self.thumbDataByBucket[bucket] == nil {
                    self.lastThumbDispatchDate = Date()
                    self.fetchLiveScrubThumb(prefix: prefix, serverId: sid, ratingKey: rk, partId: partId, bucket: bucket)
                }
            }
        }
    }

    private func findNearestCachedThumb(prefix: String, targetBucket: Int, maxDistanceSec: Int = 60) -> (bucket: Int, image: UIImage)? {
        var bestBucket = -1
        var bestDist = maxDistanceSec + 1
        for b in cachedThumbBuckets {
            let d = abs(b - targetBucket)
            if d < bestDist {
                bestDist = d
                bestBucket = b
            }
        }
        guard bestBucket >= 0, let img = decodedThumb(prefix: prefix, bucket: bestBucket) else {
            return nil
        }
        return (bestBucket, img)
    }

    private func fetchLiveScrubThumb(prefix: String, serverId: String, ratingKey: String, partId: String, bucket: Int) {
        if decodedThumb(prefix: prefix, bucket: bucket) != nil { return }

        // Cancel any previous stale live scrub fetch so backend immediately drops scrolled-past timestamps!
        activeLiveThumbTask?.cancel()
        inflightLiveThumbBucket = bucket
        inflightLiveThumbStartedAt = Date()

        let encSid = serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serverId
        let encRk = ratingKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ratingKey
        let encPart = partId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? partId
        guard let url = APIClient.shared.resolveURL("/api/thumb/\(encSid)/\(encRk)/\(encPart)?t=\(bucket)") else {
            inflightLiveThumbBucket = -1
            return
        }

        activeLiveThumbTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.inflightLiveThumbBucket == bucket {
                    self.inflightLiveThumbBucket = -1
                    self.activeLiveThumbTask = nil
                }
            }
            do {
                let (data, response) = try await self.thumbSession.data(from: url)
                guard !Task.isCancelled, self.activeThumbPrefix == prefix else { return }
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      data.count > 400,
                      let img = UIImage(data: data) else {
                    if self.currentWantedThumbBucket == bucket {
                        self.scrubThumbLoading = false
                        self.scrubThumbRefining = false
                    }
                    return
                }

                let cacheKey = "\(prefix)\(bucket)" as NSString
                let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
                self.thumbDataByBucket[bucket] = data
                self.thumbCache.setObject(img, forKey: cacheKey, cost: max(1, cost))
                self.cachedThumbBuckets.insert(bucket)

                let wanted = self.currentWantedThumbBucket
                if wanted == bucket {
                    self.scrubThumbImage = img
                    self.displayedThumbBucket = bucket
                    self.scrubThumbLoading = false
                    self.scrubThumbRefining = false
                } else if wanted >= 0 && abs(bucket - wanted) <= 240 {
                    let curDist = (self.scrubThumbImage != nil && self.displayedThumbBucket >= 0)
                        ? abs(self.displayedThumbBucket - wanted)
                        : Int.max
                    if abs(bucket - wanted) < curDist {
                        self.scrubThumbImage = img
                        self.displayedThumbBucket = bucket
                        self.scrubThumbLoading = false
                        self.scrubThumbRefining = true
                    }
                }

                // If user scrolled to a different uncached bucket while we were finishing this WAN frame, fetch it right away!
                if self.isPausedScrubbing,
                   wanted >= 0,
                   wanted != bucket,
                   self.thumbDataByBucket[wanted] == nil {
                    self.inflightLiveThumbBucket = -1
                    self.activeLiveThumbTask = nil
                    self.lastThumbDispatchDate = Date()
                    self.fetchLiveScrubThumb(prefix: prefix, serverId: serverId, ratingKey: ratingKey, partId: partId, bucket: wanted)
                }
            } catch {
                // Cancellation or transient error -> stop spinner if still waiting on this bucket
                if !Task.isCancelled, self.currentWantedThumbBucket == bucket {
                    self.scrubThumbLoading = false
                    self.scrubThumbRefining = false
                }
            }
        }
    }

    // MARK: - External Subtitles Sideloading & Smart Track Resolution

    private func sideloadExternalSubtitles() {
        guard let controller, let version = currentVersion else { return }
        let remuxActive = isServerRemuxActive
        var added: [SubtitleStreamInfo] = []

        for s in version.subtitleStreams {
            guard !s.imageBased, !s.vttUrl.isEmpty else { continue }
            guard s.external || remuxActive else { continue }

            let relURL: String
            if remuxActive {
                let startSecInt = Int(remuxStartOffsetSec)
                let vttOffsetMs = Int(((-remuxStartOffsetSec) + subOffsetSec) * 1000.0)
                relURL = "\(s.vttUrl)?start=\(startSecInt)&offset_ms=\(vttOffsetMs)"
            } else {
                relURL = s.vttUrl
            }

            guard let resolved = APIClient.shared.resolveURL(relURL) else { continue }
            let lang = !s.languageCode.isEmpty ? s.languageCode : (s.languageTag ?? "und")
            controller.addExternalSubtitle(url: resolved, title: s.cleanLabel, lang: lang, select: false)
            added.append(s)
        }
        sideloadedSubs = added
    }

    private func rebuildResolvedTrackLists() {
        // 1. Audio Tracks (Current version + unique tracks from alternate media_versions such as .ThuyetMinh.VI!)
        let plexAudios = audioStreams
        let mpvAudios = mpvTracks.filter { $0.type == "audio" }
        var options: [ResolvedAudioOption] = []

        if activeEngine == .appleNative || (isServerRemuxActive && plexAudios.count > 1) {
            options = plexAudios.enumerated().map { idx, stream in
                let codec = stream.codec.uppercased()
                let ch = stream.channelLabel
                let badge = [codec, ch].filter { !$0.isEmpty }.joined(separator: " · ")
                return ResolvedAudioOption(
                    id: "native_a:\(activeVersionIndex):\(idx)",
                    versionIndex: activeVersionIndex,
                    ordinal: idx,
                    mpvTrackId: nil,
                    plexStream: stream,
                    label: stream.cleanLabel,
                    detailBadge: badge,
                    langCode: !stream.languageCode.isEmpty ? stream.languageCode : stream.language,
                    codec: stream.codec,
                    isVietnameseDub: stream.isVietnameseDub,
                    requiresVersionSwitch: false,
                    isSelected: idx == selectedAudioOrdinal
                )
            }
        } else if !mpvAudios.isEmpty {
            for (idx, tr) in mpvAudios.enumerated() {
                let plexA = idx < plexAudios.count ? plexAudios[idx] : nil
                let label: String
                if let plexA {
                    label = plexA.cleanLabel
                } else if !tr.title.isEmpty {
                    label = tr.title
                } else if !tr.lang.isEmpty {
                    label = "\(tr.lang.uppercased()) (\(tr.codec.uppercased()))"
                } else {
                    label = "Âm thanh #\(idx + 1)"
                }
                let codecStr = !(plexA?.codec.isEmpty ?? true) ? (plexA?.codec ?? "") : tr.codec
                let chStr = plexA?.channelLabel ?? ""
                let badge = [codecStr.uppercased(), chStr].filter { !$0.isEmpty }.joined(separator: " · ")
                let lang = !(plexA?.languageCode.isEmpty ?? true)
                    ? (plexA?.languageCode ?? "")
                    : (!(plexA?.language.isEmpty ?? true) ? (plexA?.language ?? "") : tr.lang)
                let isViDub = plexA?.isVietnameseDub
                    ?? (Self.isVietnamese(langCode: lang, lang: lang, title: tr.title, displayTitle: label)
                        || Self.isDubHint(Self.normalizeAscii(label)))

                if tr.isSelected {
                    selectedAudioOrdinal = idx
                }
                options.append(
                    ResolvedAudioOption(
                        id: "mpv_a:\(activeVersionIndex):\(tr.id)",
                        versionIndex: activeVersionIndex,
                        ordinal: idx,
                        mpvTrackId: tr.id,
                        plexStream: plexA,
                        label: label,
                        detailBadge: badge,
                        langCode: lang,
                        codec: codecStr,
                        isVietnameseDub: isViDub,
                        requiresVersionSwitch: false,
                        isSelected: tr.isSelected
                    )
                )
            }
        } else {
            options = plexAudios.enumerated().map { idx, stream in
                let badge = [stream.codec.uppercased(), stream.channelLabel].filter { !$0.isEmpty }.joined(separator: " · ")
                return ResolvedAudioOption(
                    id: "meta_a:\(activeVersionIndex):\(idx)",
                    versionIndex: activeVersionIndex,
                    ordinal: idx,
                    mpvTrackId: idx + 1,
                    plexStream: stream,
                    label: stream.cleanLabel,
                    detailBadge: badge,
                    langCode: !stream.languageCode.isEmpty ? stream.languageCode : stream.language,
                    codec: stream.codec,
                    isVietnameseDub: stream.isVietnameseDub,
                    requiresVersionSwitch: false,
                    isSelected: idx == selectedAudioOrdinal
                )
            }
        }

        // Surface unique audio tracks from OTHER media_versions (e.g. merged .ThuyetMinh.VI.mkv on NAS!)
        if playbackInfo.mediaVersions.count > 1 {
            var existingSigs = Set<String>()
            for opt in options {
                let l = Self.canonicalLang2(opt.langCode)
                existingSigs.insert("\(l)|\(opt.isVietnameseDub)")
            }

            var crossVersionOptions: [ResolvedAudioOption] = []
            for (vIdx, otherVer) in playbackInfo.mediaVersions.enumerated() where vIdx != activeVersionIndex {
                if otherVer.audioStreams.isEmpty && otherVer.isDubbedVersion {
                    let sig = "vi|true"
                    if existingSigs.insert(sig).inserted {
                        let badge = ["Đổi bản", otherVer.resolution].filter { !$0.isEmpty }.joined(separator: " · ")
                        crossVersionOptions.append(
                            ResolvedAudioOption(
                                id: "altver:\(vIdx):0",
                                versionIndex: vIdx,
                                ordinal: 0,
                                mpvTrackId: nil,
                                plexStream: nil,
                                label: "Tiếng Việt (Thuyết minh)",
                                detailBadge: badge,
                                langCode: "vie",
                                codec: otherVer.audioCodec,
                                isVietnameseDub: true,
                                requiresVersionSwitch: true,
                                isSelected: false
                            )
                        )
                    }
                    continue
                }

                for (aIdx, stream) in otherVer.audioStreams.enumerated() {
                    let langRaw = !stream.languageCode.isEmpty ? stream.languageCode : stream.language
                    let l2 = Self.canonicalLang2(langRaw)
                    let isDub = stream.isVietnameseDub || (otherVer.isDubbedVersion && stream.isVietnamese)
                    let sig = "\(l2)|\(isDub)"
                    guard existingSigs.insert(sig).inserted else { continue }

                    let badge = [
                        "Đổi bản",
                        otherVer.resolution,
                        stream.codec.uppercased(),
                        stream.channelLabel
                    ].filter { !$0.isEmpty }.joined(separator: " · ")

                    crossVersionOptions.append(
                        ResolvedAudioOption(
                            id: "altver:\(vIdx):\(aIdx)",
                            versionIndex: vIdx,
                            ordinal: aIdx,
                            mpvTrackId: nil,
                            plexStream: stream,
                            label: stream.cleanLabel,
                            detailBadge: badge,
                            langCode: langRaw,
                            codec: stream.codec,
                            isVietnameseDub: isDub,
                            requiresVersionSwitch: true,
                            isSelected: false
                        )
                    )
                }
            }

            // Put Vietnamese dub cross-version tracks right after current tracks (clearly badged)
            let viFirst = crossVersionOptions.filter { $0.isVietnameseDub }
            let others = crossVersionOptions.filter { !$0.isVietnameseDub }
            options.append(contentsOf: viFirst)
            options.append(contentsOf: others)
        }

        resolvedAudioTracks = options

        // 2. Subtitle Tracks
        if activeEngine == .appleNative {
            var subOptions: [ResolvedSubtitleOption] = []
            for (idx, s) in subtitleStreams.enumerated() {
                let stableKey = s.external ? "ext:\(s.id)" : "emb:\(s.id)"
                let langCode = !s.languageCode.isEmpty ? s.languageCode : (s.languageTag ?? "")
                let isVi = Self.isVietnamese(langCode: langCode, lang: s.language, title: s.title, displayTitle: s.displayTitle)
                let isEn = Self.isEnglish(langCode: langCode, lang: s.language, title: s.title, displayTitle: s.displayTitle)
                let isForced = s.forced || Self.hasForcedKeyword(s.title, s.displayTitle)

                var badgeParts: [String] = []
                let codecUp = s.codec.uppercased()
                if !codecUp.isEmpty { badgeParts.append(codecUp) }
                if s.external { badgeParts.append("Rời") }
                if isForced { badgeParts.append("Forced") }

                subOptions.append(
                    ResolvedSubtitleOption(
                        id: stableKey,
                        mpvTrackId: idx + 1,
                        plexStream: s,
                        label: s.cleanLabel,
                        badge: badgeParts.joined(separator: " · "),
                        langCode: langCode,
                        isExternal: s.external,
                        isForced: isForced,
                        isVietnamese: isVi,
                        isEnglish: isEn,
                        isSelected: stableKey == selectedSubtitleKey
                    )
                )
            }
            resolvedSubtitleTracks = subOptions
            return
        }

        let mpvSubs = mpvTracks.filter { $0.type == "sub" }
        let embeddedPlexSubs = subtitleStreams.filter { !$0.external }
        var extCursor = 0
        var embCursor = 0
        var subOptions: [ResolvedSubtitleOption] = []
        var activeSubKey = "off"

        for (idx, tr) in mpvSubs.enumerated() {
            let matchedPlex: SubtitleStreamInfo?
            let stableKey: String

            if tr.isExternal {
                let byTitle = sideloadedSubs.first(where: { $0.cleanLabel == tr.title })
                let byOrder = extCursor < sideloadedSubs.count ? sideloadedSubs[extCursor] : nil
                extCursor += 1
                matchedPlex = byTitle ?? byOrder
                stableKey = matchedPlex.map { "ext:\($0.id)" } ?? "mpv:\(tr.id)"
            } else {
                let curOrd = embCursor
                embCursor += 1
                let byEmbOrd = embeddedPlexSubs.first(where: { $0.embeddedSubOrdinal == curOrd })
                let byIndex = curOrd < embeddedPlexSubs.count ? embeddedPlexSubs[curOrd] : nil
                matchedPlex = byEmbOrd ?? byIndex
                stableKey = matchedPlex.map { "emb:\($0.id)" } ?? "mpv:\(tr.id)"
            }

            let langCode = !(matchedPlex?.languageCode.isEmpty ?? true)
                ? (matchedPlex?.languageCode ?? "")
                : (!(matchedPlex?.languageTag?.isEmpty ?? true) ? (matchedPlex?.languageTag ?? "") : tr.lang)
            let langName = matchedPlex?.language ?? ""
            let title = !(matchedPlex?.title.isEmpty ?? true) ? (matchedPlex?.title ?? "") : tr.title
            let displayTitle = matchedPlex?.displayTitle ?? ""

            let isVi = Self.isVietnamese(langCode: langCode, lang: langName, title: title, displayTitle: displayTitle)
            let isEn = Self.isEnglish(langCode: langCode, lang: langName, title: title, displayTitle: displayTitle)
            let isForced = tr.isForced || (matchedPlex?.forced == true) || Self.hasForcedKeyword(title, displayTitle)

            let label: String
            if let matchedPlex {
                label = matchedPlex.cleanLabel
            } else if !tr.title.isEmpty {
                label = tr.title
            } else if !tr.lang.isEmpty {
                label = "Phụ đề (\(tr.lang.uppercased()))"
            } else {
                label = "Phụ đề #\(idx + 1)"
            }

            var badgeParts: [String] = []
            let codecUp = (!(matchedPlex?.codec.isEmpty ?? true) ? (matchedPlex?.codec ?? "") : tr.codec).uppercased()
            if !codecUp.isEmpty { badgeParts.append(codecUp) }
            if tr.isExternal { badgeParts.append("Rời") }
            if isForced { badgeParts.append("Forced") }

            if tr.isSelected {
                activeSubKey = stableKey
            }

            subOptions.append(
                ResolvedSubtitleOption(
                    id: stableKey,
                    mpvTrackId: tr.id,
                    plexStream: matchedPlex,
                    label: label,
                    badge: badgeParts.joined(separator: " · "),
                    langCode: langCode,
                    isExternal: tr.isExternal,
                    isForced: isForced,
                    isVietnamese: isVi,
                    isEnglish: isEn,
                    isSelected: tr.isSelected
                )
            )
        }

        resolvedSubtitleTracks = subOptions
        selectedSubtitleKey = activeSubKey
    }

    private func resolvePreferredAudioOrdinal() -> Int {
        guard !audioStreams.isEmpty else { return 0 }
        if let savedOrd = bestAudioOrdinalForRemux() {
            return savedOrd
        }
        let prefRaw = Self.preferredAudioLangString(for: playbackInfo)
        let prefTokens = prefRaw
            .split(separator: ",")
            .map { Self.canonicalLang2(String($0)) }
            .filter { !$0.isEmpty }

        for token in prefTokens {
            let matches = audioStreams.enumerated().filter { _, stream in
                let rawLang = !stream.languageCode.isEmpty ? stream.languageCode : stream.language
                let l2 = Self.canonicalLang2(rawLang)
                if token == "vi" {
                    return l2 == "vi" || stream.isVietnameseDub
                }
                return l2 == token
            }
            if let picked = (token == "vi"
                ? matches.first(where: { $0.element.isVietnameseDub })
                : matches.first(where: { !$0.element.isVietnameseDub })) ?? matches.first {
                return picked.offset
            }
        }
        if let selIdx = audioStreams.firstIndex(where: { $0.selected }) {
            return selIdx
        }
        if let defIdx = audioStreams.firstIndex(where: { $0.isDefault }) {
            return defIdx
        }
        return 0
    }

    private func updateActiveVTTSubtitle() {
        guard activeEngine == .appleNative else { return }
        guard selectedSubtitleKey != "off" else {
            if activeSubtitleText != nil { activeSubtitleText = nil }
            if activeBitmapSubtitle != nil { activeBitmapSubtitle = nil }
            return
        }

        // 1. Bitmap PGS / VobSub subtitles (always in exact absolute source-movie time)
        if !bitmapCues.isEmpty {
            if activeSubtitleText != nil { activeSubtitleText = nil }
            let lookupTime = currentTimeSec - subOffsetSec
            if let cue = BitmapSubtitleTimeline.activeCue(in: bitmapCues, at: lookupTime) {
                if activeBitmapSubtitle?.cueIndex != cue.index {
                    let img: UIImage?
                    if let cached = bitmapDecodedCache, cached.index == cue.index {
                        img = cached.image
                    } else if let decoded = UIImage(data: cue.pngData) {
                        bitmapDecodedCache = (cue.index, decoded)
                        img = decoded
                    } else {
                        img = nil
                    }
                    if let img {
                        activeBitmapSubtitle = ActiveBitmapSubtitle(
                            cueIndex: cue.index,
                            xPct: cue.xPct,
                            yPct: cue.yPct,
                            wPct: cue.wPct,
                            hPct: cue.hPct,
                            image: img
                        )
                    }
                }
            } else if activeBitmapSubtitle != nil {
                activeBitmapSubtitle = nil
            }
            maybeExtendPartialSubtitleWindow()
            return
        }

        if activeBitmapSubtitle != nil { activeBitmapSubtitle = nil }

        // 2. Text WebVTT subtitles (SRT / ASS / VTT — absolute source-movie time on v2 backend, session-relative fallback on legacy)
        guard !vttCues.isEmpty else {
            if activeSubtitleText != nil { activeSubtitleText = nil }
            maybeExtendPartialSubtitleWindow()
            return
        }
        let refTime = vttIsSessionRelative ? appleRawTimeSec : currentTimeSec
        let lookupTime = refTime - subOffsetSec
        let nextText = WebVTTParser.activeText(in: vttCues, at: lookupTime)
        if activeSubtitleText != nextText {
            activeSubtitleText = nextText
        }
        maybeExtendPartialSubtitleWindow()
    }

    private func maybeExtendPartialSubtitleWindow() {
        guard activeEngine == .appleNative,
              let opt = activeSubtitleOptionForPartialRefresh,
              opt.id == selectedSubtitleKey,
              vttPollTask == nil else { return }
        let cur = currentTimeSec
        let needVTTExtend = vttPartialWindowEndSec > 10.0 && (
            cur >= (vttPartialWindowEndSec - 28.0)
            || (vttPartialWindowStartSec > 5.0 && cur < (vttPartialWindowStartSec - 2.0))
        )
        let needBitmapExtend = bitmapPartialWindowEndSec > 10.0 && (
            cur >= (bitmapPartialWindowEndSec - 28.0)
            || (bitmapPartialWindowStartSec > 5.0 && cur < (bitmapPartialWindowStartSec - 2.0))
        )
        if needVTTExtend || needBitmapExtend {
            if abs(cur - lastPartialRefreshTargetSec) > 15.0 {
                lastPartialRefreshTargetSec = cur
                loadAppleNativeSubtitle(for: opt, preserveExistingCues: true)
            }
        }
    }

    private func smartDefaultSubtitle(in candidates: [ResolvedSubtitleOption]) -> ResolvedSubtitleOption? {
        func pickBest(_ subset: [ResolvedSubtitleOption]) -> ResolvedSubtitleOption? {
            guard !subset.isEmpty else { return nil }
            return subset.first(where: { $0.isExternal })
                ?? subset.first(where: { $0.plexStream?.selected == true })
                ?? subset.first
        }
        return pickBest(candidates.filter { $0.isVietnamese && !$0.isForced })
            ?? pickBest(candidates.filter { $0.isVietnamese && $0.isForced })
            ?? pickBest(candidates.filter { $0.isEnglish && !$0.isForced })
            ?? pickBest(candidates.filter { $0.isEnglish && $0.isForced })
    }

    private func bestSavedSubtitleOption(in candidates: [ResolvedSubtitleOption], prefs: EffectiveTrackPrefs) -> ResolvedSubtitleOption? {
        var bestSaved: ResolvedSubtitleOption?
        var bestScore = 0
        for cand in candidates {
            let title = cand.plexStream?.displayTitle.isEmpty == false ? (cand.plexStream?.displayTitle ?? "") : cand.label
            let sc = Self.scoreSavedSubtitleMatch(title: title, langCode: cand.langCode, isForced: cand.isForced, prefs: prefs)
            if sc > bestScore {
                bestScore = sc
                bestSaved = cand
            }
        }
        return bestScore >= 40 ? bestSaved : nil
    }

    private func maybeAutoSelectAppleNativeSubtitle() {
        guard activeEngine == .appleNative, !didUserPickSubManually, !didAutoSelectSubForCurrentFile else { return }
        didAutoSelectSubForCurrentFile = true

        guard !resolvedSubtitleTracks.isEmpty else {
            selectedSubtitleKey = "off"
            clearAppleSubtitleState()
            return
        }

        // 1. Restore preserved selection across seeks / audio switches / engine switches (both text AND PGS/VobSub!)
        if let wanted = pendingSubtitleKey {
            pendingSubtitleKey = nil
            if wanted == "off" {
                selectedSubtitleKey = "off"
                clearAppleSubtitleState()
                rebuildResolvedTrackLists()
                return
            }
            let wantedStreamId = wanted.contains(":") ? String(wanted.split(separator: ":").last ?? "") : ""
            if let matched = resolvedSubtitleTracks.first(where: { $0.id == wanted })
                ?? resolvedSubtitleTracks.first(where: { !wantedStreamId.isEmpty && $0.plexStream?.id == wantedStreamId }) {
                selectedSubtitleKey = matched.id
                rebuildResolvedTrackLists()
                loadAppleNativeSubtitle(for: matched)
                return
            }
        }

        // 2. Honor saved per-movie / per-series subtitle preference (native SRT/ASS + native PGS/VobSub!)
        let prefs = trackPrefsMemory
        if prefs.subSet {
            if prefs.subDisabled {
                selectedSubtitleKey = "off"
                clearAppleSubtitleState()
                rebuildResolvedTrackLists()
                return
            }
            if let bestSaved = bestSavedSubtitleOption(in: resolvedSubtitleTracks, prefs: prefs) {
                selectedSubtitleKey = bestSaved.id
                rebuildResolvedTrackLists()
                loadAppleNativeSubtitle(for: bestSaved)
                return
            }
        }

        // 3. Smart priority across all tracks (text + PGS/VobSub): non-forced Vi > forced Vi > non-forced En > forced En
        let best = smartDefaultSubtitle(in: resolvedSubtitleTracks)

        if let best {
            selectedSubtitleKey = best.id
            rebuildResolvedTrackLists()
            loadAppleNativeSubtitle(for: best)
        } else {
            selectedSubtitleKey = "off"
            clearAppleSubtitleState()
            rebuildResolvedTrackLists()
        }
    }

    private func loadAppleNativeSubtitle(for option: ResolvedSubtitleOption, preserveExistingCues: Bool = false) {
        vttPollTask?.cancel()
        vttPollTask = nil
        if !preserveExistingCues {
            vttCues = []
            vttPartialWindowStartSec = 0.0
            vttPartialWindowEndSec = 0.0
            bitmapCues = []
            bitmapCueIndexMap = [:]
            bitmapDecodedCache = nil
            bitmapPartialWindowStartSec = 0.0
            bitmapPartialWindowEndSec = 0.0
            activeSubtitleText = nil
            activeBitmapSubtitle = nil
            lastPartialRefreshTargetSec = -999.0
        }
        activeSubtitleOptionForPartialRefresh = option

        guard let stream = option.plexStream else { return }

        if stream.imageBased {
            loadAppleNativeBitmapSubtitle(for: option, stream: stream, preserveExistingCues: preserveExistingCues)
            return
        }

        let targetPath: String
        let isHLSSidecar: Bool
        let isSessionRel: Bool
        if appleHLSIsActive, let hlsSub = appleHLSEmbeddedSubs[stream.id], !hlsSub.isEmpty {
            targetPath = hlsSub
            isHLSSidecar = true
            isSessionRel = !appleHLSSubTimeBaseAbsolute
        } else if !stream.vttUrl.isEmpty {
            if !stream.external && currentTimeSec > 5.0 {
                targetPath = "\(stream.vttUrl)?start=\(Int(currentTimeSec))"
            } else {
                targetPath = stream.vttUrl
            }
            isHLSSidecar = false
            isSessionRel = false
        } else {
            return
        }

        let requestedWindowStartSec = max(0.0, currentTimeSec - 5.0)
        vttIsSessionRelative = isSessionRel
        let expectedSubKey = option.id
        let expectedGen = streamGeneration

        vttPollTask = Task { [weak self] in
            var lastByteCount = -1
            for pollIdx in 0..<600 {
                guard let self,
                      !Task.isCancelled,
                      !self.isStoppedOrExited,
                      self.activeEngine == .appleNative,
                      self.streamGeneration == expectedGen,
                      self.selectedSubtitleKey == expectedSubKey else {
                    return
                }

                do {
                    let (vttText, isComplete, isPartial, windowEndSec) = try await APIClient.shared.fetchSubtitleVTT(pathOrURL: targetPath)
                    guard !Task.isCancelled,
                          !self.isStoppedOrExited,
                          self.activeEngine == .appleNative,
                          self.streamGeneration == expectedGen,
                          self.selectedSubtitleKey == expectedSubKey else {
                        return
                    }

                    let byteCount = vttText.utf8.count
                    if byteCount != lastByteCount {
                        lastByteCount = byteCount
                        let parsed = WebVTTParser.parse(vttText)
                        if preserveExistingCues && !self.vttCues.isEmpty && !parsed.isEmpty {
                            // Merge newly fetched window cues cleanly without losing earlier cues
                            var seen = Set(self.vttCues.map { "\(Int(($0.startSec * 1000).rounded())):\($0.text)" })
                            var merged = self.vttCues
                            for c in parsed {
                                let k = "\(Int((c.startSec * 1000).rounded())):\(c.text)"
                                if seen.insert(k).inserted {
                                    merged.append(c)
                                }
                            }
                            merged.sort { a, b in
                                if a.startSec != b.startSec { return a.startSec < b.startSec }
                                return a.endSec < b.endSec
                            }
                            self.vttCues = merged
                        } else {
                            self.vttCues = parsed
                        }
                        if isPartial {
                            self.vttPartialWindowStartSec = preserveExistingCues && self.vttPartialWindowStartSec > 0
                                ? min(self.vttPartialWindowStartSec, requestedWindowStartSec)
                                : requestedWindowStartSec
                            self.vttPartialWindowEndSec = max(self.vttPartialWindowEndSec, windowEndSec)
                        } else {
                            self.vttPartialWindowStartSec = 0.0
                            self.vttPartialWindowEndSec = 0.0
                        }
                        self.updateActiveVTTSubtitle()
                    }
                    if isComplete || !isHLSSidecar {
                        self.vttPollTask = nil
                        return
                    }
                } catch {
                    if !isHLSSidecar {
                        self.vttPollTask = nil
                        return
                    }
                }

                // Refresh quickly during first ~10s so opening lines appear immediately, then relax to 5s
                let sleepNs: UInt64 = pollIdx < 4 ? 2_000_000_000 : 5_000_000_000
                try? await Task.sleep(nanoseconds: sleepNs)
            }
            self?.vttPollTask = nil
        }
    }

    private func loadAppleNativeBitmapSubtitle(
        for option: ResolvedSubtitleOption,
        stream: SubtitleStreamInfo,
        preserveExistingCues: Bool
    ) {
        let isHLSSidecar: Bool
        let targetPath: String
        if appleHLSIsActive, let hlsBitmapUrl = appleHLSEmbeddedBitmapSubs[stream.id], !hlsBitmapUrl.isEmpty {
            targetPath = hlsBitmapUrl
            isHLSSidecar = true
        } else {
            let encSid = playbackInfo.serverId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playbackInfo.serverId
            let encRk = playbackInfo.ratingKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? playbackInfo.ratingKey
            let encStream = stream.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? stream.id
            let startInt = max(0, Int(currentTimeSec))
            targetPath = "/api/subtitle-bitmap/\(encSid)/\(encRk)/\(encStream).json?start=\(startInt)"
            isHLSSidecar = false
        }

        let requestedBitmapWindowStartSec = max(0.0, currentTimeSec - 5.0)
        let expectedSubKey = option.id
        let expectedGen = streamGeneration

        vttPollTask = Task { [weak self] in
            var nextIndex = isHLSSidecar ? (preserveExistingCues ? (self?.bitmapCues.count ?? 0) : 0) : 0
            for pollIdx in 0..<720 {
                guard let self,
                      !Task.isCancelled,
                      !self.isStoppedOrExited,
                      self.activeEngine == .appleNative,
                      self.streamGeneration == expectedGen,
                      self.selectedSubtitleKey == expectedSubKey else {
                    return
                }

                do {
                    let res = try await APIClient.shared.fetchSubtitleBitmap(
                        pathOrURL: targetPath,
                        since: isHLSSidecar ? nextIndex : 0
                    )
                    guard !Task.isCancelled,
                          !self.isStoppedOrExited,
                          self.activeEngine == .appleNative,
                          self.streamGeneration == expectedGen,
                          self.selectedSubtitleKey == expectedSubKey else {
                        return
                    }

                    var didMutate = false

                    // Apply exact clear-time patches for previously delivered open PGS cues
                    for patch in res.patches {
                        if let pos = self.bitmapCueIndexMap[patch.i], pos < self.bitmapCues.count {
                            if abs(self.bitmapCues[pos].endSec - patch.e) > 0.005 {
                                self.bitmapCues[pos].endSec = patch.e
                                didMutate = true
                            }
                        }
                    }

                    // Append newly decoded bitmap cues (keeping lightweight compressed PNG Data in RAM)
                    if !res.cues.isEmpty {
                        var existingStartKeys = isHLSSidecar
                            ? Set<Int>()
                            : Set(self.bitmapCues.map { Int(($0.startSec * 1000.0).rounded()) })
                        for dto in res.cues {
                            guard let rawPng = Data(base64Encoded: dto.b64), !rawPng.isEmpty else { continue }
                            if isHLSSidecar {
                                if let pos = self.bitmapCueIndexMap[dto.i], pos < self.bitmapCues.count {
                                    self.bitmapCues[pos].endSec = dto.e
                                } else {
                                    let pos = self.bitmapCues.count
                                    self.bitmapCues.append(
                                        BitmapSubCue(
                                            index: dto.i,
                                            startSec: dto.s,
                                            endSec: dto.e,
                                            xPct: dto.x,
                                            yPct: dto.y,
                                            wPct: dto.w,
                                            hPct: dto.h,
                                            pngData: rawPng
                                        )
                                    )
                                    self.bitmapCueIndexMap[dto.i] = pos
                                }
                                didMutate = true
                            } else {
                                let msKey = Int((dto.s * 1000.0).rounded())
                                if existingStartKeys.insert(msKey).inserted {
                                    let syntheticIdx = self.bitmapCues.count
                                    self.bitmapCues.append(
                                        BitmapSubCue(
                                            index: syntheticIdx,
                                            startSec: dto.s,
                                            endSec: dto.e,
                                            xPct: dto.x,
                                            yPct: dto.y,
                                            wPct: dto.w,
                                            hPct: dto.h,
                                            pngData: rawPng
                                        )
                                    )
                                    didMutate = true
                                }
                            }
                        }
                        if !isHLSSidecar && didMutate {
                            self.bitmapCues.sort { $0.startSec < $1.startSec }
                        }
                    }

                    if isHLSSidecar {
                        nextIndex = max(nextIndex, res.nextIndex)
                        self.bitmapPartialWindowStartSec = 0.0
                        self.bitmapPartialWindowEndSec = 0.0
                    } else {
                        self.bitmapPartialWindowStartSec = preserveExistingCues && self.bitmapPartialWindowStartSec > 0
                            ? min(self.bitmapPartialWindowStartSec, requestedBitmapWindowStartSec)
                            : requestedBitmapWindowStartSec
                        self.bitmapPartialWindowEndSec = max(self.bitmapPartialWindowEndSec, res.windowEnd)
                    }

                    if didMutate {
                        self.updateActiveVTTSubtitle()
                    }
                    if res.complete || !isHLSSidecar {
                        self.vttPollTask = nil
                        return
                    }
                } catch {
                    if !isHLSSidecar {
                        self.vttPollTask = nil
                        return
                    }
                }

                let sleepNs: UInt64 = pollIdx < 5 ? 1_500_000_000 : 4_500_000_000
                try? await Task.sleep(nanoseconds: sleepNs)
            }
            self?.vttPollTask = nil
        }
    }

    private func bestAudioOrdinalForRemux() -> Int? {
        let prefs = trackPrefsMemory
        let wantLang = Self.normalizeAscii(prefs.audioLang)
        let wantHint = Self.normalizeAscii(prefs.audioTitleHint)
        let wantCodec = Self.normalizeAscii(prefs.audioCodec)
        let wantOrd = prefs.audioOrdinal
        guard !wantLang.isEmpty || !wantHint.isEmpty || !wantCodec.isEmpty || wantOrd >= 0 else {
            return nil
        }

        let wantDub = Self.isDubHint(wantHint)
        var bestOrd: Int?
        var bestScore = 0
        for (idx, a) in audioStreams.enumerated() {
            let aLang = Self.normalizeAscii(!a.languageCode.isEmpty ? a.languageCode : a.language)
            let aTitle = Self.normalizeAscii(!a.displayTitle.isEmpty ? a.displayTitle : a.title)
            let aCodec = Self.normalizeAscii(a.codec)
            let aIsDub = Self.isDubHint(aTitle)

            var sc = 0
            if !wantHint.isEmpty && aTitle == wantHint { sc += 100 }
            if wantDub && aIsDub { sc += 70 }
            if !wantDub && !wantHint.isEmpty && !aIsDub { sc += 15 }
            if !wantLang.isEmpty && !aLang.isEmpty {
                if aLang == wantLang || (wantLang.count >= 2 && aLang.hasPrefix(String(wantLang.prefix(2)))) {
                    sc += 40
                }
            }
            if !wantCodec.isEmpty && !aCodec.isEmpty && aCodec.contains(wantCodec) { sc += 25 }
            if wantOrd >= 0 && idx == wantOrd { sc += 12 }

            if sc > bestScore {
                bestScore = sc
                bestOrd = idx
            }
        }
        return bestScore >= 25 ? bestOrd : nil
    }

    private func maybeAutoSelectAudio() {
        let currentTracks = resolvedAudioTracks.filter { !$0.requiresVersionSwitch }
        guard !didUserPickAudioManually, !isServerRemuxActive, !currentTracks.isEmpty else { return }
        let prefs = trackPrefsMemory
        let wantLang = Self.normalizeAscii(prefs.audioLang)
        let wantHint = Self.normalizeAscii(prefs.audioTitleHint)
        let wantCodec = Self.normalizeAscii(prefs.audioCodec)
        let wantOrd = prefs.audioOrdinal

        if !wantLang.isEmpty || !wantHint.isEmpty || !wantCodec.isEmpty || wantOrd >= 0 {
            let wantDub = Self.isDubHint(wantHint) || Self.canonicalLang2(wantLang) == "vi"
            var best: ResolvedAudioOption?
            var bestScore = 0

            for opt in currentTracks {
                let aLang = Self.normalizeAscii(opt.langCode)
                let aTitle = Self.normalizeAscii(opt.plexStream?.displayTitle.isEmpty == false ? (opt.plexStream?.displayTitle ?? "") : opt.label)
                let aCodec = Self.normalizeAscii(opt.codec)
                let aIsDub = opt.isVietnameseDub || Self.isDubHint(aTitle)

                var sc = 0
                if !wantHint.isEmpty && aTitle == wantHint { sc += 100 }
                if wantDub && aIsDub { sc += 70 }
                if !wantDub && !wantHint.isEmpty && !aIsDub { sc += 15 }
                if !wantLang.isEmpty && !aLang.isEmpty {
                    if aLang == wantLang || Self.canonicalLang2(aLang) == Self.canonicalLang2(wantLang) {
                        sc += 40
                    }
                }
                if !wantCodec.isEmpty && !aCodec.isEmpty && aCodec.contains(wantCodec) { sc += 25 }
                if wantOrd >= 0 && opt.ordinal == wantOrd { sc += 12 }

                if sc > bestScore {
                    bestScore = sc
                    best = opt
                }
            }

            didUserPickAudioManually = true
            if let best, bestScore >= 25, let mpvId = best.mpvTrackId {
                selectedAudioOrdinal = best.ordinal
                if !best.isSelected {
                    controller?.setAudioTrack(id: mpvId)
                }
            }
            return
        }

        // No saved per-title pref yet: honor user's preferredAudioLang setting (e.g. "vi,en,ko,zh,ja")
        didUserPickAudioManually = true
        let prefRaw = Self.preferredAudioLangString(for: playbackInfo)
        let prefTokens = prefRaw
            .split(separator: ",")
            .map { Self.canonicalLang2(String($0)) }
            .filter { !$0.isEmpty }

        for token in prefTokens {
            let matches = currentTracks.filter { opt in
                let l2 = Self.canonicalLang2(opt.langCode)
                if token == "vi" {
                    return l2 == "vi" || opt.isVietnameseDub
                }
                return l2 == token
            }
            if let picked = (token == "vi" ? matches.first(where: { $0.isVietnameseDub }) : matches.first(where: { !$0.isVietnameseDub })) ?? matches.first,
               let mpvId = picked.mpvTrackId {
                selectedAudioOrdinal = picked.ordinal
                if !picked.isSelected {
                    controller?.setAudioTrack(id: mpvId)
                }
                return
            }
        }
    }

    private func maybeAutoSelectSubtitle() {
        guard !didUserPickSubManually, !resolvedSubtitleTracks.isEmpty else { return }

        // 1. Restore preserved selection across fallback/mode/remux reloads
        if let wanted = pendingSubtitleKey {
            if wanted == "off" {
                pendingSubtitleKey = nil
                didUserPickSubManually = true
                selectedSubtitleKey = "off"
                controller?.setSubtitleTrack(id: nil)
                return
            }
            let wantedStreamId = wanted.contains(":") ? String(wanted.split(separator: ":").last ?? "") : ""
            if let matched = resolvedSubtitleTracks.first(where: { $0.id == wanted })
                ?? resolvedSubtitleTracks.first(where: { !wantedStreamId.isEmpty && $0.plexStream?.id == wantedStreamId }) {
                pendingSubtitleKey = nil
                didUserPickSubManually = true
                selectedSubtitleKey = matched.id
                if !matched.isSelected {
                    controller?.setSubtitleTrack(id: matched.mpvTrackId)
                }
                return
            }
            // Wait if an external subtitle hasn't finished attaching yet
            if wanted.hasPrefix("ext:") && resolvedSubtitleTracks.filter({ $0.isExternal }).count < sideloadedSubs.count {
                return
            }
            pendingSubtitleKey = nil
        }

        // 2. Honor saved per-movie / per-series subtitle preference
        let prefs = trackPrefsMemory
        if prefs.subSet {
            if prefs.subDisabled {
                selectedSubtitleKey = "off"
                controller?.setSubtitleTrack(id: nil)
                return
            }
            if let bestSaved = bestSavedSubtitleOption(in: resolvedSubtitleTracks, prefs: prefs) {
                selectedSubtitleKey = bestSaved.id
                if !bestSaved.isSelected {
                    controller?.setSubtitleTrack(id: bestSaved.mpvTrackId)
                }
                return
            }
        }

        // 3. Smart priority: non-forced Vietnamese > forced Vietnamese > non-forced English > forced English
        let best = smartDefaultSubtitle(in: resolvedSubtitleTracks)

        let currentSel = resolvedSubtitleTracks.first(where: { $0.isSelected })
        if let best {
            selectedSubtitleKey = best.id
            if currentSel?.id != best.id {
                controller?.setSubtitleTrack(id: best.mpvTrackId)
            }
        } else if let currentSel, currentSel.isForced {
            let nonForced = resolvedSubtitleTracks.filter { !$0.isForced }
            if let picked = nonForced.first(where: { $0.isExternal })
                ?? nonForced.first(where: { $0.plexStream?.selected == true })
                ?? nonForced.first {
                selectedSubtitleKey = picked.id
                controller?.setSubtitleTrack(id: picked.mpvTrackId)
            }
        }
    }

    // MARK: - User Track Selection + Persistence

    func selectAudio(_ option: ResolvedAudioOption) {
        let stream = option.plexStream
        let lang = stream.map { !$0.languageCode.isEmpty ? $0.languageCode : $0.language } ?? option.langCode
        let titleHint = stream.map { !$0.displayTitle.isEmpty ? $0.displayTitle : $0.title } ?? option.label
        let codec = stream?.codec ?? option.codec

        trackPrefsMemory.audioLang = lang
        trackPrefsMemory.audioTitleHint = titleHint
        trackPrefsMemory.audioCodec = codec
        trackPrefsMemory.audioOrdinal = option.ordinal

        if option.versionIndex != activeVersionIndex,
           option.versionIndex >= 0,
           option.versionIndex < playbackInfo.mediaVersions.count {
            let savedPos = currentTimeSec
            activeVersionIndex = option.versionIndex
            useProxyFallback = false
            useCompatRemuxFallback = false
            didFallbackToMPVForCurrentFile = false
            selectedAudioOrdinal = option.ordinal
            pendingSubtitleKey = selectedSubtitleKey
            didPrewarmThumbs = false
            scrubThumbImage = nil
            displayedThumbBucket = -1

            persistTrackPrefs([
                "audio_stream_id": stream?.id ?? "",
                "audio_lang": lang,
                "audio_title_hint": titleHint,
                "audio_codec": codec,
                "audio_ordinal": option.ordinal
            ])
            showPlayerToast("Đang chuyển sang \(option.label)…")
            startStream(startSeconds: savedPos, keepManualAudioOrdinal: true)
            return
        }

        didUserPickAudioManually = true
        let changed = option.ordinal != selectedAudioOrdinal
        selectedAudioOrdinal = option.ordinal

        persistTrackPrefs([
            "audio_stream_id": stream?.id ?? "",
            "audio_lang": lang,
            "audio_title_hint": titleHint,
            "audio_codec": codec,
            "audio_ordinal": option.ordinal
        ])

        if activeEngine == .appleNative {
            if changed {
                pendingSubtitleKey = selectedSubtitleKey
                showPlayerToast("Đang chuyển âm thanh: \(option.label)…")
                startStream(startSeconds: currentTimeSec, keepManualAudioOrdinal: true)
            } else {
                rebuildResolvedTrackLists()
            }
        } else if isServerRemuxActive {
            if changed {
                pendingSubtitleKey = selectedSubtitleKey
                startStream(startSeconds: currentTimeSec, keepManualAudioOrdinal: true)
            }
        } else if let mpvId = option.mpvTrackId {
            controller?.setAudioTrack(id: mpvId)
            rebuildResolvedTrackLists()
        }
    }

    func selectSubtitleOff() {
        didUserPickSubManually = true
        pendingSubtitleKey = nil
        selectedSubtitleKey = "off"
        if activeEngine == .appleNative {
            clearAppleSubtitleState()
            rebuildResolvedTrackLists()
        } else {
            controller?.setSubtitleTrack(id: nil)
        }

        trackPrefsMemory.subSet = true
        trackPrefsMemory.subDisabled = true
        trackPrefsMemory.subLang = ""
        trackPrefsMemory.subTitleHint = ""
        trackPrefsMemory.subForced = false

        persistTrackPrefs([
            "sub_set": true,
            "sub_disabled": true,
            "sub_stream_id": "0",
            "sub_lang": "",
            "sub_title_hint": "",
            "sub_forced": false
        ])
    }

    func selectSubtitle(_ option: ResolvedSubtitleOption) {
        didUserPickSubManually = true
        pendingSubtitleKey = nil
        selectedSubtitleKey = option.id

        let stream = option.plexStream
        let lang = stream.map { !$0.languageCode.isEmpty ? $0.languageCode : ($0.languageTag ?? $0.language) } ?? option.langCode
        let titleHint = stream.map { !$0.displayTitle.isEmpty ? $0.displayTitle : $0.title } ?? option.label

        trackPrefsMemory.subSet = true
        trackPrefsMemory.subDisabled = false
        trackPrefsMemory.subLang = lang
        trackPrefsMemory.subTitleHint = titleHint
        trackPrefsMemory.subForced = option.isForced

        persistTrackPrefs([
            "sub_set": true,
            "sub_disabled": false,
            "sub_stream_id": stream?.id ?? "",
            "sub_lang": lang,
            "sub_title_hint": titleHint,
            "sub_forced": option.isForced
        ])

        if activeEngine == .appleNative {
            rebuildResolvedTrackLists()
            loadAppleNativeSubtitle(for: option)
        } else {
            controller?.setSubtitleTrack(id: option.mpvTrackId)
        }
    }

    private func persistTrackPrefs(_ updates: [String: Any]) {
        let scopeKey = (playbackInfo.trackScopeKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !scopeKey.isEmpty else { return }
        trackPrefsMemory.scopeKey = scopeKey

        var payload = updates
        payload["scope_key"] = scopeKey
        payload["server_id"] = playbackInfo.serverId
        payload["part_id"] = currentVersion?.partId ?? ""

        Task {
            await APIClient.shared.saveTrackPrefs(payload)
        }
    }

    // MARK: - Subtitle Style, Offset, Speed, Aspect, Display Mode, Seek Steps

    func updateSubStyle(_ mutate: (inout SubtitleStylePrefs) -> Void) {
        mutate(&subStyle)
        subStyle.posPct = max(0.0, min(35.0, subStyle.posPct))
        subStyle.scale = max(0.6, min(2.0, subStyle.scale))
        subStyle.bgOpacity = max(0.0, min(0.85, subStyle.bgOpacity))

        pushSubtitleStyleToMPV()
        saveSubStyleToLocalAndServer()
    }

    func pushSubtitleStyleToMPV() {
        controller?.applySubtitleStyle(subStyle, hudLiftPct: currentSubtitleHudLiftPct)
    }

    func adjustSubtitleOffset(deltaSec: Double) {
        setSubtitleOffset(subOffsetSec + deltaSec)
    }

    func setSubtitleOffset(_ newSec: Double) {
        let rounded = (max(-30.0, min(30.0, newSec)) * 10.0).rounded() / 10.0
        subOffsetSec = rounded
        saveSubtitleOffsetForCurrentMedia()

        if activeEngine == .appleNative {
            updateActiveVTTSubtitle()
        } else if isServerRemuxActive {
            pendingSubtitleKey = selectedSubtitleKey
            startStream(startSeconds: currentTimeSec, keepManualAudioOrdinal: true)
        } else {
            controller?.setSubtitleDelay(rounded)
        }
    }

    var activeAudioOffsetSec: Double {
        activeEngine == .appleNative ? appleAudioOffsetSec : audioOffsetSec
    }

    var formattedAudioOffsetLabel: String {
        let ms = Int((activeAudioOffsetSec * 1000.0).rounded())
        if activeEngine == .appleNative {
            if ms == 0 { return "0 ms (Tự động · Apple TV)" }
            return ms > 0 ? "+\(ms) ms (Trễ tiếng)" : "\(ms) ms (Sớm tiếng)"
        }
        if ms == 0 { return "0 ms (Mặc định)" }
        return ms > 0 ? "+\(ms) ms (Trễ tiếng)" : "\(ms) ms (Sớm tiếng)"
    }

    private static func sanitizeAudioOffset(_ raw: Double) -> Double {
        guard raw.isFinite else { return 0.0 }
        let clamped = max(-2.0, min(2.0, raw))
        let snapped = (clamped * 40.0).rounded() / 40.0
        return abs(snapped) < 0.001 ? 0.0 : snapped
    }

    func adjustAudioOffset(deltaSec: Double) {
        setAudioOffset(activeAudioOffsetSec + deltaSec)
    }

    func setAudioOffset(_ newSec: Double) {
        let sanitized = Self.sanitizeAudioOffset(newSec)
        if activeEngine == .appleNative {
            appleAudioOffsetSec = sanitized
            UserDefaults.standard.set(appleAudioOffsetSec, forKey: PFPrefsKey.appleAudioOffsetSec)
            showPlayerToast("Đồng bộ tiếng (Apple Native): \(formattedAudioOffsetLabel)")
            appleAudioOffsetRestartTask?.cancel()
            appleAudioOffsetRestartTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard let self, !Task.isCancelled, !self.isStoppedOrExited, self.activeEngine == .appleNative else { return }
                self.pendingSubtitleKey = self.selectedSubtitleKey
                self.startStream(startSeconds: self.currentTimeSec, keepManualAudioOrdinal: true)
            }
            return
        }
        audioOffsetSec = sanitized
        UserDefaults.standard.set(audioOffsetSec, forKey: PFPrefsKey.mpvAudioOffsetSec)
        controller?.setAudioDelay(audioOffsetSec)
        showPlayerToast("Đồng bộ tiếng (mặc định MPV): \(formattedAudioOffsetLabel)")
    }

    func setPlaybackEngine(_ choice: PlaybackEngineChoice) {
        preferredEngine = choice
        UserDefaults.standard.set(choice.rawValue, forKey: PFPrefsKey.playerEngine)
        didFallbackToMPVForCurrentFile = false
        stallRecoveryStage = 0
        prematureEOFRestarts = 0
        recoveryAnchorSec = -1.0
        if choice == .appleNative && displayMode == .smooth60fps {
            displayMode = .lock60Hz
            UserDefaults.standard.set(displayMode.rawValue, forKey: Self.udDisplayModeKey)
        }
        let target = computeEffectiveEngine()
        if target != activeEngine {
            pendingSubtitleKey = selectedSubtitleKey
            showPlayerToast("Đang chuyển sang \(choice.shortLabel)…")
            startStream(startSeconds: currentTimeSec, keepManualAudioOrdinal: true)
        } else if choice == .appleNative && activeEngine == .mpv {
            showPlayerToast("Nguồn video này cần MPV (codec không hỗ trợ Apple Native)")
        } else {
            showPlayerToast("Động cơ phát: \(choice.shortLabel)")
        }
    }

    func setSpeed(_ speed: Double) {
        currentSpeed = max(0.5, min(2.0, speed))
        if activeEngine == .appleNative {
            appleController?.setSpeed(currentSpeed)
        } else {
            controller?.setSpeed(currentSpeed)
        }
    }

    func setAspectMode(_ mode: VideoAspectMode) {
        aspectMode = mode
        if activeEngine == .appleNative {
            appleController?.setAspectMode(mode)
        } else {
            controller?.setAspectMode(mode)
        }
    }

    func setVideoQualityProfile(_ profile: VideoQualityProfile) {
        videoQualityProfile = profile
        UserDefaults.standard.set(profile.rawValue, forKey: PFPrefsKey.videoQuality)
        controller?.applyVideoQualityProfile(profile, is4K: is4KContent)
        showPlayerToast("Chất lượng hình: \(profile.shortLabel)")
    }

    func setDisplayMode(_ mode: PlaybackDisplayMode) {
        let oldWasRemux = isServerRemuxActive
        let oldEngine = activeEngine
        displayMode = mode
        useCompatRemuxFallback = false
        UserDefaults.standard.set(mode.rawValue, forKey: Self.udDisplayModeKey)

        let newIsRemux = isServerRemuxActive
        let targetEngine = computeEffectiveEngine()
        if oldWasRemux != newIsRemux || oldEngine != targetEngine {
            pendingSubtitleKey = selectedSubtitleKey
            showPlayerToast("Đã chuyển chế độ: \(mode.shortLabel)")
            startStream(startSeconds: currentTimeSec, keepManualAudioOrdinal: true)
        } else if activeEngine == .appleNative {
            appleController?.setMatchContentEnabled(mode != .lock60Hz)
            showPlayerToast("Chế độ màn hình: \(mode.shortLabel)")
        } else {
            controller?.applyDisplayCriteria(mode: mode, fps: sourceFPS, isHDR: isHDRContent)
            showPlayerToast("Chế độ màn hình: \(mode.shortLabel)")
        }
    }

    func setSeekIntervals(backSec: Int? = nil, fwdSec: Int? = nil) {
        if let b = backSec { seekBackSec = max(3, min(180, b)) }
        if let f = fwdSec { seekFwdSec = max(3, min(180, f)) }
        UserDefaults.standard.set(seekBackSec, forKey: Self.udSeekBackKey)
        UserDefaults.standard.set(seekFwdSec, forKey: Self.udSeekFwdKey)

        let sb = seekBackSec
        let sf = seekFwdSec
        Task {
            _ = try? await APIClient.shared.updateSettings([
                "seek_backward_sec": sb,
                "seek_forward_sec": sf
            ])
        }
        showPlayerToast("Bước tua: Lùi -\(sb)s · Tới +\(sf)s")
    }

    func toggleStats() {
        showStats.toggle()
        if showStats {
            refreshPlaybackStats()
        }
    }

    private func refreshPlaybackStats() {
        if activeEngine == .appleNative, let appleController {
            let vHint = !appleNativeVideoCodecLabel.isEmpty ? appleNativeVideoCodecLabel : (currentVersion?.videoCodec ?? "hevc")
            let aHint = !appleNativeAudioCodecLabel.isEmpty ? appleNativeAudioCodecLabel : (currentVersion?.audioCodec ?? "eac3")
            let chHint = appleNativeAudioChannels > 0 ? appleNativeAudioChannels : (currentVersion?.audioChannels ?? 2)
            stats = appleController.queryStats(videoCodecHint: vHint, audioCodecHint: aHint, audioChannelsHint: chHint)
        } else if let controller {
            stats = controller.queryStats()
        }
    }

    // MARK: - Chapters, Markers, Versions, Alt Servers & Episodes

    func jumpToChapter(_ chapter: ChapterInfo) {
        let targetSec = Double(chapter.startMs) / 1000.0
        closeControlMenu()
        commitSeek(to: targetSec)
    }

    func skipActiveMarker() {
        guard let marker = activeSkipMarker else { return }
        dismissedMarkerIds.insert(marker.id)
        lastSkipMarkerDate = Date()
        activeSkipMarker = nil
        // Land cleanly right past marker end using frame-accurate seek (never snaps 4s early back inside intro!)
        let targetSec = min(max(0.0, Double(marker.endMs) / 1000.0 + 0.15), max(1.0, durationSec - 1.0))
        commitSeek(to: targetSec, exact: true)
        let label = marker.type.lowercased() == "intro" ? "Intro" : "Credits"
        showPlayerToast("Đã bỏ qua \(label) → \(PFFormat.clock(targetSec))")
    }

    func switchVersion(to index: Int) {
        guard index >= 0, index < playbackInfo.mediaVersions.count, index != activeVersionIndex else { return }
        let savedPos = currentTimeSec
        activeVersionIndex = index
        useProxyFallback = false
        useCompatRemuxFallback = false
        didFallbackToMPVForCurrentFile = false
        selectedAudioOrdinal = 0
        pendingSubtitleKey = nil
        didPrewarmThumbs = false
        scrubThumbImage = nil
        displayedThumbBucket = -1
        closeControlMenu()
        startStream(startSeconds: savedPos)
    }

    func switchToAltServer(_ alt: AltServerSource) {
        closeControlMenu()
        switchToTarget(serverId: alt.serverId, ratingKey: alt.ratingKey, keepPosition: true)
    }

    var resolvedNextEpisode: EpisodeItem? {
        if let direct = playbackInfo.nextEpisode {
            return direct
        }
        let eps = playbackInfo.seasonEpisodes
        guard eps.count > 1,
              let curIdx = eps.firstIndex(where: { $0.ratingKey == playbackInfo.ratingKey }),
              curIdx + 1 < eps.count else {
            return nil
        }
        return eps[curIdx + 1]
    }

    func switchToEpisode(_ ep: EpisodeItem) {
        closeControlMenu()
        switchToTarget(serverId: ep.serverId, ratingKey: ep.ratingKey, keepPosition: false)
    }

    func playNextEpisodeFromMenu() {
        guard let next = resolvedNextEpisode else { return }
        closeControlMenu()
        nextEpisodeTask?.cancel()
        showNextEpisodeCountdown = false
        let epLabel = next.episodeNum > 0 ? "Tập \(next.episodeNum)" : (next.title.isEmpty ? "tập sau" : next.title)
        showPlayerToast("Đang chuyển sang \(epLabel)…")
        switchToTarget(serverId: next.serverId, ratingKey: next.ratingKey, keepPosition: false)
    }

    func playNextEpisodeNow() {
        nextEpisodeTask?.cancel()
        showNextEpisodeCountdown = false
        guard let next = resolvedNextEpisode else { return }
        switchToTarget(serverId: next.serverId, ratingKey: next.ratingKey, keepPosition: false)
    }

    func cancelNextEpisodeCountdown() {
        nextEpisodeTask?.cancel()
        showNextEpisodeCountdown = false
    }

    private func maybeStartNextEpisodeCountdown() {
        let ud = UserDefaults.standard
        let autoNextEnabled = ud.object(forKey: PFPrefsKey.autoPlayNext) == nil ? true : ud.bool(forKey: PFPrefsKey.autoPlayNext)
        guard autoNextEnabled, resolvedNextEpisode != nil else { return }
        nextEpisodeTask?.cancel()
        nextEpisodeCountdownSec = 10
        showNextEpisodeCountdown = true

        nextEpisodeTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                if self.nextEpisodeCountdownSec <= 1 {
                    self.playNextEpisodeNow()
                    return
                }
                self.nextEpisodeCountdownSec -= 1
            }
        }
    }

    func switchToTarget(serverId: String, ratingKey: String, keepPosition: Bool) {
        let savedPos = keepPosition ? currentTimeSec : 0.0
        reportDualProgress(state: "stopped", timeOverrideSec: currentTimeSec, force: true)
        cancelSeekTasks()
        nextEpisodeTask?.cancel()
        showNextEpisodeCountdown = false
        isBuffering = true

        Task { [weak self] in
            guard let self else { return }
            do {
                let newInfo = try await APIClient.shared.fetchPlayback(serverId: serverId, ratingKey: ratingKey)
                guard !Task.isCancelled, !self.isStoppedOrExited else { return }

                let previousMemory = self.trackPrefsMemory
                self.playbackInfo = newInfo
                self.didAutoScrobbleCurrentMedia = false
                self.useProxyFallback = false
                self.useCompatRemuxFallback = false
                self.didFallbackToMPVForCurrentFile = false
                self.stallRecoveryStage = 0
                self.prematureEOFRestarts = 0
                self.recoveryAnchorSec = -1.0
                self.lastMediaAdvanceDate = Date()
                self.lastObservedMediaSec = -1.0
                self.selectedAudioOrdinal = 0
                self.pendingSubtitleKey = nil
                self.didPrewarmThumbs = false
                self.scrubThumbImage = nil
                self.displayedThumbBucket = -1
                self.activeSkipMarker = nil

                if let serverSaved = newInfo.savedTrackPrefs {
                    self.trackPrefsMemory = EffectiveTrackPrefs(from: serverSaved)
                } else if !previousMemory.scopeKey.isEmpty,
                          previousMemory.scopeKey == (newInfo.trackScopeKey ?? "") {
                    self.trackPrefsMemory = previousMemory
                } else {
                    self.trackPrefsMemory = EffectiveTrackPrefs()
                }

                self.activeVersionIndex = Self.pickInitialVersionIndex(for: newInfo, memory: self.trackPrefsMemory)
                self.loadSubtitleOffsetForCurrentMedia()
                let resumeSec = keepPosition ? savedPos : max(0.0, Double(newInfo.viewOffsetMs) / 1000.0)
                self.startStream(startSeconds: resumeSec)
            } catch {
                self.isBuffering = false
                self.showPlayerToast("Không nạp được nguồn mới: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Stop & Exit

    func refreshIdleTimer() {
        if isStoppedOrExited {
            idlePauseStartDate = nil
            if UIApplication.shared.isIdleTimerDisabled {
                UIApplication.shared.isIdleTimerDisabled = false
            }
            return
        }

        let isActivelyUsingPlayer = isPlaying
            || isBuffering
            || isPausedScrubbing
            || activeSheet != nil
            || showControlMenu
            || showNextEpisodeCountdown

        let shouldDisableIdleTimer: Bool
        if isActivelyUsingPlayer {
            idlePauseStartDate = nil
            shouldDisableIdleTimer = true
        } else {
            let pauseStart = idlePauseStartDate ?? Date()
            if idlePauseStartDate == nil {
                idlePauseStartDate = pauseStart
            }
            // Keep screen awake during short pauses (< 5 min); allow Screen Saver only if left idle paused longer.
            shouldDisableIdleTimer = Date().timeIntervalSince(pauseStart) < 300.0
        }

        if UIApplication.shared.isIdleTimerDisabled != shouldDisableIdleTimer {
            UIApplication.shared.isIdleTimerDisabled = shouldDisableIdleTimer
        }
    }

    func stopAndExit() {
        guard !isStoppedOrExited else { return }
        isStoppedOrExited = true
        streamGeneration += 1
        idlePauseStartDate = nil
        UIApplication.shared.isIdleTimerDisabled = false

        tickerTask?.cancel()
        bufferingDelayTask?.cancel()
        topBannerHideTask?.cancel()
        controlMenuHideTask?.cancel()
        playPulseHideTask?.cancel()
        nextEpisodeTask?.cancel()
        toastHideTask?.cancel()
        trickplaySyncTask?.cancel()
        vttPollTask?.cancel()
        cancelSeekTasks()
        stopCurrentAppleHLSSession()

        reportDualProgress(state: "stopped", timeOverrideSec: currentTimeSec, force: true)
        appleController?.shutdown()
        controller?.shutdown()
        thumbCache.removeAllObjects()
        thumbDataByBucket.removeAll()
        cachedThumbBuckets.removeAll()
    }

    // MARK: - 500ms Ticker (Markers, Stats, 10s Dual Progress Reporting)

    private func startTicker() {
        tickerTask?.cancel()
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled, !self.isStoppedOrExited else { return }
                self.onTick()
            }
        }
    }

    private func onTick() {
        refreshIdleTimer()
        let posSec = currentTimeSec
        let posMs = Int64(posSec * 1000.0)

        // Skip Intro / Skip Credits Marker detection (+ optional auto-skip intro, ignoring already-skipped markers)
        let matched = playbackInfo.markers.first { mk in
            !dismissedMarkerIds.contains(mk.id) && posMs >= mk.startMs && posMs <= (mk.endMs - 1_500)
        }
        if activeSkipMarker?.id != matched?.id {
            activeSkipMarker = matched
            if let mk = matched,
               mk.type.lowercased() == "intro",
               UserDefaults.standard.bool(forKey: PFPrefsKey.skipIntroAuto),
               isPlaying {
                skipActiveMarker()
                showPlayerToast("Đã tự động bỏ qua Intro")
            }
        }

        // Poll Stats for Nerds every 500ms when visible
        if showStats {
            refreshPlaybackStats()
        }

        // Stall Watchdog: detect silent mid-stream freezes and self-heal seamlessly!
        if isPlaying && !isPausedScrubbing && !isQuickSeeking && errorMessage == nil && !isStartingAppleHLS {
            let stalledSec = Date().timeIntervalSince(lastMediaAdvanceDate)
            if activeEngine == .appleNative {
                if stallRecoveryStage == 0 && stalledSec >= 7.0 {
                    stallRecoveryStage = 1
                    recoveryAnchorSec = currentTimeSec
                    lastStallNudgeDate = Date()
                    let diag = appleController?.diagnosticSummary() ?? "no_ctrl"
                    let sid = appleHLSSessionId ?? ""
                    let rk = playbackInfo.ratingKey
                    Task { await APIClient.shared.logClientEvent(event: "apple_stall_stage1", detail: diag, sessionId: sid, ratingKey: rk) }
                    appleController?.recoverFromStall()
                } else if stallRecoveryStage == 1 && stalledSec >= 14.0 {
                    stallRecoveryStage = 2
                    recoveryAnchorSec = currentTimeSec
                    lastMediaAdvanceDate = Date()
                    pendingSubtitleKey = selectedSubtitleKey
                    let diag = appleController?.diagnosticSummary() ?? "no_ctrl"
                    let sid = appleHLSSessionId ?? ""
                    let rk = playbackInfo.ratingKey
                    Task { await APIClient.shared.logClientEvent(event: "apple_stall_stage2", detail: diag, sessionId: sid, ratingKey: rk) }
                    showPlayerToast("Luồng bị khựng — đang tự nối lại…")
                    startStream(startSeconds: currentTimeSec, keepManualAudioOrdinal: true)
                } else if stallRecoveryStage == 2 && stalledSec >= 16.0 {
                    stallRecoveryStage = 3
                    let diag = appleController?.diagnosticSummary() ?? "no_ctrl"
                    let sid = appleHLSSessionId ?? ""
                    let rk = playbackInfo.ratingKey
                    Task { await APIClient.shared.logClientEvent(event: "apple_stall_fallback_mpv", detail: diag, sessionId: sid, ratingKey: rk) }
                    applePlayerDidFail(message: "Luồng phát bị đứng quá lâu")
                }
            } else if activeEngine == .mpv {
                if stallRecoveryStage < 2 && stalledSec >= 22.0 {
                    stallRecoveryStage += 1
                    recoveryAnchorSec = currentTimeSec
                    lastMediaAdvanceDate = Date()
                    mpvDidFail(message: "Luồng phát bị đứng quá lâu")
                }
            }
        }

        // Periodic 10s Dual Progress Reporting ONLY while actively playing (never spam frozen timestamps while stalled)
        if isPlaying && !isBuffering && Date().timeIntervalSince(lastProgressSyncDate) >= 10.0 {
            reportDualProgress(state: "playing", force: false)
        }
    }

    // MARK: - Dual Progress Reporting (PlexFlix Backend + Direct-to-Plex)

    private func reportDualProgress(state: String, timeOverrideSec: Double? = nil, force: Bool) {
        let now = Date()
        if !force && now.timeIntervalSince(lastProgressSyncDate) < 9.0 { return }
        lastProgressSyncDate = now

        let posSec = max(0.0, timeOverrideSec ?? currentTimeSec)
        let timeMs = Int64((posSec * 1000.0).rounded())
        let durMs = Int64((max(1.0, durationSec) * 1000.0).rounded())
        let ratio = durMs > 0 ? (Double(timeMs) / Double(durMs)) : 0.0
        if ratio < 0.85 {
            didAutoScrobbleCurrentMedia = false
        }
        let allowFallbackScrobble = !didAutoScrobbleCurrentMedia
        if ratio >= 0.90 {
            didAutoScrobbleCurrentMedia = true
        }

        let sid = playbackInfo.serverId
        let rk = playbackInfo.ratingKey
        let syncInfo = playbackInfo.plexSync
        let clockStr = PFFormat.clock(posSec)

        Task { [weak self] in
            // Single authoritative LAN backend sync (eliminates duplicate Plex sessions & timeline/scrobble races);
            // fall back to direct-to-Plex only if backend is unreachable or returns ok != true.
            let res = try? await APIClient.shared.reportProgress(
                serverId: sid,
                ratingKey: rk,
                state: state,
                timeMs: timeMs,
                durationMs: durMs
            )
            if res?.ok == true {
                self?.lastSyncLabel = "OK @ \(clockStr)"
            } else {
                if let syncInfo {
                    await APIClient.shared.syncDirectToPlex(
                        sync: syncInfo,
                        state: state,
                        timeMs: timeMs,
                        durationMs: durMs,
                        allowScrobble: allowFallbackScrobble
                    )
                }
                self?.lastSyncLabel = "Đã gửi @ \(clockStr)"
            }
        }
    }

    // MARK: - Preferences Load / Save

    private func loadPreferences() {
        let ud = UserDefaults.standard

        if let rawEngine = ud.string(forKey: PFPrefsKey.playerEngine),
           let parsedEngine = PlaybackEngineChoice(rawValue: rawEngine) {
            preferredEngine = parsedEngine
        } else {
            preferredEngine = .appleNative
        }
        if let rawMode = ud.string(forKey: Self.udDisplayModeKey),
           let parsed = PlaybackDisplayMode(rawValue: rawMode) {
            displayMode = parsed
        }
        if let rawQuality = ud.string(forKey: PFPrefsKey.videoQuality),
           let parsedQ = VideoQualityProfile(rawValue: rawQuality) {
            videoQualityProfile = parsedQ
        }

        // Seed from server playerPrefs first, then apply local UserDefaults override if saved
        var style = SubtitleStylePrefs.default
        if let pp = playbackInfo.playerPrefs {
            if let v = pp.subPosPct { style.posPct = max(0.0, min(35.0, v)) }
            if let v = pp.subScale { style.scale = max(0.6, min(2.0, v)) }
            if let v = pp.subColor, v.hasPrefix("#") { style.colorHex = v.uppercased() }
            if let v = pp.subBgOpacity { style.bgOpacity = max(0.0, min(0.85, v)) }
            if let v = pp.subEdgeStyle, ["outline", "shadow", "none"].contains(v) { style.edgeStyle = v }
            if (3...180).contains(pp.seekBackwardSec) { seekBackSec = pp.seekBackwardSec }
            if (3...180).contains(pp.seekForwardSec) { seekFwdSec = pp.seekForwardSec }
        }

        if let data = ud.data(forKey: Self.udSubStyleKey),
           let savedStyle = try? JSONDecoder().decode(SubtitleStylePrefs.self, from: data) {
            style = savedStyle
        }
        subStyle = style

        let savedBack = ud.integer(forKey: Self.udSeekBackKey)
        if (3...180).contains(savedBack) { seekBackSec = savedBack }
        let savedFwd = ud.integer(forKey: Self.udSeekFwdKey)
        if (3...180).contains(savedFwd) { seekFwdSec = savedFwd }
        if ud.object(forKey: PFPrefsKey.mpvAudioOffsetSec) != nil {
            audioOffsetSec = Self.sanitizeAudioOffset(ud.double(forKey: PFPrefsKey.mpvAudioOffsetSec))
        }
        if ud.object(forKey: PFPrefsKey.appleAudioOffsetSec) != nil {
            appleAudioOffsetSec = Self.sanitizeAudioOffset(ud.double(forKey: PFPrefsKey.appleAudioOffsetSec))
        }
    }

    private func saveSubStyleToLocalAndServer() {
        if let data = try? JSONEncoder().encode(subStyle) {
            UserDefaults.standard.set(data, forKey: Self.udSubStyleKey)
        }
        let s = subStyle
        Task {
            _ = try? await APIClient.shared.updateSettings([
                "sub_pos_pct": s.posPct,
                "sub_scale": s.scale,
                "sub_color": s.colorHex,
                "sub_bg_opacity": s.bgOpacity,
                "sub_edge_style": s.edgeStyle
            ])
        }
    }

    private func loadSubtitleOffsetForCurrentMedia() {
        let rk = playbackInfo.ratingKey
        guard !rk.isEmpty else {
            subOffsetSec = 0.0
            return
        }
        let val = UserDefaults.standard.double(forKey: "\(Self.udSubOffsetPrefix)\(rk)")
        subOffsetSec = max(-30.0, min(30.0, val))
    }

    private func saveSubtitleOffsetForCurrentMedia() {
        let rk = playbackInfo.ratingKey
        guard !rk.isEmpty else { return }
        UserDefaults.standard.set(subOffsetSec, forKey: "\(Self.udSubOffsetPrefix)\(rk)")
    }

    // MARK: - Helpers

    func findChapterTitle(at sec: Double) -> String? {
        let posMs = Int64(sec * 1000.0)
        for ch in playbackInfo.chapters {
            let trimmed = ch.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if posMs >= ch.startMs && (ch.endMs <= ch.startMs || posMs < ch.endMs) {
                return trimmed
            }
        }
        return nil
    }

    func formattedOffset(_ sec: Double) -> String {
        if abs(sec) < 0.05 { return "0.0s" }
        return String(format: "%+.1fs", sec)
    }

    func showPlayerToast(_ message: String) {
        toastHideTask?.cancel()
        toastMessage = message
        toastHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard let self, !Task.isCancelled else { return }
            self.toastMessage = nil
        }
    }

    private static func preferredAudioLangString(for info: PlaybackInfo) -> String {
        if let local = UserDefaults.standard.string(forKey: PFPrefsKey.preferredAudioLang),
           !local.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return local
        }
        if let srv = info.playerPrefs?.preferredAudioLang,
           !srv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return srv
        }
        return "vi,en,ko,zh,ja"
    }

    private static func canonicalLang2(_ raw: String) -> String {
        let norm = normalizeAscii(raw)
        if norm.isEmpty { return "" }
        if norm == "vi" || norm == "vie" || norm == "vn" || norm.hasPrefix("vi-") || norm.hasPrefix("vi_") || norm.contains("viet") { return "vi" }
        if norm == "en" || norm == "eng" || norm.hasPrefix("en-") || norm.hasPrefix("en_") || norm.contains("english") { return "en" }
        if norm == "ko" || norm == "kor" || norm.hasPrefix("ko-") || norm.contains("korean") || norm.contains("한국") { return "ko" }
        if norm == "zh" || norm == "zho" || norm == "chi" || norm == "cmn" || norm.hasPrefix("zh-") || norm.contains("chinese") || norm.contains("中文") { return "zh" }
        if norm == "ja" || norm == "jpn" || norm.hasPrefix("ja-") || norm.contains("japanese") || norm.contains("日本") { return "ja" }
        return String(norm.prefix(2))
    }

    private static func pickInitialVersionIndex(for info: PlaybackInfo, memory: EffectiveTrackPrefs) -> Int {
        let versions = info.mediaVersions
        guard versions.count > 1 else { return 0 }

        func bestIndex(among indices: [Int]) -> Int? {
            indices.max { a, b in
                let va = versions[a]
                let vb = versions[b]
                if va.videoHeightEstimate != vb.videoHeightEstimate {
                    return va.videoHeightEstimate < vb.videoHeightEstimate
                }
                if va.audioStreams.count != vb.audioStreams.count {
                    return va.audioStreams.count < vb.audioStreams.count
                }
                return va.bitrate < vb.bitrate
            }
        }

        let dubbedIndices = versions.indices.filter { versions[$0].isDubbedVersion || versions[$0].hasVietnameseAudio }

        // 1. Honor saved per-show / per-movie track preference
        let wantLang = canonicalLang2(memory.audioLang)
        let wantHint = normalizeAscii(memory.audioTitleHint)
        let wantDub = isDubHint(wantHint) || wantLang == "vi"

        if wantDub, let bestDub = bestIndex(among: dubbedIndices) {
            return bestDub
        }

        if !wantLang.isEmpty && !wantDub {
            let matchingIndices = versions.indices.filter { idx in
                versions[idx].audioStreams.contains { canonicalLang2(!$0.languageCode.isEmpty ? $0.languageCode : $0.language) == wantLang }
            }
            if let bestMatch = bestIndex(among: matchingIndices) {
                return bestMatch
            }
        }

        // 2. No saved pref yet: automatically pick merged .ThuyetMinh.VI version when present!
        if let bestDub = bestIndex(among: dubbedIndices) {
            let dubVer = versions[bestDub]
            let v0 = versions[0]
            let prefFirst = preferredAudioLangString(for: info)
                .split(separator: ",")
                .first
                .map { canonicalLang2(String($0)) } ?? "vi"

            if prefFirst == "vi" && dubVer.videoHeightEstimate >= min(1080, v0.videoHeightEstimate) {
                return bestDub
            }
            // Even when original audio is preferred first, if the dubbed file has >= same resolution
            // AND preserves both Vietnamese dub + original audio, pick it so both tracks switch instantaneously!
            if dubVer.videoHeightEstimate >= v0.videoHeightEstimate
                && dubVer.audioStreams.count >= max(2, v0.audioStreams.count) {
                return bestDub
            }
        }

        return 0
    }

    private static func normalizeAscii(_ raw: String) -> String {
        let folded = raw
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "D")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isDubHint(_ normalized: String) -> Bool {
        normalized.contains("thuyet minh") || normalized.contains("long tieng") || normalized.contains("dub")
    }

    private static func isVietnamese(langCode: String, lang: String, title: String, displayTitle: String) -> Bool {
        let code = normalizeAscii(langCode)
        if code == "vi" || code == "vie" || code == "vn" || code.hasPrefix("vi-") || code.hasPrefix("vi_") {
            return true
        }
        let combined = [lang, title, displayTitle].map(normalizeAscii).joined(separator: " ")
        if combined.contains("viet") { return true }
        let tokens = combined.split { !$0.isLetter && !$0.isNumber }
        return tokens.contains { $0 == "vi" || $0 == "vie" || $0 == "vn" }
    }

    private static func isEnglish(langCode: String, lang: String, title: String, displayTitle: String) -> Bool {
        let code = normalizeAscii(langCode)
        if code == "en" || code == "eng" || code.hasPrefix("en-") || code.hasPrefix("en_") {
            return true
        }
        let combined = [lang, title, displayTitle].map(normalizeAscii).joined(separator: " ")
        if combined.contains("english") { return true }
        let tokens = combined.split { !$0.isLetter && !$0.isNumber }
        return tokens.contains { $0 == "en" || $0 == "eng" }
    }

    private static func hasForcedKeyword(_ title: String, _ displayTitle: String) -> Bool {
        let combined = [title, displayTitle].map(normalizeAscii).joined(separator: " ")
        let tokens = combined.split { !$0.isLetter && !$0.isNumber }
        return tokens.contains { $0 == "forced" || $0 == "signs" || $0 == "songs" }
    }
}
