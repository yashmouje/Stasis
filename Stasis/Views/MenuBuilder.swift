import AppKit
import Defaults
import SwiftUI

@MainActor
class MenuBuilder {
    private let viewModel: MenuViewModel
    private let settingsWindowController: SettingsWindowController

    init(
        viewModel: MenuViewModel,
        settingsWindowController: SettingsWindowController
    ) {
        self.viewModel = viewModel
        self.settingsWindowController = settingsWindowController
    }

    func buildMenu() -> NSMenu {
        let menu = NSMenu(title: "Stasis")
        populateMenu(menu)
        return menu
    }

    func populateMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let mainInfoItem = createMenuItem(
            view: BatteryMainInfoView(viewModel: viewModel)
        )
        menu.addItem(mainInfoItem)

        let sections: [[NSMenuItem]] = [
            buildInfoSection(),
            buildPowerMetricsSection(),
            buildVisualizationSection(),
            buildHardwareSection(),
        ]

        for section in sections where !section.isEmpty {
            menu.addItem(NSMenuItem.separator())
            for item in section {
                menu.addItem(item)
            }
        }

        if let issue = viewModel.chargeManagementIssue {
            menu.addItem(NSMenuItem.separator())
            // Fix the width so fittingSize measures the wrapped height of long error messages.
            menu.addItem(createMenuItem(
                view: ChargeManagementIssue(message: issue)
                    .frame(width: Self.menuWidth, alignment: .leading)
            ))
        }

        if let note = viewModel.chargeStatusNote {
            menu.addItem(NSMenuItem.separator())
            menu.addItem(createMenuItem(
                view: ChargeStatusNote(message: note)
                    .frame(width: Self.menuWidth, alignment: .leading)
            ))
        }

        // Calibration drives charging itself, so the manual controls step aside while it runs.
        if viewModel.manageChargingEnabled && viewModel.adapterConnected && !viewModel.calibrationActive {
            menu.addItem(NSMenuItem.separator())
            menu.addItem(createMenuItem(view: ChargeLimitOverrideToggleView(viewModel: viewModel)))
            if viewModel.forceDischargeAvailable {
                menu.addItem(createMenuItem(view: ForceDischargeToggleView(viewModel: viewModel)))
            }
        }

        if viewModel.manageChargingEnabled && viewModel.calibrationAvailable {
            menu.addItem(NSMenuItem.separator())
            let calibrationItem = NSMenuItem(
                title: viewModel.calibrationActive
                    ? String(localized: "Cancel Calibration")
                    : String(localized: "Calibrate Battery\u{2026}"),
                action: viewModel.calibrationActive
                    ? #selector(handleCancelCalibration) : #selector(handleStartCalibration),
                keyEquivalent: ""
            )
            calibrationItem.target = self
            menu.addItem(calibrationItem)
        }

        menu.addItem(NSMenuItem.separator())

        if let update = viewModel.availableUpdate {
            let updateItem = NSMenuItem(
                title: String(localized: "Update Available: v\(update.version)\u{2026}"),
                action: #selector(handleOpenUpdate),
                keyEquivalent: ""
            )
            updateItem.target = self
            menu.addItem(updateItem)
        }

        let settingsItem = NSMenuItem(
            title: String(localized:  "Settings"),
            action: #selector(handleSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: String(localized: "Quit"),
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func buildInfoSection() -> [NSMenuItem] {
        var items: [NSMenuItem] = []

        if Defaults[.showPowerSource] {
            items.append(
                createInfoItem(
                    label: String(localized: "Power Source"),
                    keyPath: \.powerSourceText
                )
            )
        }
        if Defaults[.showTimeTillDischarge] {
            items.append(
                createInfoItem(
                    label: String(localized: "Time Remaining"),
                    keyPath: \.timeRemainingText
                )
            )
        }
        if Defaults[.showUptime] {
            items.append(createInfoItem(label: String(localized: "Uptime"), keyPath: \.uptimeText))
        }
        if Defaults[.showBatteryMode] {
            items.append(
                createInfoItem(
                    label: String(localized: "Battery Mode"),
                    keyPath: \.batteryModeText
                )
            )
        }
        if Defaults[.showBatteryTemperature] {
            items.append(
                createInfoItem(
                    label: String(localized: "Battery Temperature"),
                    keyPath: \.batteryTemperatureText
                )
            )
        }

        return items
    }

    private func buildPowerMetricsSection() -> [NSMenuItem] {
        var items: [NSMenuItem] = []

        if Defaults[.showInternalPower] {
            items.append(
                createInfoItem(
                    label: String(localized: "Battery"),
                    keyPath: \.internalInputText
                )
            )
        }
        if Defaults[.showExternalPower] {
            items.append(
                createInfoItem(
                    label: String(localized: "Adapter"),
                    keyPath: \.externalInputText
                )
            )
        }

        return items
    }

    private func buildVisualizationSection() -> [NSMenuItem] {
        var items: [NSMenuItem] = []

        if Defaults[.showPowerDistribution] {
            items.append(
                createMenuItem(
                    view: PowerSankeyViewWrapper(viewModel: viewModel)
                )
            )
        }

        return items
    }

    private func buildHardwareSection() -> [NSMenuItem] {
        var items: [NSMenuItem] = []

        if Defaults[.showBatteryCycleCount] {
            items.append(
                createInfoItem(label: String(localized: "Cycle Count"), keyPath: \.cycleCountText)
            )
        }
        if Defaults[.showBatteryHealth] {
            items.append(
                createInfoItem(
                    label: String(localized: "Battery Health"),
                    keyPath: \.batteryHealthText
                )
            )
        }

        return items
    }

    private func createInfoItem(
        label: String,
        keyPath: KeyPath<MenuViewModel, String>
    ) -> NSMenuItem {
        createMenuItem(
            view: BatteryAdditionalInfoObserverView(
                label: label,
                viewModel: viewModel,
                keyPath: keyPath
            )
        )
    }

    private static let menuWidth: CGFloat = 300

    private func createMenuItem<V: View>(view: V) -> NSMenuItem {
        let hostingView = NSHostingView(rootView: view)
        let height = hostingView.fittingSize.height
        hostingView.frame = NSRect(
            x: 0,
            y: 0,
            width: Self.menuWidth,
            height: height
        )

        let menuItem = NSMenuItem()
        menuItem.view = hostingView

        return menuItem
    }

    @objc private func handleStartCalibration() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Calibrate the battery?")
        alert.informativeText = String(
            localized:
                "Stasis will run from the battery down to 15%, charge to 100% and hold for an hour, then return to your charge limit. This takes several hours; keep your Mac plugged in."
        )
        alert.addButton(withTitle: String(localized: "Start Calibration"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        viewModel.startCalibration()
    }

    @objc private func handleOpenUpdate() {
        viewModel.openAvailableUpdate()
    }

    @objc private func handleCancelCalibration() {
        viewModel.cancelCalibration()
    }

    @objc private func handleSettings() {
        settingsWindowController.showSettings()
    }

    @objc private func handleQuit() {
        viewModel.quit()
    }
}

struct BatteryMainInfoView: View {
    let viewModel: MenuViewModel

    var body: some View {
        BatteryMainInfo(
            label: String(localized: "Battery"),
            value: viewModel.batteryPercentageText
        )
    }
}

struct BatteryAdditionalInfoObserverView: View {
    let label: String
    let viewModel: MenuViewModel
    let keyPath: KeyPath<MenuViewModel, String>

    var body: some View {
        BatteryAdditionalInfo(label: label, value: viewModel[keyPath: keyPath])
    }
}

struct PowerSankeyViewWrapper: View {
    let viewModel: MenuViewModel

    var body: some View {
        PowerSankeyView(
            powerSource: viewModel.powerSource,
            isCharging: viewModel.isCharging,
            batteryPower: viewModel.batteryPower,
            adapterPower: viewModel.adapterPower,
            systemPower: viewModel.systemPower
        )
    }
}

struct ChargeLimitOverrideToggleView: View {
    let viewModel: MenuViewModel

    var body: some View {
        HStack {
            Text("Charge Limit Override")
            Spacer(minLength: 20)
            Toggle(
                "Charge Limit Override",
                isOn: Binding(
                    get: { viewModel.chargeLimitOverrideActive },
                    set: { _ in viewModel.toggleChargeLimitOverride() }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(viewModel.forceDischargeActive)
        }
        .foregroundColor(.secondary)
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }
}

struct ForceDischargeToggleView: View {
    let viewModel: MenuViewModel

    var body: some View {
        HStack {
            Text("Force Discharge")
            Spacer(minLength: 20)
            Toggle(
                "Force Discharge",
                isOn: Binding(
                    get: { viewModel.forceDischargeActive },
                    set: { _ in viewModel.toggleForceDischarge() }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(viewModel.chargeLimitOverrideActive)
        }
        .foregroundColor(.secondary)
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }
}
