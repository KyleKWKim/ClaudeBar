#!/usr/bin/env swift
// Builds the README hero images from the demo panel renders.
//
//   ./scripts/make-screenshots.sh   (renders the panel, then runs this)
//
// Draws a macOS-style scene — wallpaper, menu bar, the ClaudeBar item with its
// selection capsule, and the panel on frosted glass — around the real panel
// render, in light and dark. Usage: make-screenshots.swift <render-dir> <out-dir>

import AppKit
import CoreImage

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write("usage: make-screenshots.swift <render-dir> <out-dir>\n".data(using: .utf8)!)
    exit(1)
}
let renderDir = URL(fileURLWithPath: args[1])
let outDir = URL(fileURLWithPath: args[2])

let scale: CGFloat = 2
let canvas = CGSize(width: 880, height: 440)
let menuBarHeight: CGFloat = 30
let panelWidth: CGFloat = 320
let panelRadius: CGFloat = 14
let imageRadius: CGFloat = 18

struct Theme {
    let name: String
    var secondaryText: NSColor {
        menuText.withAlphaComponent(dark ? 0.62 : 0.58)
    }
    let dark: Bool
    let blobs: [(x: CGFloat, y: CGFloat, r: CGFloat, color: NSColor)]
    let base: NSColor
    let menuText: NSColor
    let capsule: NSColor
    let glassTint: NSColor
    let glassBorder: NSColor
}

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

let themes = [
    Theme(name: "light", dark: false,
          blobs: [(0.05, 0.10, 0.65, rgb(0x8ec5ff)), (0.55, -0.05, 0.55, rgb(0xc9b6ff)),
                  (0.95, 0.35, 0.60, rgb(0xffc2a8)), (0.30, 0.95, 0.70, rgb(0xa8e6ff)),
                  (0.85, 1.00, 0.55, rgb(0xf6d6ff))],
          base: rgb(0xe9eefb),
          menuText: rgb(0x1d1d1f),
          capsule: rgb(0x000000, 0.10),
          glassTint: rgb(0xffffff, 0.55),
          glassBorder: rgb(0xffffff, 0.75)),
    Theme(name: "dark", dark: true,
          blobs: [(0.05, 0.15, 0.70, rgb(0x1f3c8f)), (0.55, -0.05, 0.55, rgb(0x5b2a86)),
                  (1.00, 0.40, 0.60, rgb(0x8a3b5c)), (0.30, 1.00, 0.70, rgb(0x0f5f7a)),
                  (0.85, 1.00, 0.55, rgb(0x2b1d5e))],
          base: rgb(0x0b1024),
          menuText: rgb(0xffffff),
          capsule: rgb(0xffffff, 0.20),
          glassTint: rgb(0x1e1e22, 0.50),
          glassBorder: rgb(0xffffff, 0.16)),
]

let ci = CIContext(options: [.useSoftwareRenderer: false])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func bitmap(_ size: CGSize) -> CGContext {
    let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                        bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Work in points, top-left origin.
    ctx.translateBy(x: 0, y: size.height * scale)
    ctx.scaleBy(x: scale, y: -scale)
    return ctx
}

func withAppKit(_ ctx: CGContext, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    body()
    NSGraphicsContext.restoreGraphicsState()
}

func blurred(_ image: CGImage, radius: CGFloat, saturation: CGFloat = 1) -> CGImage {
    var input = CIImage(cgImage: image).clampedToExtent()
    input = input.applyingGaussianBlur(sigma: radius * scale)
    if saturation != 1 {
        input = input.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation])
    }
    return ci.createCGImage(input, from: CIImage(cgImage: image).extent)!
}

func wallpaper(_ theme: Theme) -> CGImage {
    let ctx = bitmap(canvas)
    ctx.setFillColor(theme.base.cgColor)
    ctx.fill(CGRect(origin: .zero, size: canvas))
    for blob in theme.blobs {
        let center = CGPoint(x: blob.x * canvas.width, y: blob.y * canvas.height)
        let radius = blob.r * canvas.width
        let gradient = CGGradient(colorsSpace: space,
                                  colors: [blob.color.cgColor, blob.color.withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, 1])!
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius, options: [])
    }
    return blurred(ctx.makeImage()!, radius: 30)
}

func symbol(_ name: String, size: CGFloat, color: NSColor) -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        .applying(.init(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(config)!
}

func render(_ theme: Theme) throws {
    let panelURL = renderDir.appendingPathComponent("panel-\(theme.name).png")
    guard let panelRep = NSImage(contentsOf: panelURL),
          let panelImage = panelRep.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        throw NSError(domain: "make-screenshots", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "missing \(panelURL.path)"])
    }
    let panelHeight = CGFloat(panelImage.height) / scale

    let wall = wallpaper(theme)
    let ctx = bitmap(canvas)

    // Whole image clipped to a rounded rect, like a window screenshot.
    ctx.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: canvas),
                       cornerWidth: imageRadius, cornerHeight: imageRadius, transform: nil))
    ctx.clip()
    func drawImage(_ image: CGImage, in rect: CGRect) {
        // Images draw bottom-up; flip locally.
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }
    drawImage(wall, in: CGRect(origin: .zero, size: canvas))

    // Menu bar, right to left: clock, status icons, ClaudeBar item.
    let menuFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    let textAttrs: [NSAttributedString.Key: Any] = [.font: menuFont, .foregroundColor: theme.menuText]
    let clock = "Wed Apr 28 12:30 PM" as NSString
    let clockSize = clock.size(withAttributes: textAttrs)
    var x = canvas.width - 16 - clockSize.width
    var capsuleRect = CGRect.zero
    withAppKit(ctx) {
        clock.draw(at: CGPoint(x: x, y: (menuBarHeight - clockSize.height) / 2), withAttributes: textAttrs)
        for name in ["switch.2", "magnifyingglass", "wifi", "battery.75percent"] {
            let image = symbol(name, size: 13, color: theme.menuText)
            x -= 14 + image.size.width
            image.draw(in: CGRect(x: x, y: (menuBarHeight - image.size.height) / 2,
                                  width: image.size.width, height: image.size.height))
        }
        // The ClaudeBar item (the app's own rendered label), highlighted
        // because its panel is open.
        let labelImage = NSImage(contentsOf: renderDir.appendingPathComponent("label-\(theme.name).png"))!
        let labelSize = labelImage.size
        let capsuleWidth = labelSize.width + 18
        x -= 12 + capsuleWidth
        capsuleRect = CGRect(x: x, y: (menuBarHeight - 22) / 2, width: capsuleWidth, height: 22)
        theme.capsule.setFill()
        NSBezierPath(roundedRect: capsuleRect, xRadius: 11, yRadius: 11).fill()
        labelImage.draw(in: CGRect(x: capsuleRect.midX - labelSize.width / 2,
                                   y: capsuleRect.midY - labelSize.height / 2,
                                   width: labelSize.width, height: labelSize.height),
                        from: .zero, operation: .sourceOver, fraction: 1,
                        respectFlipped: true, hints: nil)
    }

    // Headline on the left, Apple product-page style.
    withAppKit(ctx) {
        let left: CGFloat = 56
        var y: CGFloat = 112
        if let icon = NSImage(contentsOfFile: "Sources/Resources/AppIcon.icns") {
            icon.draw(in: CGRect(x: left - 6, y: y, width: 76, height: 76))
            y += 76 + 22
        }
        let headline = NSMutableParagraphStyle()
        headline.lineSpacing = 2
        ("Your Claude limits,\nright in the menu bar." as NSString).draw(
            at: CGPoint(x: left, y: y),
            withAttributes: [.font: NSFont.systemFont(ofSize: 32, weight: .bold),
                             .foregroundColor: theme.menuText, .paragraphStyle: headline, .kern: -0.4])
        y += 2 * 38 + 18
        ("Session, weekly and per-model usage —\none click away, on native Liquid Glass." as NSString).draw(
            at: CGPoint(x: left, y: y),
            withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .regular),
                             .foregroundColor: theme.secondaryText, .paragraphStyle: headline])
    }

    // The panel hangs from the item's left edge, on frosted glass — shifted left
    // to stay on screen, as `menuBarPanelOrigin` does.
    let panelX = min(capsuleRect.minX, canvas.width - 12 - panelWidth)
    let panelRect = CGRect(x: panelX, y: menuBarHeight + 5, width: panelWidth, height: panelHeight)
    let panelPath = CGPath(roundedRect: panelRect, cornerWidth: panelRadius, cornerHeight: panelRadius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 36,
                  color: NSColor.black.withAlphaComponent(theme.dark ? 0.55 : 0.22).cgColor)
    ctx.addPath(panelPath)
    ctx.setFillColor(theme.glassTint.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(panelPath)
    ctx.clip()
    drawImage(blurred(wall, radius: 18, saturation: 1.6), in: CGRect(origin: .zero, size: canvas))
    ctx.setFillColor(theme.glassTint.cgColor)
    ctx.fill(panelRect)
    drawImage(panelImage, in: panelRect)
    ctx.restoreGState()

    ctx.addPath(CGPath(roundedRect: panelRect.insetBy(dx: 0.5, dy: 0.5),
                       cornerWidth: panelRadius - 0.5, cornerHeight: panelRadius - 0.5, transform: nil))
    ctx.setStrokeColor(theme.glassBorder.cgColor)
    ctx.setLineWidth(1)
    ctx.strokePath()

    let out = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    out.size = canvas
    let url = outDir.appendingPathComponent("screenshot-\(theme.name).png")
    try out.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote \(url.path)")
}

for theme in themes {
    try render(theme)
}
