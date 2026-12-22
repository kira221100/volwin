import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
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
    )!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // Background rounded squircle with deep slate-teal glass gradient.
    let pad = s * 0.08
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = rect.width * 0.23
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.06, green: 0.14, blue: 0.19, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.11, green: 0.34, blue: 0.39, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.18, green: 0.56, blue: 0.62, alpha: 1.0).cgColor
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.maxX, y: rect.maxY),
        options: []
    )

    // Subtle top specular glass sheen.
    let sheenRect = CGRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height * 0.5)
    let sheenColors = [
        NSColor.white.withAlphaComponent(0.02).cgColor,
        NSColor.white.withAlphaComponent(0.24).cgColor
    ] as CFArray
    let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        sheenGrad,
        start: CGPoint(x: sheenRect.midX, y: sheenRect.minY),
        end: CGPoint(x: sheenRect.midX, y: sheenRect.maxY),
        options: []
    )
    ctx.restoreGState()

    // Crisp rim highlight.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.32).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()
    ctx.restoreGState()

    // Three vertical glass mixer sliders.
    let positions: [(xFrac: CGFloat, level: CGFloat)] = [
        (0.30, 0.72),
        (0.50, 0.42),
        (0.70, 0.84)
    ]
    let trackW = s * 0.068
    let trackBottom = s * 0.25
    let trackTop = s * 0.75
    let trackH = trackTop - trackBottom
    let knobR = s * 0.068

    for item in positions {
        let cx = s * item.xFrac
        let trackRect = CGRect(x: cx - trackW / 2, y: trackBottom, width: trackW, height: trackH)
        let trackPath = CGPath(roundedRect: trackRect, cornerWidth: trackW / 2, cornerHeight: trackW / 2, transform: nil)

        ctx.addPath(trackPath)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.fillPath()

        let fillH = trackH * item.level
        let fillRect = CGRect(x: cx - trackW / 2, y: trackBottom, width: trackW, height: fillH)
        let fillPath = CGPath(roundedRect: fillRect, cornerWidth: trackW / 2, cornerHeight: trackW / 2, transform: nil)
        ctx.addPath(fillPath)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.88).cgColor)
        ctx.fillPath()

        // Knob with subtle shadow.
        let ky = trackBottom + fillH
        let knobRect = CGRect(x: cx - knobR, y: ky - knobR, width: knobR * 2, height: knobR * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: knobRect)
        ctx.restoreGState()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(name: String, size: Int)] = [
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

for entry in entries {
    let data = renderIcon(size: entry.size)
    try data.write(to: outputDir.appendingPathComponent(entry.name))
}
