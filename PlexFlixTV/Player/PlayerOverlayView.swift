import SwiftUI
import UIKit

// MARK: - Native UIKit Siri Remote Capture Bridge (Clickpad Arrows + Hold-Seek + Touchpad Swipes)

private enum PFRemoteDirection {
    case left, right, up, down
}

private final class PFRemoteFocusableView: UIView {
    var captureEnabled: Bool = true
    override var canBecomeFocused: Bool { captureEnabled }
}

private final class PFPlayerRemoteCaptureController: UIViewController, UIGestureRecognizerDelegate {
    var isCaptureActive: Bool = true {
        didSet {
            captureView.captureEnabled = isCaptureActive
            captureView.isUserInteractionEnabled = isCaptureActive
            if !isCaptureActive {
                stopRepeatTimer()
            } else if oldValue != isCaptureActive {
                requestFocusNow()
            }
        }
    }

    var isPausedForScrub: Bool = false

    var onDirection: ((PFRemoteDirection) -> Void)?
    var onSelect: (() -> Void)?
    var onScrubBegin: (() -> Void)?
    var onScrubChange: ((CGFloat, CGFloat) -> Void)?
    var onScrubEnd: ((CGFloat) -> Void)?

    private let captureView = PFRemoteFocusableView()
    private var horizontalPan: UIPanGestureRecognizer?
    private var swipeLeft: UISwipeGestureRecognizer?
    private var swipeRight: UISwipeGestureRecognizer?
    private var lastPressDate: Date = .distantPast
    private var repeatDelayWorkItem: DispatchWorkItem?
    private var repeatTimer: Timer?
    private var heldDirection: PFRemoteDirection?

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        isCaptureActive ? [captureView] : []
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        captureView.backgroundColor = .clear
        captureView.frame = view.bounds
        captureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        captureView.captureEnabled = isCaptureActive
        captureView.isUserInteractionEnabled = isCaptureActive
        view.addSubview(captureView)

        // Continuous analog Siri Remote touchpad scrubbing when PAUSED (Apple TV+ / Infuse feel)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleTouchpadPan(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        pan.delegate = self
        captureView.addGestureRecognizer(pan)
        horizontalPan = pan

        let directions: [UISwipeGestureRecognizer.Direction] = [.left, .right, .up, .down]
        for dir in directions {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))
            swipe.direction = dir
            swipe.delegate = self
            if dir == .left {
                swipeLeft = swipe
            } else if dir == .right {
                swipeRight = swipe
            }
            captureView.addGestureRecognizer(swipe)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if isCaptureActive {
            requestFocusNow()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopRepeatTimer()
    }

    var isCaptureFocused: Bool {
        captureView.isFocused
    }

    func requestFocusNow() {
        guard isCaptureActive else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCaptureActive else { return }
            self.setNeedsFocusUpdate()
            self.updateFocusIfNeeded()
        }
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard isCaptureActive else { return false }

        if gestureRecognizer === horizontalPan {
            // Only engage continuous analog scrub when PAUSED and thumb moves clearly horizontally
            // (never hijack vertical swipe-down to open Control Menu!)
            guard isPausedForScrub else { return false }
            let vel = (gestureRecognizer as? UIPanGestureRecognizer)?.velocity(in: captureView) ?? .zero
            return abs(vel.x) > 15 && abs(vel.x) >= abs(vel.y) * 1.4
        }

        if gestureRecognizer === swipeLeft || gestureRecognizer === swipeRight {
            // While paused, horizontal continuous pan owns touchpad scrubbing cleanly
            return !isPausedForScrub
        }

        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    @objc private func handleTouchpadPan(_ gesture: UIPanGestureRecognizer) {
        guard isCaptureActive, isPausedForScrub else { return }
        // Ignore pan immediately after a physical clickpad press
        if Date().timeIntervalSince(lastPressDate) < 0.14 { return }

        let translation = gesture.translation(in: captureView)
        let velocity = gesture.velocity(in: captureView)

        switch gesture.state {
        case .began:
            onScrubBegin?()
        case .changed:
            onScrubChange?(translation.x, velocity.x)
        case .ended, .cancelled, .failed:
            onScrubEnd?(velocity.x)
        default:
            break
        }
    }

    @objc private func handleSwipe(_ gesture: UISwipeGestureRecognizer) {
        guard isCaptureActive, gesture.state == .ended else { return }
        // Prevent duplicate dispatch if a physical clickpad press fired within 140ms
        if Date().timeIntervalSince(lastPressDate) < 0.14 { return }
        switch gesture.direction {
        case .left:
            if !isPausedForScrub { onDirection?(.left) }
        case .right:
            if !isPausedForScrub { onDirection?(.right) }
        case .up:
            onDirection?(.up)
        case .down:
            onDirection?(.down)
        default:
            break
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isCaptureActive else {
            super.pressesBegan(presses, with: event)
            return
        }

        var handled = false
        for press in presses {
            switch press.type {
            case .leftArrow:
                lastPressDate = Date()
                onDirection?(.left)
                startHorizontalHoldRepeat(.left)
                handled = true
            case .rightArrow:
                lastPressDate = Date()
                onDirection?(.right)
                startHorizontalHoldRepeat(.right)
                handled = true
            case .upArrow:
                lastPressDate = Date()
                onDirection?(.up)
                handled = true
            case .downArrow:
                lastPressDate = Date()
                onDirection?(.down)
                handled = true
            case .select:
                lastPressDate = Date()
                onSelect?()
                handled = true
            default:
                break
            }
        }

        if !handled {
            super.pressesBegan(presses, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            switch press.type {
            case .leftArrow, .rightArrow:
                stopRepeatTimer()
                handled = isCaptureActive
            case .upArrow, .downArrow, .select:
                handled = isCaptureActive
            default:
                break
            }
        }
        if !handled {
            super.pressesEnded(presses, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        stopRepeatTimer()
        super.pressesCancelled(presses, with: event)
    }

    private func startHorizontalHoldRepeat(_ direction: PFRemoteDirection) {
        stopRepeatTimer()
        heldDirection = direction
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isCaptureActive, self.heldDirection == direction else { return }
            self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isCaptureActive, self.heldDirection == direction else {
                        self?.stopRepeatTimer()
                        return
                    }
                    self.lastPressDate = Date()
                    self.onDirection?(direction)
                }
            }
        }
        repeatDelayWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: work)
    }

    private func stopRepeatTimer() {
        heldDirection = nil
        repeatDelayWorkItem?.cancel()
        repeatDelayWorkItem = nil
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}

private struct PFPlayerRemoteCaptureView: UIViewControllerRepresentable {
    let isCaptureActive: Bool
    let isPausedForScrub: Bool
    let onDirection: (PFRemoteDirection) -> Void
    let onSelect: () -> Void
    let onScrubBegin: () -> Void
    let onScrubChange: (CGFloat, CGFloat) -> Void
    let onScrubEnd: (CGFloat) -> Void

    func makeUIViewController(context: Context) -> PFPlayerRemoteCaptureController {
        let vc = PFPlayerRemoteCaptureController()
        vc.isCaptureActive = isCaptureActive
        vc.isPausedForScrub = isPausedForScrub
        vc.onDirection = onDirection
        vc.onSelect = onSelect
        vc.onScrubBegin = onScrubBegin
        vc.onScrubChange = onScrubChange
        vc.onScrubEnd = onScrubEnd
        return vc
    }

    func updateUIViewController(_ vc: PFPlayerRemoteCaptureController, context: Context) {
        vc.isPausedForScrub = isPausedForScrub
        vc.onDirection = onDirection
        vc.onSelect = onSelect
        vc.onScrubBegin = onScrubBegin
        vc.onScrubChange = onScrubChange
        vc.onScrubEnd = onScrubEnd
        if vc.isCaptureActive != isCaptureActive {
            vc.isCaptureActive = isCaptureActive
        } else if isCaptureActive && !vc.isCaptureFocused {
            vc.requestFocusNow()
        }
    }
}

// MARK: - Full-Screen Apple TV 4K Cinema Player View

struct PlayerScreenView: View {
    let launch: ActivePlaybackLaunch
    let onClose: () -> Void

    @StateObject private var vm: PlayerViewModel
    @Environment(\.scenePhase) private var scenePhase

    private enum PlayerFocusTarget: Hashable {
        case videoCanvas
        case dismissMenuUp
        case playPauseBtn
        case subBtn
        case audioBtn
        case episodesBtn
        case nextEpMenuBtn
        case optionsBtn
        case nextEpPlayBtn
        case nextEpCancelBtn
        case errorRetryBtn
    }

    @FocusState private var focusTarget: PlayerFocusTarget?
    @State private var lastMenuFocus: PlayerFocusTarget = .subBtn

    init(launch: ActivePlaybackLaunch, onClose: @escaping () -> Void) {
        self.launch = launch
        self.onClose = onClose
        _vm = StateObject(wrappedValue: PlayerViewModel(launch: launch))
    }

    private var isCanvasCaptureActive: Bool {
        vm.activeSheet == nil
            && !vm.showControlMenu
            && !vm.showNextEpisodeCountdown
            && vm.errorMessage == nil
    }

    var body: some View {
        ZStack {
            // Layer 0: Dual-Engine Cinema Canvas (Apple Native AVPlayer OS-Sync default, libmpv fallback/option)
            Color.black.ignoresSafeArea()
            if vm.activeEngine == .appleNative {
                AppleNativePlayerView(coordinator: vm)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            } else {
                MPVMetalPlayerView(coordinator: vm)
                    .ignoresSafeArea()
            }

            // Native UIKit Siri Remote Capture Surface (Clickpad arrows + Continuous Analog Touchpad Scrub when paused!)
            PFPlayerRemoteCaptureView(
                isCaptureActive: isCanvasCaptureActive,
                isPausedForScrub: !vm.isPlaying,
                onDirection: { dir in
                    handleCanvasDirection(dir)
                },
                onSelect: {
                    handleCanvasSelect()
                },
                onScrubBegin: {
                    vm.beginTouchpadScrub()
                },
                onScrubChange: { dx, vx in
                    vm.updateTouchpadScrub(translationX: dx, velocityX: vx)
                },
                onScrubEnd: { vx in
                    vm.endTouchpadScrub(velocityX: vx)
                }
            )
            .ignoresSafeArea()
            .focused($focusTarget, equals: .videoCanvas)
            .allowsHitTesting(isCanvasCaptureActive)
            .zIndex(1)

            // Layer 0.5: Cinema WebVTT & Native PGS/VobSub Bitmap Subtitle Renderer for Apple Native AVPlayer
            if vm.activeEngine == .appleNative {
                if let activeBitmap = vm.activeBitmapSubtitle {
                    CinemaBitmapSubtitleOverlayView(
                        bitmap: activeBitmap,
                        videoAspectRatio: vm.effectiveVideoAspectRatio,
                        aspectMode: vm.aspectMode,
                        hudLiftPct: vm.currentSubtitleHudLiftPct
                    )
                    .ignoresSafeArea()
                    .zIndex(4)
                }
                let displaySubText: String? = {
                    if let active = vm.activeSubtitleText, !active.isEmpty {
                        return active
                    }
                    if vm.showSubtitleStyleOverlay && vm.activeBitmapSubtitle == nil {
                        return "Phụ đề xem trước · PlexFlix Cinema"
                    }
                    return nil
                }()
                if let subText = displaySubText {
                    CinemaSubtitleOverlayView(
                        text: subText,
                        style: vm.subStyle,
                        hudLiftPct: vm.currentSubtitleHudLiftPct
                    )
                    .ignoresSafeArea()
                    .zIndex(4)
                }
            }

            // Subtle bottom-weighted backdrop ONLY when Layer 3 Control Menu is explicitly open
            if vm.showControlMenu && !vm.showSubtitleStyleOverlay {
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.28),
                        Color.black.opacity(0.08),
                        Color.black.opacity(0.82)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(5)
            }

            // Layer 1: Subtle Top Title Banner (auto-fades 2.5s; hidden while live Subtitle Customizer is open)
            if vm.showTopBanner && !vm.showSubtitleStyleOverlay {
                VStack(spacing: 0) {
                    topBannerView
                    Spacer()
                }
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(10)
            }

            // Ultra-minimal floating Quick-Seek pill while actively playing (NO scrub bar popup!)
            if let quickText = vm.quickSeekBadgeText, !vm.showSubtitleStyleOverlay {
                VStack {
                    Text(quickText)
                        .font(.system(size: 28, weight: .heavy))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .padding(.horizontal, 30)
                        .padding(.vertical, 14)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5))
                        .shadow(color: Color.black.opacity(0.6), radius: 18, y: 6)
                        .padding(.top, 52)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                .zIndex(15)
            }

            // Transient Player Toast (route fallback, mode switch, seek interval saved)
            if let msg = vm.toastMessage, vm.errorMessage == nil {
                VStack {
                    Text(msg)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 12)
                        .background(PFTheme.bgElevated.opacity(0.92), in: Capsule(style: .continuous))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1.2))
                        .shadow(color: Color.black.opacity(0.5), radius: 14, y: 6)
                        .padding(.top, vm.showTopBanner ? 116 : 46)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(16)
            }

            // Stats for Nerds HUD (top-left monospace translucent card)
            if vm.showStats && !vm.showSubtitleStyleOverlay {
                VStack {
                    HStack {
                        statsHudView
                            .padding(.top, 118)
                            .padding(.leading, 56)
                        Spacer()
                    }
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(18)
            }

            // Center State Indicator (Pause 76x76 badge, 0.5s Play pulse, or 700ms-delayed Buffering pill)
            if vm.activeSheet == nil && !vm.showControlMenu && vm.errorMessage == nil {
                centerIndicatorView
                    .allowsHitTesting(false)
                    .zIndex(20)
            }

            // Skip Intro / Skip Credits Floating Glass Pill (bottom-right above scrub strip)
            if let marker = vm.activeSkipMarker,
               vm.activeSheet == nil,
               !vm.showNextEpisodeCountdown,
               vm.errorMessage == nil {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        skipMarkerPill(marker)
                            .padding(.trailing, 64)
                            .padding(.bottom, vm.showControlMenu ? 210 : (vm.showScrubStrip ? 148 : 84))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
                .zIndex(25)
            }

            // Layer 2 (Scrub Strip + 280x158 Thumbnail Preview) & Layer 3 (Control Menu)
            if (vm.showScrubStrip || vm.showControlMenu) && !vm.showSubtitleStyleOverlay && vm.errorMessage == nil {
                VStack(spacing: 0) {
                    Spacer()
                    bottomHudStack
                }
                .ignoresSafeArea(edges: .bottom)
                .disabled(vm.activeSheet != nil)
                .transition(.opacity)
                .zIndex(30)
            }

            // Next Episode 10s Countdown Card (bottom-right)
            if vm.showNextEpisodeCountdown, vm.activeSheet == nil, let nextEp = vm.resolvedNextEpisode {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        nextEpisodeCountdownCard(nextEp)
                            .padding(.trailing, 64)
                            .padding(.bottom, 64)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .zIndex(40)
            }

            // Active Overlay Sheet / Top-Anchored Live Subtitle Customizer
            if let sheet = vm.activeSheet {
                activeSheetOverlay(sheet)
                    .transition(.opacity)
                    .zIndex(50)
            }

            // Error Recovery Overlay
            if let err = vm.errorMessage {
                errorRecoveryOverlay(err)
                    .transition(.opacity)
                    .zIndex(60)
            }
        }
        .animation(.easeOut(duration: 0.18), value: vm.showTopBanner)
        .animation(.easeOut(duration: 0.18), value: vm.showScrubStrip)
        .animation(.easeOut(duration: 0.16), value: vm.isPausedScrubbing)
        .animation(.easeOut(duration: 0.18), value: vm.showControlMenu)
        .animation(.easeOut(duration: 0.15), value: vm.quickSeekBadgeText)
        .animation(.easeOut(duration: 0.16), value: vm.playPulseIcon)
        .animation(.easeOut(duration: 0.18), value: vm.isBuffering)
        .animation(.easeOut(duration: 0.18), value: vm.activeSheet)
        .animation(.easeOut(duration: 0.2), value: vm.showNextEpisodeCountdown)
        .onPlayPauseCommand {
            if vm.activeSheet == nil || vm.showSubtitleStyleOverlay {
                vm.togglePlayPause()
            }
        }
        .onExitCommand {
            handleExitCommand()
        }
        .onAppear {
            vm.refreshIdleTimer()
            DispatchQueue.main.async {
                focusTarget = .videoCanvas
            }
        }
        .onChange(of: vm.showControlMenu) { _, isOpen in
            DispatchQueue.main.async {
                if isOpen {
                    focusTarget = .subBtn
                    lastMenuFocus = .subBtn
                } else if isCanvasCaptureActive {
                    focusTarget = .videoCanvas
                }
            }
        }
        .onChange(of: vm.showNextEpisodeCountdown) { _, isShowing in
            DispatchQueue.main.async {
                if isShowing {
                    focusTarget = .nextEpPlayBtn
                } else if isCanvasCaptureActive {
                    focusTarget = .videoCanvas
                }
            }
        }
        .onChange(of: vm.errorMessage) { _, err in
            DispatchQueue.main.async {
                if err != nil {
                    focusTarget = .errorRetryBtn
                } else if isCanvasCaptureActive {
                    focusTarget = .videoCanvas
                }
            }
        }
        .onChange(of: focusTarget) { oldTarget, newTarget in
            if newTarget == .dismissMenuUp && vm.showControlMenu && vm.activeSheet == nil {
                let cameFromMenuBar: Bool = {
                    switch oldTarget {
                    case .playPauseBtn, .subBtn, .audioBtn, .episodesBtn, .nextEpMenuBtn, .optionsBtn:
                        return true
                    default:
                        return false
                    }
                }()
                if cameFromMenuBar {
                    vm.closeControlMenu()
                    DispatchQueue.main.async {
                        focusTarget = .videoCanvas
                    }
                } else {
                    DispatchQueue.main.async {
                        focusTarget = lastMenuFocus
                    }
                }
                return
            }
            if vm.showControlMenu && vm.activeSheet == nil {
                switch newTarget {
                case .playPauseBtn, .subBtn, .audioBtn, .episodesBtn, .nextEpMenuBtn, .optionsBtn:
                    if let t = newTarget { lastMenuFocus = t }
                    vm.scheduleControlMenuAutoHide()
                default:
                    break
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                if vm.isPlaying {
                    vm.togglePlayPause()
                }
                UIApplication.shared.isIdleTimerDisabled = false
            } else if phase == .active {
                vm.refreshIdleTimer()
            }
        }
        .onDisappear {
            vm.stopAndExit()
        }
    }

    // MARK: - Siri Remote Handlers

    private func handleCanvasSelect() {
        if vm.isPausedScrubbing {
            vm.commitPausedScrub(andResume: true)
            return
        }
        if vm.isPlaying && vm.activeSkipMarker != nil {
            vm.skipActiveMarker()
            return
        }
        vm.togglePlayPause()
    }

    private func handleCanvasDirection(_ direction: PFRemoteDirection) {
        switch direction {
        case .left:
            vm.handleHorizontalSeek(forward: false)
        case .right:
            vm.handleHorizontalSeek(forward: true)
        case .down:
            vm.openControlMenu()
        case .up:
            vm.flashTopBanner(durationSec: 2.5)
        }
    }

    private func handleExitCommand() {
        if vm.activeSheet != nil {
            let returnTarget = lastMenuFocus
            vm.closeActiveSheet()
            DispatchQueue.main.async {
                if vm.showControlMenu {
                    focusTarget = returnTarget
                } else if isCanvasCaptureActive {
                    focusTarget = .videoCanvas
                }
            }
            return
        }
        if vm.showNextEpisodeCountdown {
            vm.cancelNextEpisodeCountdown()
            DispatchQueue.main.async { focusTarget = .videoCanvas }
            return
        }
        if vm.showControlMenu {
            vm.closeControlMenu()
            DispatchQueue.main.async { focusTarget = .videoCanvas }
            return
        }
        if vm.isPausedScrubbing {
            // Plex / Netflix behavior: Back while scrubbing snaps cleanly back to original paused position instead of exiting!
            vm.cancelPausedScrub()
            DispatchQueue.main.async { focusTarget = .videoCanvas }
            return
        }
        vm.stopAndExit()
        onClose()
    }

    // MARK: - Layer 1: Top Title Banner

    private var topBannerView: some View {
        HStack(alignment: .center, spacing: 18) {
            Text(vm.playbackInfo.displayTitle)
                .font(.system(size: 36, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .shadow(color: Color.black.opacity(0.75), radius: 8, y: 2)

            if vm.is4KContent {
                Text("4K")
                    .font(.system(size: 18, weight: .black))
                    .foregroundColor(PFTheme.gold)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(PFTheme.gold.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(PFTheme.gold.opacity(0.65), lineWidth: 1.2))
            }

            if let hdr = vm.hdrBadgeLabel {
                Text(hdr)
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 1.2))
            }

            Text(vm.displayMode.shortLabel)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(vm.displayMode == .smooth60fps ? PFTheme.gold : PFTheme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.45), in: Capsule(style: .continuous))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 1))

            Spacer()
        }
        .padding(.top, 46)
        .padding(.horizontal, 64)
        .padding(.bottom, 54)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.68), Color.black.opacity(0.22), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Stats for Nerds HUD

    private var statsHudView: some View {
        let ver = vm.currentVersion
        let container = (ver?.container ?? "MKV").uppercased()
        let vCodec = !vm.stats.videoCodec.isEmpty ? vm.stats.videoCodec.uppercased() : (ver?.videoCodec.uppercased() ?? "HEVC")
        let width = vm.stats.width > 0 ? vm.stats.width : (ver?.videoStreams.first?.width ?? 0)
        let height = vm.stats.height > 0 ? vm.stats.height : (ver?.videoStreams.first?.height ?? 0)
        let fps = vm.displayMode == .smooth60fps ? 60.0 : vm.sourceFPS
        let hdrText = vm.hdrBadgeLabel ?? (!vm.stats.colorTrc.isEmpty ? vm.stats.colorTrc.uppercased() : "SDR")
        let bitrateStr = vm.stats.bitrateKbps > 0 ? String(format: " · %.1f Mbps", Double(vm.stats.bitrateKbps) / 1000.0) : ""
        let aCodec = !vm.stats.audioCodec.isEmpty ? vm.stats.audioCodec.uppercased() : (ver?.audioCodec.uppercased() ?? "AUDIO")
        let aCh = vm.stats.audioChannels > 0 ? vm.stats.audioChannels : (ver?.audioChannels ?? 2)
        let aSr = vm.stats.sampleRate > 0 ? "\(vm.stats.sampleRate)Hz" : "48000Hz"
        let isAppleNative = vm.activeEngine == .appleNative
        let hwdecStr = isAppleNative
            ? "Apple AVFoundation (VideoToolbox)"
            : (vm.stats.hwdec.isEmpty ? "VideoToolbox" : "VideoToolbox (\(vm.stats.hwdec))")

        let modeHeader: String
        let modeColor: Color
        if isAppleNative {
            modeHeader = "● \(vm.activeStreamRouteLabel.uppercased()) · OS HARDWARE A/V SYNC"
            modeColor = PFTheme.green
        } else if vm.useCompatRemuxFallback {
            modeHeader = "● COMPAT STREAM (1080p H.264 Fallback)"
            modeColor = PFTheme.amber
        } else if vm.displayMode == .smooth60fps {
            modeHeader = "● 60FPS SMOOTH MOTION (VAAPI 60Hz)"
            modeColor = PFTheme.gold
        } else {
            modeHeader = "● \(vm.activeStreamRouteLabel.uppercased()) · \(vm.displayMode.shortLabel)"
            modeColor = PFTheme.green
        }

        let syncModeStr = vm.stats.videoSync.isEmpty ? (vm.displayMode == .autoMatch ? "audio" : "display-resample") : vm.stats.videoSync
        let dispHz = vm.stats.displayFps > 1.0 ? vm.stats.displayFps : 60.0
        let interpStr = vm.stats.interpolation
            ? "GPU \(vm.stats.tscale.isEmpty ? "oversample" : vm.stats.tscale) ON"
            : "OFF"
        let matchTag = vm.stats.matchFrameRateEnabled ? "MatchHz: BẬT" : "MatchHz: TẮT"
        let motionLine = isAppleNative
            ? String(format: "Sync: Apple OS Hardware Lip-Sync @ %.2fHz (%@)", dispHz, matchTag)
            : String(format: "Motion: %@ · Interp: %@ @ %.2fHz (%@ · Mistimed: %d)", syncModeStr, interpStr, dispHz, matchTag, vm.stats.mistimedFrames)
        let scalerStr = vm.stats.scalerName.isEmpty ? (vm.is4KContent ? "bilinear" : "spline36") : vm.stats.scalerName
        let fastTag = isAppleNative
            ? "Apple Native Zero-Transcode fMP4 (Chuẩn Infuse)"
            : (vm.stats.is4KFastPath ? "⚡ 4K Fast Path (Chuẩn Infuse)" : "\(vm.videoQualityProfile.shortLabel) (\(scalerStr)\(vm.stats.debandEnabled ? " + Deband" : ""))")
        let qualityLine = "Pipeline: \(fastTag)"
        let outChLabel = vm.stats.outputAudioChannels >= 8 ? "7.1" : (vm.stats.outputAudioChannels >= 6 ? "5.1" : "\(max(2, vm.stats.outputAudioChannels))ch")
        let aoLabel = vm.stats.audioDriver.isEmpty ? "audiounit" : vm.stats.audioDriver
        let syncLine = isAppleNative
            ? String(format: "Audio: %@ · %dch · %@ → %@ [%@] · A-V: OS Auto · OutLat: %.0fms", aCodec, aCh, aSr, outChLabel, aoLabel, vm.stats.outputLatencyMs)
            : String(format: "Audio: %@ · %dch · %@ → %@ LPCM [%@] · A-V: %+.0fms · OutLat: %.0fms", aCodec, aCh, aSr, outChLabel, aoLabel, vm.stats.avSyncMs, vm.stats.outputLatencyMs)

        return VStack(alignment: .leading, spacing: 6) {
            Text(modeHeader)
                .foregroundColor(modeColor)
                .fontWeight(.bold)
            Text("Display: \(vm.displayMode.shortLabel) | Server: \(vm.playbackInfo.serverName) (\(container))")
            Text("Video Decoder: \(hwdecStr)")
            Text(String(format: "Video: %@ · %dx%d @ %.2ffps (%@)%@", vCodec, width, height, fps, hdrText, bitrateStr))
            Text(motionLine)
                .foregroundColor(vm.stats.interpolation ? PFTheme.gold : PFTheme.textPrimary.opacity(0.95))
            Text(qualityLine)
                .foregroundColor(vm.stats.is4KFastPath ? PFTheme.green : PFTheme.nas)
            Text(syncLine)
            Text(String(format: "Buffer: %.1fs | Cache: 256MiB | Dropped: %d", vm.stats.cacheSeconds, vm.stats.droppedFrames))
            Text("Sub: \(vm.subtitleStyleSummary) (HDR 150nits) | Plex Sync: \(vm.lastSyncLabel)")
        }
        .font(.system(size: 18, weight: .medium, design: .monospaced))
        .foregroundColor(PFTheme.textPrimary.opacity(0.95))
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(PFTheme.bgTerminal.opacity(0.84), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.2)
        )
        .shadow(color: Color.black.opacity(0.6), radius: 18, y: 6)
    }

    // MARK: - Center Indicator (Pause Badge / Play Pulse / Delayed Buffering)

    @ViewBuilder
    private var centerIndicatorView: some View {
        if vm.isBuffering && vm.isPlaying {
            HStack(spacing: 16) {
                ProgressView()
                    .tint(PFTheme.accent)
                Text("Đang tải…")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 16)
            .background(.ultraThinMaterial, in: Capsule(style: .continuous))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 1.2))
            .shadow(color: Color.black.opacity(0.55), radius: 20, y: 6)
        } else if let pulse = vm.playPulseIcon {
            Image(systemName: pulse)
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 76, height: 76)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().fill(Color.black.opacity(0.35)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5))
                .shadow(color: Color.black.opacity(0.55), radius: 20, y: 6)
        } else if !vm.isPlaying && !vm.isPausedScrubbing {
            Image(systemName: "pause.fill")
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 76, height: 76)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().fill(Color.black.opacity(0.35)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5))
                .shadow(color: Color.black.opacity(0.55), radius: 20, y: 6)
        }
    }

    // MARK: - Skip Intro / Skip Credits Pill

    @ViewBuilder
    private func skipMarkerPill(_ marker: MarkerInfo) -> some View {
        let title = marker.type == "intro" ? "Bỏ qua Intro →" : "Bỏ qua Credits →"
        let pillLabel = HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 24, weight: .bold))
            if !vm.showControlMenu {
                Text("OK")
                    .font(.system(size: 16, weight: .black))
                    .foregroundColor(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.92), in: Capsule())
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 26)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.38), lineWidth: 1.8)
        )
        .shadow(color: Color.black.opacity(0.6), radius: 18, y: 6)

        if vm.showControlMenu {
            Button {
                vm.skipActiveMarker()
            } label: {
                pillLabel
            }
            .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 14, horizontalPadding: 0, verticalPadding: 0))
        } else {
            // Non-focusable visual cue while videoCanvas owns focus (Select triggers skipActiveMarker!)
            pillLabel
                .allowsHitTesting(false)
        }
    }

    // MARK: - Layer 2 (Scrub Strip + Thumbnail Preview) & Layer 3 (Control Menu)

    private var bottomHudStack: some View {
        let dur = max(1.0, vm.durationSec)
        let displayPos = min(dur, max(0.0, vm.effectiveDisplayTimeSec))
        let remaining = max(0.0, dur - displayPos)
        let fraction = CGFloat(min(1.0, max(0.0, displayPos / dur)))

        return VStack(spacing: 0) {
            // Netflix-style 280x158 Floating Scrub Thumbnail Preview Card (ONLY while paused-scrubbing!)
            if vm.isPausedScrubbing {
                GeometryReader { geo in
                    let cardW: CGFloat = 280
                    let usableW = max(1, geo.size.width - cardW)
                    let targetX = min(usableW, max(0, geo.size.width * fraction - cardW / 2))

                    scrubThumbnailCard
                        .offset(x: targetX)
                }
                .frame(height: 204)
                .padding(.horizontal, 64)
                .padding(.bottom, 10)
                .transition(.opacity)
            }

            // Timeline Strip (Netflix-red progress bar + elapsed / -remaining)
            VStack(spacing: 12) {
                HStack(spacing: 24) {
                    Text(PFFormat.clock(displayPos))
                        .font(.system(size: 24, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .frame(minWidth: 94, alignment: .leading)

                    GeometryReader { geo in
                        let trackW = max(1, geo.size.width)
                        let fillW = trackW * fraction
                        let anchorFraction = CGFloat(min(1.0, max(0.0, vm.currentTimeSec / dur)))
                        let anchorX = trackW * anchorFraction
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.24))
                                .frame(height: 6)

                            Capsule(style: .continuous)
                                .fill(PFTheme.accent)
                                .frame(width: max(6, fillW), height: 6)

                            // Original paused position anchor tick while scrubbing (Plex / Apple TV+ style)
                            if vm.isPausedScrubbing {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.65))
                                    .frame(width: 4, height: 14)
                                    .offset(x: max(0, min(trackW - 4, anchorX - 2)))
                            }

                            Circle()
                                .fill(Color.white)
                                .frame(width: 18, height: 18)
                                .shadow(color: Color.black.opacity(0.65), radius: 6, y: 2)
                                .offset(x: max(0, min(trackW - 18, fillW - 9)))
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 22)

                    Text("-\(PFFormat.clock(remaining))")
                        .font(.system(size: 24, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(PFTheme.textSecondary)
                        .frame(minWidth: 104, alignment: .trailing)
                }
                .padding(.horizontal, 64)

                // Subtle hint when paused & controlMenu is closed
                if !vm.showControlMenu {
                    Text(vm.isPausedScrubbing ? "OK để nhảy tới đoạn này · Back để quay lại vị trí cũ" : "Vuốt trái/phải để tua mượt · ↓ Tùy chọn")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.64))
                        .padding(.bottom, 10)
                }
            }
            .padding(.top, 26)
            .padding(.bottom, vm.showControlMenu ? 14 : 26)

            // Layer 3: Clean Frosted Cinema Control Menu (4–5 buttons, ONLY on explicit Down)
            if vm.showControlMenu {
                // Invisible top focus strip: pressing Up from any Control Menu button cleanly closes the menu
                // without attaching .onMoveCommand to the HStack (so Left/Right clickpad presses stay 100% native!)
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 1)
                    .focusable(vm.activeSheet == nil)
                    .focused($focusTarget, equals: .dismissMenuUp)

                HStack(spacing: 18) {
                    Button {
                        vm.togglePlayPause()
                        vm.scheduleControlMenuAutoHide()
                    } label: {
                        Label(
                            vm.isPlaying ? "Tạm dừng" : "Tiếp tục",
                            systemImage: vm.isPlaying ? "pause.fill" : "play.fill"
                        )
                    }
                    .buttonStyle(CinemaPlayerPillButtonStyle())
                    .focused($focusTarget, equals: .playPauseBtn)

                    Button {
                        lastMenuFocus = .subBtn
                        vm.openSheet(.subtitles)
                    } label: {
                        Label("Phụ đề", systemImage: "captions.bubble.fill")
                    }
                    .buttonStyle(CinemaPlayerPillButtonStyle(isPrimary: true))
                    .focused($focusTarget, equals: .subBtn)

                    Button {
                        lastMenuFocus = .audioBtn
                        vm.openSheet(.audio)
                    } label: {
                        Label("Âm thanh", systemImage: "speaker.wave.2.fill")
                    }
                    .buttonStyle(CinemaPlayerPillButtonStyle())
                    .focused($focusTarget, equals: .audioBtn)

                    if vm.playbackInfo.seasonEpisodes.count > 1 {
                        Button {
                            lastMenuFocus = .episodesBtn
                            vm.openSheet(.episodes)
                        } label: {
                            Label("Tập phim", systemImage: "list.bullet.rectangle.fill")
                        }
                        .buttonStyle(CinemaPlayerPillButtonStyle())
                        .focused($focusTarget, equals: .episodesBtn)
                    }

                    if let nextEp = vm.resolvedNextEpisode {
                        Button {
                            vm.playNextEpisodeFromMenu()
                        } label: {
                            Label(
                                nextEp.episodeNum > 0 ? "Tập sau (E\(nextEp.episodeNum))" : "Tập sau",
                                systemImage: "forward.end.fill"
                            )
                        }
                        .buttonStyle(CinemaPlayerPillButtonStyle())
                        .focused($focusTarget, equals: .nextEpMenuBtn)
                    }

                    Button {
                        lastMenuFocus = .optionsBtn
                        vm.openSheet(.options)
                    } label: {
                        Label("Tuỳ chọn", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(CinemaPlayerPillButtonStyle())
                    .focused($focusTarget, equals: .optionsBtn)
                }
                .focusSection()
                .padding(.top, 8)
                .padding(.bottom, 42)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background {
            if !vm.showControlMenu {
                // Full-bleed bottom-only gradient when paused/scrubbing (ZERO full-screen dim!)
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.45), Color.black.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    private var scrubThumbnailCard: some View {
        let clock = PFFormat.clock(vm.scrubTargetSec)
        let caption = vm.scrubChapterTitle.map { "\(clock) · \($0)" } ?? clock
        let fallbackBackdrop = vm.playbackInfo.backdrop.isEmpty ? vm.playbackInfo.poster : vm.playbackInfo.backdrop

        return VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Color(hex: 0x101522)
                if let img = vm.scrubThumbImage {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        CachedAsyncImage(urlString: fallbackBackdrop, maxPixelSize: 420, contentMode: .fill) {
                            Color(hex: 0x101522)
                        }
                        .opacity(0.45)
                        Color.black.opacity(0.28)
                        VStack(spacing: 6) {
                            Text(clock)
                                .font(.system(size: 32, weight: .black))
                                .monospacedDigit()
                                .foregroundColor(.white)
                            if let delta = vm.scrubDeltaText {
                                Text(delta)
                                    .font(.system(size: 18, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundColor(PFTheme.gold)
                            }
                            if vm.scrubThumbLoading {
                                ProgressView()
                                    .scaleEffect(0.7)
                                    .tint(.white.opacity(0.85))
                                    .padding(.top, 2)
                            }
                        }
                    }
                }

                if vm.scrubThumbImage != nil, let delta = vm.scrubDeltaText {
                    Text(delta)
                        .font(.system(size: 16, weight: .heavy))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.72), in: Capsule(style: .continuous))
                        .padding(8)
                }

                if vm.scrubThumbImage != nil && vm.scrubThumbRefining {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            ProgressView()
                                .scaleEffect(0.55)
                                .tint(.white)
                                .padding(6)
                                .background(Color.black.opacity(0.55), in: Circle())
                                .padding(8)
                        }
                    }
                }
            }
            .frame(width: 280, height: 158)
            .clipped()

            Text(caption)
                .font(.system(size: 19, weight: .bold))
                .monospacedDigit()
                .foregroundColor(.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(width: 280)
                .background(Color(hex: 0x0B0F1A).opacity(0.95))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.36), lineWidth: 1.8)
        )
        .shadow(color: Color.black.opacity(0.75), radius: 22, y: 10)
    }

    // MARK: - Next Episode 10s Countdown Card

    private func nextEpisodeCountdownCard(_ ep: EpisodeItem) -> some View {
        let code = String(format: "S%02dE%02d", ep.seasonNum, ep.episodeNum)
        let epTitle = ep.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Tập \(ep.episodeNum)"
            : ep.title

        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                CachedAsyncImage(urlString: ep.thumb, maxPixelSize: 420) {
                    PFTheme.posterFallback
                }
                .frame(width: 196, height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))

                VStack(alignment: .leading, spacing: 6) {
                    Text("TẬP TIẾP THEO")
                        .font(.system(size: 16, weight: .heavy))
                        .tracking(1.4)
                        .foregroundColor(PFTheme.gold)

                    Text("\(code) · \(epTitle)")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)

                    Text("Tự phát sau \(vm.nextEpisodeCountdownSec)s")
                        .font(.system(size: 20, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(PFTheme.textSecondary)
                }
            }

            // Countdown Progress Track
            GeometryReader { geo in
                let pct = CGFloat(max(0, min(10, 10 - vm.nextEpisodeCountdownSec))) / 10.0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule()
                        .fill(PFTheme.accent)
                        .frame(width: geo.size.width * pct)
                }
            }
            .frame(height: 5)

            HStack(spacing: 16) {
                Button {
                    vm.playNextEpisodeNow()
                } label: {
                    Label("Phát ngay", systemImage: "play.fill")
                }
                .buttonStyle(CinemaPrimaryButtonStyle(cornerRadius: 12, horizontalPadding: 26, verticalPadding: 13))
                .focused($focusTarget, equals: .nextEpPlayBtn)

                Button("Huỷ") {
                    vm.cancelNextEpisodeCountdown()
                }
                .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 12, horizontalPadding: 24, verticalPadding: 13))
                .focused($focusTarget, equals: .nextEpCancelBtn)
            }
        }
        .padding(26)
        .frame(width: 540)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(PFTheme.bgModal.opacity(0.55))
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5)
        )
        .shadow(color: Color.black.opacity(0.72), radius: 28, y: 12)
        .focusSection()
    }

    // MARK: - Error Recovery Overlay

    private func errorRecoveryOverlay(_ message: String) -> some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 26) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 52))
                    .foregroundColor(PFTheme.amber)

                Text("Không thể phát luồng hiện tại")
                    .font(.system(size: 34, weight: .black))
                    .foregroundColor(.white)

                Text(message)
                    .font(.system(size: 23, weight: .medium))
                    .foregroundColor(PFTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 780)

                HStack(spacing: 22) {
                    Button {
                        vm.retryCurrentStream()
                    } label: {
                        Label("Thử lại", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle())
                    .focused($focusTarget, equals: .errorRetryBtn)

                    Button {
                        vm.errorMessage = nil
                        vm.openControlMenu()
                        vm.openSheet(.options)
                    } label: {
                        Label("Đổi nguồn / Tuỳ chọn", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(CinemaGlassButtonStyle())

                    Button("Đóng") {
                        vm.stopAndExit()
                        onClose()
                    }
                    .buttonStyle(CinemaGlassButtonStyle(tint: PFTheme.textSecondary))
                }
            }
            .padding(50)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5))
            .shadow(color: Color.black.opacity(0.75), radius: 36, y: 12)
        }
        .focusSection()
    }

    // MARK: - Active Sheet Router

    @ViewBuilder
    private func activeSheetOverlay(_ sheet: PlayerActiveSheet) -> some View {
        switch sheet {
        case .subtitleStyle:
            LiveSubtitleCustomizerOverlay(vm: vm) {
                handleExitCommand()
            }

        case .subtitles:
            SubtitlePickerOverlay(vm: vm) {
                handleExitCommand()
            }

        case .audio:
            AudioPickerOverlay(vm: vm) {
                handleExitCommand()
            }

        case .episodes:
            EpisodesPickerOverlay(vm: vm) {
                handleExitCommand()
            }

        case .options:
            OptionsPickerOverlay(vm: vm) {
                handleExitCommand()
            }
        }
    }
}

// MARK: - Shared Frosted Modal Container (Apple TV Liquid Glass)

private struct PlayerGlassSheetContainer<Content: View>: View {
    let title: String
    let subtitle: String?
    let width: CGFloat
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.54)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 36, weight: .black))
                            .foregroundColor(.white)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 21, weight: .medium))
                                .foregroundColor(PFTheme.textMuted)
                        }
                    }
                    Spacer()
                    Button("Đóng") {
                        onClose()
                    }
                    .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 12, horizontalPadding: 22, verticalPadding: 11))
                }

                Divider()
                    .background(Color.white.opacity(0.14))

                content()
            }
            .padding(42)
            .frame(maxWidth: width, maxHeight: 880)
            .background(PFTheme.bgModal.opacity(0.94), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.5)
            )
            .shadow(color: Color.black.opacity(0.75), radius: 38, y: 14)
        }
        .focusSection()
        .onExitCommand {
            onClose()
        }
    }
}

// MARK: - Subtitle Picker Sheet

private struct SubtitlePickerOverlay: View {
    @ObservedObject var vm: PlayerViewModel
    let onClose: () -> Void

    @FocusState private var initialFocus: String?

    var body: some View {
        PlayerGlassSheetContainer(
            title: "Phụ đề",
            subtitle: "Hiển thị hiện tại: \(vm.subtitleStyleSummary)",
            width: 880,
            onClose: onClose
        ) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    // Top Quick Action: Live Subtitle Customizer (1 click!)
                    Button {
                        vm.openSheet(.subtitleStyle)
                    } label: {
                        HStack(spacing: 16) {
                            Image(systemName: "slider.horizontal.below.rectangle")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundColor(PFTheme.gold)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("⚙ Tuỳ chỉnh hiển thị & Lệch giờ…")
                                    .font(.system(size: 24, weight: .bold))
                                Text("Chỉnh vị trí letterbox, cỡ chữ, màu, nền & đồng bộ thời gian trực tiếp")
                                    .font(.system(size: 18, weight: .medium))
                                    .opacity(0.78)
                            }
                            Spacer()
                            Text(vm.subtitleStyleSummary)
                                .font(.system(size: 19, weight: .bold))
                                .monospacedDigit()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 20, weight: .bold))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(CinemaGlassButtonStyle(tint: .white, isSelected: true, activeFill: PFTheme.bgCard, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 18))
                    .focused($initialFocus, equals: "customizer")

                    // Turn Off Subtitles
                    Button {
                        vm.selectSubtitleOff()
                        onClose()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: vm.selectedSubtitleKey == "off" ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 24))
                                .foregroundColor(vm.selectedSubtitleKey == "off" ? PFTheme.green : PFTheme.textDim)
                            Text("Tắt phụ đề")
                                .font(.system(size: 24, weight: .semibold))
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(CinemaGlassButtonStyle(isSelected: vm.selectedSubtitleKey == "off", cornerRadius: 14, horizontalPadding: 24, verticalPadding: 16))
                    .focused($initialFocus, equals: "off")

                    if vm.resolvedSubtitleTracks.isEmpty {
                        Text("Không tìm thấy luồng phụ đề nào trong tệp media này.")
                            .font(.system(size: 21))
                            .foregroundColor(PFTheme.textMuted)
                            .padding(.vertical, 20)
                    } else {
                        ForEach(vm.resolvedSubtitleTracks) { track in
                            let isActive = vm.selectedSubtitleKey == track.id
                            Button {
                                vm.selectSubtitle(track)
                                onClose()
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 24))
                                        .foregroundColor(isActive ? PFTheme.green : PFTheme.textDim)
                                    Text(track.label)
                                        .font(.system(size: 23, weight: isActive ? .bold : .semibold))
                                        .lineLimit(2)
                                    Spacer()
                                    if !track.badge.isEmpty {
                                        Text(track.badge)
                                            .font(.system(size: 17, weight: .bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 5)
                                            .background(Color.white.opacity(0.12), in: Capsule())
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(CinemaGlassButtonStyle(isSelected: isActive, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 16))
                            .focused($initialFocus, equals: track.id)
                        }
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                initialFocus = "customizer"
            }
        }
    }
}

// MARK: - Audio Track Picker Sheet

private struct AudioPickerOverlay: View {
    @ObservedObject var vm: PlayerViewModel
    let onClose: () -> Void

    @FocusState private var focusedId: String?

    var body: some View {
        PlayerGlassSheetContainer(
            title: "Âm thanh",
            subtitle: "Chọn bản lồng tiếng / thuyết minh hoặc ngôn ngữ gốc",
            width: 840,
            onClose: onClose
        ) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if vm.resolvedAudioTracks.isEmpty {
                        Text("Chỉ có 1 luồng âm thanh mặc định.")
                            .font(.system(size: 22))
                            .foregroundColor(PFTheme.textMuted)
                            .padding(.vertical, 20)
                    } else {
                        ForEach(vm.resolvedAudioTracks) { track in
                            Button {
                                vm.selectAudio(track)
                                onClose()
                            } label: {
                                HStack(spacing: 14) {
                                    Image(
                                        systemName: track.isSelected
                                            ? "checkmark.circle.fill"
                                            : (track.isVietnameseDub ? "mic.fill" : "speaker.wave.2")
                                    )
                                    .font(.system(size: 24))
                                    .foregroundColor(
                                        track.isSelected
                                            ? PFTheme.green
                                            : (track.isVietnameseDub ? PFTheme.dub : PFTheme.textMuted)
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.label)
                                            .font(.system(size: 23, weight: track.isSelected || track.isVietnameseDub ? .bold : .semibold))
                                            .lineLimit(2)
                                        if track.requiresVersionSwitch {
                                            Text("Tự chuyển sang bản có luồng âm thanh này (giữ nguyên mốc đang xem)")
                                                .font(.system(size: 16, weight: .medium))
                                                .opacity(0.75)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if track.isVietnameseDub {
                                        Text("Thuyết minh")
                                            .font(.system(size: 16, weight: .heavy))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 5)
                                            .background(PFTheme.dub.opacity(0.45), in: Capsule())
                                    }
                                    if !track.detailBadge.isEmpty {
                                        Text(track.detailBadge)
                                            .font(.system(size: 17, weight: .bold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 5)
                                            .background(Color.white.opacity(0.12), in: Capsule())
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(CinemaGlassButtonStyle(isSelected: track.isSelected, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 16))
                            .focused($focusedId, equals: track.id)
                        }
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                focusedId = vm.resolvedAudioTracks.first(where: { $0.isSelected })?.id
                    ?? vm.resolvedAudioTracks.first?.id
            }
        }
    }
}

// MARK: - Season Episodes Switcher Sheet

private struct EpisodesPickerOverlay: View {
    @ObservedObject var vm: PlayerViewModel
    let onClose: () -> Void

    @FocusState private var focusedEpId: String?

    var body: some View {
        let eps = vm.playbackInfo.seasonEpisodes
        PlayerGlassSheetContainer(
            title: "Danh sách tập · Mùa \(max(1, vm.playbackInfo.seasonNum))",
            subtitle: "\(eps.count) tập — chọn để chuyển ngay",
            width: 1080,
            onClose: onClose
        ) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(eps) { ep in
                        let isCurrent = ep.ratingKey == vm.playbackInfo.ratingKey
                        Button {
                            if !isCurrent {
                                vm.switchToEpisode(ep)
                            } else {
                                onClose()
                            }
                        } label: {
                            HStack(spacing: 20) {
                                ZStack(alignment: .bottomLeading) {
                                    CachedAsyncImage(urlString: ep.thumb, maxPixelSize: 420) {
                                        PFTheme.posterFallback
                                    }
                                    .frame(width: 210, height: 118)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    if ep.computedProgress > 0.02 && !ep.watched {
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Rectangle().fill(Color.black.opacity(0.55))
                                                Rectangle()
                                                    .fill(PFTheme.accent)
                                                    .frame(width: geo.size.width * CGFloat(ep.computedProgress))
                                            }
                                        }
                                        .frame(height: 5)
                                    }
                                }
                                .frame(width: 210, height: 118)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 10) {
                                        Text(ep.displayHeading)
                                            .font(.system(size: 24, weight: .bold))
                                            .lineLimit(1)
                                        if isCurrent {
                                            Text("ĐANG PHÁT")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundColor(PFTheme.accentHover)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 4)
                                                .background(PFTheme.accent.opacity(0.20), in: Capsule())
                                                .overlay(Capsule().strokeBorder(PFTheme.accent.opacity(0.45), lineWidth: 1))
                                        } else if ep.watched {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundColor(PFTheme.green)
                                                .font(.system(size: 20))
                                        }
                                    }

                                    if let sum = ep.summary, !sum.isEmpty {
                                        Text(sum)
                                            .font(.system(size: 18))
                                            .opacity(0.76)
                                            .lineLimit(2)
                                    }

                                    HStack(spacing: 14) {
                                        if ep.durationMs > 0 {
                                            Text(PFFormat.duration(ep.durationMs))
                                                .font(.system(size: 17, weight: .semibold))
                                                .opacity(0.75)
                                        }
                                        if ep.is4k == true {
                                            Text("4K")
                                                .font(.system(size: 15, weight: .black))
                                                .foregroundColor(PFTheme.gold)
                                        }
                                    }
                                }
                                Spacer()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(CinemaGlassButtonStyle(isSelected: isCurrent, activeFill: PFTheme.bgCard, cornerRadius: 16, horizontalPadding: 18, verticalPadding: 14))
                        .focused($focusedEpId, equals: ep.id)
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                focusedEpId = eps.first(where: { $0.ratingKey == vm.playbackInfo.ratingKey })?.id
                    ?? eps.first?.id
            }
        }
    }
}

// MARK: - Unified Cinema Options Sheet

private struct OptionsPickerOverlay: View {
    @ObservedObject var vm: PlayerViewModel
    let onClose: () -> Void

    @FocusState private var focusedOption: String?

    var body: some View {
        PlayerGlassSheetContainer(
            title: "Tuỳ chọn phát",
            subtitle: "\(vm.playbackInfo.serverName) · \(vm.activeStreamRouteLabel)",
            width: 1180,
            onClose: onClose
        ) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 28) {
                    // 0. Playback Engine (Apple Native Infuse-grade OS hardware A/V sync vs MPV)
                    VStack(alignment: .leading, spacing: 12) {
                        let engineDesc = (vm.preferredEngine == .appleNative && vm.activeEngine == .mpv)
                            ? "Tự động dùng MPV cho nguồn hiện tại"
                            : vm.preferredEngine.title
                        sectionHeader("ĐỘNG CƠ PHÁT (TỰ ĐỘNG KHỚP TIẾNG)", value: engineDesc)
                        HStack(spacing: 14) {
                            ForEach(PlaybackEngineChoice.allCases) { choice in
                                Button(choice.shortLabel) {
                                    vm.setPlaybackEngine(choice)
                                }
                                .buttonStyle(CinemaChipButtonStyle(isSelected: vm.preferredEngine == choice))
                                .focused($focusedOption, equals: "engine:\(choice.rawValue)")
                            }
                        }
                    }

                    // 1. Display Mode (60Hz / Auto Hz / 60fps VAAPI)
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader("CHẾ ĐỘ MÀN HÌNH & TẦN SỐ QUÉT", value: vm.displayMode.title)
                        HStack(spacing: 14) {
                            ForEach(PlaybackDisplayMode.allCases) { mode in
                                Button(mode.shortLabel) {
                                    vm.setDisplayMode(mode)
                                }
                                .buttonStyle(CinemaChipButtonStyle(isSelected: vm.displayMode == mode))
                                .focused($focusedOption, equals: "mode:\(mode.rawValue)")
                            }
                        }
                    }

                    // 1B. Video Quality & GPU Pipeline (MPV shader-specific)
                    if vm.activeEngine == .mpv {
                        VStack(alignment: .leading, spacing: 12) {
                            sectionHeader("CHẤT LƯỢNG HÌNH ẢNH & PIPELINE 4K", value: vm.videoQualityProfile.title)
                            HStack(spacing: 14) {
                                ForEach(VideoQualityProfile.allCases) { profile in
                                    Button(profile.shortLabel) {
                                        vm.setVideoQualityProfile(profile)
                                    }
                                    .buttonStyle(CinemaChipButtonStyle(isSelected: vm.videoQualityProfile == profile))
                                }
                            }
                        }
                    }

                    // 2. Seek Intervals (Rewind / Fast-Forward)
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader("BƯỚC TUA NHANH KHI ĐANG PHÁT", value: "Lùi -\(vm.seekBackSec)s · Tới +\(vm.seekFwdSec)s")
                        HStack(spacing: 12) {
                            Text("Lùi:")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(PFTheme.textMuted)
                                .frame(width: 68, alignment: .leading)
                            ForEach(PlayerViewModel.seekBackPresets, id: \.self) { sec in
                                Button("-\(sec)s") {
                                    vm.setSeekIntervals(backSec: sec)
                                }
                                .buttonStyle(CinemaChipButtonStyle(isSelected: vm.seekBackSec == sec))
                            }
                        }
                        HStack(spacing: 12) {
                            Text("Tới:")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(PFTheme.textMuted)
                                .frame(width: 68, alignment: .leading)
                            ForEach(PlayerViewModel.seekFwdPresets, id: \.self) { sec in
                                Button("+\(sec)s") {
                                    vm.setSeekIntervals(fwdSec: sec)
                                }
                                .buttonStyle(CinemaChipButtonStyle(isSelected: vm.seekFwdSec == sec))
                            }
                        }
                    }

                    // 3. Playback Speed
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader("TỐC ĐỘ PHÁT", value: String(format: "%.2gx", vm.currentSpeed))
                        HStack(spacing: 12) {
                            ForEach(PlayerViewModel.speedPresets, id: \.self) { spd in
                                Button(String(format: "%.2gx", spd)) {
                                    vm.setSpeed(spd)
                                }
                                .buttonStyle(CinemaChipButtonStyle(isSelected: abs(vm.currentSpeed - spd) < 0.01))
                            }
                        }
                    }

                    // 3B. Audio/Video Lip-Sync (OS Auto on Apple Native, manual ±25ms / ±100ms on MPV)
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader("ĐỒNG BỘ ÂM THANH (A/V SYNC)", value: vm.formattedAudioOffsetLabel)
                        if vm.activeEngine == .appleNative {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundColor(PFTheme.green)
                                    .font(.system(size: 20, weight: .bold))
                                Text("Tự động cân chỉnh phần cứng bởi Apple TV (Wireless Audio Sync & HDMI)")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(PFTheme.textSecondary)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(PFTheme.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(PFTheme.green.opacity(0.32), lineWidth: 1)
                            )
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 12) {
                                    Button("-100ms") { vm.adjustAudioOffset(deltaSec: -0.100) }
                                        .buttonStyle(CinemaChipButtonStyle(isSelected: false))
                                    Button("-25ms") { vm.adjustAudioOffset(deltaSec: -0.025) }
                                        .buttonStyle(CinemaChipButtonStyle(isSelected: false))
                                    Button("0ms") { vm.setAudioOffset(0.0) }
                                        .buttonStyle(CinemaChipButtonStyle(isSelected: abs(vm.audioOffsetSec) < 0.001))
                                    Button("+25ms") { vm.adjustAudioOffset(deltaSec: 0.025) }
                                        .buttonStyle(CinemaChipButtonStyle(isSelected: false))
                                    Button("+100ms") { vm.adjustAudioOffset(deltaSec: 0.100) }
                                        .buttonStyle(CinemaChipButtonStyle(isSelected: false))
                                }
                                Text("Tự động lưu làm mặc định cho tất cả phim khi phát bằng MPV")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundColor(PFTheme.textMuted)
                            }
                        }
                    }

                    // 4. Aspect Ratio + Stats for Nerds + Live Subtitle Customizer
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader("KHUNG HÌNH & THÔNG SỐ KỸ THUẬT", value: nil)
                        HStack(spacing: 14) {
                            ForEach(VideoAspectMode.allCases) { mode in
                                Button(mode.label) {
                                    vm.setAspectMode(mode)
                                }
                                .buttonStyle(CinemaChipButtonStyle(isSelected: vm.aspectMode == mode))
                            }

                            Spacer(minLength: 16)

                            Button {
                                vm.toggleStats()
                            } label: {
                                Label(
                                    vm.showStats ? "Stats for Nerds: BẬT" : "Stats for Nerds: TẮT",
                                    systemImage: "waveform.path.ecg.rectangle"
                                )
                            }
                            .buttonStyle(CinemaChipButtonStyle(isSelected: vm.showStats))
                        }
                    }

                    // 5. Chapters (if present)
                    if !vm.playbackInfo.chapters.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            sectionHeader("CHƯƠNG (\(vm.playbackInfo.chapters.count))", value: nil)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(vm.playbackInfo.chapters) { chap in
                                        Button {
                                            vm.jumpToChapter(chap)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(chap.title.isEmpty ? "Chương" : chap.title)
                                                    .font(.system(size: 20, weight: .bold))
                                                    .lineLimit(1)
                                                Text(PFFormat.clock(Double(chap.startMs) / 1000.0))
                                                    .font(.system(size: 17, weight: .semibold))
                                                    .monospacedDigit()
                                                    .opacity(0.75)
                                            }
                                        }
                                        .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 12, horizontalPadding: 20, verticalPadding: 13))
                                    }
                                }
                                .padding(.vertical, 6)
                                .padding(.horizontal, 4)
                            }
                        }
                    }

                    // 6. Media Versions & Alternate Plex Servers (preserving playback position!)
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader("NGUỒN PHÁT & PHIÊN BẢN (GIỮ NGUYÊN VỊ TRÍ ĐANG XEM)", value: nil)
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(vm.playbackInfo.mediaVersions.enumerated()), id: \.offset) { idx, ver in
                                let isCurrent = idx == vm.activeVersionIndex
                                Button {
                                    vm.switchVersion(to: idx)
                                } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: isCurrent ? "checkmark.circle.fill" : (ver.isDubbedVersion ? "mic.fill" : "film"))
                                            .foregroundColor(isCurrent ? PFTheme.green : (ver.isDubbedVersion ? PFTheme.dub : PFTheme.textMuted))
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(ver.enrichedLabel)
                                                .font(.system(size: 22, weight: isCurrent || ver.isDubbedVersion ? .bold : .semibold))
                                                .lineLimit(1)
                                            let detailParts = [ver.audioLanguagesSummary, ver.fileName].filter { !$0.isEmpty }
                                            if !detailParts.isEmpty {
                                                Text(detailParts.joined(separator: " · "))
                                                    .font(.system(size: 16, weight: .medium))
                                                    .opacity(0.76)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        Text("\(ver.container.uppercased()) · \(PFFormat.bytes(ver.sizeBytes))")
                                            .font(.system(size: 18, weight: .semibold))
                                            .opacity(0.78)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(CinemaGlassButtonStyle(isSelected: isCurrent, cornerRadius: 14, horizontalPadding: 22, verticalPadding: 15))
                            }

                            ForEach(vm.playbackInfo.altServers) { alt in
                                Button {
                                    vm.switchToAltServer(alt)
                                } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: "server.rack")
                                            .foregroundColor(PFTheme.nas)
                                        Text("\(alt.serverName) · \(alt.sectionTitle)")
                                            .font(.system(size: 22, weight: .semibold))
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(alt.resolution) · \(alt.videoCodec.uppercased())")
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundColor(alt.is4k ? PFTheme.gold : PFTheme.textSecondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(CinemaGlassButtonStyle(cornerRadius: 14, horizontalPadding: 22, verticalPadding: 15))
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                focusedOption = "engine:\(vm.preferredEngine.rawValue)"
            }
        }
    }

    private func sectionHeader(_ title: String, value: String?) -> some View {
        HStack(spacing: 14) {
            Text(title)
                .font(.system(size: 17, weight: .heavy))
                .tracking(1.1)
                .foregroundColor(PFTheme.textMuted)
            if let value, !value.isEmpty {
                Text("·  \(value)")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(PFTheme.textSecondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Top-Anchored Live Subtitle Customizer Overlay (Unobstructed Bottom Letterbox Preview!)

private struct LiveSubtitleCustomizerOverlay: View {
    @ObservedObject var vm: PlayerViewModel
    let onClose: () -> Void

    @FocusState private var focusedChip: String?

    var body: some View {
        ZStack(alignment: .top) {
            // Ultra-light top-only gradient so bottom letterbox subtitle stays 100% live & crisp!
            LinearGradient(
                colors: [Color.black.opacity(0.32), Color.black.opacity(0.08), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 520)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack(alignment: .center) {
                    HStack(spacing: 12) {
                        Image(systemName: "captions.bubble.fill")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(PFTheme.gold)
                        Text("Tuỳ chỉnh phụ đề trực tiếp")
                            .font(.system(size: 28, weight: .black))
                            .foregroundColor(.white)
                        Text("Xem thay đổi trực tiếp ở đáy màn hình")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundColor(PFTheme.textSecondary)
                    }
                    Spacer()
                    Button("Xong") {
                        onClose()
                    }
                    .buttonStyle(CinemaPrimaryButtonStyle(cornerRadius: 12, horizontalPadding: 26, verticalPadding: 10))
                }

                // Row 1: Vị trí (1% Sát đáy .. 20% Rất cao)
                customizerRow(label: "Vị trí") {
                    ForEach(PlayerViewModel.subPosPresets, id: \.pct) { preset in
                        let selected = abs(vm.subStyle.posPct - preset.pct) < 0.5
                        Button(preset.label) {
                            vm.updateSubStyle { $0.posPct = preset.pct }
                        }
                        .buttonStyle(CinemaChipButtonStyle(isSelected: selected))
                        .focused($focusedChip, equals: "pos:\(preset.pct)")
                    }
                }

                // Row 2: Cỡ chữ (0.8x .. 1.8x)
                customizerRow(label: "Cỡ chữ") {
                    ForEach(PlayerViewModel.subScalePresets, id: \.scale) { preset in
                        let selected = abs(vm.subStyle.scale - preset.scale) < 0.03
                        Button(preset.label) {
                            vm.updateSubStyle { $0.scale = preset.scale }
                        }
                        .buttonStyle(CinemaChipButtonStyle(isSelected: selected))
                    }
                }

                // Row 3: Màu chữ
                customizerRow(label: "Màu chữ") {
                    ForEach(PlayerViewModel.subColorPresets, id: \.hex) { preset in
                        let selected = vm.subStyle.colorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                        Button {
                            vm.updateSubStyle { $0.colorHex = preset.hex }
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(Color(cssHex: preset.hex))
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(Color.black.opacity(0.4), lineWidth: 1))
                                Text(preset.label)
                            }
                        }
                        .buttonStyle(CinemaChipButtonStyle(isSelected: selected))
                    }
                }

                // Row 4: Độ mờ nền & Viền/Bóng
                customizerRow(label: "Nền mờ") {
                    ForEach(PlayerViewModel.subBgOpacityPresets, id: \.opacity) { preset in
                        let selected = abs(vm.subStyle.bgOpacity - preset.opacity) < 0.05
                        Button(preset.label) {
                            vm.updateSubStyle { $0.bgOpacity = preset.opacity }
                        }
                        .buttonStyle(CinemaChipButtonStyle(isSelected: selected))
                    }

                    Spacer().frame(width: 18)

                    Text("Viền:")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(PFTheme.textMuted)

                    ForEach(PlayerViewModel.subEdgePresets, id: \.style) { preset in
                        let selected = vm.subStyle.edgeStyle.lowercased() == preset.style
                        Button(preset.label) {
                            vm.updateSubStyle { $0.edgeStyle = preset.style }
                        }
                        .buttonStyle(CinemaChipButtonStyle(isSelected: selected))
                    }
                }

                // Row 5: Lệch giờ (-0.5s, -0.1s, 0s, +0.1s, +0.5s)
                customizerRow(label: "Lệch giờ") {
                    Button("-0.5s") { vm.adjustSubtitleOffset(deltaSec: -0.5) }
                        .buttonStyle(CinemaChipButtonStyle())
                    Button("-0.1s") { vm.adjustSubtitleOffset(deltaSec: -0.1) }
                        .buttonStyle(CinemaChipButtonStyle())
                    Button("0s (\(vm.formattedOffset(vm.subOffsetSec)))") {
                        vm.setSubtitleOffset(0.0)
                    }
                    .buttonStyle(CinemaChipButtonStyle(isSelected: abs(vm.subOffsetSec) < 0.05))
                    Button("+0.1s") { vm.adjustSubtitleOffset(deltaSec: 0.1) }
                        .buttonStyle(CinemaChipButtonStyle())
                    Button("+0.5s") { vm.adjustSubtitleOffset(deltaSec: 0.5) }
                        .buttonStyle(CinemaChipButtonStyle())
                }
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 24)
            .frame(maxWidth: 1560)
            .background(PFTheme.bgModal.opacity(0.86), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 1.4)
            )
            .shadow(color: Color.black.opacity(0.62), radius: 26, y: 10)
            .padding(.top, 26)
            .padding(.horizontal, 48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .focusSection()
        .onExitCommand {
            onClose()
        }
        .onAppear {
            DispatchQueue.main.async {
                let nearest = PlayerViewModel.subPosPresets.min(by: { abs($0.pct - vm.subStyle.posPct) < abs($1.pct - vm.subStyle.posPct) })?.pct ?? 1.0
                focusedChip = "pos:\(nearest)"
            }
        }
    }

    private func customizerRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(PFTheme.textSecondary)
                .frame(width: 102, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}
