import CoreGraphics

/// Bottom-left origin of the panel: the status item's left edge, clamped to `visibleFrame`.
public func menuBarPanelOrigin(
    statusItem: CGRect,
    panelSize: CGSize,
    visibleFrame: CGRect,
    gap: CGFloat = 4
) -> CGPoint {
    let leftLimit = visibleFrame.minX + gap
    let rightLimit = visibleFrame.maxX - panelSize.width - gap
    // A panel wider than the screen stays pinned to the left.
    let x = max(leftLimit, min(statusItem.minX, rightLimit))
    return CGPoint(x: x, y: statusItem.minY - panelSize.height - gap)
}
