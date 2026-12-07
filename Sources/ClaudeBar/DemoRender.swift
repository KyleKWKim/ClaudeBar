import AppKit
import SwiftUI
import ClaudeBarUI

/// `CLAUDEBAR_RENDER=<dir>` writes `panel-{light,dark}.png` (and the settings
/// screen, `settings-{light,dark}.png`) from fake usage and quits.
@MainActor
enum DemoRender {
    static func run(into directory: String) {
        let state = demoState()
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("panel-\(name).png")
            render(state: state, appearance: NSAppearance(named: appearance)!, to: url)
            if let usage = state.usage {
                let label = URL(fileURLWithPath: directory).appendingPathComponent("label-\(name).png")
                renderLabel(usage.menuBarLimits, appearance: NSAppearance(named: appearance)!, to: label)
            }
        }
        let settings = demoState()
        settings.showingSettings = true
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            render(state: settings, appearance: NSAppearance(named: appearance)!,
                   to: URL(fileURLWithPath: directory).appendingPathComponent("settings-\(name).png"))
        }
        NSApp.terminate(nil)
    }

    private static func demoState() -> AppState {
        // Not the real Keychain.
        let state = AppState(keychain: KeychainService(serviceName: "com.claudebar.demo"), loadNow: false)
        state.credentials = OAuthCredentials(
            accessToken: "demo", refreshToken: "demo",
            expiresAt: Date().addingTimeInterval(3600)
        )
        state.organizationDetails = OrganizationDetails(
            uuid: "demo", name: "Personal", rateLimitTier: "default_claude_max_20x"
        )
        let calendar = Calendar.current
        let nextMonday = calendar.nextDate(
            after: Date(), matching: DateComponents(hour: 12, minute: 0, weekday: 2),
            matchingPolicy: .nextTime
        )
        // Blue session, two-tone weekly (Fable's share of the week in the light
        // part), and Fable past claude.ai's 75% warning line, so amber.
        state.usage = UsageResponse(
            fiveHour: WindowUsage(utilization: 0.34, resetsAt: Date().addingTimeInterval(2 * 3600 + 13 * 60)),
            sevenDay: WindowUsage(utilization: 0.58, resetsAt: nextMonday),
            additionalWindows: [
                AdditionalWindow(key: "sevenDayFable", utilization: 0.78, resetsAt: nextMonday,
                                 explicitLabel: "Fable", isModelScoped: true,
                                 severity: "warning", shareAllowance: 0.5, shareUsedOfWeekly: 0.39),
            ],
            sessionSeverity: "normal",
            weeklySeverity: "normal"
        )
        let account = Account(id: "demo", label: "you@example.com", credentials: state.credentials!)
        state.accounts = [account]
        state.activeID = account.id
        state.lastUpdated = Date().addingTimeInterval(-12)
        return state
    }

    /// The status item's content (icon + title), as `AppDelegate` lays it out.
    private static func renderLabel(_ limits: MenuBarLimits, appearance: NSAppearance, to url: URL) {
        let icon = MenuBarIcon.image(for: limits)
        let title = NSAttributedString(string: MenuBarIcon.title(for: limits), attributes: [
            .font: MenuBarIcon.titleFont,
            .foregroundColor: NSColor.labelColor,
        ])
        let spacing: CGFloat = 2  // NSButton's own image–title gap; the icon carries the rest
        let textSize = title.size()
        let size = NSSize(width: ceil(icon.size.width + spacing + textSize.width), height: 22)
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        appearance.performAsCurrentDrawingAppearance {
            icon.draw(in: NSRect(x: 0, y: (size.height - icon.size.height) / 2,
                                 width: icon.size.width, height: icon.size.height))
            title.draw(at: NSPoint(x: icon.size.width + spacing, y: (size.height - textSize.height) / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func render(state: AppState, appearance: NSAppearance, to url: URL) {
        let root = PopoverView(state: state)
            .fixedSize(horizontal: false, vertical: true)
        let host = NSHostingView(rootView: root)
        host.appearance = appearance
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)

        // Lay out inside a real (off-screen) window so AppKit-backed controls draw.
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.appearance = appearance
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = size
        appearance.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
