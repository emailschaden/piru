// The Live Activity on Android (patch 0043 names this type as LiveActivityManager): the session
// as one ongoing notification (Skip/AndroidLiveSession.kt) instead of a Lock Screen card. It is
// started, updated and stopped by the same calls iOS's manager answers, and follows the same
// rules: the Automatic Live Activity setting governs only starting one when a session begins,
// a running one follows every change to the session, and the Start and Stop buttons work
// whatever that setting says.
//
// What it approximates: iOS draws the session's graph; the notification names the active doses,
// the phase that comes next and a countdown to it, which Android's chronometer keeps running
// between the app's updates. The app re-posts it at each phase boundary while it runs, and the
// notification removes itself when the last curve runs out. It carries no session to recover
// from, so a launch rebuilds the session from the journal, the authoritative source on iOS too.

import Foundation
import SkipBridge

@MainActor
@Observable
final class AndroidLiveActivityManager {
    static let shared = AndroidLiveActivityManager()
    static let backgroundTaskIdentifier = "com.piru.app.live-activity-refresh"

    /// The notification is on screen. Read from the system at launch, so one posted before a
    /// process death is still known to be running.
    private(set) var isLiveActivityRunning: Bool
    @ObservationIgnored private var updateTask: Task<Void, Never>?

    var isAutoStartEnabled: Bool {
        UserDefaults.standard.object(forKey: "liveActivityEnabled") as? Bool ?? false
    }

    private init() {
        isLiveActivityRunning = Self.kotlinIsShowing()
    }

    func recoverEntriesFromActivity() -> [(snapshot: DoseSnapshot, duration: DurationProfile?, tint: P3Color)]? {
        nil
    }

    func sessionDidChange() {
        let session = ActiveSessionManager.shared
        guard !session.activeEntries.isEmpty else {
            if isLiveActivityRunning { endSession() }
            return
        }
        if isLiveActivityRunning || isAutoStartEnabled {
            post()
        }
    }

    func resumeIfRunning() {
        isLiveActivityRunning = Self.kotlinIsShowing()
        let session = ActiveSessionManager.shared
        session.refresh()
        guard !session.activeEntries.isEmpty else {
            stopUpdateTimer()
            if isLiveActivityRunning { hide() }
            return
        }
        if isLiveActivityRunning { post() }
    }

    func startLiveActivity() {
        guard !ActiveSessionManager.shared.activeEntries.isEmpty else { return }
        post()
    }

    func sessionCleared() {
        if isLiveActivityRunning { endSession() }
    }

    /// Takes the notification down and clears the session, as iOS's does.
    func endSession() {
        guard isLiveActivityRunning else { return }
        hide()
        ActiveSessionManager.shared.clearSession()
    }

    /// Takes the notification down and keeps the session.
    func hideLiveActivity() {
        guard isLiveActivityRunning else { return }
        hide()
    }

    func endForProfileSwitch() {
        hide()
    }

    func deleteJournalActivities() async {
        hide()
    }

    // MARK: - Posting

    private func post() {
        let states = ActiveSessionManager.shared.activeSubstanceStates
        let now = Date.now
        guard let end = states.map(\.endDate).max(), end > now else {
            hide()
            return
        }
        let next = Self.nextTransition(states, after: now)
        var names: [String] = []
        for state in states where !names.contains(state.substanceName) {
            names.append(state.substanceName)
        }
        let tint = next?.tint ?? states[0].tint
        let shown = Self.kotlinShow(
            channelName: String(localized: "Live Activity"),
            title: names.joined(separator: ", "),
            text: next.map { String(localized: $0.title) } ?? "",
            nextMillis: next.map { Int64($0.date.timeIntervalSince1970 * 1000) } ?? 0,
            endMillis: Int64(end.timeIntervalSince1970 * 1000),
            color: Self.argb(tint),
            link: "piru://day",
        )
        isLiveActivityRunning = shown
        if shown { scheduleUpdate(at: next?.date ?? end) } else { stopUpdateTimer() }
    }

    private func hide() {
        stopUpdateTimer()
        Self.kotlinHide()
        isLiveActivityRunning = false
    }

    /// Re-posts at the next boundary, a second after it, so the phase it names has changed. A
    /// task rather than a Timer: Android's main thread runs a Looper, not a run loop a Timer
    /// is scheduled on.
    private func scheduleUpdate(at date: Date) {
        stopUpdateTimer()
        let seconds = max(date.timeIntervalSinceNow + 1, 30)
        updateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.isLiveActivityRunning else { return }
            ActiveSessionManager.shared.refresh()
            self.sessionDidChange()
        }
    }

    private func stopUpdateTimer() {
        updateTask?.cancel()
        updateTask = nil
    }

    // MARK: - Timing

    /// The next phase any active dose enters after `now`, the boundaries iOS's countdown uses.
    private struct Transition {
        let title: LocalizedStringResource
        let date: Date
        let tint: P3Color
    }

    private static func nextTransition(_ states: [ActiveSubstanceState], after now: Date) -> Transition? {
        var next: Transition?
        for state in states {
            var boundaries: [(LocalizedStringResource, Double)] = [
                ("Come-up", state.onsetEndMinutes),
                ("Peak", state.comeupEndMinutes),
                ("Offset", state.peakEndMinutes),
            ]
            if state.afterglowEndMinutes != nil {
                boundaries.append(("Afterglow", state.offsetEndMinutes))
            }
            boundaries.append(("End", state.totalMinutes))
            for (title, minutes) in boundaries {
                let date = state.doseTimestamp.addingTimeInterval(minutes * 60)
                guard date > now else { continue }
                if next == nil || date < next!.date {
                    next = Transition(title: title, date: date, tint: state.tint)
                }
            }
        }
        return next
    }

    /// The tint as an opaque ARGB integer, its Display P3 components read as sRGB: the
    /// notification's accent only, where the difference does not show.
    private static func argb(_ color: P3Color) -> Int32 {
        let r = UInt32((color.red * 255).rounded())
        let g = UInt32((color.green * 255).rounded())
        let b = UInt32((color.blue * 255).rounded())
        return Int32(bitPattern: 0xFF00_0000 | r << 16 | g << 8 | b)
    }

    // MARK: - Kotlin

    private static var kotlin: AnyDynamicObject? {
        try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidLiveSession")
    }

    private static func kotlinIsShowing() -> Bool {
        (try? kotlin?.isShowing() as Bool?) == true
    }

    private static func kotlinShow(
        channelName: String, title: String, text: String, nextMillis: Int64, endMillis: Int64, color: Int32, link: String,
    ) -> Bool {
        (try? kotlin?.show(channelName, title, text, nextMillis, endMillis, color, link) as Bool?) == true
    }

    private static func kotlinHide() {
        _ = try? kotlin?.hide() as Void?
    }
}
