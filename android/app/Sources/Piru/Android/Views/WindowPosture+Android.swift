// The window's fold on Android, in place of iOS's `reservedRegions(kind: .division)`: the
// separating vertical hinge of a half-open foldable, reported by Skip/AndroidWindowPosture.kt.
// The split tabs (SplitNavigation+Android.swift) put the boundary between list and record on it.

import SkipBridge
import SwiftUI

/// The active vertical fold, in window coordinates; `nil` when the window has none.
@Observable
final class WindowPosture {
    static let shared = WindowPosture()

    var fold: CGRect?

    private init() {}
}

/// Receives the hinge from Skip/AndroidWindowPosture.kt.
/* SKIP @bridge */ public final class AndroidWindowPosture: @unchecked Sendable {
    /* SKIP @bridge */ public static let shared = AndroidWindowPosture()

    private init() {}

    /* SKIP @bridge */ public func setFold(_ minX: Double, _ minY: Double, _ width: Double, _ height: Double) {
        update(CGRect(x: minX, y: minY, width: width, height: height))
    }

    /* SKIP @bridge */ public func clearFold() {
        update(nil)
    }

    private func update(_ fold: CGRect?) {
        Task(name: "Window posture") { @MainActor in
            let posture = WindowPosture.shared
            if posture.fold != fold {
                posture.fold = fold
            }
        }
    }
}
