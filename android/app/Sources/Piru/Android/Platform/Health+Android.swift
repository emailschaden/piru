// Health on Android: Health Connect where iOS reads Apple Health, behind the same two types
// the shared code names (Piru/Utilities/HealthKitVitals.swift, HealthKitBodyMass.swift, both
// excluded). The same five types are read, and only read: heart rate, resting heart rate,
// blood pressure and workouts for a session, and the latest body weight. Every read goes
// through Skip/AndroidHealth.kt, off the main thread. Wording and the Health Connect settings
// and install buttons are wired into upstream by patches/0039-health-connect.patch.

import Foundation
import os
import SkipBridge
import SwiftUI

/// Whether this phone can use Health Connect, as Skip/AndroidHealth.kt's `status()` answers.
enum HealthConnectStatus: Int {
    /// Built in (Android 14 and later) or installed.
    case available = 0
    /// Android 13 or earlier without a current Health Connect app; Google Play installs it.
    case needsInstall = 1
    /// Not offered on this phone (a work profile, a phone without Google Play).
    case unavailable = 2
}

/// Session heart rate, blood pressure and workouts from Health Connect, with the iOS type's
/// API. Like the iOS one, an unreadable type comes back empty and the screens draw nothing.
/// Unlike HealthKit, Health Connect says what is granted; ``connectWouldPrompt()`` still means
/// what it means on iOS, that some type has never been asked for (Skip/AndroidHealth.kt).
@MainActor
@Observable
final class HealthKitVitals {
    static let shared = HealthKitVitals()

    /// Read from Health Connect at launch and again before each permission check, so a phone
    /// that installs Health Connect while Piru is open picks it up on the next Your Body visit.
    private(set) var status: HealthConnectStatus = AndroidHealth.status

    /// Health Connect is usable here, and the open journal is the phone owner's: the heart
    /// rate and blood pressure Health Connect holds are the owner's, never another profile's.
    var isAvailable: Bool {
        status == .available && ProfileScope.isOwner
    }

    /// Health Connect can be installed or updated from Google Play to make it usable.
    var canInstall: Bool {
        status == .needsInstall && ProfileScope.isOwner
    }

    /// The `@AppStorage` key of the Health-on-sessions switch, the same key the iOS build reads.
    static let overlayKey = "showSessionVitals"
    /// The suite ``overlayKey`` lives in: `.standard`, where every setting lives on Android
    /// (`substitutions.txt`, the app-group rule).
    static var settingsStore: UserDefaults? {
        .standard
    }

    /// The one answer to "is Health on", as on iOS: the switch is on and Health Connect is
    /// usable for the open journal.
    func isOn(overlay: Bool) -> Bool {
        overlay && isAvailable
    }

    #if DEBUG
        /// The synthetic vitals of the iOS screenshot tour; the Android build has none.
        static var usesFakeVitals: Bool { false }
    #endif

    private init() {}

    func refreshStatus() {
        status = AndroidHealth.status
    }

    /// Shows Health Connect's permission sheet for every type Piru reads, weight included, and
    /// returns once it is answered. The single entry point, as on iOS.
    func requestFullAccess() async {
        refreshStatus()
        guard isAvailable else { return }
        await AndroidHealth.requestAccess()
    }

    /// Whether Connect would show the permission sheet: some type has never been asked for.
    func connectWouldPrompt() async -> Bool {
        refreshStatus()
        guard isAvailable else { return false }
        return await Task.detached(name: "Health Connect permissions") {
            AndroidHealth.wouldPrompt()
        }.value
    }

    /// Opens Health Connect on Piru's permissions. False when it could not be opened.
    @discardableResult
    func openSettings() -> Bool {
        AndroidHealth.openSettings()
    }

    /// Opens Google Play on Health Connect. False when Google Play could not be opened.
    @discardableResult
    func openInstall() -> Bool {
        AndroidHealth.openInstall()
    }

    func vitals(from start: Date, to end: Date) async -> SessionVitals {
        guard isAvailable, end > start else { return .empty }
        let startMillis = Int64((start.timeIntervalSince1970 * 1000).rounded(.down))
        let endMillis = Int64((end.timeIntervalSince1970 * 1000).rounded(.up))
        let payload = await Task.detached(name: "Health Connect vitals") {
            AndroidHealth.readVitals(startMillis: startMillis, endMillis: endMillis)
        }.value
        guard let payload, let read = try? JSONDecoder().decode(HealthConnectVitals.self, from: Data(payload.utf8)) else {
            return .empty
        }
        return read.sessionVitals
    }
}

/// The latest body weight from Health Connect, pushed into ``UserProfileStore`` as the iOS
/// type does. Its permission is asked for in ``HealthKitVitals/requestFullAccess()``.
@MainActor
@Observable
final class HealthKitBodyMass {
    static let shared = HealthKitBodyMass()

    enum SyncResult: Equatable {
        case updated(kg: Double)
        /// Nothing readable: no access, or no weight in Health Connect.
        case noData
        case unavailable
    }

    private(set) var lastResult: SyncResult?

    var isAvailable: Bool {
        HealthKitVitals.shared.isAvailable
    }

    private init() {}

    /// Reads the latest weight without prompting; safe to call unconditionally.
    @discardableResult
    func syncLatest() async -> SyncResult {
        HealthKitVitals.shared.refreshStatus()
        guard isAvailable else {
            lastResult = .unavailable
            return .unavailable
        }
        let generation = JournalResetGeneration.current()
        let kg = await Task.detached(name: "Health Connect weight") {
            AndroidHealth.latestWeightKg()
        }.value
        let result: SyncResult
        if let kg {
            guard generation == JournalResetGeneration.current() else { return .noData }
            UserProfileStore.shared.setHealthKitWeight(kg)
            result = .updated(kg: kg)
        } else {
            result = .noData
        }
        lastResult = result
        return result
    }
}

// MARK: - Kotlin bridge

/// What Skip/AndroidHealth.kt's `readVitals` returns: times in epoch milliseconds, heart rate
/// as `[time, bpm]`, blood pressure as `[time, systolic, diastolic]` in mmHg, workouts as
/// `[start, end]`.
private struct HealthConnectVitals: Decodable {
    let heartRate: [[Double]]
    let bloodPressure: [[Double]]
    let workouts: [[Double]]
    let restingHeartRate: Double?

    var sessionVitals: SessionVitals {
        let intervals = workouts.compactMap { pair -> DateInterval? in
            guard pair.count == 2, pair[1] > pair[0] else { return nil }
            return DateInterval(start: Self.date(pair[0]), end: Self.date(pair[1]))
        }
        let samples = heartRate.compactMap { pair -> HeartRateSample? in
            guard pair.count == 2 else { return nil }
            var sample = HeartRateSample(date: Self.date(pair[0]), bpm: pair[1])
            sample.isWorkout = intervals.contains { $0.contains(sample.date) }
            return sample
        }
        let readings = bloodPressure.compactMap { triple -> BloodPressureReading? in
            guard triple.count == 3 else { return nil }
            return BloodPressureReading(date: Self.date(triple[0]), systolic: triple[1], diastolic: triple[2])
        }
        return SessionVitals(heartRate: samples, bloodPressure: readings, restingHeartRate: restingHeartRate)
    }

    private static func date(_ millis: Double) -> Date {
        Date(timeIntervalSince1970: millis / 1000)
    }
}

/// Receives the permission sheet's answer from Kotlin.
/* SKIP @bridge */ public final class AndroidHealthResults: @unchecked Sendable {
    /* SKIP @bridge */ public static let shared = AndroidHealthResults()

    var onRequest: (() -> Void)?

    private init() {}

    /* SKIP @bridge */ public func didRequestAccess() {
        let completion = onRequest
        onRequest = nil
        completion?()
    }
}

/// Calls into Skip/AndroidHealth.kt. The reads and the permission check block on Health
/// Connect, so they are called off the main actor.
nonisolated enum AndroidHealth {
    private static var kotlin: AnyDynamicObject? {
        try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidHealth")
    }

    static var status: HealthConnectStatus {
        (try? kotlin?.status() as Int?).flatMap(HealthConnectStatus.init(rawValue:)) ?? .unavailable
    }

    static func wouldPrompt() -> Bool {
        (try? kotlin?.wouldPrompt() as Bool?) == true
    }

    /// Returns once the sheet is answered, or at once when it could not be shown.
    @MainActor
    static func requestAccess() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            AndroidHealthResults.shared.onRequest = { continuation.resume() }
            Task.detached(name: "Health Connect permission sheet") {
                // The launch is posted to the main thread by Kotlin; the feature check before it
                // blocks on Health Connect, which is why this runs here.
                guard (try? kotlin?.requestAccess() as Bool?) == true else {
                    await MainActor.run {
                        Logger.healthKitVitals.error("Health Connect permission sheet could not be shown")
                        AndroidHealthResults.shared.didRequestAccess()
                    }
                    return
                }
            }
        }
    }

    @MainActor
    static func openSettings() -> Bool {
        (try? kotlin?.openSettings() as Bool?) == true
    }

    @MainActor
    static func openInstall() -> Bool {
        (try? kotlin?.openInstall() as Bool?) == true
    }

    static func readVitals(startMillis: Int64, endMillis: Int64) -> String? {
        try? kotlin?.readVitals(startMillis, endMillis) as String?
    }

    /// Nil when no weight is readable.
    static func latestWeightKg() -> Double? {
        guard let kg = try? kotlin?.latestWeightKg() as Double?, kg > 0, kg.isFinite else { return nil }
        return kg
    }
}
