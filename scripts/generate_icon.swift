#!/usr/bin/env swift
import Foundation
import AppKit

// Renders a clean, native macOS squircle iconset for Folio (bookshelf spines + subtle barcode lines)
let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let specs: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    // macOS icon padding (~10% margin)
    let inset = s * 0.085
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let squircle = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Subtle drop shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.032, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    NSColor(calibratedRed: 0.14, green: 0.19, blue: 0.36, alpha: 1.0).setFill()
    squircle.fill()
    cg.restoreGState()

    // Rich macOS indigo/midnight gradient
    cg.saveGState()
    squircle.addClip()
    let colors = [
        NSColor(calibratedRed: 0.17, green: 0.24, blue: 0.46, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.09, green: 0.13, blue: 0.27, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle warm radial glow top-left
    let glowColors = [
        NSColor(calibratedRed: 0.44, green: 0.52, blue: 0.96, alpha: 0.32).cgColor,
        NSColor.clear.cgColor
    ] as CFArray
    if let rad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(
            rad,
            startCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.25, y: cardRect.maxY - cardRect.height * 0.2),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.25, y: cardRect.maxY - cardRect.height * 0.2),
            endRadius: cardRect.width * 0.75,
            options: []
        )
    }

    // Draw 4 stylized book spines standing on a clean wooden/glass shelf
    let shelfY = cardRect.minY + cardRect.height * 0.21
    let shelfHeight = cardRect.height * 0.042
    let shelfRect = CGRect(
        x: cardRect.minX + cardRect.width * 0.14,
        y: shelfY - shelfHeight,
        width: cardRect.width * 0.72,
        height: shelfHeight
    )
    let shelfPath = NSBezierPath(roundedRect: shelfRect, xRadius: shelfHeight * 0.5, yRadius: shelfHeight * 0.5)
    NSColor.white.withAlphaComponent(0.28).setFill()
    shelfPath.fill()

    // Book 1 (Coral/Manga)
    func drawSpine(x: CGFloat, w: CGFloat, h: CGFloat, color: NSColor, tiltDeg: CGFloat = 0) {
        cg.saveGState()
        let origin = CGPoint(x: x, y: shelfY + s * 0.008)
        cg.translateBy(x: origin.x, y: origin.y)
        if tiltDeg != 0 {
            cg.rotate(by: tiltDeg * .pi / 180.0)
        }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        let path = NSBezierPath(roundedRect: rect, xRadius: w * 0.18, yRadius: w * 0.18)
        color.setFill()
        path.fill()

        // Spine highlight bands
        NSColor.white.withAlphaComponent(0.26).setFill()
        let band1 = CGRect(x: w * 0.12, y: h * 0.78, width: w * 0.76, height: h * 0.055)
        NSBezierPath(roundedRect: band1, xRadius: 2, yRadius: 2).fill()
        let band2 = CGRect(x: w * 0.12, y: h * 0.16, width: w * 0.76, height: h * 0.04)
        NSBezierPath(roundedRect: band2, xRadius: 2, yRadius: 2).fill()
        cg.restoreGState()
    }

    let cw = cardRect.width
    let ch = cardRect.height
    let startX = cardRect.minX + cw * 0.19

    drawSpine(x: startX, w: cw * 0.125, h: ch * 0.50, color: NSColor(calibratedRed: 0.93, green: 0.36, blue: 0.49, alpha: 1.0))
    drawSpine(x: startX + cw * 0.145, w: cw * 0.135, h: ch * 0.57, color: NSColor(calibratedRed: 0.96, green: 0.72, blue: 0.24, alpha: 1.0))
    drawSpine(x: startX + cw * 0.30, w: cw * 0.125, h: ch * 0.47, color: NSColor(calibratedRed: 0.25, green: 0.74, blue: 0.68, alpha: 1.0))
    drawSpine(x: startX + cw * 0.46, w: cw * 0.13, h: ch * 0.53, color: NSColor(calibratedRed: 0.60, green: 0.50, blue: 0.97, alpha: 1.0), tiltDeg: -10)

    // Subtle crisp border inside squircle
    NSColor.white.withAlphaComponent(0.18).setStroke()
    squircle.lineWidth = max(1, s * 0.008)
    squircle.stroke()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for spec in specs {
    if let data = renderIcon(size: spec.px) {
        try data.write(to: iconsetURL.appendingPathComponent(spec.name))
    }
}
