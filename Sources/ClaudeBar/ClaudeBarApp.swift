import SwiftUI
import AppKit
import ClaudeBarUI

@main
struct ClaudeBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // SwiftUI requires a Scene. This accessory app never shows it.
        Settings { EmptyView() }
    }
}

/// Status item and panel. Not `MenuBarExtra` — that cannot pin the panel to the item.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Keychain reads happen in `start()`, not here. A password prompt during
    /// init blocks the first frame, so the status item never appears.
    private let appState = AppState(loadNow: false)

    private var statusItem: NSStatusItem!
    private var panel: NSPanel!
    private var lastHiddenAt = Date.distantPast
    /// SwiftUI host inside the panel.
    private var panelContent: NSView!
    /// Panel background. Liquid Glass on macOS 26, menu material before that.
    private var backdrop: NSView!

    private static let panelWidth: CGFloat = 320
    private static let cornerRadius: CGFloat = 14
    private static let resizeDuration: TimeInterval = 0.16
    /// Height reported by the SwiftUI content. The window follows it.
    private var contentHeight: CGFloat = 100
    private var outsideClickMonitor: Any?
    private var appActivationObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if let directory = ProcessInfo.processInfo.environment["CLAUDEBAR_RENDER"] {
            DemoRender.run(into: directory)
            return
        }
        makeStatusItem()
        makePanel()
        Task { await appState.start() }
        if let report = ProcessInfo.processInfo.environment["CLAUDEBAR_SMOKE"] {
            reportPanelGeometry(to: report)
        }
    }

    /// `CLAUDEBAR_SMOKE=<file>` opens the panel and writes the measured heights.
    private func reportPanelGeometry(to path: String) {
        showPanel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
            let line = "panel=\(panel.frame.height)"
                + " host=\(panelContent.frame.height)"
                + " drawn=\(contentHeight)"
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Status item

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        button.font = font
        // Variable length, so the selection capsule hugs the label. The panel is
        // re-placed from the item's frame when that width changes.
        button.alignment = .center
        button.target = self
        button.action = #selector(togglePanel)
        observeLabel()
    }

    /// Redraws the label on change. `withObservationTracking` fires once, so this re-arms itself.
    private func observeLabel() {
        withObservationTracking {
            updateLabel()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeLabel() }
        }
    }

    private func updateLabel() {
        guard let button = statusItem.button else { return }
        if appState.isAuthenticated {
            if let usage = appState.usage {
                // Weekly bar, then the most urgent detail limit.
                let limits = usage.menuBarLimits
                button.image = MenuBarIcon.image(for: limits)
                button.imagePosition = .imageLeading
                button.title = MenuBarIcon.title(for: limits)
            } else {
                button.image = nil
                button.title = appState.menuBarText
            }
            // Label width changed; keep an open panel under the item.
            if panel?.isVisible == true {
                DispatchQueue.main.async { [weak self] in self?.resizePanel(animated: false) }
            }
        } else {
            button.title = ""
            button.image = NSImage(systemSymbolName: "key.fill", accessibilityDescription: "Sign in")
        }
    }

    // MARK: - Panel

    private func makePanel() {
        panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The window matches the backdrop, so the system shadow follows the rounded shape.
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.delegate = self
        (panel as? KeyablePanel)?.onEscape = { [weak self] in self?.hidePanel() }
        (panel as? KeyablePanel)?.cornerMask = Self.roundedMask(radius: Self.cornerRadius)

        let root = PopoverView(state: appState)
            // Natural height even while the window is still animating to it.
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { geo in
                Color.clear.preference(key: PanelHeightKey.self, value: geo.size.height)
            })
            .onPreferenceChange(PanelHeightKey.self) { [weak self] height in
                MainActor.assumeIsolated { self?.contentDidResize(height) }
            }
            // No implicit animation. A refresh would wobble the panel.
            .transaction { $0.animation = nil }
            // Top-aligned, so the panel grows and shrinks below the content.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        // Empty sizingOptions. A hosting controller that sizes the window from
        // inside layout recurses until the stack overflows. Only contentDidResize sizes it.
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []

        let container = PanelContainerView(frame: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 100))
        container.onResize = { [weak self] in self?.layoutPanel() }
        panel.contentView = container
        // Backdrop stays in AppKit. The same material inside SwiftUI renders opaque.
        backdrop = Self.makeBackdrop()
        backdrop.frame = container.bounds
        container.addSubview(backdrop)
        host.frame = NSRect(x: 0, y: 0, width: Self.panelWidth, height: contentHeight)
        container.addSubview(host)
        panelContent = host
    }

    /// AppKit backdrop. SwiftUI glass styles crash this panel, so they stay out.
    private static func makeBackdrop() -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            return glass
        }
        let view = NSVisualEffectView()
        view.material = .menu
        view.blendingMode = .behindWindow
        view.state = .active
        // A layer cornerRadius does not clip a behind-window material.
        view.maskImage = roundedMask(radius: cornerRadius)
        return view
    }

    /// Pins the backdrop and host to the window. While the panel is hidden,
    /// AppKit can leave the content view at a stale size.
    private func layoutPanel() {
        // makePanel is still building the container.
        guard backdrop != nil, panelContent != nil else { return }
        let bounds = NSRect(origin: .zero, size: panel.frame.size)
        if panel.contentView?.frame != bounds { panel.contentView?.frame = bounds }
        if backdrop.frame != bounds { backdrop.frame = bounds }
        // Host is content-height and top-pinned. Only the backdrop resizes mid-animation.
        let content = NSRect(x: 0, y: 0, width: bounds.width, height: contentHeight)
        if panelContent.frame != content { panelContent.frame = content }
    }

    private func contentDidResize(_ height: CGFloat) {
        guard height > 0, abs(height - contentHeight) > 0.5 else { return }
        contentHeight = height
        layoutPanel()
        // Leave the SwiftUI update that reported this height.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.resizePanel(animated: self.panel.isVisible)
        }
    }

    /// Panel frame: under the status item, as tall as the content.
    private func targetFrame() -> NSRect {
        let size = CGSize(width: Self.panelWidth, height: contentHeight)
        guard let button = statusItem.button, let buttonWindow = button.window else {
            let current = panel.frame
            return NSRect(x: current.minX, y: current.maxY - size.height, width: size.width, height: size.height)
        }
        // Left edge of the item's window, which is what the selection capsule fills.
        let origin = menuBarPanelOrigin(
            statusItem: buttonWindow.frame,
            panelSize: size,
            visibleFrame: (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        )
        return NSRect(origin: origin, size: size)
    }

    private func resizePanel(animated: Bool) {
        let frame = targetFrame()
        guard frame != panel.frame else { return }
        guard animated else {
            panel.setFrame(frame, display: true)
            layoutPanel()
            panel.invalidateShadow()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.resizeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.layoutPanel()
                self?.panel.invalidateShadow()
            }
        })
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    @objc private func togglePanel() {
        // Resigning key already hid the panel. Ignore the click that caused it.
        if panel.isVisible || Date().timeIntervalSince(lastHiddenAt) < 0.2 {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        resizePanel(animated: false)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        // Highlight after the opening click ends. AppKit clears it otherwise.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.statusItem.button?.highlight(true)
            self.panel.invalidateShadow()
        }
        watchForDismissal()
    }

    /// Outside clicks, and another app coming forward. Resigning key is not enough:
    /// other menu bar items do not always take key status from this panel.
    private func watchForDismissal() {
        stopWatchingForDismissal()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hidePanel() }
        }
        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.hidePanel() }
        }
    }

    private func stopWatchingForDismissal() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        if let appActivationObserver { NSWorkspace.shared.notificationCenter.removeObserver(appActivationObserver) }
        appActivationObserver = nil
    }

    private func hidePanel() {
        guard panel.isVisible else { return }
        stopWatchingForDismissal()
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        lastHiddenAt = Date()
        // The host stays alive across opens, so onDisappear never runs.
        appState.showingSettings = false
    }
}

/// Borderless panels cannot become key, so they never resign key on an outside click.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// Rounded mask for the window-server shadow, via private `_cornerMask`.
    var cornerMask: NSImage?
    @objc(_cornerMask) func cornerMaskImage() -> NSImage? { cornerMask }

    var onEscape: (() -> Void)?

    /// Esc closes the panel. Handled here so a focused field cannot swallow it.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            onEscape?()
            return
        }
        super.sendEvent(event)
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }

    /// Keeps the backdrop and content filling the window through an animated resize.
    func windowDidResize(_ notification: Notification) {
        layoutPanel()
    }
}


/// Re-lays out when AppKit resizes this view on its own, which it does while the panel is hidden.
private final class PanelContainerView: NSView {
    /// y = 0 is the top, so content stays put while the window resizes.
    override var isFlipped: Bool { true }
    var onResize: (() -> Void)?
    private var isLayingOut = false

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard !isLayingOut else { return }
        isLayingOut = true
        onResize?()
        isLayingOut = false
    }
}

private struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
