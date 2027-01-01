import AVFoundation
import AVKit
import CoreMedia
import UIKit

@MainActor
protocol DisplayModeClient: AnyObject {
    /// The TV has started to change mode: no picture until it has settled.
    func displayModeSwitchStarted()
    /// Picture and sound have been back for a moment.
    func displayModeSettled()
}

/// What is needed from `AVDisplayManager`. The simulator has no TV to switch, so its tests use a stand-in.
@MainActor
protocol DisplayManaging: AnyObject {
    var isDisplayCriteriaMatchingEnabled: Bool { get }
    var isDisplayModeSwitchInProgress: Bool { get }
    var preferredDisplayCriteria: AVDisplayCriteria? { get set }
}

extension AVDisplayManager: DisplayManaging {}

/// The only place that changes the TV's refresh rate and dynamic range, and that knows when the TV is ready.
///
/// Opening a film moves the HDMI link from the Home Screen's mode to the film's (59.94 → 50 Hz, about 3 s).
/// A stream that starts while the link is still coming back can keep picture and sound apart until another
/// stream is opened, and changing the criteria in the middle of a switch leaves tvOS's "switch in progress"
/// flag on until the app is killed. Hence three rules:
///   1. the criteria never change while a switch is running,
///   2. nothing starts playing until the link has been quiet for a moment,
///   3. every switch is counted, so a player item can tell that it was opened before the last one.
@MainActor
final class DisplayModeCoordinator {
    static let shared = DisplayModeCoordinator()

    /// A switch is announced shortly after it is asked for; no announcement means the TV is already there.
    private static let announceSec = 0.6
    /// The sound path comes back later than tvOS says the switch is over. Films that started 2 s after the end of a
    /// switch were fine, those within half a second of it were not.
    private static let quietSec = 2.0
    /// The longest switch in the logs took 3.4 s. Past this, the end message was lost.
    private static let longestSwitchSec = 8.0
    /// A refresh rate that changed without any message: how long the rest of that switch may take.
    private static let unannouncedSwitchSec = 2.5
    private static let giveUpSec = 16.0

    weak var client: DisplayModeClient?

    /// +1 for every mode switch of the TV.
    private(set) var switchCount = 0

    private weak var window: UIWindow?
    private var matchedKey = ""
    private var writtenByPreset = false
    private var switchEndsBy: CFTimeInterval = 0
    private var lastEventAt: CFTimeInterval = -1_000
    private var expectedUntil: CFTimeInterval = 0
    private var flagIsStuck = false

    private var refreshHz = 0.0
    private var newRefreshHz = 0.0
    private var newRefreshTicks = 0

    private var settleTask: Task<Void, Never>?
    private var releaseTask: Task<Void, Never>?
    private var presetTask: Task<Void, Never>?
    private var backgroundId = UIBackgroundTaskIdentifier.invalid

    private var lastSound = ""
    private var trace: [String] = []
    private var traceStartedAt: CFTimeInterval = 0
    private var traceSound = ""

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: .AVDisplayManagerModeSwitchStart, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DisplayModeCoordinator.shared.switchStarted("start", lasting: Self.longestSwitchSec) }
        }
        center.addObserver(forName: .AVDisplayManagerModeSwitchEnd, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DisplayModeCoordinator.shared.switchEnded() }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DisplayModeCoordinator.shared.soundRouteChanged() }
        }
    }

    // MARK: - State

    private var manager: DisplayManaging? {
        #if targetEnvironment(simulator)
        if let standIn = StandInDisplay.shared { return standIn }
        #endif
        return window?.avDisplayManager
    }

    private var isSwitching: Bool { CACurrentMediaTime() < switchEndsBy }

    /// A switch is running, has been asked for, or has only just ended.
    var isUnsettled: Bool {
        let now = CACurrentMediaTime()
        return now < switchEndsBy || now < expectedUntil || now - lastEventAt < Self.quietSec
    }

    /// The TV already shows this film's mode and nothing has moved lately.
    func isReady(for key: String) -> Bool {
        !key.isEmpty && key == matchedKey && !isUnsettled
    }

    // MARK: - Asking for a mode

    /// Asks the TV for the film's own mode and comes back once picture and sound have settled there.
    func match(_ criteria: AVDisplayCriteria, key: String, in window: UIWindow) async {
        presetTask?.cancel()
        adopt(window)
        if manager?.isDisplayCriteriaMatchingEnabled == true { await write(criteria) }
        await settle()
        if !Task.isCancelled { matchedKey = key }
    }

    /// Starts the switch while the server is still opening the stream, for SDR films whose frame rate is known
    /// beforehand. `match` later compares it with what the stream itself asks for.
    func preset(refreshRate: Double, key: String, in window: UIWindow) {
        guard key != matchedKey, Self.standardRates.contains(where: { abs($0 - refreshRate) < 0.004 }),
              let criteria = Self.sdrCriteria(refreshRate: refreshRate) else { return }
        adopt(window)
        guard manager?.isDisplayCriteriaMatchingEnabled == true else { return }
        presetTask?.cancel()
        presetTask = Task { await self.write(criteria, isPreset: true) }
    }

    /// The film is closed: back to the Home Screen's mode, as soon as no switch is running.
    func release() {
        matchedKey = ""
        refreshHz = 0
        presetTask?.cancel()
        releaseTask?.cancel()
        releaseTask = Task { await self.write(nil) }
    }

    private func adopt(_ window: UIWindow) {
        self.window = window
        releaseTask?.cancel()
        releaseTask = nil
    }

    private func write(_ criteria: AVDisplayCriteria?, isPreset: Bool = false) async {
        checkFlag()
        while !Task.isCancelled, isSwitching || CACurrentMediaTime() < expectedUntil {
            await shortPause()
        }
        guard !Task.isCancelled, let manager else { return }
        let current = manager.preferredDisplayCriteria
        if criteria == nil && current == nil { return }
        if let criteria, let current, isSame(criteria, current, isPreset: isPreset) {
            if writtenByPreset && !isPreset { note("stream says " + Self.describe(criteria)) }
            return
        }
        note(criteria.map { (isPreset ? "preset " : "want ") + Self.describe($0) } ?? "release")
        writtenByPreset = isPreset
        manager.preferredDisplayCriteria = criteria
        expectedUntil = CACurrentMediaTime() + Self.announceSec
    }

    /// Comes back once the TV has been quiet for a moment; at once when nothing has happened lately.
    func settle() async {
        let begun = CACurrentMediaTime()
        while !Task.isCancelled, isUnsettled, CACurrentMediaTime() - begun < Self.giveUpSec {
            checkFlag()
            noteSound()
            await shortPause()
        }
    }

    private func shortPause() async {
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    // MARK: - What the TV does

    private func switchStarted(_ what: String, lasting limit: Double) {
        let now = CACurrentMediaTime()
        let isNew = !isSwitching
        switchEndsBy = max(switchEndsBy, now + limit)
        lastEventAt = now
        expectedUntil = 0
        note(what)
        if isNew {
            switchCount += 1
            client?.displayModeSwitchStarted()
        }
        armSettle()
    }

    private func switchEnded() {
        let now = CACurrentMediaTime()
        if !isSwitching, now - lastEventAt > Self.longestSwitchSec {    // its start was missed
            switchCount += 1
            client?.displayModeSwitchStarted()
        }
        switchEndsBy = 0
        expectedUntil = 0
        lastEventAt = now
        note("end")
        armSettle()
    }

    /// The HDMI sound output drops and comes back with the switch, sometimes after tvOS has called it over.
    private func soundRouteChanged() {
        if isUnsettled, !isSwitching { lastEventAt = CACurrentMediaTime() }
        if hasTrace { note("route") }
    }

    /// For an item that was made while the TV was still busy.
    func callClientWhenSettled() { armSettle() }

    private func armSettle() {
        settleTask?.cancel()
        settleTask = Task {
            await self.settle()
            guard !Task.isCancelled else { return }
            self.client?.displayModeSettled()
            // Two starts and one end leave the flag on for good. Remember that, or every film would wait for it.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, !self.isSwitching, self.manager?.isDisplayModeSwitchInProgress == true else { return }
            self.flagIsStuck = true
            self.note("flag stuck")
        }
    }

    /// Catches a switch whose start message was missed.
    private func checkFlag() {
        guard let manager else { return }
        guard manager.isDisplayModeSwitchInProgress else {
            flagIsStuck = false
            return
        }
        if !flagIsStuck, !isSwitching, CACurrentMediaTime() - lastEventAt > Self.longestSwitchSec {
            switchStarted("flag", lasting: Self.longestSwitchSec)
        }
    }

    /// Called with every refresh of the screen. tvOS moves to the new rate in the first half of a switch, so this
    /// also shows switches that were not announced.
    func noteRefresh(_ hz: Double) {
        guard hz > 10, abs(hz - refreshHz) > 0.015 else {
            newRefreshTicks = 0
            return
        }
        newRefreshTicks = abs(hz - newRefreshHz) < 0.015 ? newRefreshTicks + 1 : 1
        newRefreshHz = hz
        guard newRefreshTicks >= 3 else { return }
        newRefreshTicks = 0
        let isFirstReading = refreshHz == 0
        refreshHz = hz
        if isFirstReading { return }
        let label = String(format: "%.2fHz", hz)
        if isSwitching {
            note(label)
        } else {
            switchStarted(label, lasting: Self.unannouncedSwitchSec)
        }
    }

    // MARK: - Leaving and coming back

    /// tvOS returns the TV to the Home Screen's mode when the app leaves. If the app is frozen in the middle of
    /// that, the end message is lost and the flag stays on, so ask for a few more seconds.
    ///
    /// A flag that is on even then only goes away with the process. Without a film open, end it here, where nobody
    /// sees it, instead of leaving that to the user.
    func appDidEnterBackground(filmOpen: Bool) {
        guard manager != nil else { return }
        endBackgroundTime()
        backgroundId = UIApplication.shared.beginBackgroundTask(withName: "tv-mode") {
            MainActor.assumeIsolated { DisplayModeCoordinator.shared.endBackgroundTime() }
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await self.settle()
            var checks = 0
            while self.isFlagOnInBackground, checks < 20 {
                checks += 1
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            if !filmOpen, self.isFlagOnInBackground {
                await APIClient.shared.logClientEvent(event: "display_flag_stuck", detail: "ending the app in the background | " + self.takeTrace())
                if self.isFlagOnInBackground { exit(0) }
            }
            self.endBackgroundTime()
        }
    }

    private var isFlagOnInBackground: Bool {
        UIApplication.shared.applicationState == .background && manager?.isDisplayModeSwitchInProgress == true
    }

    private func endBackgroundTime() {
        guard backgroundId != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundId)
        backgroundId = .invalid
    }

    /// The app is back with a film open: tvOS now puts the TV into the film's mode again.
    func expectSwitch() {
        guard manager?.preferredDisplayCriteria != nil else { return }
        expectedUntil = CACurrentMediaTime() + 2 * Self.announceSec
    }

    // MARK: - Log

    var hasTrace: Bool { !trace.isEmpty }

    /// Keeps what happened and when: "+0.00 want 25.000/r0 snd=380ms/2ch, +0.11 start, +1.60 50.00Hz, +2.95 end".
    func note(_ what: String) {
        let now = CACurrentMediaTime()
        if trace.isEmpty { traceStartedAt = now }
        let sound = Self.soundState()
        trace.append(String(format: "+%.2f ", now - traceStartedAt) + what + (sound == traceSound ? "" : " snd=" + sound))
        traceSound = sound
        if trace.count > 24 { trace.removeFirst() }
    }

    /// The sound output's latency or channels have changed: still part of the same switch.
    func noteSound() {
        let sound = Self.soundState()
        guard sound != lastSound else { return }
        lastSound = sound
        if isUnsettled, !isSwitching { lastEventAt = CACurrentMediaTime() }
        if hasTrace, sound != traceSound { note("sound") }
    }

    func takeTrace() -> String {
        defer {
            trace = []
            traceSound = ""
        }
        return trace.joined(separator: ", ")
    }

    private static func soundState() -> String {
        let session = AVAudioSession.sharedInstance()
        return String(format: "%.0fms/%ldch", session.outputLatency * 1000.0, session.outputNumberOfChannels)
    }

    // MARK: - Criteria

    private static let standardRates: [Double] = [23.976, 24, 25, 29.97, 30, 50, 59.94, 60]

    private static func sdrCriteria(refreshRate: Double) -> AVDisplayCriteria? {
        let colour: [CFString: Any] = [
            kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
            kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2
        ]
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_HEVC, width: 1920, height: 1080,
                                       extensions: colour as CFDictionary, formatDescriptionOut: &format)
        return format.map { AVDisplayCriteria(refreshRate: Float(refreshRate), formatDescription: $0) }
    }

    /// `AVDisplayCriteria` shows neither its rate nor its range; both can be read as properties when they exist.
    private static func number(_ criteria: AVDisplayCriteria, _ name: String) -> Double? {
        guard criteria.responds(to: Selector(name)) else { return nil }
        return (criteria.value(forKey: name) as? NSNumber)?.doubleValue
    }

    static func describe(_ criteria: AVDisplayCriteria) -> String {
        guard let rate = number(criteria, "refreshRate") else { return "?" }
        return String(format: "%.3f/r%.0f", rate, number(criteria, "videoDynamicRange") ?? -1)
    }

    private func isSame(_ wanted: AVDisplayCriteria, _ current: AVDisplayCriteria, isPreset: Bool) -> Bool {
        guard wanted !== current else { return true }
        guard let rate = Self.number(wanted, "refreshRate"), let currentRate = Self.number(current, "refreshRate") else {
            return wanted.isEqual(current)
        }
        if isPreset || writtenByPreset {
            // A preset is always SDR, like the film it was made for: only the rate can differ. A stream that does
            // not say its rate keeps the one from the film's details.
            return rate == 0 || abs(rate - currentRate) < 0.005
        }
        return abs(rate - currentRate) < 0.005 && Self.number(wanted, "videoDynamicRange") == Self.number(current, "videoDynamicRange")
    }
}

#if targetEnvironment(simulator)
/// A TV for the UI tests: `PF_FAKE_DISPLAY=2.5` makes every mode switch take 2.5 s, with the messages tvOS sends and
/// with its fault, too (criteria that change during a switch leave the flag on for good).
@MainActor
private final class StandInDisplay: DisplayManaging {
    static let shared: StandInDisplay? = {
        guard let text = ProcessInfo.processInfo.environment["PF_FAKE_DISPLAY"], let seconds = Double(text) else { return nil }
        return StandInDisplay(seconds: seconds)
    }()

    private let seconds: Double
    private var running = 0
    private var faults = 0

    private init(seconds: Double) {
        self.seconds = seconds
        if let at = ProcessInfo.processInfo.environment["PF_FAKE_SWITCH_AT"].flatMap(Double.init) {
            Task {
                try? await Task.sleep(nanoseconds: UInt64(at * 1_000_000_000))
                self.run()
            }
        }
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if let tv = StandInDisplay.shared, tv.preferredDisplayCriteria != nil { tv.run() }
                }
            }
        }
    }

    var isDisplayCriteriaMatchingEnabled: Bool { true }
    var isDisplayModeSwitchInProgress: Bool { running + faults > 0 }
    var preferredDisplayCriteria: AVDisplayCriteria? { didSet { run() } }

    private func run() {
        if running > 0 { faults += 1 }
        running += 1
        Task {
            try? await Task.sleep(nanoseconds: 100_000_000)
            NotificationCenter.default.post(name: .AVDisplayManagerModeSwitchStart, object: nil)
            try? await Task.sleep(nanoseconds: UInt64(self.seconds * 1_000_000_000))
            self.running -= 1
            NotificationCenter.default.post(name: .AVDisplayManagerModeSwitchEnd, object: nil)
        }
    }
}
#endif
