import Foundation
import UIKit
import SwiftUI
import AVFoundation
import AVKit
import CoreMedia
import QuartzCore
import Libmpv

// MARK: - MoltenVK 1x1 Drawable Workaround Layer

final class PFMetalLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }
}

// MARK: - MPV Track & Telemetry Models

struct MPVTrackItem: Identifiable, Hashable {
    let id: Int
    let type: String // "video" | "audio" | "sub"
    let title: String
    let lang: String
    let codec: String
    let isExternal: Bool
    let isDefault: Bool
    let isForced: Bool
    let isSelected: Bool
}

struct MPVPlaybackStats: Equatable {
    var videoCodec: String = ""
    var width: Int = 0
    var height: Int = 0
    var fps: Double = 0
    var displayFps: Double = 0
    var videoSync: String = ""
    var interpolation: Bool = false
    var tscale: String = ""
    var mistimedFrames: Int = 0
    var hwdec: String = ""
    var colorTrc: String = ""
    var audioCodec: String = ""
    var audioChannels: Int = 0
    var outputAudioChannels: Int = 0
    var sampleRate: Int = 0
    var cacheSeconds: Double = 0
    var droppedFrames: Int = 0
    var bitrateKbps: Int = 0
    var scalerName: String = ""
    var debandEnabled: Bool = false
    var is4KFastPath: Bool = false
    var audioDriver: String = ""
    var matchFrameRateEnabled: Bool = false
    var avSyncMs: Double = 0
    var outputLatencyMs: Double = 0
}

// MARK: - MPV Player Delegate

@MainActor
protocol MPVPlayerDelegate: AnyObject {
    func mpvDidAttachController(_ controller: MPVMetalViewController)
    func mpvDidUpdateTime(_ seconds: Double)
    func mpvDidUpdateDuration(_ seconds: Double)
    func mpvDidChangePause(_ isPaused: Bool)
    func mpvDidChangeBuffering(_ isBuffering: Bool)
    func mpvDidLoadFile()
    func mpvDidReconfigVideo(width: Int, height: Int, fps: Double)
    func mpvDidUpdateTracks(_ tracks: [MPVTrackItem])
    func mpvDidReachEOF()
    func mpvDidFail(message: String)
}

// MARK: - Raw JSON Model for mpv track-list

private struct MPVTrackListEntry: Decodable {
    let id: Int?
    let type: String?
    let title: String?
    let lang: String?
    let codec: String?
    let external: Bool?
    let isDefault: Bool?
    let forced: Bool?
    let selected: Bool?

    enum CodingKeys: String, CodingKey {
        case id, type, title, lang, codec, external, forced, selected
        case isDefault = "default"
    }
}

// MARK: - Non-Isolated Wakeup Box & Serial libmpv Engine (Swift 5/6 @MainActor-Safe)

private final class MPVWakeupBox: @unchecked Sendable {
    weak var engine: MPVCoreEngine?

    init(engine: MPVCoreEngine) {
        self.engine = engine
    }
}

private final class MPVCoreEngine: @unchecked Sendable {
    private static let mpvQueueKey = DispatchSpecificKey<Void>()

    private static let defaultPlexHeaders: [String] = [
        "X-Plex-Product: Plex for Apple TV",
        "X-Plex-Platform: tvOS",
        "X-Plex-Client-Identifier: plexflix-appletv-001"
    ]

    private let mpvQueue: DispatchQueue = {
        let q = DispatchQueue(label: "com.plexflix.mpv", qos: .userInitiated)
        q.setSpecific(key: MPVCoreEngine.mpvQueueKey, value: ())
        return q
    }()

    private var mpv: OpaquePointer?
    private var wakeupBox: MPVWakeupBox?
    private var isShuttingDown = false
    private var eventDrainScheduled = false
    private weak var owner: MPVMetalViewController?

    deinit {
        shutdownSync()
    }

    // MARK: - Setup

    func setup(layerAddress: Int64, initialDisplayHz: Double, owner: MPVMetalViewController) {
        let clampedHz = (initialDisplayHz >= 23.0 && initialDisplayHz <= 125.0) ? initialDisplayHz : 60.0
        mpvQueue.sync {
            guard !self.isShuttingDown, self.mpv == nil else { return }
            self.owner = owner

            guard let handle = mpv_create() else {
                self.dispatchFail("Không khởi tạo được nhân phát libmpv")
                return
            }

            var wid = layerAddress
            mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &wid)

            // Video output: gpu-next + Vulkan/MoltenVK + VideoToolbox zero-copy hardware decoding + HDR10/DoVi
            self.setOption(handle, "vo", "gpu-next")
            self.setOption(handle, "gpu-api", "vulkan")
            self.setOption(handle, "gpu-context", "moltenvk")
            self.setOption(handle, "hwdec", "videotoolbox")
            self.setOption(handle, "hwdec-codecs", "all")
            self.setOption(handle, "vd-lavc-dr", "yes")
            self.setOption(handle, "vd-lavc-threads", "0")
            self.setOption(handle, "video-rotate", "no")
            self.setOption(handle, "target-colorspace-hint", "yes")

            // CoreAudio RemoteIO (`audiounit`) natively reads AVAudioSession.outputLatency + CoreAudio presentation timestamps
            // for exact lip-sync across HDMI TVs, eARC soundbars, AVRs & HomePods (with automatic fallback to `avfoundation`).
            self.setOption(handle, "ao", "audiounit,avfoundation")

            // Double-buffered MoltenVK swapchain minimizes unmeasured FIFO video queue latency while staying zero-stall on A15
            self.setOption(handle, "swapchain-depth", "2")
            self.setOption(handle, "vulkan-queue-count", "1")
            self.setOption(handle, "vulkan-async-compute", "yes")
            self.setOption(handle, "vulkan-async-transfer", "yes")
            self.setOption(handle, "gpu-shader-cache", "yes")
            self.setOption(handle, "display-fps-override", String(format: "%.3f", clampedHz))
            self.setOption(handle, "video-sync", "display-resample")
            self.setOption(handle, "video-sync-max-video-change", "5")
            self.setOption(handle, "interpolation", "yes")
            self.setOption(handle, "tscale", "oversample")

            // Infuse-grade ultra-light default shaders (<3ms/frame on 4K A15 GPU; 1080p upscaling engages dynamically once video dimensions load)
            self.setOption(handle, "scale", "bilinear")
            self.setOption(handle, "cscale", "bilinear")
            self.setOption(handle, "dscale", "bilinear")
            self.setOption(handle, "correct-downscaling", "no")
            self.setOption(handle, "linear-downscaling", "no")
            self.setOption(handle, "sigmoid-upscaling", "no")
            self.setOption(handle, "deband", "no")
            self.setOption(handle, "dither-depth", "no")
            self.setOption(handle, "hdr-compute-peak", "no")
            self.setOption(handle, "tone-mapping", "spline")

            // Network, LAN self-signed TLS & resilient Apple TV 4GB RAM 4K REMUX buffer
            self.setOption(handle, "tls-verify", "no")
            self.setOption(handle, "network-timeout", "20")
            self.setOption(handle, "stream-buffer-size", "4MiB")
            self.setOption(handle, "demuxer-max-bytes", "256MiB")
            self.setOption(handle, "demuxer-max-back-bytes", "64MiB")
            self.setOption(handle, "cache", "yes")
            self.setOption(handle, "cache-pause-wait", "1.5")
            self.setOption(handle, "demuxer-readahead-secs", "60")
            self.setOption(handle, "stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=3")
            self.setOption(handle, "demuxer-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=3")
            self.setOption(handle, "http-header-fields", Self.defaultPlexHeaders.joined(separator: ","))

            // Cinema subtitles (direct output-pass compositing: ZERO 4K frame re-blend overhead + crisp bottom letterbox + HDR anti-glare ~150 nits)
            self.setOption(handle, "sub-use-margins", "yes")
            self.setOption(handle, "sub-ass-force-margins", "yes")
            self.setOption(handle, "sub-ass-override", "force")
            self.setOption(handle, "sub-font", "Helvetica Neue")
            self.setOption(handle, "sub-auto", "no")
            self.setOption(handle, "subs-with-matching-audio", "yes")
            self.setOption(handle, "sub-hdr-peak", "150")
            self.setOption(handle, "image-subs-hdr-peak", "150")
            self.setOption(handle, "blend-subtitles", "no")

            // Clean EOF signaling, exact frame-accurate seek (prevents +10s sticking on long-GOP HEVC), Apple TV LPCM audio, custom SwiftUI OSD only
            self.setOption(handle, "keep-open", "no")
            self.setOption(handle, "hr-seek", "yes")
            self.setOption(handle, "hr-seek-framedrop", "yes")
            self.setOption(handle, "audio-channels", "auto-safe")
            self.setOption(handle, "osd-level", "0")
            self.setOption(handle, "input-default-bindings", "no")
            self.setOption(handle, "input-vo-keyboard", "no")

            let initStatus = mpv_initialize(handle)
            guard initStatus >= 0 else {
                let errMsg = mpv_error_string(initStatus).map { String(cString: $0) } ?? "Error \(initStatus)"
                mpv_terminate_destroy(handle)
                self.dispatchFail("Lỗi khởi chạy libmpv: \(errMsg)")
                return
            }

            // Observe core playback properties (libmpv v2.0 API: track-list replaces legacy TRACKS_CHANGED)
            mpv_observe_property(handle, 1, "time-pos", MPV_FORMAT_DOUBLE)
            mpv_observe_property(handle, 2, "duration", MPV_FORMAT_DOUBLE)
            mpv_observe_property(handle, 3, "pause", MPV_FORMAT_FLAG)
            mpv_observe_property(handle, 4, "paused-for-cache", MPV_FORMAT_FLAG)
            mpv_observe_property(handle, 5, "track-list", MPV_FORMAT_NONE)
            mpv_observe_property(handle, 6, "eof-reached", MPV_FORMAT_FLAG)

            let box = MPVWakeupBox(engine: self)
            self.wakeupBox = box
            self.mpv = handle

            mpv_set_wakeup_callback(handle, { ctx in
                guard let ctx else { return }
                let box = Unmanaged<MPVWakeupBox>.fromOpaque(ctx).takeUnretainedValue()
                box.engine?.scheduleEventDrain()
            }, Unmanaged.passUnretained(box).toOpaque())
        }
    }

    // MARK: - Event Processing Loop

    func scheduleEventDrain() {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, !self.eventDrainScheduled else { return }
            self.eventDrainScheduled = true
            self.drainEventsLocked()
            self.eventDrainScheduled = false
        }
    }

    private func drainEventsLocked() {
        while !isShuttingDown, let handle = mpv {
            guard let eventPtr = mpv_wait_event(handle, 0) else { break }
            let event = eventPtr.pointee
            if event.event_id == MPV_EVENT_NONE {
                break
            }

            switch event.event_id {
            case MPV_EVENT_SHUTDOWN:
                return

            case MPV_EVENT_FILE_LOADED:
                let tracks = readTrackListLocked(handle)
                let vidW = Int(getPropertyInt64(handle, "video-params/w") ?? getPropertyInt64(handle, "width") ?? 0)
                let vidH = Int(getPropertyInt64(handle, "video-params/h") ?? getPropertyInt64(handle, "height") ?? 0)
                let estFps = getPropertyDouble(handle, "estimated-vf-fps") ?? 0
                let containerFps = getPropertyDouble(handle, "container-fps") ?? 0
                let vidFps = containerFps >= 15.0 ? containerFps : (estFps >= 15.0 ? estFps : 0)
                let target = owner
                Task { @MainActor [weak target] in
                    target?.delegate?.mpvDidLoadFile()
                    if vidW > 0 || vidH > 0 || vidFps >= 15.0 {
                        target?.delegate?.mpvDidReconfigVideo(width: vidW, height: vidH, fps: vidFps)
                    }
                    target?.delegate?.mpvDidUpdateTracks(tracks)
                }

            case MPV_EVENT_VIDEO_RECONFIG:
                let vidW = Int(getPropertyInt64(handle, "video-params/w") ?? getPropertyInt64(handle, "width") ?? 0)
                let vidH = Int(getPropertyInt64(handle, "video-params/h") ?? getPropertyInt64(handle, "height") ?? 0)
                let estFps = getPropertyDouble(handle, "estimated-vf-fps") ?? 0
                let containerFps = getPropertyDouble(handle, "container-fps") ?? 0
                let vidFps = containerFps >= 15.0 ? containerFps : (estFps >= 15.0 ? estFps : 0)
                if vidW > 0 || vidH > 0 || vidFps >= 15.0 {
                    let target = owner
                    Task { @MainActor [weak target] in
                        target?.delegate?.mpvDidReconfigVideo(width: vidW, height: vidH, fps: vidFps)
                    }
                }

            case MPV_EVENT_END_FILE:
                if let dataPtr = event.data {
                    let endFile = dataPtr.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    switch endFile.reason {
                    case MPV_END_FILE_REASON_EOF:
                        let target = owner
                        Task { @MainActor [weak target] in
                            target?.delegate?.mpvDidReachEOF()
                        }
                    case MPV_END_FILE_REASON_ERROR:
                        let msg = mpv_error_string(endFile.error).map { String(cString: $0) } ?? "Lỗi phát luồng media"
                        dispatchFail(msg)
                    default:
                        break
                    }
                }

            case MPV_EVENT_PROPERTY_CHANGE:
                guard let dataPtr = event.data else { break }
                let prop = dataPtr.assumingMemoryBound(to: mpv_event_property.self).pointee
                guard let cName = prop.name else { break }
                let name = String(cString: cName)

                switch name {
                case "time-pos":
                    if prop.format == MPV_FORMAT_DOUBLE, let valPtr = prop.data {
                        let seconds = valPtr.assumingMemoryBound(to: Double.self).pointee
                        if seconds.isFinite && seconds >= 0 {
                            let target = owner
                            Task { @MainActor [weak target] in
                                target?.delegate?.mpvDidUpdateTime(seconds)
                            }
                        }
                    }

                case "duration":
                    if prop.format == MPV_FORMAT_DOUBLE, let valPtr = prop.data {
                        let seconds = valPtr.assumingMemoryBound(to: Double.self).pointee
                        if seconds.isFinite && seconds > 0 {
                            let target = owner
                            Task { @MainActor [weak target] in
                                target?.delegate?.mpvDidUpdateDuration(seconds)
                            }
                        }
                    }

                case "pause":
                    if prop.format == MPV_FORMAT_FLAG, let valPtr = prop.data {
                        let isPaused = valPtr.assumingMemoryBound(to: Int32.self).pointee != 0
                        let target = owner
                        Task { @MainActor [weak target] in
                            target?.delegate?.mpvDidChangePause(isPaused)
                        }
                    }

                case "paused-for-cache":
                    if prop.format == MPV_FORMAT_FLAG, let valPtr = prop.data {
                        let isBuffering = valPtr.assumingMemoryBound(to: Int32.self).pointee != 0
                        let target = owner
                        Task { @MainActor [weak target] in
                            target?.delegate?.mpvDidChangeBuffering(isBuffering)
                        }
                    }

                case "track-list":
                    let tracks = readTrackListLocked(handle)
                    let target = owner
                    Task { @MainActor [weak target] in
                        target?.delegate?.mpvDidUpdateTracks(tracks)
                    }

                case "eof-reached":
                    break

                default:
                    break
                }

            default:
                break
            }
        }
    }

    // MARK: - Playback Controls

    func loadURL(_ url: URL, startSeconds: Double, headers: [String]) {
        let mergedHeaders: [String]
        if headers.isEmpty {
            mergedHeaders = Self.defaultPlexHeaders
        } else {
            var seen = Set<String>()
            var combined: [String] = []
            for h in (Self.defaultPlexHeaders + headers) {
                let key = h.split(separator: ":").first.map { $0.lowercased().trimmingCharacters(in: .whitespaces) } ?? h
                if seen.insert(key).inserted {
                    combined.append(h)
                }
            }
            mergedHeaders = combined
        }

        let startValue = startSeconds > 0.5 ? String(format: "%.3f", startSeconds) : "none"
        let urlString = url.absoluteString

        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.setPropertyString(handle, "http-header-fields", mergedHeaders.joined(separator: ","))
            self.setPropertyString(handle, "start", startValue)
            self.setPropertyFlag(handle, "pause", false)
            self.runCommand(handle, ["loadfile", urlString, "replace"])
        }
    }

    func play() {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.setPropertyFlag(handle, "pause", false)
        }
    }

    func pause() {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.setPropertyFlag(handle, "pause", true)
        }
    }

    func togglePause() {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.runCommand(handle, ["cycle", "pause"])
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0.0, seconds)
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.runCommand(handle, ["seek", String(format: "%.3f", clamped), "absolute+keyframes"])
        }
    }

    func seekExact(to seconds: Double) {
        let clamped = max(0.0, seconds)
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.runCommand(handle, ["seek", String(format: "%.3f", clamped), "absolute+exact"])
        }
    }

    func seekRelative(_ delta: Double) {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.runCommand(handle, ["seek", String(format: "%.3f", delta), "relative+keyframes"])
        }
    }

    func setAudioTrack(id: Int) {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.setPropertyString(handle, "aid", "\(id)")
        }
    }

    func setSubtitleTrack(id: Int?) {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            if let id {
                self.setPropertyString(handle, "sid", "\(id)")
            } else {
                self.setPropertyString(handle, "sid", "no")
            }
        }
    }

    func addExternalSubtitle(url: URL, title: String, lang: String, select: Bool) {
        let safeTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Subtitle" : title
        let safeLang = lang.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "und" : lang
        let flag = select ? "select" : "auto"
        let urlString = url.absoluteString

        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.runCommand(handle, ["sub-add", urlString, flag, safeTitle, safeLang])
        }
    }

    func applySubtitleStyle(_ style: SubtitleStylePrefs, hudLiftPct: Double) {
        let effectiveBottomPct = max(0.0, max(style.posPct, hudLiftPct))
        let subPos = Int(max(50.0, min(100.0, (100.0 - effectiveBottomPct).rounded())))
        let clampedScale = max(0.5, min(2.5, style.scale))
        let colorHex = Self.normalizedMPVHex(style.colorHex)
        let alphaByte = Int((max(0.0, min(0.95, style.bgOpacity)) * 255.0).rounded())
        let backColor = String(format: "#%02X000000", alphaByte)
        let edgeStyle = style.edgeStyle.lowercased()

        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }

            self.setPropertyString(handle, "sub-pos", "\(subPos)")
            self.setPropertyString(handle, "sub-scale", String(format: "%.2f", clampedScale))
            self.setPropertyString(handle, "sub-color", colorHex)
            self.setPropertyString(handle, "sub-back-color", backColor)
            self.setPropertyString(
                handle,
                "sub-border-style",
                alphaByte > 0 ? "background-box" : "outline-and-shadow"
            )

            switch edgeStyle {
            case "shadow":
                self.setPropertyString(handle, "sub-border-size", "1.0")
                self.setPropertyString(handle, "sub-border-color", "#99000000")
                self.setPropertyString(handle, "sub-shadow-offset", "2.4")
                self.setPropertyString(handle, "sub-shadow-color", "#CC000000")
            case "none":
                self.setPropertyString(handle, "sub-border-size", "0")
                self.setPropertyString(handle, "sub-shadow-offset", "0")
            default: // "outline"
                self.setPropertyString(handle, "sub-border-size", "2.6")
                self.setPropertyString(handle, "sub-border-color", "#FF000000")
                self.setPropertyString(handle, "sub-shadow-offset", "0")
            }
        }
    }

    func setSubtitleDelay(_ seconds: Double) {
        let clamped = max(-30.0, min(30.0, seconds))
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.setPropertyDouble(handle, "sub-delay", clamped)
        }
    }

    func setAudioDelay(_ userOffsetSec: Double, outputLatencySec: Double) {
        let clampedUser = max(-2.0, min(2.0, userOffsetSec))
        let safeLatency = (outputLatencySec.isFinite && outputLatencySec > 0 && outputLatencySec < 1.5) ? outputLatencySec : 0.0
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            // `audiounit` already accounts for AVAudioSession.outputLatency internally in C;
            // only compensate outputLatency manually if fallback `avfoundation` is active (avoiding double compensation).
            let currentAO = (self.getPropertyString(handle, "current-ao") ?? "").lowercased()
            let effective = currentAO == "avfoundation" ? (clampedUser - safeLatency) : clampedUser
            self.setPropertyDouble(handle, "audio-delay", effective)
        }
    }

    func setSpeed(_ speed: Double) {
        let clamped = max(0.25, min(4.0, speed))
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            self.setPropertyDouble(handle, "speed", clamped)
        }
    }

    func setAspectMode(_ mode: VideoAspectMode) {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            switch mode {
            case .fit:
                self.setPropertyString(handle, "panscan", "0")
                self.setPropertyString(handle, "keepaspect", "yes")
            case .zoom:
                self.setPropertyString(handle, "panscan", "1.0")
                self.setPropertyString(handle, "keepaspect", "yes")
            case .stretch:
                self.setPropertyString(handle, "panscan", "0")
                self.setPropertyString(handle, "keepaspect", "no")
            }
        }
    }

    func applyMotionProfile(mode: PlaybackDisplayMode, displayHz: Double, matchFrameRateActive: Bool) {
        let clampedHz = (displayHz >= 23.0 && displayHz <= 125.0) ? displayHz : 60.0
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }
            switch mode {
            case .lock60Hz:
                // Smooth judder-free 23.976/24/25fps playback at fixed 60Hz on Apple Silicon Metal GPU
                self.setPropertyString(handle, "display-fps-override", String(format: "%.3f", clampedHz))
                self.setPropertyString(handle, "video-sync", "display-resample")
                self.setPropertyString(handle, "video-sync-max-video-change", "5")
                self.setPropertyString(handle, "tscale", "oversample")
                self.setPropertyFlag(handle, "interpolation", true)

            case .autoMatch:
                if matchFrameRateActive {
                    // Native 1:1 HDMI cadence via AVDisplayManager (24Hz / 50Hz for 25fps / 60Hz): zero resampling, zero interpolation
                    self.setPropertyFlag(handle, "interpolation", false)
                    self.setPropertyString(handle, "video-sync", "audio")
                    self.setPropertyString(handle, "display-fps-override", "0")
                } else {
                    // System "Match Frame Rate" is OFF on Apple TV -> keep smooth 60Hz oversample pacing instead of raw judder!
                    self.setPropertyString(handle, "display-fps-override", String(format: "%.3f", clampedHz))
                    self.setPropertyString(handle, "video-sync", "display-resample")
                    self.setPropertyString(handle, "video-sync-max-video-change", "5")
                    self.setPropertyString(handle, "tscale", "oversample")
                    self.setPropertyFlag(handle, "interpolation", true)
                }

            case .smooth60fps:
                // Server VAAPI already outputs 60fps: lock display clock without double interpolation
                self.setPropertyString(handle, "display-fps-override", String(format: "%.3f", clampedHz))
                self.setPropertyString(handle, "video-sync", "display-resample")
                self.setPropertyString(handle, "video-sync-max-video-change", "5")
                self.setPropertyFlag(handle, "interpolation", false)
            }
        }
    }

    func applyVideoQualityProfile(_ profile: VideoQualityProfile, is4K: Bool) {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShuttingDown, let handle = self.mpv else { return }

            // Native 4K Fast Path (Infuse-Grade Zero-Stall):
            // 4K content already matches the 4K panel 1:1 — strip heavy Vulkan/MoltenVK upscalers, deband & compute-peak shaders
            // so A15 GPU stays <3ms/frame (zero FIFO VSync drops on 4K 25fps/24fps/60fps HEVC!)
            if is4K {
                self.setPropertyString(handle, "scale", "bilinear")
                self.setPropertyString(handle, "cscale", "bilinear")
                self.setPropertyString(handle, "dscale", "bilinear")
                self.setPropertyFlag(handle, "correct-downscaling", false)
                self.setPropertyFlag(handle, "linear-downscaling", false)
                self.setPropertyFlag(handle, "sigmoid-upscaling", false)
                self.setPropertyFlag(handle, "deband", false)
                self.setPropertyString(handle, "dither-depth", "no")
                self.setPropertyFlag(handle, "hdr-compute-peak", false)
                self.setPropertyString(handle, "tone-mapping", "spline")
                return
            }

            // 1080p / 720p Content: engage crisp GPU upscaling tuned for A15 headroom
            switch profile {
            case .infuseSmooth:
                self.setPropertyString(handle, "scale", "spline36")
                self.setPropertyString(handle, "cscale", "bilinear")
                self.setPropertyString(handle, "dscale", "bilinear")
                self.setPropertyFlag(handle, "correct-downscaling", false)
                self.setPropertyFlag(handle, "linear-downscaling", false)
                self.setPropertyFlag(handle, "sigmoid-upscaling", false)
                self.setPropertyFlag(handle, "deband", false)
                self.setPropertyString(handle, "dither-depth", "auto")
                self.setPropertyFlag(handle, "hdr-compute-peak", false)
                self.setPropertyString(handle, "tone-mapping", "spline")

            case .cinema4K:
                self.setPropertyString(handle, "scale", "ewa_lanczossharp")
                self.setPropertyString(handle, "cscale", "spline36")
                self.setPropertyString(handle, "dscale", "mitchell")
                self.setPropertyFlag(handle, "correct-downscaling", true)
                self.setPropertyFlag(handle, "linear-downscaling", true)
                self.setPropertyFlag(handle, "sigmoid-upscaling", true)
                self.setPropertyFlag(handle, "deband", true)
                self.setPropertyString(handle, "deband-iterations", "1")
                self.setPropertyString(handle, "deband-threshold", "32")
                self.setPropertyString(handle, "deband-range", "16")
                self.setPropertyString(handle, "deband-grain", "4")
                self.setPropertyString(handle, "dither-depth", "auto")
                self.setPropertyFlag(handle, "hdr-compute-peak", true)
                self.setPropertyString(handle, "tone-mapping", "bt.2446a")

            case .standard:
                self.setPropertyString(handle, "scale", "bilinear")
                self.setPropertyString(handle, "cscale", "bilinear")
                self.setPropertyString(handle, "dscale", "bilinear")
                self.setPropertyFlag(handle, "correct-downscaling", false)
                self.setPropertyFlag(handle, "linear-downscaling", false)
                self.setPropertyFlag(handle, "sigmoid-upscaling", false)
                self.setPropertyFlag(handle, "deband", false)
                self.setPropertyString(handle, "dither-depth", "no")
                self.setPropertyFlag(handle, "hdr-compute-peak", false)
                self.setPropertyString(handle, "tone-mapping", "spline")
            }
        }
    }

    func queryStats(outputAudioChannels: Int, matchFrameRateEnabled: Bool, outputLatencyMs: Double) -> MPVPlaybackStats {
        let read: () -> MPVPlaybackStats = {
            guard !self.isShuttingDown, let handle = self.mpv else {
                return MPVPlaybackStats()
            }
            var stats = MPVPlaybackStats()
            stats.videoCodec = self.getPropertyString(handle, "video-codec") ?? ""
            stats.width = Int(self.getPropertyInt64(handle, "video-params/w") ?? self.getPropertyInt64(handle, "width") ?? 0)
            stats.height = Int(self.getPropertyInt64(handle, "video-params/h") ?? self.getPropertyInt64(handle, "height") ?? 0)
            let estFps = self.getPropertyDouble(handle, "estimated-vf-fps") ?? 0
            let containerFps = self.getPropertyDouble(handle, "container-fps") ?? 0
            stats.fps = containerFps >= 15.0 ? containerFps : (estFps > 1.0 ? estFps : containerFps)
            stats.displayFps = self.getPropertyDouble(handle, "display-fps") ?? 0
            stats.videoSync = self.getPropertyString(handle, "video-sync") ?? ""
            stats.interpolation = self.getPropertyFlag(handle, "interpolation") ?? false
            stats.tscale = self.getPropertyString(handle, "tscale") ?? ""
            stats.mistimedFrames = Int(self.getPropertyInt64(handle, "mistimed-frame-count") ?? 0)
            stats.hwdec = self.getPropertyString(handle, "hwdec-current") ?? "videotoolbox"
            stats.colorTrc = self.getPropertyString(handle, "video-params/gamma") ?? ""
            stats.audioCodec = self.getPropertyString(handle, "audio-codec-name") ?? ""
            stats.audioChannels = Int(self.getPropertyInt64(handle, "audio-params/channel-count") ?? 0)
            stats.outputAudioChannels = outputAudioChannels
            stats.sampleRate = Int(self.getPropertyInt64(handle, "audio-params/samplerate") ?? 0)
            stats.cacheSeconds = max(0, self.getPropertyDouble(handle, "demuxer-cache-duration") ?? 0)
            let voDropped = Int(self.getPropertyInt64(handle, "frame-drop-count") ?? 0)
            let decDropped = Int(self.getPropertyInt64(handle, "decoder-frame-drop-count") ?? 0)
            stats.droppedFrames = voDropped + decDropped
            let vBitrateBps = self.getPropertyDouble(handle, "video-bitrate") ?? 0
            stats.bitrateKbps = vBitrateBps > 0 ? Int((vBitrateBps / 1000.0).rounded()) : 0
            stats.scalerName = self.getPropertyString(handle, "scale") ?? ""
            stats.debandEnabled = self.getPropertyFlag(handle, "deband") ?? false
            stats.is4KFastPath = (stats.width >= 2560 || stats.height >= 1600) && stats.scalerName == "bilinear" && !stats.debandEnabled
            stats.audioDriver = self.getPropertyString(handle, "current-ao") ?? "audiounit"
            stats.matchFrameRateEnabled = matchFrameRateEnabled
            stats.avSyncMs = (self.getPropertyDouble(handle, "avsync") ?? 0.0) * 1000.0
            stats.outputLatencyMs = outputLatencyMs
            return stats
        }

        if DispatchQueue.getSpecific(key: Self.mpvQueueKey) != nil {
            return read()
        }
        return mpvQueue.sync(execute: read)
    }

    // MARK: - Thread-Safe Ordered Shutdown (Unregisters C callback BEFORE releasing wakeupBox)

    func shutdownSync() {
        let work = {
            guard !self.isShuttingDown || self.mpv != nil else { return }
            self.isShuttingDown = true
            if let handle = self.mpv {
                mpv_set_wakeup_callback(handle, nil, nil)
                for obsId: UInt64 in 1...6 {
                    mpv_unobserve_property(handle, obsId)
                }
                mpv_terminate_destroy(handle)
                self.mpv = nil
            }
            self.wakeupBox?.engine = nil
            self.wakeupBox = nil
            self.owner = nil
        }
        if DispatchQueue.getSpecific(key: Self.mpvQueueKey) != nil {
            work()
        } else {
            mpvQueue.sync(execute: work)
        }
    }

    // MARK: - Private libmpv Helpers

    private func dispatchFail(_ message: String) {
        let target = owner
        Task { @MainActor [weak target] in
            target?.delegate?.mpvDidFail(message: message)
        }
    }

    private func readTrackListLocked(_ handle: OpaquePointer) -> [MPVTrackItem] {
        guard let rawJSON = getPropertyString(handle, "track-list"),
              let data = rawJSON.data(using: .utf8),
              let entries = try? JSONDecoder().decode([MPVTrackListEntry].self, from: data) else {
            return []
        }

        return entries.compactMap { entry in
            guard let id = entry.id, let type = entry.type, !type.isEmpty else { return nil }
            return MPVTrackItem(
                id: id,
                type: type,
                title: entry.title ?? "",
                lang: entry.lang ?? "",
                codec: entry.codec ?? "",
                isExternal: entry.external ?? false,
                isDefault: entry.isDefault ?? false,
                isForced: entry.forced ?? false,
                isSelected: entry.selected ?? false
            )
        }
    }

    @discardableResult
    private func setOption(_ handle: OpaquePointer, _ name: String, _ value: String) -> Int32 {
        mpv_set_option_string(handle, name, value)
    }

    @discardableResult
    private func setPropertyString(_ handle: OpaquePointer, _ name: String, _ value: String) -> Int32 {
        mpv_set_property_string(handle, name, value)
    }

    @discardableResult
    private func setPropertyFlag(_ handle: OpaquePointer, _ name: String, _ value: Bool) -> Int32 {
        var flag: Int32 = value ? 1 : 0
        return mpv_set_property(handle, name, MPV_FORMAT_FLAG, &flag)
    }

    @discardableResult
    private func setPropertyDouble(_ handle: OpaquePointer, _ name: String, _ value: Double) -> Int32 {
        var val = value
        return mpv_set_property(handle, name, MPV_FORMAT_DOUBLE, &val)
    }

    private func getPropertyString(_ handle: OpaquePointer, _ name: String) -> String? {
        guard let cstr = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(cstr) }
        return String(cString: cstr)
    }

    private func getPropertyInt64(_ handle: OpaquePointer, _ name: String) -> Int64? {
        var val: Int64 = 0
        let status = mpv_get_property(handle, name, MPV_FORMAT_INT64, &val)
        return status >= 0 ? val : nil
    }

    private func getPropertyDouble(_ handle: OpaquePointer, _ name: String) -> Double? {
        var val: Double = 0
        let status = mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &val)
        return status >= 0 && val.isFinite ? val : nil
    }

    private func getPropertyFlag(_ handle: OpaquePointer, _ name: String) -> Bool? {
        var val: Int32 = 0
        let status = mpv_get_property(handle, name, MPV_FORMAT_FLAG, &val)
        return status >= 0 ? (val != 0) : nil
    }

    @discardableResult
    private func runCommand(_ handle: OpaquePointer, _ args: [String]) -> Int32 {
        var cArgs: [UnsafePointer<CChar>?] = args.map { str in
            guard let dup = strdup(str) else { return nil }
            return UnsafePointer<CChar>(dup)
        }
        cArgs.append(nil)
        defer {
            for ptr in cArgs {
                if let ptr {
                    free(UnsafeMutablePointer(mutating: ptr))
                }
            }
        }
        return mpv_command(handle, &cArgs)
    }

    private static func normalizedMPVHex(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        if cleaned.count == 6, UInt32(cleaned, radix: 16) != nil {
            return "#\(cleaned.uppercased())"
        }
        return "#FFFFFF"
    }
}

// MARK: - Weak CADisplayLink Proxy (Exact HDMI Refresh Rate Calibration: 59.94Hz vs 60.00Hz vs 50Hz)

private final class PFDisplayLinkProxy: NSObject {
    weak var target: MPVMetalViewController?

    init(target: MPVMetalViewController) {
        self.target = target
    }

    @objc func handleTick(_ link: CADisplayLink) {
        MainActor.assumeIsolated {
            target?.handleDisplayCalibrationTick(link)
        }
    }
}

// MARK: - MPV Metal View Controller (Pure @MainActor UIKit + MetalLayer + AVDisplayManager)

final class MPVMetalViewController: UIViewController {
    weak var delegate: MPVPlayerDelegate?

    private let metalLayer = PFMetalLayer()
    private let engine = MPVCoreEngine()
    private var didSetupMPV = false
    private var pendingDisplayCriteria: (mode: PlaybackDisplayMode, fps: Double, isHDR: Bool)?
    private var measuredDisplayHz: Double = Double(max(50, UIScreen.main.maximumFramesPerSecond))
    private var calibrationLink: CADisplayLink?
    private var calibrationIntervals: [CFTimeInterval] = []
    private var lastCalibrationTimestamp: CFTimeInterval = 0
    private var postSwitchRecalibrationTask: Task<Void, Never>?
    private var userAudioOffsetSec: Double = 0.0
    private var audioRouteObserver: NSObjectProtocol?

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        configureAudioSession()
        configureMetalLayer()
        setupMPVIfNeeded()

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.delegate?.mpvDidAttachController(self)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = view.bounds
        let scale = view.window?.screen.nativeScale ?? UIScreen.main.nativeScale
        if metalLayer.contentsScale != scale {
            metalLayer.contentsScale = scale
        }
        CATransaction.commit()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startDisplayHzCalibration()
        if let pending = pendingDisplayCriteria {
            applyDisplayCriteriaOnMain(mode: pending.mode, fps: pending.fps, isHDR: pending.isHDR)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        postSwitchRecalibrationTask?.cancel()
        postSwitchRecalibrationTask = nil
        stopDisplayHzCalibration()
        resetDisplayCriteriaOnMain()
    }

    deinit {
        engine.shutdownSync()
    }

    // MARK: - Audio Session & Metal Layer Setup

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
            let maxChannels = session.maximumOutputNumberOfChannels
            if maxChannels >= 8 {
                try? session.setPreferredOutputNumberOfChannels(8) // 7.1 uncompressed LPCM
            } else if maxChannels >= 6 {
                try? session.setPreferredOutputNumberOfChannels(6) // 5.1 uncompressed LPCM
            }
        } catch {
            // Non-fatal in simulator or restricted environments
        }
        if audioRouteObserver == nil {
            audioRouteObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let lat = AVAudioSession.sharedInstance().outputLatency
                    self.engine.setAudioDelay(self.userAudioOffsetSec, outputLatencySec: lat)
                }
            }
        }
    }

    private func configureMetalLayer() {
        metalLayer.frame = view.bounds.width > 1 && view.bounds.height > 1
            ? view.bounds
            : UIScreen.main.bounds
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.maximumDrawableCount = 2
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        if metalLayer.superlayer == nil {
            view.layer.addSublayer(metalLayer)
        }
    }

    private func setupMPVIfNeeded() {
        guard !didSetupMPV else { return }
        didSetupMPV = true
        let initialHz = Double(max(50, view.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond))
        measuredDisplayHz = initialHz
        let layerAddress = Int64(Int(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
        engine.setup(layerAddress: layerAddress, initialDisplayHz: initialHz, owner: self)
    }

    private func startDisplayHzCalibration() {
        stopDisplayHzCalibration()
        calibrationIntervals = []
        lastCalibrationTimestamp = 0
        let proxy = PFDisplayLinkProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(PFDisplayLinkProxy.handleTick(_:)))
        link.add(to: .main, forMode: .common)
        calibrationLink = link
    }

    private func stopDisplayHzCalibration() {
        calibrationLink?.invalidate()
        calibrationLink = nil
    }

    fileprivate func handleDisplayCalibrationTick(_ link: CADisplayLink) {
        let dt: CFTimeInterval
        if link.targetTimestamp > link.timestamp && (link.targetTimestamp - link.timestamp) > 0.005 {
            dt = link.targetTimestamp - link.timestamp
        } else if lastCalibrationTimestamp > 0 {
            dt = link.timestamp - lastCalibrationTimestamp
        } else {
            dt = 0
        }
        lastCalibrationTimestamp = link.timestamp

        if dt > 0.007 && dt < 0.05 {
            calibrationIntervals.append(dt)
        }
        guard calibrationIntervals.count >= 12 else { return }

        stopDisplayHzCalibration()
        let sorted = calibrationIntervals.sorted()
        let medianDt = sorted[sorted.count / 2]
        let rawHz = 1.0 / medianDt
        measuredDisplayHz = Self.snapToStandardHDMIHz(rawHz)

        let activeMode = pendingDisplayCriteria?.mode ?? .lock60Hz
        let matchActive = view.window?.avDisplayManager.isDisplayCriteriaMatchingEnabled ?? false
        engine.applyMotionProfile(mode: activeMode, displayHz: measuredDisplayHz, matchFrameRateActive: matchActive)
    }

    private static func snapToStandardHDMIHz(_ rawHz: Double) -> Double {
        let candidates: [Double] = [23.976, 24.0, 25.0, 29.97, 30.0, 50.0, 59.94, 60.0, 120.0]
        if let nearest = candidates.min(by: { abs($0 - rawHz) < abs($1 - rawHz) }),
           abs(nearest - rawHz) <= 0.12 {
            return nearest
        }
        return (rawHz >= 23.0 && rawHz <= 125.0) ? rawHz : 60.0
    }

    // MARK: - Public Playback Control API (delegated to non-isolated MPVCoreEngine)

    func loadURL(_ url: URL, startSeconds: Double, headers: [String] = []) {
        engine.loadURL(url, startSeconds: startSeconds, headers: headers)
    }

    func play() {
        engine.play()
    }

    func pause() {
        engine.pause()
    }

    func togglePause() {
        engine.togglePause()
    }

    func seek(to seconds: Double) {
        engine.seek(to: seconds)
    }

    func seekExact(to seconds: Double) {
        engine.seekExact(to: seconds)
    }

    func seekRelative(_ delta: Double) {
        engine.seekRelative(delta)
    }

    func setAudioTrack(id: Int) {
        engine.setAudioTrack(id: id)
    }

    func setSubtitleTrack(id: Int?) {
        engine.setSubtitleTrack(id: id)
    }

    func addExternalSubtitle(url: URL, title: String, lang: String, select: Bool) {
        engine.addExternalSubtitle(url: url, title: title, lang: lang, select: select)
    }

    func applySubtitleStyle(_ style: SubtitleStylePrefs, hudLiftPct: Double) {
        engine.applySubtitleStyle(style, hudLiftPct: hudLiftPct)
    }

    func setSubtitleDelay(_ seconds: Double) {
        engine.setSubtitleDelay(seconds)
    }

    func setAudioDelay(_ userOffsetSec: Double) {
        self.userAudioOffsetSec = userOffsetSec
        let lat = AVAudioSession.sharedInstance().outputLatency
        engine.setAudioDelay(userOffsetSec, outputLatencySec: lat)
    }

    func setSpeed(_ speed: Double) {
        engine.setSpeed(speed)
    }

    func setAspectMode(_ mode: VideoAspectMode) {
        engine.setAspectMode(mode)
    }

    func applyVideoQualityProfile(_ profile: VideoQualityProfile, is4K: Bool) {
        engine.applyVideoQualityProfile(profile, is4K: is4K)
    }

    func queryStats() -> MPVPlaybackStats {
        let session = AVAudioSession.sharedInstance()
        let outCh = session.outputNumberOfChannels
        let outLatMs = session.outputLatency * 1000.0
        let matchOn = view.window?.avDisplayManager.isDisplayCriteriaMatchingEnabled ?? false
        return engine.queryStats(outputAudioChannels: outCh, matchFrameRateEnabled: matchOn, outputLatencyMs: outLatMs)
    }

    // MARK: - tvOS 17+ AVDisplayManager (Match Frame Rate & Dynamic Range)

    func applyDisplayCriteria(mode: PlaybackDisplayMode, fps: Double, isHDR: Bool) {
        applyDisplayCriteriaOnMain(mode: mode, fps: fps, isHDR: isHDR)
    }

    private func applyDisplayCriteriaOnMain(mode: PlaybackDisplayMode, fps: Double, isHDR: Bool) {
        pendingDisplayCriteria = (mode, fps, isHDR)
        let matchEnabled = view.window?.avDisplayManager.isDisplayCriteriaMatchingEnabled ?? false
        engine.applyMotionProfile(mode: mode, displayHz: measuredDisplayHz, matchFrameRateActive: matchEnabled)

        guard let window = view.window else { return }
        let dm = window.avDisplayManager

        switch mode {
        case .lock60Hz:
            // Keep smooth 60Hz output (zero HDMI black blink), while STILL activating native HDR10/BT.2020 on 4K TV when content is HDR!
            if isHDR,
               dm.isDisplayCriteriaMatchingEnabled,
               !dm.isDisplayModeSwitchInProgress,
               let desc = Self.makeVideoFormatDescription(isHDR: true) {
                let targetHz = Float((measuredDisplayHz >= 50.0 && measuredDisplayHz <= 120.0) ? measuredDisplayHz : 60.0)
                dm.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: targetHz, formatDescription: desc)
            } else {
                dm.preferredDisplayCriteria = nil
            }

        case .smooth60fps:
            dm.preferredDisplayCriteria = nil

        case .autoMatch:
            guard dm.isDisplayCriteriaMatchingEnabled, !dm.isDisplayModeSwitchInProgress else { return }
            // Pass exact content FPS (23.976 -> 24Hz, 25.0 -> Apple TV auto frame-doubles to 50Hz on Samsung 4K TV, 29.97/30 -> 60Hz)
            let targetFps: Float = (fps >= 15.0 && fps <= 120.0) ? Float(fps) : 23.976
            if let desc = Self.makeVideoFormatDescription(isHDR: isHDR) {
                dm.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: targetFps, formatDescription: desc)
                schedulePostSwitchRecalibration()
            }
        }
    }

    private func schedulePostSwitchRecalibration() {
        postSwitchRecalibrationTask?.cancel()
        postSwitchRecalibrationTask = Task { @MainActor [weak self] in
            // Wait for HDMI mode handshake (60Hz -> 50Hz/24Hz) to settle, then re-measure true display Hz
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard let self, !Task.isCancelled else { return }
            self.startDisplayHzCalibration()
        }
    }

    private func resetDisplayCriteriaOnMain() {
        pendingDisplayCriteria = nil
        guard let window = view.window else { return }
        window.avDisplayManager.preferredDisplayCriteria = nil
    }

    private static func makeVideoFormatDescription(isHDR: Bool) -> CMVideoFormatDescription? {
        let extensions: [CFString: Any]
        if isHDR {
            extensions = [
                kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020,
                kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
                kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_2020
            ]
        } else {
            extensions = [
                kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
                kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2
            ]
        }

        var desc: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCMVideoCodecType_HEVC,
            width: 3840,
            height: 2160,
            extensions: extensions as CFDictionary,
            formatDescriptionOut: &desc
        )
        return status == noErr ? desc : nil
    }

    // MARK: - Clean Shutdown

    func shutdown() {
        if let obs = audioRouteObserver {
            NotificationCenter.default.removeObserver(obs)
            audioRouteObserver = nil
        }
        postSwitchRecalibrationTask?.cancel()
        postSwitchRecalibrationTask = nil
        stopDisplayHzCalibration()
        resetDisplayCriteriaOnMain()
        engine.shutdownSync()
    }
}

// MARK: - SwiftUI Bridge

struct MPVMetalPlayerView: UIViewControllerRepresentable {
    let coordinator: PlayerViewModel

    func makeUIViewController(context: Context) -> MPVMetalViewController {
        let vc = MPVMetalViewController()
        vc.delegate = coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: MPVMetalViewController, context: Context) {
        uiViewController.delegate = coordinator
    }

    static func dismantleUIViewController(_ uiViewController: MPVMetalViewController, coordinator: Void) {
        uiViewController.shutdown()
    }
}
