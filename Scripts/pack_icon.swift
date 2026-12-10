#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: pack_icon.swift <output_iconset_dir> [preview_png_path]\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
let previewPath: String? = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : nil
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func makeAppleIconSquircle(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let cx = rect.midX
    let cy = rect.midY
    let rx = rect.width * 0.5
    let ry = rect.height * 0.5
    let invN = 2.0 / 5.35
    let steps = 320

    for i in 0...steps {
        let theta = (CGFloat(i) / CGFloat(steps)) * (.pi * 2.0)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let x = cx + rx * (cosT >= 0 ? 1 : -1) * pow(abs(cosT), invN)
        let y = cy + ry * (sinT >= 0 ? 1 : -1) * pow(abs(sinT), invN)
        if i == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

func renderSymbolIcon(pixelSize: Int) -> Data {
    let s = CGFloat(pixelSize)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.interpolationQuality = .high

    let margin = s * 0.09765
    let baseRect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let squircle = makeAppleIconSquircle(in: baseRect)

    // macOS HIG ambient drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.014),
        blur: s * 0.030,
        color: NSColor(calibratedWhite: 0, alpha: 0.24).cgColor
    )
    cg.addPath(squircle)
    cg.setFillColor(NSColor.white.cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Pure Apple crisp white-to-soft-silver gradient tile
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()
    let colors = [
        NSColor(calibratedWhite: 1.0, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.945, green: 0.950, blue: 0.962, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: s * 0.5, y: baseRect.maxY),
            end: CGPoint(x: s * 0.5, y: baseRect.minY),
            options: []
        )
    }

    // Crisp native SF Symbol: exact same `doc.on.clipboard` used in the menu bar
    let symbolPointSize = baseRect.width * 0.64
    let config = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .regular)
        .applying(.init(paletteColors: [NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)]))

    if let symbol = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let imgSize = symbol.size
        let maxBox = baseRect.width * 0.72
        let scale = min(maxBox / max(imgSize.width, 1), maxBox / max(imgSize.height, 1))
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = NSRect(
            x: baseRect.midX - drawW * 0.5,
            y: baseRect.midY - drawH * 0.5,
            width: drawW,
            height: drawH
        )
        symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    // Inner white rim highlight
    cg.addPath(squircle)
    cg.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.9).cgColor)
    cg.setLineWidth(max(1.0, s * 0.005))
    cg.strokePath()
    cg.restoreGState()

    // Hairline outer edge
    cg.saveGState()
    cg.addPath(squircle)
    cg.setStrokeColor(NSColor(calibratedWhite: 0.0, alpha: 0.08).cgColor)
    cg.setLineWidth(max(0.75, s * 0.002))
    cg.strokePath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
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

for (name, px) in specs {
    let data = renderSymbolIcon(pixelSize: px)
    try data.write(to: outputDir.appendingPathComponent(name))
    if name == "icon_256x256@2x.png", let previewPath {
        try data.write(to: URL(fileURLWithPath: previewPath))
    }
}
