// Your Body's Health sections on Android, where iOS shows Apple Health's
// (Piru/Views/Settings/YourBodyView.swift, patches/0039-health-connect.patch). Health Connect
// keeps access in its own settings, and on Android 13 and earlier it is an app from Google Play,
// so beside Connect these offer Health Connect's settings, or its install.

import SwiftUI

/// Connect, while some type Piru reads has never been asked for.
struct HealthConnectConnectSection: View {
    let isConnecting: Bool
    let connect: () -> Void

    var body: some View {
        Section {
            Button(action: connect) {
                HStack {
                    Label("Connect to Health Connect", systemImage: "heart.text.square")
                    Spacer()
                    if isConnecting { ProgressView() }
                }
            }
            .disabled(isConnecting)
            .accessibilityValue(isConnecting ? Text("Connecting…") : Text(verbatim: ""))
        } header: {
            Text("Health Connect")
        } footer: {
            Text("Shows your body weight, heart rate, blood pressure and workouts from Health Connect alongside your journal.")
        }
        .listRowBackground(CardBackground())
    }
}

/// Health Connect's settings for Piru, where access changes once it has been answered.
struct HealthConnectManageSection: View {
    @State private var couldNotOpen = false

    var body: some View {
        Section {
            Button {
                couldNotOpen = !HealthKitVitals.shared.openSettings()
            } label: {
                Label("Change Access in Health Connect", systemImage: "arrow.up.right")
            }
        } footer: {
            if couldNotOpen {
                Text("Health Connect could not be opened.")
            } else {
                Text("Health Connect decides what Piru can read. A type turned off there shows nothing here.")
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// Health Connect is missing: its install where Google Play has it, else a line saying so.
struct HealthConnectUnavailableSection: View {
    @State private var vitals = HealthKitVitals.shared
    @State private var couldNotOpen = false

    var body: some View {
        if vitals.canInstall {
            Section {
                Button {
                    couldNotOpen = !vitals.openInstall()
                } label: {
                    Label("Install Health Connect", systemImage: "arrow.down.circle")
                }
            } header: {
                Text("Health Connect")
            } footer: {
                if couldNotOpen {
                    Text("Google Play could not be opened.")
                } else {
                    Text("Piru reads your weight, heart rate and blood pressure through Health Connect, which this phone gets from Google Play.")
                }
            }
            .listRowBackground(CardBackground())
        } else {
            Section {
                Text("Health Connect isn't available on this phone.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            .listRowBackground(CardBackground())
        }
    }
}
