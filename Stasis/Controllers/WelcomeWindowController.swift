import AppKit
import Defaults
import SwiftUI
import UserNotifications

/// Shown once on first launch so permissions are asked for with a reason, not cold.
@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let openSettings: () -> Void

    init(openSettings: @escaping () -> Void) {
        self.openSettings = openSettings
        super.init()
    }

    func show() {
        let view = WelcomeView(
            openSettings: { [weak self] in
                self?.close()
                self?.openSettings()
            },
            done: { [weak self] in self?.close() }
        )
        let newWindow = NSWindow(contentViewController: NSHostingController(rootView: view))
        newWindow.title = String(localized: "Welcome to Stasis")
        newWindow.styleMask = [.titled, .closable]
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.center()
        // A menu bar app launched in the background isn't allowed to activate itself, which would
        // leave the window hidden behind others; ordering it front regardless keeps it visible.
        newWindow.orderFrontRegardless()
        newWindow.makeKey()
        NSApp.activate()
        window = newWindow
    }

    private func close() {
        window?.close()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            // Marked only once dismissed, so a window the user never saw shows again next launch.
            Defaults[.hasSeenWelcome] = true
            window = nil
        }
    }
}

enum NotificationPermission {
    case notDetermined
    case allowed
    case denied

    static func current() async -> NotificationPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        default: .allowed
        }
    }

    static func request() async -> NotificationPermission {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        return await current()
    }

    static func openSystemSettings() {
        guard
            let url = URL(
                string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")"
            )
        else { return }
        NSWorkspace.shared.open(url)
    }
}

private struct WelcomeView: View {
    let openSettings: () -> Void
    let done: () -> Void
    @State private var notificationPermission: NotificationPermission?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Stasis lives in your menu bar. Here's what it can do and what it asks for.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            WelcomeRow(
                systemImage: "battery.75percent",
                title: "Charge limit",
                detail:
                    "Turn on Manage charging in Settings \u{2192} Charging. On macOS 27 this uses the built-in macOS Charge Limit and needs no extra permission."
            )

            WelcomeRow(
                systemImage: "bell.badge",
                title: "Notifications",
                detail:
                    "Used when charging pauses or resumes, when the battery hits 20%, and for calibration. You can turn each off in Settings."
            ) {
                switch notificationPermission {
                case .notDetermined:
                    Button("Allow Notifications") {
                        Task { notificationPermission = await NotificationPermission.request() }
                    }
                case .allowed:
                    Label("Allowed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case .denied:
                    Button("Open Notification Settings") {
                        NotificationPermission.openSystemSettings()
                    }
                case nil:
                    EmptyView()
                }
            }

            WelcomeRow(
                systemImage: "lock.shield",
                title: "Advanced controls (optional)",
                detail:
                    "Force discharge, desk mode, heat protection, calibration and MagSafe LED control need a small helper that runs as root, because writing to the battery controller requires it. It only accepts commands from Stasis. Enable it under Settings \u{2192} Charging \u{2192} Advanced Controls, then approve it in System Settings \u{2192} Login Items."
            )

            HStack {
                Spacer()
                Button("Open Settings", action: openSettings)
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .task {
            notificationPermission = await NotificationPermission.current()
        }
    }
}

private struct WelcomeRow<Accessory: View>: View {
    let systemImage: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                accessory
                    .padding(.top, 2)
            }
        }
    }
}

extension WelcomeRow where Accessory == EmptyView {
    init(systemImage: String, title: LocalizedStringKey, detail: LocalizedStringKey) {
        self.init(systemImage: systemImage, title: title, detail: detail) { EmptyView() }
    }
}
