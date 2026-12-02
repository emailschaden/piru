// What UserNotifications gives the iOS build beyond SkipFuseUI's bridge: relevance, which Android
// has no counterpart for (SkipUI maps the interruption level to a notification channel); actionable
// categories, saved for SkipUI's worker to show as buttons (Skip/AndroidNotificationCategories.kt,
// vendor/skip-ui/0020); and the completion-handler calls, which SkipFuseUI has only in async form,
// applied in the order they were made.

import SkipBridge
import SwiftUI
import Synchronization

nonisolated extension UNNotificationContent {
    /// NSCopying's mutable copy, which SkipFuseUI's content class lacks: every field it carries,
    /// in a mutable content.
    func mutableCopy() -> Any {
        let copy = UNMutableNotificationContent(
            title: title, subtitle: subtitle, body: body, badge: badge, sound: sound,
            launchImageName: launchImageName, userInfo: userInfo, attachments: attachments,
            categoryIdentifier: categoryIdentifier, threadIdentifier: threadIdentifier,
            targetContentIdentifier: targetContentIdentifier, summaryArgument: summaryArgument,
            summaryArgumentCount: summaryArgumentCount, filterCriteria: filterCriteria,
        )
        copy.interruptionLevel = interruptionLevel
        return copy
    }
}

nonisolated extension UNMutableNotificationContent {
    var relevanceScore: Double {
        get { 0 }
        set {}
    }
}

struct UNNotificationActionOptions: OptionSet {
    let rawValue: Int
    static let authenticationRequired = UNNotificationActionOptions(rawValue: 1)
    static let destructive = UNNotificationActionOptions(rawValue: 2)
    static let foreground = UNNotificationActionOptions(rawValue: 4)
}

struct UNNotificationCategoryOptions: OptionSet {
    let rawValue: Int
    static let customDismissAction = UNNotificationCategoryOptions(rawValue: 1)
    static let hiddenPreviewsShowTitle = UNNotificationCategoryOptions(rawValue: 2)
}

final nonisolated class UNNotificationAction: Hashable {
    let identifier: String
    let title: String

    init(identifier: String, title: String, options _: UNNotificationActionOptions = [], icon _: Any? = nil) {
        self.identifier = identifier
        self.title = title
    }

    static func == (lhs: UNNotificationAction, rhs: UNNotificationAction) -> Bool { lhs.identifier == rhs.identifier }
    func hash(into hasher: inout Hasher) { hasher.combine(identifier) }
}

final nonisolated class UNNotificationCategory: Hashable {
    let identifier: String
    let actions: [UNNotificationAction]

    init(identifier: String, actions: [UNNotificationAction], intentIdentifiers _: [String], options _: UNNotificationCategoryOptions = []) {
        self.identifier = identifier
        self.actions = actions
    }

    static func == (lhs: UNNotificationCategory, rhs: UNNotificationCategory) -> Bool { lhs.identifier == rhs.identifier }
    func hash(into hasher: inout Hasher) { hasher.combine(identifier) }
}

nonisolated extension UNUserNotificationCenter {
    /// Saves each category's actions for SkipUI's worker, which shows them as buttons on the
    /// category's notifications. Every action opens Piru, as the body does, and the delegate
    /// receives its identifier: an action iOS runs in the background runs once Piru is open.
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        let encoded = categories.map { category in
            let actions = category.actions.map { "\($0.identifier)\t\($0.title)" }.joined(separator: "\n")
            return "\(category.identifier)\u{1C}\(actions)"
        }.joined(separator: "\u{1D}")
        let kotlin = try? AnyDynamicObject(forStaticsOfClassName: "piru.module.AndroidNotificationCategories")
        _ = try? kotlin?.save(encoded) as Void?
    }

    func add(_ request: UNNotificationRequest, withCompletionHandler completion: (@Sendable (Error?) -> Void)? = nil) {
        AndroidNotificationQueue.shared.add(request, to: self, completion: completion)
    }

    func getPendingNotificationRequests(completionHandler: @escaping @Sendable ([UNNotificationRequest]) -> Void) {
        AndroidNotificationQueue.shared.pendingRequests(of: self, completion: completionHandler)
    }

    /// The removal every upstream call reaches through substitutions.txt: it removes at once, as
    /// Skip's does, and also cancels the completion-handler adds of these identifiers that were
    /// asked for before it.
    func androidRemovePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        AndroidNotificationQueue.shared.remove(identifiers, from: self)
    }

    /// The removal of every pending request, reached through substitutions.txt: it removes at once,
    /// as Skip's does, and also cancels every completion-handler add asked for before it.
    func androidRemoveAllPendingNotificationRequests() {
        AndroidNotificationQueue.shared.removeAll(from: self)
    }
}

/// Applies the completion-handler notification calls in the order they were made, as iOS's
/// center does. SkipFuseUI's center is async only, so each call runs in a task here; the tasks
/// form one chain, so an `add` or `getPendingNotificationRequests` starts once every earlier one
/// has finished, and a later add of an identifier replaces an earlier one.
///
/// A removal stays immediate, because code that awaits Skip's async `add` relies on it, and it
/// is ordered against the chain by its sequence number: a queued add asked for before it is
/// dropped, and one already inside Skip's `add` is removed again once that returns.
final nonisolated class AndroidNotificationQueue: Sendable {
    static let shared = AndroidNotificationQueue()

    private struct State {
        /// The last operation in the chain.
        var tail: Task<Void, Never>?
        /// Numbers each operation and removal in the order it was asked for.
        var sequence = 0
        /// Operations asked for and not yet finished.
        var unfinished = 0
        /// The sequence number of the latest removal of each identifier, kept while the chain has
        /// operations an earlier removal could overtake.
        var removedAt: [String: Int] = [:]
        /// The sequence number of the latest removal of every request, kept the same way.
        var removedAllAt = 0
    }

    private let state = Mutex(State())

    func add(
        _ request: UNNotificationRequest,
        to center: UNUserNotificationCenter,
        completion: (@Sendable (Error?) -> Void)?,
    ) {
        // The center is the process-wide singleton, so handing it to the chain shares nothing new.
        nonisolated(unsafe) let skipCenter = center
        enqueue { sequence in
            let identifier = request.identifier
            guard !self.isRemoved(identifier, after: sequence) else {
                completion?(nil)
                return
            }
            do {
                try await skipCenter.add(request)
            } catch {
                completion?(error)
                return
            }
            if self.isRemoved(identifier, after: sequence) {
                Self.removeNow([identifier], from: skipCenter)
            }
            completion?(nil)
        }
    }

    func pendingRequests(
        of center: UNUserNotificationCenter,
        completion: @escaping @Sendable ([UNNotificationRequest]) -> Void,
    ) {
        nonisolated(unsafe) let skipCenter = center
        enqueue { _ in
            await completion(skipCenter.pendingNotificationRequests())
        }
    }

    func remove(_ identifiers: [String], from center: UNUserNotificationCenter) {
        state.withLock { state in
            guard state.unfinished > 0 else { return }
            state.sequence += 1
            for identifier in identifiers {
                state.removedAt[identifier] = state.sequence
            }
        }
        Self.removeNow(identifiers, from: center)
    }

    func removeAll(from center: UNUserNotificationCenter) {
        state.withLock { state in
            guard state.unfinished > 0 else { return }
            state.sequence += 1
            state.removedAllAt = state.sequence
        }
        nonisolated(unsafe) let skipCenter = center
        skipCenter.removeAllPendingNotificationRequests()
    }

    /// Skip's own removal. substitutions.txt leaves a call on `skipCenter` as written, so this
    /// one reaches Skip rather than the twin that calls it.
    private static func removeNow(_ identifiers: [String], from skipCenter: UNUserNotificationCenter) {
        skipCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    /// Runs `operation` with its sequence number once every operation asked for before it has
    /// finished.
    private func enqueue(_ operation: @escaping @Sendable (_ sequence: Int) async -> Void) {
        state.withLock { state in
            state.sequence += 1
            state.unfinished += 1
            let sequence = state.sequence
            let previous = state.tail
            state.tail = Task {
                await previous?.value
                await operation(sequence)
                self.finish()
            }
        }
    }

    private func finish() {
        state.withLock { state in
            state.unfinished -= 1
            if state.unfinished == 0 {
                state.tail = nil
                state.removedAt = [:]
                state.removedAllAt = 0
            }
        }
    }

    /// Whether `identifier` was removed after the operation numbered `sequence` was asked for.
    private func isRemoved(_ identifier: String, after sequence: Int) -> Bool {
        state.withLock { max($0.removedAt[identifier] ?? 0, $0.removedAllAt) > sequence }
    }
}

/// The notification delegate on Android, answering as `DoseNotificationDelegate` does on iOS:
/// Skip Today marks the reminder's occurrences skipped, and a tap or any other action (Log,
/// Restock, Add Note) lands at the notification's deep link. SkipUI posts every scheduled
/// notification, in the foreground too, and never asks `willPresent`.
final class AndroidNotificationDelegate: UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = AndroidNotificationDelegate()

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
        if response.actionIdentifier == DoseNotificationManager.skipTodayActionID {
            guard let target = userInfo[DoseNotificationManager.skipTargetUserInfoKey] as? String else { return }
            await MainActor.run { DoseNotificationManager.skipMedsToday(target: target) }
            return
        }
        let link = userInfo[DoseNotificationManager.deepLinkUserInfoKey] as? String
        guard let link, let url = URL(string: link), let outcome = DeepLink.decode(url) else { return }
        await MainActor.run { AppNavigator.shared.apply(outcome) }
    }
}
