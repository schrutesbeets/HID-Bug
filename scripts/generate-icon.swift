#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// MARK: - Helpers

func rgba(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, alpha])!
}

func makeLinearGradient(_ colors: [CGColor], locations: [CGFloat]? = nil) -> CGGradient {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    return CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locations)!
}

func makeRadialGradient(centerColor: CGColor, edgeColor: CGColor) -> CGGradient {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    return CGGradient(colorsSpace: cs, colors: [centerColor, edgeColor] as CFArray, locations: [0.0, 1.0])!
}

// MARK: - Icon Rendering (1024 x 1024 bottom-left origin)

func drawIcon(in ctx: CGContext) {
    // 1. macOS Squircle Base (824x824 centered in 1024x1024)
    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircleRadius: CGFloat = 185
    let squirclePath = CGPath(
        roundedRect: squircleRect,
        cornerWidth: squircleRadius,
        cornerHeight: squircleRadius,
        transform: nil
    )

    // Outer soft drop shadow beneath squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -16),
        blur: 28,
        color: rgba(0x000000, 0.38)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(rgba(0x111218, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for fill, ambient glows, and inner rim highlight
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Dark obsidian vertical gradient (#232531 top -> #111218 bottom)
    let bgGradient = makeLinearGradient([rgba(0x232531), rgba(0x111218)])
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 512, y: 924),
        end: CGPoint(x: 512, y: 100),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Top-right aubergine ambient glow
    let aubergineGlow = makeRadialGradient(
        centerColor: rgba(0x9B59C6, 0.22),
        edgeColor: rgba(0x9B59C6, 0.0)
    )
    ctx.drawRadialGradient(
        aubergineGlow,
        startCenter: CGPoint(x: 760, y: 780),
        startRadius: 0,
        endCenter: CGPoint(x: 760, y: 780),
        endRadius: 480,
        options: []
    )

    // Bottom-left emerald ambient glow
    let emeraldBgGlow = makeRadialGradient(
        centerColor: rgba(0x2EB67D, 0.14),
        edgeColor: rgba(0x2EB67D, 0.0)
    )
    ctx.drawRadialGradient(
        emeraldBgGlow,
        startCenter: CGPoint(x: 280, y: 260),
        startRadius: 0,
        endCenter: CGPoint(x: 280, y: 260),
        endRadius: 440,
        options: []
    )

    // Inner glass rim highlight
    let rimRect = squircleRect.insetBy(dx: 1.5, dy: 1.5)
    let rimPath = CGPath(
        roundedRect: rimRect,
        cornerWidth: squircleRadius - 1.5,
        cornerHeight: squircleRadius - 1.5,
        transform: nil
    )
    ctx.addPath(rimPath)
    ctx.setStrokeColor(rgba(0xFFFFFF, 0.14))
    ctx.setLineWidth(3.0)
    ctx.strokePath()

    ctx.restoreGState()

    // 2. Central Floating HUD Pill (620x240 centered at 512, 512)
    let pillRect = CGRect(x: 202, y: 392, width: 620, height: 240)
    let pillRadius: CGFloat = 120
    let pillPath = CGPath(
        roundedRect: pillRect,
        cornerWidth: pillRadius,
        cornerHeight: pillRadius,
        transform: nil
    )

    // Drop shadow beneath the pill
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18),
        blur: 36,
        color: rgba(0x000000, 0.55)
    )
    ctx.addPath(pillPath)
    ctx.setFillColor(rgba(0x1B1D27, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Pill fill & inner emerald tint
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.clip()

    let pillGradient = makeLinearGradient([rgba(0x2E3140), rgba(0x1B1D27)])
    ctx.drawLinearGradient(
        pillGradient,
        start: CGPoint(x: 512, y: pillRect.maxY),
        end: CGPoint(x: 512, y: pillRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    let pillEmeraldTint = makeRadialGradient(
        centerColor: rgba(0x2EB67D, 0.20),
        edgeColor: rgba(0x2EB67D, 0.0)
    )
    ctx.drawRadialGradient(
        pillEmeraldTint,
        startCenter: CGPoint(x: 322, y: 512),
        startRadius: 0,
        endCenter: CGPoint(x: 322, y: 512),
        endRadius: 140,
        options: []
    )

    ctx.restoreGState()

    // Crisp capsule border stroke
    ctx.saveGState()
    let borderRect = pillRect.insetBy(dx: 3.0, dy: 3.0)
    let borderPath = CGPath(
        roundedRect: borderRect,
        cornerWidth: pillRadius - 3.0,
        cornerHeight: pillRadius - 3.0,
        transform: nil
    )
    ctx.addPath(borderPath)
    ctx.setStrokeColor(rgba(0xFFFFFF, 0.22))
    ctx.setLineWidth(6.0)
    ctx.strokePath()
    ctx.restoreGState()

    // 3. Pill Contents
    // 3a. Live emerald status dot (left)
    let dotCenter = CGPoint(x: 322, y: 512)
    let dotRadius: CGFloat = 48

    let dotGlow = makeRadialGradient(
        centerColor: rgba(0x2EB67D, 0.40),
        edgeColor: rgba(0x2EB67D, 0.0)
    )
    ctx.drawRadialGradient(
        dotGlow,
        startCenter: dotCenter,
        startRadius: 0,
        endCenter: dotCenter,
        endRadius: 96,
        options: []
    )

    let dotRect = CGRect(
        x: dotCenter.x - dotRadius,
        y: dotCenter.y - dotRadius,
        width: dotRadius * 2,
        height: dotRadius * 2
    )
    ctx.saveGState()
    ctx.addEllipse(in: dotRect)
    ctx.clip()
    let dotGradient = makeLinearGradient(
        [rgba(0x4EE6A3), rgba(0x2EB67D), rgba(0x1E9B67)],
        locations: [0.0, 0.5, 1.0]
    )
    ctx.drawLinearGradient(
        dotGradient,
        start: CGPoint(x: dotCenter.x, y: dotRect.maxY),
        end: CGPoint(x: dotCenter.x, y: dotRect.minY),
        options: []
    )
    ctx.restoreGState()

    // 3b. Minimalist countdown readout (▬ : ▬)
    let barGradient = makeLinearGradient([rgba(0xFFFFFF), rgba(0xDCE2EE)])

    let leftBarRect = CGRect(x: 432, y: 484, width: 120, height: 56)
    let leftBarPath = CGPath(roundedRect: leftBarRect, cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.saveGState()
    ctx.addPath(leftBarPath)
    ctx.clip()
    ctx.drawLinearGradient(
        barGradient,
        start: CGPoint(x: leftBarRect.midX, y: leftBarRect.maxY),
        end: CGPoint(x: leftBarRect.midX, y: leftBarRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Colon separator
    let colonColor = rgba(0x9BA3B8, 1.0)
    let colonRadius: CGFloat = 13
    ctx.setFillColor(colonColor)
    ctx.fillEllipse(in: CGRect(x: 594 - colonRadius, y: 532 - colonRadius, width: colonRadius * 2, height: colonRadius * 2))
    ctx.fillEllipse(in: CGRect(x: 594 - colonRadius, y: 492 - colonRadius, width: colonRadius * 2, height: colonRadius * 2))

    let rightBarRect = CGRect(x: 636, y: 484, width: 120, height: 56)
    let rightBarPath = CGPath(roundedRect: rightBarRect, cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.saveGState()
    ctx.addPath(rightBarPath)
    ctx.clip()
    ctx.drawLinearGradient(
        barGradient,
        start: CGPoint(x: rightBarRect.midX, y: rightBarRect.maxY),
        end: CGPoint(x: rightBarRect.midX, y: rightBarRect.minY),
        options: []
    )
    ctx.restoreGState()
}

func renderPNG(pixelSize: Int) -> Data {
    guard let rep = NSBitmapImageRep(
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
    ) else {
        fputs("Error: failed to allocate bitmap rep for size \(pixelSize)\n", stderr)
        exit(1)
    }

    rep.size = NSSize(width: pixelSize, height: pixelSize)

    guard let nsContext = NSGraphicsContext(bitmapImageRep: rep) else {
        fputs("Error: failed to create NSGraphicsContext for size \(pixelSize)\n", stderr)
        exit(1)
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsContext
    let ctx = nsContext.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))

    let scale = CGFloat(pixelSize) / 1024.0
    ctx.scaleBy(x: scale, y: scale)
    drawIcon(in: ctx)
    ctx.flush()
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fputs("Error: failed to encode PNG for size \(pixelSize)\n", stderr)
        exit(1)
    }
    return pngData
}

// MARK: - CLI Argument Parsing

var previewPath: String?
let args = Array(CommandLine.arguments.dropFirst())
var idx = 0
while idx < args.count {
    if args[idx] == "--preview", idx + 1 < args.count {
        previewPath = args[idx + 1]
        idx += 2
    } else {
        fputs("Usage: generate-icon.swift [--preview <output-png-path>]\n", stderr)
        exit(2)
    }
}

let scriptURL = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = repoRoot.appendingPathComponent("Resources", isDirectory: true)
let icnsOutput = resourcesDir.appendingPathComponent("AppIcon.icns")

let fm = FileManager.default
try fm.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

let tempDir = fm.temporaryDirectory.appendingPathComponent("hidbug-icon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

defer {
    try? fm.removeItem(at: tempDir)
}

let entries: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

var cachedPNGs: [Int: Data] = [:]
for entry in entries {
    let data: Data
    if let existing = cachedPNGs[entry.px] {
        data = existing
    } else {
        data = renderPNG(pixelSize: entry.px)
        cachedPNGs[entry.px] = data
    }
    try data.write(to: iconsetDir.appendingPathComponent(entry.name))
}

if let previewPath {
    let previewURL = URL(fileURLWithPath: previewPath)
    try fm.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data1024 = cachedPNGs[1024] ?? renderPNG(pixelSize: 1024)
    try data1024.write(to: previewURL)
    print("Wrote preview: \(previewURL.path)")
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsOutput.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
    fputs("Error: iconutil exited with status \(process.terminationStatus)\n", stderr)
    exit(1)
}

print("Generated icon: \(icnsOutput.path)")
