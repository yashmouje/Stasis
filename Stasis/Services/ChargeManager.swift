import Defaults
import Foundation
import IOKit.pwr_mgt
import Observation
import UserNotifications
import os.log
import smc_types

/// Force discharge turns itself off here so it can't run the battery flat while plugged in.
private let forceDischargeFloorPercentage = 10
/// On the macOS Charge Limit path heat protection toggles the adapter, so it waits for the battery to
/// cool this far below the limit before reconnecting instead of flapping at the threshold.
private let heatProtectionHysteresisCelsius = 2.0
private let lowBatteryLEDThresholdPercentage = 25
/// Below the lowest macOS Charge Limit the adapter is cut at the target and reconnected this far
/// below it, so the battery tops up in shallow mid-range cycles instead of toggling every percent.
private let softwareLimitBandPercentage = 3
private let heatAwareHysteresisCelsius = 2.0
private let calibrationLowPercentage = 15
/// Holding at full lets the gauge settle and the cells balance before returning to the limit.
private let calibrationFullHold: TimeInterval = 60 * 60
private let calibrationReminderInterval: TimeInterval = 30 * 24 * 60 * 60
private let calibrationReminderRepeatInterval: TimeInterval = 7 * 24 * 60 * 60
private let lowBatteryReminderPercentage = 20
/// The LED can't blend colors, but shifting how long each period spends on amber versus green reads
/// as a fade. Writes go through the root helper at roughly 20 per second, which sets the period.
private let limitReachedFadeDuration: TimeInterval = 2.5
private let limitReachedFadePeriod: TimeInterval = 0.06
/// Slices shorter than this are skipped rather than spending a write on an invisible flash.
private let limitReachedFadeMinimumSlice: TimeInterval = 0.008

private enum ChargeCommand {
    case charging
    case adapter
    case magSafeLED
    case nativeChargeLimit
}

@MainActor
@Observable
class ChargeManager {
    private let batteryService: BatteryService

    private var metricsObservation: Task<Void, Never>?
    private var settingsObservation: Task<Void, Never>?

    private var lastAdapterConnected: Bool?
    private var lastManageChargingEnabled: Bool?
    private var hasReachedChargeLimit = false
    private var lastNotifiedChargingState: Bool?

    private(set) var chargeLimitOverrideActive = false
    private(set) var forceDischargeActive = false
    private var heatProtectionIssue: String?
    private var heatProtectionHoldingAdapter = false
    private var limitHoldingAdapter = false
    private var lowBatteryReminderSent = false
    private(set) var deskModeActive = false
    private(set) var heatAwareLimitActive = false
    private(set) var calibrationPhase: CalibrationPhase? = Defaults[.calibrationPhase] {
        didSet { Defaults[.calibrationPhase] = calibrationPhase }
    }
    private var lastLEDTarget: MagSafeLEDState?
    private var limitReachedFadeTask: Task<Void, Never>?
    private var commandErrors: [ChargeCommand: String] = [:]
    private var appliedNativeChargeLimit: Int?
    private var nativeChargeLimitWritesInFlight = 0
    private var nativeChargeLimitDisableError: String?
    private var manageChargingObservation: Task<Void, Never>?
    private var nativeChargeLimitObservation: Task<Void, Never>?
    private var startupTask: Task<Void, Never>?
    private var sleepAssertionID: IOPMAssertionID = IOPMAssertionID(kIOPMNullAssertionID)

    private let logger = Logger(
        subsystem: "com.yashmouje.stasis",
        category: "ChargeManager"
    )

    var chargeManagementIssue: String? {
        guard Defaults[.manageCharging] else { return nativeChargeLimitDisableError }
        switch ChargingHelperManager.shared.helperStatus {
        case .notInstalled:
            // The macOS Charge Limit needs no helper; it only adds the optional advanced controls.
            if batteryService.deviceCapabilities.usesNativeChargeLimit {
                return commandErrors.values.sorted().first
            }
            return String(localized: "Charging helper is not installed. Reinstall it in Settings.")
        case .requiresApproval:
            return String(localized: "Approve Stasis in System Settings \u{2192} Login Items.")
        case .notResponding:
            return String(localized: "Charging helper isn't responding. Repair it in Settings.")
        case .installed:
            return commandErrors.values.sorted().first ?? heatProtectionIssue
        }
    }

    /// Calibration drains the battery while plugged in, which needs adapter control.
    var calibrationAvailable: Bool { forceDischargeAvailable }

    var chargeStatusNote: String? {
        guard Defaults[.manageCharging] else { return nil }
        switch calibrationPhase {
        case .dischargingToLow:
            return String(localized: "Calibrating: discharging to \(calibrationLowPercentage)%")
        case .chargingToFull:
            return String(localized: "Calibrating: charging to 100% and holding for an hour")
        case .returningToLimit:
            return String(localized: "Calibrating: returning to your charge limit")
        case nil:
            break
        }
        if heatAwareLimitActive {
            return String(localized: "Battery is warm: holding at \(Defaults[.heatAwareLimit])%")
        }
        if deskModeActive {
            return String(localized: "Desk mode: holding at \(Defaults[.deskModeLimit])%")
        }
        return nil
    }

    var helperInstalled: Bool {
        ChargingHelperManager.shared.helperStatus == .installed
    }

    var forceDischargeAvailable: Bool {
        batteryService.deviceCapabilities.adapterControl && helperInstalled
    }

    /// Heat protection pauses charging through the SMC where possible, otherwise by cutting the
    /// adapter, which needs the helper.
    var heatProtectionSupported: Bool {
        let capabilities = batteryService.deviceCapabilities
        return capabilities.chargingControl
            || (capabilities.usesNativeChargeLimit && capabilities.adapterControl && helperInstalled)
    }

    init(batteryService: BatteryService) {
        self.batteryService = batteryService
        clampChargeLimitToNativeRange()
        // Adopt the macOS limit before the first evaluation so a change made in System Settings
        // while Stasis was closed is not overwritten by the stored value.
        startupTask = Task { [weak self] in
            await self?.syncFromNativeChargeLimit()
            guard let self, !Task.isCancelled else { return }
            self.startObservingMetrics()
            self.startObservingSettings()
            self.startObservingManageCharging()
            self.startObservingNativeChargeLimit()
        }
    }

    private func clampChargeLimitToNativeRange() {
        let capabilities = batteryService.deviceCapabilities
        guard capabilities.usesNativeChargeLimit,
            let minimum = capabilities.nativeChargeLimits.first,
            Defaults[.chargeLimit] < minimum
        else { return }
        logger.info("Raising charge limit to the macOS minimum of \(minimum)%")
        Defaults[.chargeLimit] = minimum
    }

    private func startObservingMetrics() {
        metricsObservation = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                self.evaluate(controlState: self.batteryService.controlState)
                await withCheckedContinuation { continuation in
                    withObservationTracking {
                        _ = self.batteryService.controlState
                        _ = ChargingHelperManager.shared.helperStatus
                    } onChange: {
                        Task { @MainActor in
                            continuation.resume()
                        }
                    }
                }
            }
        }
    }

    private func startObservingSettings() {
        settingsObservation = Task { [weak self] in
            for await _ in Defaults.updates(
                [
                    .manageCharging, .sailingMode, .automaticDischarge,
                    .disableSleepUntilChargeLimit,
                    .enableHeatProtectionMode, .manageMagSafeLED, .blinkMagSafeLEDWhenLow,
                    .useHardwarePercentage,
                    .chargeLimit, .sailingModeLimit, .heatProtectionLimit,
                    .heatProtectionMagSafeLEDState,
                    .deskModeEnabled, .deskModeAfterDays, .deskModeLimit,
                    .heatAwareLimitEnabled, .heatAwareThreshold, .heatAwareLimit,
                ],
                initial: false
            ) {
                guard let self else { return }
                self.evaluate(controlState: self.batteryService.controlState)
            }
        }
    }

    private func startObservingManageCharging() {
        manageChargingObservation = Task { [weak self] in
            for await enabled in Defaults.updates(.manageCharging, initial: false) {
                guard let self else { return }
                self.nativeChargeLimitDisableError = nil
                if !enabled && self.batteryService.deviceCapabilities.usesNativeChargeLimit {
                    self.disableNativeChargeLimit()
                }
            }
        }
    }

    private func startObservingNativeChargeLimit() {
        guard batteryService.deviceCapabilities.usesNativeChargeLimit,
            let changes = batteryService.nativeChargeLimitChanges()
        else { return }
        nativeChargeLimitObservation = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                await self.syncFromNativeChargeLimit()
            }
        }
    }

    private func syncFromNativeChargeLimit() async {
        guard batteryService.deviceCapabilities.usesNativeChargeLimit, Defaults[.manageCharging]
        else { return }

        let observedLimit: Int
        do {
            observedLimit = try await batteryService.currentNativeChargeLimit()
        } catch {
            logger.error("Failed to read native charge limit: \(error)")
            return
        }

        // Adopting mid-write or during a failing write would replace the user's limit with a value
        // Stasis itself is still trying to change.
        guard nativeChargeLimitWritesInFlight == 0, commandErrors[.nativeChargeLimit] == nil else {
            return
        }
        // An override left active by a previous launch is not a limit the user chose. The next
        // evaluation restores the stored limit.
        if appliedNativeChargeLimit == nil && Defaults[.chargeLimitOverrideApplied] { return }
        // Our own writes also post the change notification; only adopt changes made elsewhere.
        guard observedLimit != appliedNativeChargeLimit else { return }

        logger.info("macOS charge limit changed to \(observedLimit)%, adopting it")
        appliedNativeChargeLimit = observedLimit
        chargeLimitOverrideActive = false
        if Defaults[.chargeLimit] != observedLimit {
            Defaults[.chargeLimit] = observedLimit
        }
    }

    private func evaluate(controlState: BatteryControlState) {
        var stateWasCleared = false

        if controlState.adapterConnected != lastAdapterConnected {
            logger.info("Adapter connection changed: \(controlState.adapterConnected)")
            lastAdapterConnected = controlState.adapterConnected
            clearCachedState()
            stateWasCleared = true
            if !controlState.adapterConnected {
                Defaults[.adapterConnectedSince] = nil
            } else if Defaults[.adapterConnectedSince] == nil {
                Defaults[.adapterConnectedSince] = Date()
            }
        }

        updateLowBatteryReminder(controlState: controlState)
        if Defaults[.manageCharging] {
            advanceCalibration(batteryPercentage: controlState.batteryPercentage)
            remindToCalibrateIfDue()
        } else if calibrationPhase != nil {
            cancelCalibration()
        }

        guard Defaults[.manageCharging], controlState.adapterConnected else {
            if chargeLimitOverrideActive, !controlState.adapterConnected {
                chargeLimitOverrideActive = false
            }
            if forceDischargeActive, !controlState.adapterConnected {
                forceDischargeActive = false
            }
            resetToDefaults()
            return
        }

        let capabilities = batteryService.deviceCapabilities
        guard helperInstalled || capabilities.usesNativeChargeLimit else {
            updateSleepAssertion(shouldPreventSleep: false)
            return
        }

        if forceDischargeActive && !forceDischargeAvailable {
            forceDischargeActive = false
        }
        if forceDischargeActive && controlState.batteryPercentage <= forceDischargeFloorPercentage {
            logger.info("Battery reached \(forceDischargeFloorPercentage)%, stopping force discharge")
            forceDischargeActive = false
        }

        if lastManageChargingEnabled != true {
            lastManageChargingEnabled = true
            clearCachedState()
            stateWasCleared = true
        }

        let chargeLimit = effectiveChargeLimit(controlState: controlState)
        let batteryPercentage =
            Defaults[.useHardwarePercentage]
            ? controlState.hardwareBatteryPercentage : controlState.batteryPercentage

        if capabilities.usesNativeChargeLimit {
            // macOS enforces its limit against the displayed percentage. The hardware percentage
            // can sit a point below while macOS holds, which would read as "still charging".
            evaluateNativeChargeLimit(
                chargeLimit: chargeLimit,
                batteryPercentage: controlState.batteryPercentage,
                capabilities: capabilities
            )
            return
        }

        if stateWasCleared && Defaults[.sailingMode]
            && batteryPercentage >= chargeLimit - Defaults[.sailingModeLimit] {
            hasReachedChargeLimit = true
        }

        var desiredCharging: Bool?
        var desiredAdapter: Bool?
        var desiredLED: MagSafeLEDState?
        var chargingStateReason: String?

        if batteryPercentage > chargeLimit {
            hasReachedChargeLimit = true
            desiredCharging = false
            desiredAdapter = Defaults[.automaticDischarge] ? false : true
            desiredLED = Defaults[.manageMagSafeLED] ? .green : nil
            chargingStateReason = "Battery is above the charge limit of \(chargeLimit)%"
        } else if batteryPercentage == chargeLimit {
            hasReachedChargeLimit = true
            desiredCharging = false
            desiredAdapter = true
            desiredLED = Defaults[.manageMagSafeLED] ? .green : nil
            chargingStateReason = "Battery has reached the charge limit of \(chargeLimit)%"
        } else if Defaults[.sailingMode] {
            let sailingThreshold = chargeLimit - Defaults[.sailingModeLimit]
            let inSailingRange = batteryPercentage >= sailingThreshold

            if inSailingRange && hasReachedChargeLimit {
                desiredCharging = false
                desiredAdapter = true
                desiredLED = Defaults[.manageMagSafeLED] ? .green : nil
                chargingStateReason = "Sailing mode is maintaining charge below \(chargeLimit)%"
            } else {
                let droppedOutOfSailingRange = !inSailingRange && hasReachedChargeLimit
                hasReachedChargeLimit = false
                desiredCharging = true
                desiredAdapter = true
                desiredLED = Defaults[.manageMagSafeLED] ? .orange : nil
                if inSailingRange {
                    chargingStateReason = "Charging to reach charge limit of \(chargeLimit)%"
                } else if droppedOutOfSailingRange {
                    chargingStateReason =
                        "Battery dropped below sailing threshold of \(sailingThreshold)%"
                } else {
                    chargingStateReason = "Battery is below the charge limit of \(chargeLimit)%"
                }
            }
        } else {
            desiredCharging = true
            desiredAdapter = true
            desiredLED = Defaults[.manageMagSafeLED] ? .orange : nil
            chargingStateReason = "Battery is below the charge limit of \(chargeLimit)%"
        }

        let heatProtectionEnabled = Defaults[.enableHeatProtectionMode] && heatProtectionSupported
        updateHeatProtectionIssue(
            enabled: heatProtectionEnabled, temperature: controlState.batteryTemperature)

        if heatProtectionEnabled, let batteryTemperature = controlState.batteryTemperature,
            batteryTemperature > Double(Defaults[.heatProtectionLimit])
        {
            desiredCharging = false
            chargingStateReason =
                "Battery temperature exceeds \(Defaults[.heatProtectionLimit])°C"
            if Defaults[.manageMagSafeLED] {
                desiredLED = Defaults[.heatProtectionMagSafeLEDState]
            }
        }

        if forceDischargeActive || calibrationPhase == .dischargingToLow {
            desiredCharging = false
            desiredAdapter = false
        } else if calibrationPhase == .returningToLimit && batteryPercentage > chargeLimit {
            desiredAdapter = false
        }

        if let desiredCharging, capabilities.chargingControl {
            setCharging(enabled: desiredCharging)
            sendChargingStateNotification(
                charging: desiredCharging, reason: chargingStateReason
            )
        }
        if let desiredAdapter, capabilities.adapterControl {
            setAdapter(enabled: desiredAdapter)
        }
        if let desiredLED, capabilities.hasMagSafe, capabilities.magsafeLEDControl {
            applyLED(desiredLED, batteryPercentage: batteryPercentage)
        }

        let shouldPreventSleep = Defaults[.disableSleepUntilChargeLimit]
            && desiredCharging == true
        updateSleepAssertion(shouldPreventSleep: shouldPreventSleep)
    }

    private func evaluateNativeChargeLimit(
        chargeLimit: Int,
        batteryPercentage: Int,
        capabilities: DeviceCapabilities
    ) {
        let nativeLimit = supportedNativeLimit(for: chargeLimit, capabilities: capabilities)
        if nativeLimit != appliedNativeChargeLimit {
            setNativeChargeLimit(nativeLimit)
        }

        let canHoldAdapter = helperInstalled && capabilities.adapterControl
        switch calibrationPhase {
        case .dischargingToLow:
            limitHoldingAdapter = canHoldAdapter
        case .returningToLimit:
            limitHoldingAdapter = canHoldAdapter && batteryPercentage > chargeLimit
        case .chargingToFull:
            limitHoldingAdapter = false
        case nil:
            if canHoldAdapter && chargeLimit < nativeLimit {
                if batteryPercentage >= chargeLimit {
                    limitHoldingAdapter = true
                } else if batteryPercentage <= chargeLimit - softwareLimitBandPercentage {
                    limitHoldingAdapter = false
                }
            } else {
                limitHoldingAdapter = false
            }
        }

        let wouldCharge =
            !forceDischargeActive && !limitHoldingAdapter && batteryPercentage < nativeLimit

        let heatProtectionEnabled = Defaults[.enableHeatProtectionMode] && heatProtectionSupported
        let temperature = batteryService.controlState.batteryTemperature
        updateHeatProtectionIssue(enabled: heatProtectionEnabled, temperature: temperature)
        let heatProtectionLimit = Double(Defaults[.heatProtectionLimit])
        if !heatProtectionEnabled || !wouldCharge {
            heatProtectionHoldingAdapter = false
        } else if let temperature {
            if temperature > heatProtectionLimit {
                heatProtectionHoldingAdapter = true
            } else if temperature <= heatProtectionLimit - heatProtectionHysteresisCelsius {
                heatProtectionHoldingAdapter = false
            }
        }

        let charging = wouldCharge && !heatProtectionHoldingAdapter
        let reason: String
        if heatProtectionHoldingAdapter {
            reason = "Battery temperature exceeds \(Defaults[.heatProtectionLimit])°C"
        } else if calibrationPhase == .dischargingToLow {
            reason = "Calibrating: discharging to \(calibrationLowPercentage)%"
        } else if limitHoldingAdapter {
            reason = "Holding at \(chargeLimit)%"
        } else if charging {
            reason = "Battery is below the charge limit of \(nativeLimit)%"
        } else {
            reason = "Battery has reached the charge limit of \(nativeLimit)%"
        }
        sendChargingStateNotification(charging: charging, reason: reason)

        // Adapter and LED control are optional extras here; without the helper only the macOS
        // Charge Limit is managed.
        if helperInstalled {
            if capabilities.adapterControl {
                setAdapter(
                    enabled: !forceDischargeActive && !heatProtectionHoldingAdapter
                        && !limitHoldingAdapter)
            }
            if Defaults[.manageMagSafeLED], capabilities.hasMagSafe, capabilities.magsafeLEDControl {
                let ledState: MagSafeLEDState
                if heatProtectionHoldingAdapter {
                    ledState = Defaults[.heatProtectionMagSafeLEDState]
                } else if calibrationPhase == .dischargingToLow {
                    ledState = .off
                } else {
                    ledState = charging ? .orange : .green
                }
                applyLED(ledState, batteryPercentage: batteryPercentage)
            }
        }

        updateSleepAssertion(
            shouldPreventSleep: Defaults[.disableSleepUntilChargeLimit] && charging)
    }

    private func updateHeatProtectionIssue(enabled: Bool, temperature: Double?) {
        // Without a reading the threshold check can never trip, so say so instead of silently
        // charging unprotected.
        heatProtectionIssue =
            enabled && temperature == nil
            ? String(localized: "Heat protection is inactive: battery temperature is unavailable.")
            : nil
    }

    /// The limit to enforce right now: calibration and the override raise it to 100, desk mode and
    /// the heat-aware limit lower it.
    private func effectiveChargeLimit(controlState: BatteryControlState) -> Int {
        let userLimit = Defaults[.chargeLimit]

        let connectedSince = Defaults[.adapterConnectedSince]
        let deskModeDelay = TimeInterval(Defaults[.deskModeAfterDays]) * 24 * 60 * 60
        deskModeActive =
            Defaults[.deskModeEnabled] && controlState.adapterConnected
            && connectedSince.map { Date().timeIntervalSince($0) >= deskModeDelay } ?? false

        if Defaults[.heatAwareLimitEnabled], let temperature = controlState.batteryTemperature {
            let threshold = Double(Defaults[.heatAwareThreshold])
            if temperature >= threshold {
                heatAwareLimitActive = true
            } else if temperature <= threshold - heatAwareHysteresisCelsius {
                heatAwareLimitActive = false
            }
        } else {
            heatAwareLimitActive = false
        }

        if calibrationPhase == .chargingToFull || chargeLimitOverrideActive { return 100 }
        var limit = userLimit
        if deskModeActive { limit = min(limit, Defaults[.deskModeLimit]) }
        if heatAwareLimitActive { limit = min(limit, Defaults[.heatAwareLimit]) }
        return limit
    }

    func startCalibration() {
        guard calibrationAvailable, calibrationPhase == nil else { return }
        logger.info("Starting battery calibration")
        chargeLimitOverrideActive = false
        forceDischargeActive = false
        Defaults[.calibrationFullSince] = nil
        calibrationPhase = .dischargingToLow
        postNotification(
            identifier: "calibration",
            title: String(localized: "Calibration Started"),
            body: String(
                localized:
                    "Stasis will discharge to \(calibrationLowPercentage)%, charge to 100%, then return to your limit. Keep your Mac plugged in."
            ))
        evaluate(controlState: batteryService.controlState)
    }

    func cancelCalibration() {
        guard calibrationPhase != nil else { return }
        logger.info("Cancelling battery calibration")
        calibrationPhase = nil
        Defaults[.calibrationFullSince] = nil
        limitHoldingAdapter = false
        evaluate(controlState: batteryService.controlState)
    }

    private func advanceCalibration(batteryPercentage: Int) {
        switch calibrationPhase {
        case .dischargingToLow where batteryPercentage <= calibrationLowPercentage:
            logger.info("Calibration reached \(calibrationLowPercentage)%, charging to full")
            calibrationPhase = .chargingToFull
        case .chargingToFull where batteryPercentage >= 100:
            guard let fullSince = Defaults[.calibrationFullSince] else {
                Defaults[.calibrationFullSince] = Date()
                return
            }
            if Date().timeIntervalSince(fullSince) >= calibrationFullHold {
                logger.info("Calibration held at full, returning to the charge limit")
                calibrationPhase = .returningToLimit
            }
        case .returningToLimit where batteryPercentage <= Defaults[.chargeLimit]:
            logger.info("Calibration complete")
            calibrationPhase = nil
            Defaults[.calibrationFullSince] = nil
            Defaults[.lastCalibrationDate] = Date()
            postNotification(
                identifier: "calibration",
                title: String(localized: "Calibration Complete"),
                body: String(localized: "The battery gauge is recalibrated and back at your charge limit."))
        default:
            break
        }
    }

    private func remindToCalibrateIfDue() {
        guard Defaults[.calibrationReminderEnabled], calibrationAvailable, calibrationPhase == nil
        else { return }
        let now = Date()
        guard let baseline = Defaults[.lastCalibrationDate] ?? Defaults[.calibrationReminderBaseline]
        else {
            Defaults[.calibrationReminderBaseline] = now
            return
        }
        guard now.timeIntervalSince(baseline) >= calibrationReminderInterval else { return }
        if let lastReminder = Defaults[.lastCalibrationReminderDate],
            now.timeIntervalSince(lastReminder) < calibrationReminderRepeatInterval
        {
            return
        }
        Defaults[.lastCalibrationReminderDate] = now
        postNotification(
            identifier: "calibrationReminder",
            title: String(localized: "Time to Calibrate"),
            body: String(
                localized:
                    "It's been over a month. Calibrating keeps the battery percentage and health readings accurate. Start it from the Stasis menu."
            ))
    }

    private func updateLowBatteryReminder(controlState: BatteryControlState) {
        if controlState.adapterConnected {
            lowBatteryReminderSent = false
            return
        }
        guard Defaults[.lowBatteryReminderEnabled], !lowBatteryReminderSent,
            controlState.batteryPercentage > 0,
            controlState.batteryPercentage <= lowBatteryReminderPercentage
        else { return }
        lowBatteryReminderSent = true
        postNotification(
            identifier: "lowBatteryReminder",
            title: String(localized: "Battery at \(controlState.batteryPercentage)%"),
            body: String(localized: "Plug in soon. Deep discharges wear the battery faster."))
    }

    private func supportedNativeLimit(for chargeLimit: Int, capabilities: DeviceCapabilities) -> Int {
        capabilities.nativeChargeLimits.first { $0 >= chargeLimit }
            ?? capabilities.nativeChargeLimits.last ?? chargeLimit
    }

    private func clearCachedState() {
        lastNotifiedChargingState = nil
        hasReachedChargeLimit = false
        heatProtectionHoldingAdapter = false
        limitHoldingAdapter = false
        // Plugging in at the limit is not "reaching" it, so the next green must not fade in.
        lastLEDTarget = nil
        cancelLimitReachedFade()
    }

    private func resetToDefaults() {
        commandErrors.removeAll()
        heatProtectionIssue = nil
        heatProtectionHoldingAdapter = false
        limitHoldingAdapter = false
        hasReachedChargeLimit = false
        lastManageChargingEnabled = false
        lastLEDTarget = nil
        cancelLimitReachedFade()
        updateSleepAssertion(shouldPreventSleep: false)
        guard ChargingHelperManager.shared.isInstalled else { return }
        let capabilities = batteryService.deviceCapabilities
        if capabilities.chargingControl {
            setCharging(enabled: true)
        }
        if capabilities.adapterControl {
            setAdapter(enabled: true)
        }
        if capabilities.hasMagSafe, capabilities.magsafeLEDControl {
            setLED(state: .reset)
        }
    }

    private func setCharging(enabled: Bool) {
        logger.info("Setting charging: \(enabled)")
        Task {
            do {
                try await batteryService.manageBatteryCharging(enabled: enabled)
                commandSucceeded(.charging)
                batteryService.scheduleSinglePoll()
            } catch {
                logger.error("Failed to set charging to \(enabled): \(error)")
                commandFailed(.charging, error: error)
            }
        }
    }

    private func setAdapter(enabled: Bool) {
        logger.info("Setting adapter: \(enabled)")
        Task {
            do {
                try await batteryService.manageExternalPower(enabled: enabled)
                commandSucceeded(.adapter)
                batteryService.scheduleSinglePoll()
            } catch {
                logger.error("Failed to set adapter to \(enabled): \(error)")
                commandFailed(.adapter, error: error)
            }
        }
    }

    /// Layers the low-battery blink and the limit-reached fade over the state the charge logic chose.
    private func applyLED(_ requested: MagSafeLEDState, batteryPercentage: Int) {
        var target = requested
        if target == .orange && Defaults[.blinkMagSafeLEDWhenLow]
            && batteryPercentage < lowBatteryLEDThresholdPercentage
        {
            target = .blinkOrangeFast
        }

        let previous = lastLEDTarget
        lastLEDTarget = target

        guard target == .green else {
            cancelLimitReachedFade()
            setLED(state: target)
            return
        }
        let wasCharging = previous == .orange || previous == .blinkOrangeFast
        if wasCharging && Defaults[.fadeMagSafeLEDAtLimit] {
            fadeToLimitReached()
            return
        }
        // Evaluations keep arriving during the fade; it settles on green by itself.
        guard limitReachedFadeTask == nil else { return }
        setLED(state: .green)
    }

    private func fadeToLimitReached() {
        cancelLimitReachedFade()
        logger.info("Charge limit reached, fading MagSafe LED from amber to green")
        limitReachedFadeTask = Task { [weak self] in
            let start = Date()
            while !Task.isCancelled {
                let progress = Date().timeIntervalSince(start) / limitReachedFadeDuration
                guard progress < 1 else { break }
                let amberSlice = limitReachedFadePeriod * (1 - progress)
                let greenSlice = limitReachedFadePeriod * progress
                if amberSlice >= limitReachedFadeMinimumSlice {
                    self?.setLED(state: .orange)
                    try? await Task.sleep(for: .seconds(amberSlice))
                }
                if greenSlice >= limitReachedFadeMinimumSlice {
                    self?.setLED(state: .green)
                    try? await Task.sleep(for: .seconds(greenSlice))
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.limitReachedFadeTask = nil
            self.setLED(state: .green)
        }
    }

    private func cancelLimitReachedFade() {
        limitReachedFadeTask?.cancel()
        limitReachedFadeTask = nil
    }

    private func setLED(state: MagSafeLEDState) {
        logger.info("Setting MagSafe LED: \(String(describing: state))")
        Task {
            do {
                try await batteryService.manageMagsafeLED(target: state)
                commandSucceeded(.magSafeLED)
            } catch {
                logger.error("Failed to set LED to \(String(describing: state)): \(error)")
                commandFailed(.magSafeLED, error: error)
            }
        }
    }

    private func setNativeChargeLimit(_ limit: Int) {
        logger.info("Setting native charge limit: \(limit)%")
        // Set before the call completes so evaluations that run in the meantime don't resend it.
        appliedNativeChargeLimit = limit
        nativeChargeLimitWritesInFlight += 1
        // Any limit other than the user's own (override, calibration) must be restored on quit.
        let isOverride =
            limit != supportedNativeLimit(
                for: Defaults[.chargeLimit], capabilities: batteryService.deviceCapabilities)
        // Stored before the write so quitting during an override can't lose the user's limit.
        if isOverride {
            Defaults[.chargeLimitOverrideApplied] = true
        }
        Task {
            defer { nativeChargeLimitWritesInFlight -= 1 }
            do {
                try await batteryService.setNativeChargeLimit(limit)
                commandSucceeded(.nativeChargeLimit)
                if !isOverride {
                    Defaults[.chargeLimitOverrideApplied] = false
                }
            } catch {
                logger.error("Failed to set native charge limit to \(limit)%: \(error)")
                if appliedNativeChargeLimit == limit {
                    appliedNativeChargeLimit = nil
                }
                commandFailed(.nativeChargeLimit, error: error)
            }
        }
    }

    private func disableNativeChargeLimit() {
        logger.info("Disabling native charge limit")
        appliedNativeChargeLimit = nil
        Defaults[.chargeLimitOverrideApplied] = false
        Task {
            do {
                try await batteryService.disableNativeChargeLimit()
            } catch {
                logger.error("Failed to disable native charge limit: \(error)")
                nativeChargeLimitDisableError = error.localizedDescription
            }
        }
    }

    private func commandSucceeded(_ command: ChargeCommand) {
        commandErrors[command] = nil
    }

    private func commandFailed(_ command: ChargeCommand, error: Error) {
        commandErrors[command] = error.localizedDescription
        // The daemon may have been removed from Login Items while the app was running.
        ChargingHelperManager.shared.refreshStatus()
        Task { await ChargingHelperManager.shared.verifyHelper() }
    }

    private func updateSleepAssertion(shouldPreventSleep: Bool) {
        let assertionActive = sleepAssertionID != IOPMAssertionID(kIOPMNullAssertionID)

        if shouldPreventSleep && !assertionActive {
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertPreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Stasis: Charging towards charge limit" as CFString,
                &sleepAssertionID
            )
            if result == kIOReturnSuccess {
                logger.info("Sleep assertion created")
            } else {
                logger.error("Failed to create sleep assertion: \(result)")
            }
        } else if !shouldPreventSleep && assertionActive {
            IOPMAssertionRelease(sleepAssertionID)
            sleepAssertionID = IOPMAssertionID(kIOPMNullAssertionID)
            logger.info("Sleep assertion released")
        }
    }

    private func sendChargingStateNotification(charging: Bool, reason: String?) {
        guard charging != lastNotifiedChargingState else { return }
        lastNotifiedChargingState = charging

        guard !Defaults[.disableNotifications],
            Defaults[.showChargingStatusChangedNotification]
        else { return }

        postNotification(
            identifier: "chargingStateChanged",
            title: charging ? String(localized: "Charging Resumed") : String(localized: "Charging Paused"),
            body: reason)
    }

    private func postNotification(identifier: String, title: String, body: String?) {
        guard !Defaults[.disableNotifications] else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        if let body {
            content.body = body
        }
        content.sound = .default

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)

        UNUserNotificationCenter.current().add(request) { [logger] error in
            if let error {
                logger.error("Failed to deliver notification: \(error)")
            }
        }
    }

    func toggleChargeLimitOverride() {
        chargeLimitOverrideActive.toggle()
        evaluate(controlState: batteryService.controlState)
    }

    func toggleForceDischarge() {
        guard forceDischargeActive || forceDischargeAvailable else { return }
        forceDischargeActive.toggle()
        evaluate(controlState: batteryService.controlState)
    }

    var needsChargeLimitRestore: Bool {
        batteryService.deviceCapabilities.usesNativeChargeLimit && Defaults[.manageCharging]
            && Defaults[.chargeLimitOverrideApplied]
    }

    func restoreChargeLimitAfterOverride() async {
        // Stop first so an evaluation during the restore can't write the override limit again.
        stop()
        let limit = supportedNativeLimit(
            for: Defaults[.chargeLimit], capabilities: batteryService.deviceCapabilities)
        do {
            try await batteryService.setNativeChargeLimit(limit)
            Defaults[.chargeLimitOverrideApplied] = false
        } catch {
            // chargeLimitOverrideApplied stays set, so the next launch restores the limit.
            logger.error("Failed to restore native charge limit to \(limit)%: \(error)")
        }
    }

    func stop() {
        cancelLimitReachedFade()
        startupTask?.cancel()
        startupTask = nil
        nativeChargeLimitObservation?.cancel()
        nativeChargeLimitObservation = nil
        metricsObservation?.cancel()
        metricsObservation = nil
        settingsObservation?.cancel()
        settingsObservation = nil
        manageChargingObservation?.cancel()
        manageChargingObservation = nil
        updateSleepAssertion(shouldPreventSleep: false)
    }
}
