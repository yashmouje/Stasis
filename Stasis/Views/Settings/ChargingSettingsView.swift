import Defaults
import ServiceManagement
import SwiftUI
import os.log
import smc_types

struct ChargingSettingsView: View {
    @Default(.manageCharging) var manageCharging
    @Default(.chargeLimit) var chargeLimit
    @Default(.sailingMode) var sailingMode
    @Default(.sailingModeLimit) var sailingModeLimit
    @Default(.automaticDischarge) var automaticDischarge
    @Default(.disableSleepUntilChargeLimit) var disableSleepUntilChargeLimit
    @Default(.enableHeatProtectionMode) var enableHeatProtectionMode
    @Default(.heatProtectionLimit) var heatProtectionLimit
    @Default(.manageMagSafeLED) var manageMagSafeLED
    @Default(.heatProtectionMagSafeLEDState) var heatProtectionMagSafeLEDState
    @Default(.blinkMagSafeLEDWhenLow) var blinkMagSafeLEDWhenLow
    @Default(.fadeMagSafeLEDAtLimit) var fadeMagSafeLEDAtLimit
    @Default(.deskModeEnabled) var deskModeEnabled
    @Default(.deskModeAfterDays) var deskModeAfterDays
    @Default(.deskModeLimit) var deskModeLimit
    @Default(.heatAwareLimitEnabled) var heatAwareLimitEnabled
    @Default(.heatAwareThreshold) var heatAwareThreshold
    @Default(.heatAwareLimit) var heatAwareLimit
    @Default(.calibrationReminderEnabled) var calibrationReminderEnabled
    @Default(.lastCalibrationDate) var lastCalibrationDate
    @State private var helperManager = ChargingHelperManager.shared
    @State private var installError: String?

    private let capabilities: DeviceCapabilities

    private let logger = Logger(
        subsystem: "com.yashmouje.stasis",
        category: "ChargingSettingsView"
    )

    init(capabilities: DeviceCapabilities) {
        self.capabilities = capabilities
    }

    private var hasChargingControl: Bool {
        capabilities.chargingControl
    }

    private var hasAdapterControl: Bool {
        capabilities.adapterControl
    }

    private var hasMagSafe: Bool {
        capabilities.hasMagSafe
    }

    private var usesNativeChargeLimit: Bool {
        capabilities.usesNativeChargeLimit
    }

    private var helperInstalled: Bool {
        helperManager.helperStatus == .installed
    }

    /// On the macOS Charge Limit path the helper is optional and only adds these controls.
    private var offersAdvancedControls: Bool {
        usesNativeChargeLimit && (hasAdapterControl || capabilities.magsafeLEDControl)
    }

    private var heatProtectionSupported: Bool {
        hasChargingControl || (usesNativeChargeLimit && hasAdapterControl && helperInstalled)
    }

    private var magSafeLEDAvailable: Bool {
        capabilities.magsafeLEDControl && (!usesNativeChargeLimit || helperInstalled)
    }

    /// Limits below the lowest macOS Charge Limit are held by cutting the adapter, which needs the helper.
    private func belowNativeLimitNote(for limit: Int) -> LocalizedStringKey? {
        guard usesNativeChargeLimit, let minimum = capabilities.nativeChargeLimits.first,
            limit < minimum
        else { return nil }
        if !hasAdapterControl {
            return "macOS can't hold below \(minimum)% on this Mac, so this stops at \(minimum)%."
        }
        if !helperInstalled {
            return "Holding below \(minimum)% requires advanced controls; until then this stops at \(minimum)%."
        }
        return "Below \(minimum)%, Stasis runs from the battery at the target and tops up from \(limit - 3)%."
    }

    private func percentageSlider(
        _ label: LocalizedStringKey, value: Binding<Int>, in range: ClosedRange<Double>, step: Double,
        unit: String = "%"
    ) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }),
                    in: range, step: step)
                Text("\(value.wrappedValue)\(unit)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        } label: {
            Text(label)
        }
    }

    private var helperApprovalRow: some View {
        LabeledContent {
            HStack {
                Button("Open Login Items") {
                    SMAppService.openSystemSettingsLoginItems()
                }
                Button("Check Again") {
                    checkApprovalStatus()
                }
            }
        } label: {
            Text("Approve Stasis in System Settings \u{2192} Login Items to continue. This updates automatically once approved.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var helperNotRespondingRow: some View {
        LabeledContent {
            Button("Repair") {
                repairHelper()
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("The charging helper is registered but isn't responding, usually because Stasis was moved or rebuilt. Repair registers it again from this copy; you may need to approve it in Login Items.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let repairError = helperManager.repairError {
                    Text("Repair failed: \(repairError)")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private var hasAnyControl: Bool {
        hasChargingControl || hasAdapterControl || usesNativeChargeLimit
    }

    private var chargeLimitRange: ClosedRange<Double> {
        guard usesNativeChargeLimit,
            let minimum = capabilities.nativeChargeLimits.first,
            let maximum = capabilities.nativeChargeLimits.last
        else { return 50...100 }
        return Double(minimum)...Double(maximum)
    }

    private let unavailableOnThisVersion: LocalizedStringKey = "Unavailable on this version of macOS."

    private var sailingResumePercentage: Int {
        chargeLimit - sailingModeLimit
    }

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Manage charging",
                    isOn: Binding(
                        get: { manageCharging },
                        set: { newValue in
                            toggleManageCharging(newValue)
                        }
                    )
                )
                .disabled(
                    !hasAnyControl
                        || (!usesNativeChargeLimit && helperManager.helperStatus == .requiresApproval))

                if !usesNativeChargeLimit && helperManager.helperStatus == .requiresApproval {
                    helperApprovalRow
                }

                if manageCharging && !usesNativeChargeLimit && helperManager.helperStatus == .notResponding {
                    helperNotRespondingRow
                }

                if manageCharging && !usesNativeChargeLimit && helperManager.helperStatus == .notInstalled {
                    LabeledContent {
                        Button("Reinstall") {
                            reinstallHelper()
                        }
                    } label: {
                        Text("The charging helper is not installed. Charge management is paused until it is reinstalled.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if manageCharging {
                    LabeledContent {
                        HStack(spacing: 8) {
                            Slider(
                                value: Binding(
                                    get: { Double(chargeLimit) },
                                    set: { chargeLimit = Int($0) }
                                ), in: chargeLimitRange, step: 5
                            )
                            Text("\(chargeLimit)%")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                    } label: {
                        Text("Charge limit")
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Charge Management")
                    Text("Limit the maximum charge level to extend battery lifespan.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                if !hasAnyControl {
                    Text("Charge management is not supported on this device.")
                }
            }

            if manageCharging && offersAdvancedControls {
                Section {
                    Toggle(
                        "Enable advanced controls",
                        isOn: Binding(
                            get: { helperManager.helperStatus != .notInstalled },
                            set: { toggleAdvancedControls($0) }
                        )
                    )

                    if helperManager.helperStatus == .requiresApproval {
                        helperApprovalRow
                    }

                    if helperManager.helperStatus == .notResponding {
                        helperNotRespondingRow
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Advanced Controls")
                        Text(
                            "Installs a helper that runs as root, needed for force discharge, heat protection and MagSafe LED control. The charge limit works without it."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            if manageCharging {
                Section {
                    Toggle(
                        "Automatic discharge",
                        isOn: usesNativeChargeLimit ? .constant(false) : $automaticDischarge
                    )
                    .disabled(!hasAdapterControl || usesNativeChargeLimit)
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Discharge")
                        Text(
                            "Discharge the battery to your charge limit when plugged in above the target level."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                } footer: {
                    if usesNativeChargeLimit {
                        Text(unavailableOnThisVersion)
                    } else if !hasAdapterControl {
                        Text("Adapter control is not supported on this device.")
                    }
                }

                Section {
                    Toggle("Disable sleep until charge limit", isOn: $disableSleepUntilChargeLimit)
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sleep Prevention")
                        Text(
                            "Prevent your Mac from sleeping while charging towards the charge limit. Sleep is re-enabled once the limit is reached or the adapter is disconnected."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle(
                        "Enable sailing mode",
                        isOn: hasChargingControl ? $sailingMode : .constant(false)
                    )
                    .disabled(!hasChargingControl)

                    if sailingMode && hasChargingControl {
                        LabeledContent {
                            HStack(spacing: 8) {
                                Slider(
                                    value: Binding(
                                        get: { Double(sailingModeLimit) },
                                        set: { sailingModeLimit = Int($0) }
                                    ), in: 1...20, step: 1
                                )
                                Text("\(sailingModeLimit)%")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                        } label: {
                            Text("Threshold below limit")
                        }

                        LabeledContent("Charging resumes at") {
                            Text("\(sailingResumePercentage)%")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sailing Mode")
                        Text(
                            "Automatically resume charging when the battery drops below the threshold relative to your charge limit."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                } footer: {
                    if usesNativeChargeLimit {
                        Text(unavailableOnThisVersion)
                    } else if !hasChargingControl {
                        Text("Charging control is not supported on this device.")
                    }
                }

                Section {
                    Toggle(
                        "Enable heat protection",
                        isOn: heatProtectionSupported ? $enableHeatProtectionMode : .constant(false)
                    )
                    .disabled(!heatProtectionSupported)

                    if enableHeatProtectionMode && heatProtectionSupported {
                        LabeledContent {
                            HStack(spacing: 8) {
                                Slider(
                                    value: Binding(
                                        get: { Double(heatProtectionLimit) },
                                        set: { heatProtectionLimit = Int($0) }
                                    ), in: 30...50, step: 1
                                )
                                Text("\(heatProtectionLimit)°C")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                        } label: {
                            Text("Temperature limit")
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Heat Protection")
                        Text(
                            usesNativeChargeLimit
                                ? "Run from the battery instead of charging while the battery temperature exceeds the threshold."
                                : "Pause charging when the battery temperature exceeds the threshold."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                } footer: {
                    if usesNativeChargeLimit && !hasAdapterControl {
                        Text("Adapter control is not supported on this device.")
                    } else if usesNativeChargeLimit && !helperInstalled {
                        Text("Requires advanced controls.")
                    } else if !usesNativeChargeLimit && !hasChargingControl {
                        Text("Charging control is not supported on this device.")
                    }
                }

                Section {
                    Toggle("Enable desk mode", isOn: $deskModeEnabled)
                    if deskModeEnabled {
                        percentageSlider(
                            "After plugged in for", value: $deskModeAfterDays, in: 1...7, step: 1,
                            unit: deskModeAfterDays == 1 ? " day" : " days")
                        percentageSlider("Hold at", value: $deskModeLimit, in: 40...80, step: 5)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Desk Mode")
                        Text(
                            "When your Mac stays plugged in for days, hold a lower charge where the battery ages slowest. Unplugging ends it."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                } footer: {
                    if deskModeEnabled, let note = belowNativeLimitNote(for: deskModeLimit) {
                        Text(note)
                    }
                }

                Section {
                    Toggle("Enable heat-aware limit", isOn: $heatAwareLimitEnabled)
                    if heatAwareLimitEnabled {
                        percentageSlider(
                            "When battery reaches", value: $heatAwareThreshold, in: 30...45, step: 1,
                            unit: "°C")
                        percentageSlider("Hold at", value: $heatAwareLimit, in: 50...80, step: 5)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Heat-Aware Limit")
                        Text(
                            "Heat at a high charge wears the battery fastest. Lower the limit while the battery is warm, and restore it once it cools 2°C below the threshold."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                } footer: {
                    if heatAwareLimitEnabled, let note = belowNativeLimitNote(for: heatAwareLimit) {
                        Text(note)
                    }
                }

                Section {
                    Toggle("Remind me monthly", isOn: $calibrationReminderEnabled)
                        .disabled(!hasAdapterControl || (usesNativeChargeLimit && !helperInstalled))
                    LabeledContent("Last calibrated") {
                        Text(
                            lastCalibrationDate.map { $0.formatted(date: .abbreviated, time: .omitted) }
                                ?? String(localized: "Never")
                        )
                        .foregroundStyle(.secondary)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Calibration")
                        Text(
                            "Holding a limit for months lets the battery gauge drift. Calibrating runs a full cycle to keep the percentage and health readings accurate. Start it from the Stasis menu."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                } footer: {
                    if !hasAdapterControl {
                        Text("Adapter control is not supported on this device.")
                    } else if usesNativeChargeLimit && !helperInstalled {
                        Text("Requires advanced controls.")
                    }
                }

                if hasMagSafe {
                    Section {
                        Toggle(
                            "Manage MagSafe LED",
                            isOn: magSafeLEDAvailable ? $manageMagSafeLED : .constant(false)
                        )
                        .disabled(!magSafeLEDAvailable)

                        if manageMagSafeLED && magSafeLEDAvailable {
                            Toggle("Blink fast while charging below 25%", isOn: $blinkMagSafeLEDWhenLow)
                            Toggle("Fade from amber to green when the charge limit is reached", isOn: $fadeMagSafeLEDAtLimit)
                            if enableHeatProtectionMode && heatProtectionSupported {
                                Picker(
                                    "LED during heat protection",
                                    selection: $heatProtectionMagSafeLEDState
                                ) {
                                    Text("Off").tag(MagSafeLEDState.off)
                                    Text("Green").tag(MagSafeLEDState.green)
                                    Text("Orange").tag(MagSafeLEDState.orange)
                                    Text("Blinking Orange Slow").tag(MagSafeLEDState.blinkOrangeSlow)
                                    Text("Blinking Orange Fast").tag(MagSafeLEDState.blinkOrangeFast)
                                }
                            }
                        }
                    } header: {
                        Text("MagSafe LED Control")
                    } footer: {
                        if !capabilities.magsafeLEDControl {
                            Text("MagSafe LED control is not supported on this device.")
                        } else if !magSafeLEDAvailable {
                            Text("Requires advanced controls.")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0)
        .animation(.default, value: manageCharging)
        .animation(.default, value: sailingMode)
        .animation(.default, value: enableHeatProtectionMode)
        .animation(.default, value: deskModeEnabled)
        .animation(.default, value: heatAwareLimitEnabled)
        .animation(.default, value: manageMagSafeLED)
        .animation(.default, value: helperManager.helperStatus)
        .task {
            await helperManager.verifyHelper()
        }
        // macOS posts nothing when the user approves the helper in System Settings, so poll while
        // approval is pending and the pane is open.
        .task(id: helperManager.helperStatus) {
            while helperManager.helperStatus == .requiresApproval && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                checkApprovalStatus()
            }
        }
        .alert(
            "Failed to install charging helper",
            isPresented: Binding(
                get: { installError != nil },
                set: { if !$0 { installError = nil } }
            )
        ) {
            Button("Ok") { installError = nil }
        } message: {
            if let installError {
                Text(installError)
            }
        }
    }

    private func toggleManageCharging(_ enabled: Bool) {
        if usesNativeChargeLimit {
            manageCharging = enabled
            // Turning charge management off should leave nothing running as root.
            if !enabled && helperManager.helperStatus != .notInstalled {
                toggleAdvancedControls(false)
            }
            return
        }
        do {
            if enabled {
                try helperManager.install()
                if helperManager.helperStatus == .installed {
                    manageCharging = true
                }
            } else {
                try helperManager.uninstall()
                manageCharging = false
            }
        } catch {
            logger.error("Failed to \(enabled ? "install" : "uninstall") charging helper: \(error)")
            installError = error.localizedDescription
        }
    }

    private func toggleAdvancedControls(_ enabled: Bool) {
        do {
            if enabled {
                try helperManager.install()
            } else {
                try helperManager.uninstall()
            }
        } catch {
            logger.error("Failed to \(enabled ? "install" : "uninstall") charging helper: \(error)")
            installError = error.localizedDescription
        }
    }

    private func reinstallHelper() {
        do {
            try helperManager.install()
        } catch {
            logger.error("Failed to reinstall charging helper: \(error)")
            installError = error.localizedDescription
        }
    }

    private func repairHelper() {
        do {
            try helperManager.repair()
        } catch {
            logger.error("Failed to repair charging helper: \(error)")
        }
    }

    private func checkApprovalStatus() {
        let wasAwaitingApproval = helperManager.helperStatus == .requiresApproval
        helperManager.refreshStatus()
        if wasAwaitingApproval && helperManager.helperStatus == .installed {
            Task { await helperManager.verifyHelper() }
        }
        // On the macOS Charge Limit path the helper is separate from charge management.
        if helperManager.helperStatus == .installed && !usesNativeChargeLimit {
            manageCharging = true
        }
    }
}

#Preview {
    ChargingSettingsView(
        capabilities: DeviceCapabilities(
            chargingControl: true,
            adapterControl: true,
            hasMagSafe: true,
            magsafeLEDControl: true
        )
    )
}
