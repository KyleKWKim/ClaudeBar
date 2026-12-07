import AppKit
import SwiftUI

/// The status item's icon: two small stacked bars — the weekly "All models"
/// limit on top, the most urgent detail limit (session or Fable) below — in
/// claude.ai's severity colors. Drawn lazily so it follows the menu bar's
/// light/dark appearance.
public enum MenuBarIcon {
    public static let barWidth: CGFloat = 16
    /// Transparent space after the bars, so the numbers don't crowd them.
    public static let trailingGap: CGFloat = 4
    /// The title beside the bars — the font the status item used before.
    public static let titleFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    private static let barHeight: CGFloat = 4
    private static let gap: CGFloat = 3
    private static let imageHeight: CGFloat = 16

    public static func image(for limits: MenuBarLimits) -> NSImage {
        let size = NSSize(width: barWidth + trailingGap, height: imageHeight)
        let image = NSImage(size: size, flipped: true) { _ in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let gauges = [limits.total] + (limits.detail.map { [$0] } ?? [])
            let total = CGFloat(gauges.count) * barHeight + CGFloat(gauges.count - 1) * gap
            var y = (imageHeight - total) / 2
            for gauge in gauges {
                draw(gauge, in: NSRect(x: 0, y: y, width: barWidth, height: barHeight), dark: dark)
                y += barHeight + gap
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = accessibilityText(for: limits)
        return image
    }

    private static func draw(_ gauge: MenuBarGauge, in rect: NSRect, dark: Bool) {
        let radius = rect.height / 2
        // A neutral track reads on any wallpaper; only the fill carries color.
        (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.28 : 0.2).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()

        let used = min(max(gauge.utilization, 0), 1)
        guard used > 0 else { return }
        let palette = UsageBarPalette(severity: gauge.severity, dark: dark)
        NSColor(palette.fill).setFill()
        let width = max(rect.width * used, rect.height)
        NSBezierPath(roundedRect: NSRect(x: rect.minX, y: rect.minY, width: width, height: rect.height),
                     xRadius: radius, yRadius: radius).fill()
    }

    /// "58% · 78%": the weekly percent, then the detail's.
    public static func title(for limits: MenuBarLimits) -> String {
        let total = "\(percent(limits.total.utilization))%"
        guard let detail = limits.detail else { return total }
        return "\(total) · \(percent(detail.utilization))%"
    }

    static func accessibilityText(for limits: MenuBarLimits) -> String {
        title(for: limits)
    }

    private static func percent(_ utilization: Double) -> Int {
        Int((utilization * 100).rounded())
    }
}
