import SwiftUI

/// The Claude spark: twelve tapered rays of uneven length around a round hub.
/// Drawn as a path, so it stays crisp at any size.
struct ClaudeLogoShape: Shape {
    /// (angle in degrees, length as a fraction of the radius), tuned by eye.
    private static let rays: [(Double, Double)] = [
        (-90, 1.00), (-58, 0.86), (-27, 0.98), (2, 0.84), (32, 1.00), (62, 0.80),
        (92, 0.96), (121, 0.84), (150, 1.00), (181, 0.86), (210, 0.96), (239, 0.82),
    ]

    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let base = 0.11 * r, tip = 0.065 * r
        var path = Path()
        for (degrees, length) in Self.rays {
            let a = degrees * .pi / 180
            let dir = CGVector(dx: cos(a), dy: sin(a))
            let normal = CGVector(dx: -sin(a), dy: cos(a))
            func point(_ along: CGFloat, _ side: CGFloat) -> CGPoint {
                CGPoint(x: c.x + dir.dx * along + normal.dx * side,
                        y: c.y + dir.dy * along + normal.dy * side)
            }
            let end = length * r - tip
            path.move(to: point(0, base))
            path.addLine(to: point(end, tip))
            path.addArc(center: point(end, 0), radius: tip,
                        startAngle: .radians(a + .pi / 2), endAngle: .radians(a - .pi / 2), clockwise: true)
            path.addLine(to: point(0, -base))
            path.closeSubpath()
        }
        path.addEllipse(in: CGRect(x: c.x - 0.16 * r, y: c.y - 0.16 * r, width: 0.32 * r, height: 0.32 * r))
        return path
    }
}

/// The logo in Claude's terracotta (#D97757).
struct ClaudeLogo: View {
    var size: CGFloat = 18
    static let color = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)

    var body: some View {
        ClaudeLogoShape()
            .fill(Self.color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
