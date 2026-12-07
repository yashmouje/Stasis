import SwiftUI

struct PowerSankeyView: View {
    let powerSource: PowerSource
    let isCharging: Bool
    let batteryPower: Double
    let adapterPower: Double
    let systemPower: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweepClock = SweepClock()

    private enum Layout {
        static let nodeWidth: CGFloat = 60
        static let gap: CGFloat = 5
        static let spacerHeight: CGFloat = 20
        static let largeNodeHeight: CGFloat = 100
        static let viewHeight: CGFloat = 125
        static let flowOpacity: Double = 0.15
        static let powerLabelSize: CGFloat = 13
        static let powerLabelSpacing: CGFloat = 45
        static let glowOpacity: Double = 0.14
        static let glowWidth: CGFloat = 80
    }

    /// Points per second the glow travels: an unhurried sweep at low power, quicker under load.
    private static func sweepSpeed(watts: Double) -> CGFloat {
        min(70 + CGFloat(abs(watts)) * 3, 220)
    }

    private func flowCanvas(
        _ draw: @escaping (GraphicsContext, CGSize, TimeInterval) -> Void
    ) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                draw(context, size, time)
            }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                flowsAndLabels

                HStack {
                    leftNodes
                    Spacer()
                    rightNodes
                }
            }
        }
        .frame(height: Layout.viewHeight)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var flowsAndLabels: some View {
        switch powerSource {
        case .acAdapter:
            if batteryPower > 0 {
                flowCanvas { context, size, time in
                    drawSplitSankeyFlow(context: context, size: size, time: time)
                }
                VStack(spacing: Layout.powerLabelSpacing) {
                    PowerLabel(power: batteryPower)
                    PowerLabel(power: systemPower)
                }
            } else {
                flowCanvas { context, size, time in
                    drawSimpleFlow(context: context, size: size, watts: adapterPower, time: time)
                }
                PowerLabel(power: adapterPower)
            }

        case .both:
            flowCanvas { context, size, time in
                drawMergeSankeyFlow(context: context, size: size, time: time)
            }
            VStack(spacing: Layout.powerLabelSpacing) {
                PowerLabel(power: batteryPower)
                PowerLabel(power: adapterPower)
            }

        case .battery:
            flowCanvas { context, size, time in
                drawSimpleFlow(context: context, size: size, watts: systemPower, time: time)
            }
            PowerLabel(power: systemPower)
        }
    }

    @ViewBuilder
    private var leftNodes: some View {
        VStack {
            switch powerSource {
            case .acAdapter:
                if batteryPower > 0 {
                    NodeView(
                        icon: "bolt.fill",
                        value: abs(adapterPower),
                        isLeftSide: true
                    )
                    .frame(height: Layout.largeNodeHeight)
                } else {
                    NodeView(
                        icon: "powerplug.fill",
                        value: nil,
                        isLeftSide: true
                    )
                }
            case .both:
                NodeView(icon: "battery.100", value: nil, isLeftSide: true)
                Spacer(minLength: Layout.spacerHeight)
                NodeView(icon: "powerplug.fill", value: nil, isLeftSide: true)
            case .battery:
                NodeView(icon: "battery.100", value: nil, isLeftSide: true)
            }
        }
    }

    @ViewBuilder
    private var rightNodes: some View {
        VStack {
            switch powerSource {
            case .acAdapter:
                if batteryPower > 0 {
                    NodeView(
                        icon: isCharging ? "battery.100.bolt" : "battery.100",
                        value: nil,
                        isLeftSide: false
                    )
                    Spacer(minLength: Layout.spacerHeight)
                    NodeView(
                        icon: "laptopcomputer",
                        value: nil,
                        isLeftSide: false
                    )
                } else {
                    NodeView(
                        icon: "laptopcomputer",
                        value: nil,
                        isLeftSide: false
                    )
                }
            case .both:
                NodeView(
                    icon: "laptopcomputer",
                    value: systemPower,
                    isLeftSide: false
                )
                .frame(height: Layout.largeNodeHeight)
            case .battery:
                NodeView(icon: "laptopcomputer", value: nil, isLeftSide: false)
            }
        }
    }

    private func drawMergeSankeyFlow(context: GraphicsContext, size: CGSize, time: TimeInterval) {
        let leftX = Layout.nodeWidth + Layout.gap
        let rightX = size.width - Layout.nodeWidth - Layout.gap
        let smallHeight = (size.height - Layout.spacerHeight) / 2

        drawTube(
            context: context,
            topLeft: CGPoint(x: leftX, y: 0),
            bottomLeft: CGPoint(x: leftX, y: smallHeight),
            topRight: CGPoint(
                x: rightX,
                y: size.height / 2 - Layout.largeNodeHeight / 2
            ),
            bottomRight: CGPoint(x: rightX, y: size.height / 2),
            tube: 0,
            watts: batteryPower,
            time: time
        )

        drawTube(
            context: context,
            topLeft: CGPoint(x: leftX, y: size.height - smallHeight),
            bottomLeft: CGPoint(x: leftX, y: size.height),
            topRight: CGPoint(x: rightX, y: size.height / 2),
            bottomRight: CGPoint(
                x: rightX,
                y: size.height / 2 + Layout.largeNodeHeight / 2
            ),
            tube: 1,
            watts: adapterPower,
            time: time
        )
    }

    private func drawSplitSankeyFlow(context: GraphicsContext, size: CGSize, time: TimeInterval) {
        let leftX = Layout.nodeWidth + Layout.gap
        let rightX = size.width - Layout.nodeWidth - Layout.gap
        let smallHeight = (size.height - Layout.spacerHeight) / 2

        drawTube(
            context: context,
            topLeft: CGPoint(
                x: leftX,
                y: size.height / 2 - Layout.largeNodeHeight / 2
            ),
            bottomLeft: CGPoint(x: leftX, y: size.height / 2),
            topRight: CGPoint(x: rightX, y: 0),
            bottomRight: CGPoint(x: rightX, y: smallHeight),
            tube: 0,
            watts: batteryPower,
            time: time
        )

        drawTube(
            context: context,
            topLeft: CGPoint(x: leftX, y: size.height / 2),
            bottomLeft: CGPoint(
                x: leftX,
                y: size.height / 2 + Layout.largeNodeHeight / 2
            ),
            topRight: CGPoint(x: rightX, y: size.height - smallHeight),
            bottomRight: CGPoint(x: rightX, y: size.height),
            tube: 1,
            watts: systemPower,
            time: time
        )
    }

    private func drawSimpleFlow(
        context: GraphicsContext, size: CGSize, watts: Double, time: TimeInterval
    ) {
        let leftX = Layout.nodeWidth + Layout.gap
        let rightX = size.width - Layout.nodeWidth - Layout.gap

        drawTube(
            context: context,
            topLeft: CGPoint(x: leftX, y: 0),
            bottomLeft: CGPoint(x: leftX, y: size.height),
            topRight: CGPoint(x: rightX, y: 0),
            bottomRight: CGPoint(x: rightX, y: size.height),
            tube: 0,
            watts: watts,
            time: time
        )
    }

    /// Draws a curved "tube" between four corners, with a glow sweeping from left to right.
    private func drawTube(
        context: GraphicsContext,
        topLeft: CGPoint,
        bottomLeft: CGPoint,
        topRight: CGPoint,
        bottomRight: CGPoint,
        tube: Int,
        watts: Double,
        time: TimeInterval
    ) {
        let controlX = topLeft.x + (topRight.x - topLeft.x) * 0.5

        let path = Path { p in
            p.move(to: topLeft)
            p.addCurve(
                to: topRight,
                control1: CGPoint(x: controlX, y: topLeft.y),
                control2: CGPoint(x: controlX, y: topRight.y)
            )
            p.addLine(to: bottomRight)
            p.addCurve(
                to: bottomLeft,
                control1: CGPoint(x: controlX, y: bottomRight.y),
                control2: CGPoint(x: controlX, y: bottomLeft.y)
            )
            p.closeSubpath()
        }

        context.fill(
            path,
            with: .color(Color.primary.opacity(Layout.flowOpacity))
        )

        guard abs(watts) >= 1 else { return }
        var glow = context
        glow.clip(to: path)

        // The glow enters fully hidden left of the tube and leaves fully hidden on the right, so
        // the loop restarts without a visible jump.
        let span = topRight.x - topLeft.x + Layout.glowWidth
        let travelled = sweepClock.advance(
            tube: tube, to: time, speed: Self.sweepSpeed(watts: watts), wrappingAt: span)
        let glowStart = topLeft.x - Layout.glowWidth + travelled
        let bounds = path.boundingRect
        let highlight = Color.primary.opacity(Layout.glowOpacity)
        glow.fill(
            Path(CGRect(x: glowStart, y: bounds.minY, width: Layout.glowWidth, height: bounds.height)),
            with: .linearGradient(
                Gradient(colors: [highlight.opacity(0), highlight, highlight.opacity(0)]),
                startPoint: CGPoint(x: glowStart, y: 0),
                endPoint: CGPoint(x: glowStart + Layout.glowWidth, y: 0)
            )
        )
    }
}
/// Advances each tube's glow by elapsed time × current speed. Deriving the position from absolute
/// time × speed instead would make it jump whenever the wattage, and so the speed, changes.
private final class SweepClock {
    /// Longer gaps (the menu was closed) resume where the glow was rather than leaping ahead.
    private static let maximumStep: TimeInterval = 0.1
    private var positions: [Int: CGFloat] = [:]
    private var lastTimes: [Int: TimeInterval] = [:]

    func advance(tube: Int, to time: TimeInterval, speed: CGFloat, wrappingAt span: CGFloat) -> CGFloat {
        let step = lastTimes[tube].map { min(max(time - $0, 0), Self.maximumStep) } ?? 0
        lastTimes[tube] = time
        let position = ((positions[tube] ?? 0) + CGFloat(step) * speed).truncatingRemainder(dividingBy: span)
        positions[tube] = position
        return position
    }
}

struct PowerLabel: View {
    let power: Double
    var body: some View {
        Text(String(format: "%.0f W", abs(power)))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
    }
}

struct NodeView: View {
    let icon: String
    let value: Double?
    let isLeftSide: Bool
    let cornerRadius: CGFloat = 16.0

    var body: some View {
        ZStack {
            UnevenRoundedRectangle(
                topLeadingRadius: isLeftSide ? cornerRadius : 0,
                bottomLeadingRadius: isLeftSide ? cornerRadius : 0,
                bottomTrailingRadius: isLeftSide ? 0 : cornerRadius,
                topTrailingRadius: isLeftSide ? 0 : cornerRadius,
                style: .continuous
            )
            .fill(Color.primary.opacity(0.05))
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: isLeftSide ? cornerRadius : 0,
                    bottomLeadingRadius: isLeftSide ? cornerRadius : 0,
                    bottomTrailingRadius: isLeftSide ? 0 : cornerRadius,
                    topTrailingRadius: isLeftSide ? 0 : cornerRadius,
                    style: .continuous
                )
                .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1)
            )
            .frame(width: 60)

            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                if let value {
                    Text(String(format: "%.0f W", value))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

#Preview {
    NodeView(icon: "battery.100.bolt", value: 36.5, isLeftSide: true).frame(
        height: 100
    )
}

#Preview {
    let items: [(PowerSource, Bool, Double, Double, Double)] = [
        (.both, false, -20.16, 36.0, 56.16),
        (.acAdapter, true, 20.0, 30.0, 10.0),
        (.battery, false, -18.63, 0.0, 18.63),
        (.acAdapter, false, 0.0, 25.0, 25.0),
        (.acAdapter, false, 23, 39, 16),
    ]
    LazyVGrid(
        columns: [
            GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()),
        ],
        spacing: 16
    ) {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            PowerSankeyView(
                powerSource: item.0,
                isCharging: item.1,
                batteryPower: item.2,
                adapterPower: item.3,
                systemPower: item.4
            )
            .frame(height: 125)
        }
    }
    .padding(12)
    .frame(width: 900)
}
