import Charts
import Defaults
import SwiftUI

struct DashboardSettingsView: View {
    @Default(.showPowerSource) var showPowerSource
    @Default(.showTimeTillDischarge) var showTimeTillDischarge
    @Default(.showUptime) var showUptime
    @Default(.showBatteryMode) var showBatteryMode
    @Default(.showBatteryTemperature) var showBatteryTemperature
    @Default(.showBatteryCycleCount) var showBatteryCycleCount
    @Default(.showBatteryHealth) var showBatteryHealth
    @Default(.showInternalPower) var showInternalPower
    @Default(.showExternalPower) var showExternalPower
    @Default(.showPowerDistribution) var showPowerDistribution
    @Default(.batteryHealthHistory) var batteryHealthHistory
    @Default(.batteryUsageInsights) var batteryUsageInsights

    var body: some View {
        Form {
            Section {
                Toggle("Power source", isOn: $showPowerSource)
                Toggle("Time until discharge", isOn: $showTimeTillDischarge)
                Toggle("Uptime", isOn: $showUptime)
                Toggle("Battery mode", isOn: $showBatteryMode)
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Status")
                    Text(
                        "General system and battery status information shown in the menu dropdown."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }

            Section("Battery Health") {
                Toggle("Cycle count", isOn: $showBatteryCycleCount)
                Toggle("Health", isOn: $showBatteryHealth)
                Toggle("Temperature", isOn: $showBatteryTemperature)
            }

            Section("Power") {
                Toggle("Battery Power Metrics", isOn: $showInternalPower)
                Toggle("Adapter Power Metrics", isOn: $showExternalPower)
            }

            Section("Visuals") {
                Toggle("Power distribution diagram", isOn: $showPowerDistribution)
            }

            Section {
                BatteryHealthHistoryChart(samples: batteryHealthHistory)
                if let insights = batteryUsageInsights {
                    BatteryUsageInsightsView(insights: insights)
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Health History")
                    Text("One reading per day, stored only on this Mac.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0)
    }
}

struct BatteryUsageInsightsView: View {
    let insights: BatteryUsageInsights

    private func share(_ part: Double, of whole: Double) -> String {
        guard whole > 0 else { return "—" }
        return (part / whole).formatted(.percent.precision(.fractionLength(0)))
    }

    var body: some View {
        LabeledContent("Time above 80%") {
            Text(share(insights.secondsAboveEightyPercent, of: insights.trackedSeconds))
                .monospacedDigit()
        }
        LabeledContent("Time at \(Int(BatteryService.hotTemperatureCelsius))°C or hotter") {
            Text(share(insights.secondsHot, of: insights.temperatureTrackedSeconds))
                .monospacedDigit()
        }
        LabeledContent("Average discharge") {
            if insights.dischargeSessions > 0 {
                Text(
                    "\(insights.totalDischargeDepth / insights.dischargeSessions)% over \(insights.dischargeSessions) sessions"
                )
                .monospacedDigit()
            } else {
                Text("No discharges yet")
            }
        }
        Text("Tracking since \(insights.trackingSince.formatted(date: .abbreviated, time: .omitted)).")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }
}

struct BatteryHealthHistoryChart: View {
    let samples: [BatteryHealthSample]
    @State private var selectedDate: Date?

    private var selectedSample: BatteryHealthSample? {
        guard let selectedDate else { return nil }
        return samples.min {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }
    }

    /// Health moves a few points over months; a 0-based axis would flatten it into a line.
    private var healthDomain: ClosedRange<Int> {
        let lowest = samples.map(\.health).min() ?? 0
        return max(0, lowest - 5)...100
    }

    var body: some View {
        if samples.count < 2 {
            Text(
                samples.first.map {
                    "Health \($0.health)% at \($0.cycleCount) cycles. The chart fills in as daily readings accumulate."
                } ?? "No readings yet."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                summary
                Chart {
                    ForEach(samples, id: \.date) { sample in
                        LineMark(
                            x: .value("Date", sample.date, unit: .day),
                            y: .value("Health", sample.health)
                        )
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.monotone)
                    }
                    if let selectedSample {
                        RuleMark(x: .value("Date", selectedSample.date, unit: .day))
                            .foregroundStyle(.secondary.opacity(0.4))
                        PointMark(
                            x: .value("Date", selectedSample.date, unit: .day),
                            y: .value("Health", selectedSample.health)
                        )
                        .symbolSize(64)
                    }
                }
                .chartYScale(domain: healthDomain)
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(.quaternary)
                        AxisValueLabel {
                            if let health = value.as(Int.self) { Text("\(health)%") }
                        }
                    }
                }
                .chartXSelection(value: $selectedDate)
                .frame(height: 160)
            }
        }
    }

    @ViewBuilder
    private var summary: some View {
        let shown = selectedSample ?? samples.last
        if let shown, let first = samples.first {
            HStack {
                Text("\(shown.health)% health · \(shown.cycleCount) cycles")
                    .monospacedDigit()
                Spacer()
                Text(shown.date, format: .dateTime.month().day().year())
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            if selectedSample == nil {
                Text("\(first.health - shown.health) points and \(shown.cycleCount - first.cycleCount) cycles since \(first.date.formatted(.dateTime.month().day().year()))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    DashboardSettingsView()
}
