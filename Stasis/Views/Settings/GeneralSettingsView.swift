import Defaults
import ServiceManagement
import SwiftUI

struct GeneralSettingsView: View {
    @State private var launchAtLogin = LaunchAtLoginService.shared
    @Default(.batteryPercentageDisplayLocation) var batteryPercentageDisplayLocation
    @Default(.showBatteryStateInStatusIcon) var showBatteryStateInStatusIcon
    @Default(.colorBatteryFillByLevel) var colorBatteryFillByLevel
    @Default(.disableNotifications) var disableNotifications
    @Default(.showChargingStatusChangedNotification) var showChargingStatusChangedNotification
    @Default(.lowBatteryReminderEnabled) var lowBatteryReminderEnabled
    @State private var notificationPermission: NotificationPermission?
    @Default(.checkForUpdatesAutomatically) var checkForUpdatesAutomatically
    @Default(.lastUpdateCheck) var lastUpdateCheck
    @State private var updateChecker = UpdateChecker.shared

    private var updateStatus: String {
        if updateChecker.isChecking { return String(localized: "Checking\u{2026}") }
        if let error = updateChecker.lastError {
            return String(localized: "Last check failed: \(error)")
        }
        if let update = updateChecker.availableUpdate {
            return String(localized: "Version \(update.version) is available.")
        }
        guard let lastUpdateCheck else { return String(localized: "Not checked yet.") }
        return String(
            localized: "Up to date. Last checked \(lastUpdateCheck.formatted(.relative(presentation: .named)))."
        )
    }

    var body: some View {
        Form {
            Section("Startup") {
                Toggle(
                    "Launch at login",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }
                    )
                )
                if launchAtLogin.requiresApproval {
                    LabeledContent {
                        Button("Open Login Items") {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    } label: {
                        Text("Stasis is turned off in System Settings \u{2192} Login Items.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = launchAtLogin.lastError {
                    Text("Couldn't change launch at login: \(error)")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Toggle("Check for updates daily", isOn: $checkForUpdatesAutomatically)
                LabeledContent {
                    HStack {
                        if let update = updateChecker.availableUpdate {
                            Button("View v\(update.version)") {
                                updateChecker.openReleasePage()
                            }
                        }
                        Button("Check Now") {
                            Task { await updateChecker.checkNow() }
                        }
                        .disabled(updateChecker.isChecking)
                    }
                } label: {
                    Text(updateStatus)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Updates")
                    Text(
                        "Checks this fork's GitHub Releases. Stasis only opens the release page; it never downloads or installs anything itself."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }

            Section {
                Picker("Show percentage", selection: $batteryPercentageDisplayLocation) {
                    Text("Hidden").tag(PercentageDisplayLocation.hidden)
                    Text("Next to icon").tag(PercentageDisplayLocation.nextToIcon)
                    Text("Inside icon").tag(PercentageDisplayLocation.insideIcon)
                }
                Toggle("Show battery state", isOn: $showBatteryStateInStatusIcon)
                Toggle("Color fill by charge level", isOn: $colorBatteryFillByLevel)
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Menu Bar Icon")
                    Text(
                        "Display battery percentage next to or inside the menu bar icon."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Disable all notifications", isOn: $disableNotifications)
                Toggle("Charging status changed", isOn: $showChargingStatusChangedNotification)
                    .disabled(disableNotifications)
                Toggle("Plug-in reminder at 20%", isOn: $lowBatteryReminderEnabled)
                    .disabled(disableNotifications)

                if !disableNotifications {
                    switch notificationPermission {
                    case .notDetermined:
                        LabeledContent {
                            Button("Allow") {
                                Task { notificationPermission = await NotificationPermission.request() }
                            }
                        } label: {
                            Text("Stasis hasn't been allowed to send notifications yet.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    case .denied:
                        LabeledContent {
                            Button("Open System Settings") {
                                NotificationPermission.openSystemSettings()
                            }
                        } label: {
                            Text("Notifications are turned off for Stasis in System Settings.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    case .allowed, nil:
                        EmptyView()
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notifications")
                    Text("Control when Stasis sends you notifications.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .task {
            launchAtLogin.refresh()
            notificationPermission = await NotificationPermission.current()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.refresh()
            Task { notificationPermission = await NotificationPermission.current() }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0)
    }
}

#Preview {
    GeneralSettingsView()
}
