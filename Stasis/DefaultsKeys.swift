import Defaults
import Foundation
import smc_types

extension MagSafeLEDState: Defaults.Serializable {}

enum PercentageDisplayLocation: String, Defaults.Serializable, CaseIterable, Identifiable {
    case hidden
    case nextToIcon
    case insideIcon

    var id: String { rawValue }
}

nonisolated struct BatteryHealthSample: Codable, Equatable, Sendable, Defaults.Serializable {
    var date: Date
    var health: Int
    var cycleCount: Int
}

nonisolated enum CalibrationPhase: String, Codable, Sendable, Defaults.Serializable {
    case dischargingToLow
    case chargingToFull
    case returningToLimit
}

nonisolated struct BatteryUsageInsights: Codable, Equatable, Sendable, Defaults.Serializable {
    var trackingSince: Date
    var lastSampleDate: Date
    var trackedSeconds: Double = 0
    var secondsAboveEightyPercent: Double = 0
    /// Only time with a temperature reading counts toward the hot share.
    var temperatureTrackedSeconds: Double = 0
    var secondsHot: Double = 0
    var dischargeSessions: Int = 0
    var totalDischargeDepth: Int = 0
    /// Set while unplugged: the level the current discharge started from.
    var dischargeStartPercentage: Int?
}

extension Defaults.Keys {
    // General
    static let launchAtLogin = Key<Bool>("launchAtLogin", default: false)
    static let hasSeenWelcome = Key<Bool>("hasSeenWelcome", default: false)
    static let checkForUpdatesAutomatically = Key<Bool>("checkForUpdatesAutomatically", default: true)
    static let lastUpdateCheck = Key<Date?>("lastUpdateCheck")
    static let lastNotifiedUpdateVersion = Key<String?>("lastNotifiedUpdateVersion")

    // Status Icon
    static let batteryPercentageDisplayLocation = Key<PercentageDisplayLocation>(
        "batteryPercentageDisplayLocation", default: .nextToIcon)
    static let showBatteryStateInStatusIcon = Key<Bool>(
        "showBatteryStateInStatusIcon", default: true)
    static let colorBatteryFillByLevel = Key<Bool>("colorBatteryFillByLevel", default: true)

    // Notifications
    static let disableNotifications = Key<Bool>("disableNotifications", default: false)
    static let showChargingStatusChangedNotification = Key<Bool>(
        "showChargingStatusChangedNotification", default: true)
    static let lowBatteryReminderEnabled = Key<Bool>("lowBatteryReminderEnabled", default: true)

    // Menu Dashboard
    static let showTimeTillDischarge = Key<Bool>("showTimeTillDischarge", default: true)
    static let showBatteryCycleCount = Key<Bool>("showBatteryCycleCount", default: true)
    static let showBatteryHealth = Key<Bool>("showBatteryHealth", default: true)
    static let showBatteryTemperature = Key<Bool>("showBatteryTemperature", default: false)
    static let showPowerSource = Key<Bool>("showPowerSource", default: false)
    static let showUptime = Key<Bool>("showUptime", default: true)
    static let showBatteryMode = Key<Bool>("showBatteryMode", default: true)
    static let showInternalPower = Key<Bool>("showInternalPower", default: true)
    static let showExternalPower = Key<Bool>("showExternalPower", default: true)
    static let showPowerDistribution = Key<Bool>("showPowerDistribution", default: false)

    // Charging
    static let manageCharging = Key<Bool>("manageCharging", default: false)
    static let chargeLimit = Key<Int>("chargeLimit", default: 80)
    static let chargeLimitOverrideApplied = Key<Bool>("chargeLimitOverrideApplied", default: false)
    static let sailingMode = Key<Bool>("sailingMode", default: true)
    static let sailingModeLimit = Key<Int>("sailingModeLimit", default: 5)
    static let automaticDischarge = Key<Bool>("automaticDischarge", default: true)
    static let disableSleepUntilChargeLimit = Key<Bool>("disableSleepUntilChargeLimit", default: false)

    // Charging - Heat Protection
    static let enableHeatProtectionMode = Key<Bool>(
        "enableHeatProtectionMode", default: true)
    static let heatProtectionLimit = Key<Int>("heatProtectionLimit", default: 40)

    // Charging - MagSafe LED Control
    static let manageMagSafeLED = Key<Bool>("manageMagSafeLED", default: true)
    static let heatProtectionMagSafeLEDState = Key<MagSafeLEDState>(
        "heatProtectionMagSafeLEDState", default: MagSafeLEDState.blinkOrangeSlow)
    static let blinkMagSafeLEDWhenLow = Key<Bool>("blinkMagSafeLEDWhenLow", default: true)
    static let fadeMagSafeLEDAtLimit = Key<Bool>("fadeMagSafeLEDAtLimit", default: true)

    // Charging - Desk Mode
    static let deskModeEnabled = Key<Bool>("deskModeEnabled", default: false)
    static let deskModeAfterDays = Key<Int>("deskModeAfterDays", default: 2)
    static let deskModeLimit = Key<Int>("deskModeLimit", default: 60)
    static let adapterConnectedSince = Key<Date?>("adapterConnectedSince")

    // Charging - Heat-Aware Limit
    static let heatAwareLimitEnabled = Key<Bool>("heatAwareLimitEnabled", default: false)
    static let heatAwareThreshold = Key<Int>("heatAwareThreshold", default: 35)
    static let heatAwareLimit = Key<Int>("heatAwareLimit", default: 70)

    // Charging - Calibration
    static let calibrationPhase = Key<CalibrationPhase?>("calibrationPhase")
    static let calibrationFullSince = Key<Date?>("calibrationFullSince")
    static let lastCalibrationDate = Key<Date?>("lastCalibrationDate")
    static let calibrationReminderEnabled = Key<Bool>("calibrationReminderEnabled", default: true)
    /// When reminders started counting, so a Mac that was never calibrated isn't nagged on day one.
    static let calibrationReminderBaseline = Key<Date?>("calibrationReminderBaseline")
    static let lastCalibrationReminderDate = Key<Date?>("lastCalibrationReminderDate")

    // Battery Usage Insights
    static let batteryUsageInsights = Key<BatteryUsageInsights?>("batteryUsageInsights")

    // Battery Health History
    static let batteryHealthHistory = Key<[BatteryHealthSample]>("batteryHealthHistory", default: [])

    // Advanced
    static let useHardwarePercentage = Key<Bool>("useHardwarePercentage", default: false)
}
