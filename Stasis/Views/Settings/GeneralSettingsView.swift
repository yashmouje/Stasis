import Defaults
import SwiftUI

struct GeneralSettingsView: View {
    @Default(.launchAtLogin) var launchAtLogin
    @Default(.batteryPercentageDisplayLocation) var batteryPercentageDisplayLocation
    @Default(.showBatteryStateInStatusIcon) var showBatteryStateInStatusIcon
    @Default(.colorBatteryFillByLevel) var colorBatteryFillByLevel
    @Default(.disableNotifications) var disableNotifications
    @Default(.showChargingStatusChangedNotification) var showChargingStatusChangedNotification
    @Default(.lowBatteryReminderEnabled) var lowBatteryReminderEnabled
    @State private var notificationPermission: NotificationPermission?

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: $launchAtLogin)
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
            notificationPermission = await NotificationPermission.current()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { notificationPermission = await NotificationPermission.current() }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0)
        .onChange(of: launchAtLogin) { _, newValue in
            LaunchAtLoginService.shared.setLaunchAtLogin(newValue)
        }
    }
}

#Preview {
    GeneralSettingsView()
}
