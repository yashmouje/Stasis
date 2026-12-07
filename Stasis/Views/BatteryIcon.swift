import AppKit
import SwiftUI

struct BatteryIconState: Equatable {
    var level: Int
    var chargingMode: ChargingMode
    var isLowPowerModeEnabled: Bool
    var percentageDisplayLocation: PercentageDisplayLocation
    var showsLowBatteryWarning: Bool
    var colorsFillByLevel: Bool = false

    var accessibilityDescription: String {
        var parts = [String(localized: "Battery \(clampedLevel) percent")]
        switch chargingMode {
        case .charging: parts.append(String(localized: "charging"))
        case .pluggedIn: parts.append(String(localized: "plugged in"))
        case .discharging: break
        }
        if isLowPowerModeEnabled { parts.append(String(localized: "low power mode")) }
        return parts.joined(separator: ", ")
    }

    fileprivate var clampedLevel: Int { min(max(level, 0), 100) }

    fileprivate var accent: BatteryAccent? {
        // The level color already turns red when low, and the status mark shows charging.
        if colorsFillByLevel { return .level(clampedLevel) }
        if showsLowBatteryWarning && clampedLevel <= 20 { return .critical }
        if isLowPowerModeEnabled { return .lowPower }
        if chargingMode == .charging { return .charging }
        return nil
    }

    fileprivate var status: StatusMark? {
        switch chargingMode {
        case .charging: .bolt
        case .pluggedIn: .heldDot
        case .discharging: nil
        }
    }
}

private enum BatteryAccent {
    case critical
    case lowPower
    case charging
    case level(Int)

    // Fully red at or below 20%, yellow at 50%, fully green from 80%, the usual charge limit.
    private static let redUntil = 20.0
    private static let yellowAt = 50.0
    private static let greenFrom = 80.0

    var color: NSColor {
        switch self {
        case .critical: .systemRed
        case .lowPower: .systemYellow
        case .charging: .systemGreen
        case .level(let level): Self.levelColor(Double(level))
        }
    }

    // A cut-out label shows the menu bar through the fill, which is unreadable on yellow in a light menu bar.
    var knocksOutLabel: Bool {
        switch self {
        case .lowPower: false
        case .level(let level): Double(level) <= Self.redUntil + 10 || Double(level) >= Self.greenFrom - 10
        case .critical, .charging: true
        }
    }

    private static func levelColor(_ level: Double) -> NSColor {
        if level <= redUntil { return .systemRed }
        if level >= greenFrom { return .systemGreen }
        if level <= yellowAt {
            let fraction = (level - redUntil) / (yellowAt - redUntil)
            return NSColor.systemRed.blended(withFraction: fraction, of: .systemYellow) ?? .systemYellow
        }
        let fraction = (level - yellowAt) / (greenFrom - yellowAt)
        return NSColor.systemYellow.blended(withFraction: fraction, of: .systemGreen) ?? .systemGreen
    }
}

/// The mark beside the capsule: a bolt while charging, a green dot while powered but not charging,
/// which is what holding at the charge limit looks like.
private enum StatusMark {
    case bolt
    case heldDot

    static let slotWidth: CGFloat = 7
    static let dotDiameter: CGFloat = 5
    static let boltHeight: CGFloat = 10

    // Rendered large and scaled down so the stroke weight doesn't depend on the drawn size.
    static let boltImage = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 64, weight: .black))

    // Symbol images pad the glyph on every side, so size by the drawn glyph to hit the intended height.
    static let boltGlyphFraction: CGSize = measureGlyphFraction(of: boltImage)

    private static func measureGlyphFraction(of image: NSImage?) -> CGSize {
        let fallback = CGSize(width: 1, height: 1)
        guard let image, image.size.width > 0, image.size.height > 0,
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(image.size.width.rounded(.up)),
                pixelsHigh: Int(image.size.height.rounded(.up)),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return fallback }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()

        var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard minX <= maxX, minY <= maxY else { return fallback }
        return CGSize(
            width: CGFloat(maxX - minX + 1) / CGFloat(bitmap.pixelsWide),
            height: CGFloat(maxY - minY + 1) / CGFloat(bitmap.pixelsHigh)
        )
    }
}

enum BatteryIcon {
    private enum Outline {
        static let bodySize = CGSize(width: 22, height: 11)
        static let strokeOpacity: CGFloat = 0.45
        static let fillInset: CGFloat = 2
    }

    private enum Inside {
        static let bodySize = CGSize(width: 26, height: 13)
        static let trackOpacity: CGFloat = 0.35
        static let fontSize: CGFloat = 10.5
    }

    private static let statusSpacing: CGFloat = 3
    private static let verticalPadding: CGFloat = 1

    @MainActor
    static func image(for state: BatteryIconState) -> NSImage {
        let isInside = state.percentageDisplayLocation == .insideIcon
        let bodySize = isInside ? Inside.bodySize : Outline.bodySize
        let statusWidth = state.status == nil ? 0 : statusSpacing + StatusMark.slotWidth
        let size = CGSize(
            width: (bodySize.width + statusWidth).rounded(.up),
            height: bodySize.height + verticalPadding * 2
        )
        let image = NSImage(size: size, flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // The knockouts use destination-out blending. The layer confines them to the icon so they
            // never cut through what AppKit drew underneath, like the highlighted button background.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            let body = CGRect(
                origin: CGPoint(x: 0, y: (bounds.height - bodySize.height) / 2), size: bodySize)
            if isInside {
                drawInsideCapsule(state, body: body, context: context)
            } else {
                drawOutlineCapsule(state, body: body, context: context)
            }
            if let status = state.status {
                let center = CGPoint(
                    x: body.maxX + statusSpacing + StatusMark.slotWidth / 2, y: body.midY)
                drawStatus(status, centeredAt: center, context: context)
            }
            context.endTransparencyLayer()
            return true
        }
        // A template image lets the menu bar apply its own tint, vibrancy, and inactive-display dimming.
        // Colored states can't be expressed as a template and resolve dynamic colors at draw time instead.
        image.isTemplate = state.accent == nil && state.status != .heldDot
        image.accessibilityDescription = state.accessibilityDescription
        return image
    }

    // Template rendering only reads alpha, so a fully opaque label color keeps both rendering modes equally bright.
    private static var inkColor: CGColor {
        NSColor.labelColor.withAlphaComponent(1).cgColor
    }

    private static func drawOutlineCapsule(
        _ state: BatteryIconState, body: CGRect, context: CGContext
    ) {
        let ink = inkColor
        context.setLineWidth(1)
        context.setStrokeColor(ink.copy(alpha: Outline.strokeOpacity) ?? ink)
        context.addPath(capsulePath(body.insetBy(dx: 0.5, dy: 0.5)))
        context.strokePath()

        let track = body.insetBy(dx: Outline.fillInset, dy: Outline.fillInset)
        let fillWidth = levelWidth(state.clampedLevel, of: track.width, context: context)
        guard fillWidth > 0 else { return }
        context.saveGState()
        // Clipping to the track keeps a low fill following the capsule's curve instead of
        // shrinking into a dot.
        context.addPath(capsulePath(track))
        context.clip()
        context.setFillColor(state.accent?.color.cgColor ?? ink)
        context.fill(CGRect(x: track.minX, y: track.minY, width: fillWidth, height: track.height))
        context.restoreGState()
    }

    private static func drawInsideCapsule(
        _ state: BatteryIconState, body: CGRect, context: CGContext
    ) {
        let ink = inkColor
        context.saveGState()
        context.addPath(capsulePath(body))
        context.clip()

        context.setFillColor(ink.copy(alpha: Inside.trackOpacity) ?? ink)
        context.fill(body)

        let fillWidth = levelWidth(state.clampedLevel, of: body.width, context: context)
        context.setFillColor(state.accent?.color.cgColor ?? ink)
        context.fill(CGRect(x: body.minX, y: body.minY, width: fillWidth, height: body.height))

        if state.accent?.knocksOutLabel ?? true {
            knockOut(context: context) {
                drawLabel(state, centeredIn: body, color: ink, context: context)
            }
        } else {
            drawLabel(state, centeredIn: body, color: NSColor.black.cgColor, context: context)
        }
        context.restoreGState()
    }

    private static func drawLabel(
        _ state: BatteryIconState, centeredIn rect: CGRect, color: CGColor, context: CGContext
    ) {
        // Condensed digits leave room for "100" with even padding at a legible size.
        let font = NSFont.systemFont(ofSize: Inside.fontSize, weight: .bold, width: .condensed)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "\(state.clampedLevel)", attributes: attributes))
        let inkBounds = CTLineGetImageBounds(line, context)

        context.saveGState()
        context.textMatrix = .identity
        context.setFillColor(color)
        // Center the glyph ink rather than the line box so the label sits optically centered in the body.
        context.textPosition = CGPoint(
            x: rect.midX - inkBounds.midX,
            y: snapToPixel(rect.midY - inkBounds.midY, context: context)
        )
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private static func drawStatus(_ status: StatusMark, centeredAt center: CGPoint, context: CGContext) {
        switch status {
        case .heldDot:
            let radius = StatusMark.dotDiameter / 2
            context.setFillColor(NSColor.systemGreen.cgColor)
            context.fillEllipse(
                in: CGRect(x: center.x - radius, y: center.y - radius,
                    width: StatusMark.dotDiameter, height: StatusMark.dotDiameter))
        case .bolt:
            guard let image = StatusMark.boltImage, image.size.height > 0 else { return }
            let imageHeight = StatusMark.boltHeight / StatusMark.boltGlyphFraction.height
            let drawSize = CGSize(
                width: imageHeight * image.size.width / image.size.height, height: imageHeight)
            let drawRect = CGRect(
                x: center.x - drawSize.width / 2, y: center.y - drawSize.height / 2,
                width: drawSize.width, height: drawSize.height)
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            image.draw(in: drawRect)
            context.setBlendMode(.sourceIn)
            context.setFillColor(inkColor)
            context.fill(drawRect.insetBy(dx: -1, dy: -1))
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    private static func knockOut(context: CGContext, _ draw: () -> Void) {
        context.saveGState()
        context.setBlendMode(.destinationOut)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func levelWidth(_ level: Int, of width: CGFloat, context: CGContext) -> CGFloat {
        guard level > 0 else { return 0 }
        let pixel = 1 / pixelScale(of: context)
        return max(snapToPixel(width * CGFloat(level) / 100, context: context), pixel * 2)
    }

    private static func snapToPixel(_ value: CGFloat, context: CGContext) -> CGFloat {
        let scale = pixelScale(of: context)
        return (value * scale).rounded() / scale
    }

    private static func pixelScale(of context: CGContext) -> CGFloat {
        max(1, abs(context.userSpaceToDeviceSpaceTransform.a))
    }

    private static func capsulePath(_ rect: CGRect) -> CGPath {
        Path(roundedRect: rect, cornerRadius: rect.height / 2, style: .circular).cgPath
    }
}

#Preview {
    let levels = [100, 80, 50, 20, 5]
    let modes: [ChargingMode] = [.discharging, .charging, .pluggedIn]
    VStack(alignment: .leading, spacing: 12) {
        ForEach(
            [PercentageDisplayLocation.hidden, .insideIcon], id: \.self
        ) { location in
            ForEach(levels, id: \.self) { level in
                HStack(spacing: 16) {
                    ForEach(modes, id: \.self) { mode in
                        Image(
                            nsImage: BatteryIcon.image(
                                for: BatteryIconState(
                                    level: level,
                                    chargingMode: mode,
                                    isLowPowerModeEnabled: false,
                                    percentageDisplayLocation: location,
                                    showsLowBatteryWarning: true
                                ))
                        )
                    }
                }
            }
        }
    }
    .padding()
}
