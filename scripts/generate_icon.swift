#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let fm = FileManager.default
let projectDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : fm.currentDirectoryPath)
let assetsDir = projectDir.appendingPathComponent("assets")
let iconsetDir = projectDir.appendingPathComponent(".build/AppIcon.iconset")
let icnsPath = assetsDir.appendingPathComponent("AppIcon.icns")
let previewPngPath = assetsDir.appendingPathComponent("AppIcon.png")

try? fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
try? fm.removeItem(at: iconsetDir)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> NSBitmapImageRep {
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
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create NSGraphicsContext")
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    let s = CGFloat(pixelSize)

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Clear transparent canvas
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // macOS HIG standard icon safe area: ~824/1024 centered squircle
    let inset = s * 0.09765625 // 100/1024
    let bodyRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = bodyRect.width * 0.225

    let bodyPath = CGPath(
        roundedRect: bodyRect,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // 1. Subtle outer drop shadow for macOS Dock/Launchpad depth
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.035,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.50)
    )
    ctx.addPath(bodyPath)
    ctx.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clip inside icon squircle
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Deep obsidian midnight background gradient
    let bgColors = [
        CGColor(red: 0.11, green: 0.15, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.05, green: 0.08, blue: 0.14, alpha: 1.0),
        CGColor(red: 0.03, green: 0.05, blue: 0.09, alpha: 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: bodyRect.minX, y: bodyRect.maxY),
            end: CGPoint(x: bodyRect.maxX, y: bodyRect.minY),
            options: []
        )
    }

    // Soft radial ambient mint/cyan glow behind the pulse
    let glowColors = [
        CGColor(red: 0.20, green: 0.90, blue: 0.78, alpha: 0.26),
        CGColor(red: 0.22, green: 0.72, blue: 1.00, alpha: 0.10),
        CGColor(red: 0.05, green: 0.10, blue: 0.18, alpha: 0.0)
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.45, 1.0]) {
        let center = CGPoint(x: bodyRect.midX, y: bodyRect.midY + bodyRect.height * 0.02)
        ctx.drawRadialGradient(
            radial,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: bodyRect.width * 0.56,
            options: []
        )
    }

    // Subtle telemetry HUD grid lines
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.055))
    ctx.setLineWidth(max(1.0, s * 0.0022))
    let gridSteps = 5
    for i in 1..<gridSteps {
        let frac = CGFloat(i) / CGFloat(gridSteps)
        let y = bodyRect.minY + bodyRect.height * frac
        ctx.move(to: CGPoint(x: bodyRect.minX, y: y))
        ctx.addLine(to: CGPoint(x: bodyRect.maxX, y: y))
        let x = bodyRect.minX + bodyRect.width * frac
        ctx.move(to: CGPoint(x: x, y: bodyRect.minY))
        ctx.addLine(to: CGPoint(x: x, y: bodyRect.maxY))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle circular precision HUD ring
    let ringCenter = CGPoint(x: bodyRect.midX, y: bodyRect.midY)
    let ringRadius = bodyRect.width * 0.36
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 0.35, green: 0.88, blue: 0.96, alpha: 0.16))
    ctx.setLineWidth(max(1.0, s * 0.0045))
    ctx.addArc(center: ringCenter, radius: ringRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()

    // Subtle segmented arc highlight on upper-left of ring
    ctx.setStrokeColor(CGColor(red: 0.24, green: 0.92, blue: 0.75, alpha: 0.48))
    ctx.setLineWidth(max(1.5, s * 0.009))
    ctx.setLineCap(.round)
    ctx.addArc(center: ringCenter, radius: ringRadius, startAngle: .pi * 0.62, endAngle: .pi * 1.12, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    // Top 3 subtle HUD metric status dots (CPU Mint, GPU Cyan, Power Amber)
    if pixelSize >= 64 {
        let dotY = bodyRect.maxY - bodyRect.height * 0.14
        let dotR = s * 0.014
        let dotColors: [CGColor] = [
            CGColor(red: 0.24, green: 0.92, blue: 0.75, alpha: 0.95),
            CGColor(red: 0.38, green: 0.85, blue: 1.00, alpha: 0.95),
            CGColor(red: 1.00, green: 0.78, blue: 0.24, alpha: 0.95)
        ]
        for (idx, col) in dotColors.enumerated() {
            let dotX = bodyRect.minX + bodyRect.width * 0.16 + CGFloat(idx) * (dotR * 3.1)
            ctx.setFillColor(col)
            ctx.fillEllipse(in: CGRect(x: dotX - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
        }
    }

    // 3. Signature MacPulse ECG / Telemetry Waveform Path
    let w = bodyRect.width
    let h = bodyRect.height
    let ox = bodyRect.minX
    let oy = bodyRect.minY

    let pulsePoints: [(CGFloat, CGFloat)] = [
        (0.08, 0.46),
        (0.24, 0.46),
        (0.31, 0.56),
        (0.38, 0.35),
        (0.47, 0.77), // High primary peak
        (0.56, 0.24), // Deep valley
        (0.64, 0.60), // Secondary bounce
        (0.71, 0.46),
        (0.84, 0.46)
    ]

    let pulsePath = CGMutablePath()
    for (idx, pt) in pulsePoints.enumerated() {
        let p = CGPoint(x: ox + w * pt.0, y: oy + h * pt.1)
        if idx == 0 {
            pulsePath.move(to: p)
        } else {
            pulsePath.addLine(to: p)
        }
    }

    // 1. Soft outer neon bloom behind waveform (unclipped so bloom radiates freely)
    ctx.saveGState()
    ctx.addPath(pulsePath)
    ctx.setStrokeColor(CGColor(red: 0.24, green: 0.94, blue: 0.82, alpha: 0.45))
    ctx.setLineWidth(max(3.5, s * 0.058))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setShadow(
        offset: .zero,
        blur: s * 0.055,
        color: CGColor(red: 0.24, green: 0.94, blue: 0.85, alpha: 0.85)
    )
    ctx.strokePath()
    ctx.restoreGState()

    // 2. Main gradient pulse stroke
    ctx.saveGState()
    ctx.addPath(pulsePath)
    ctx.setLineWidth(max(2.5, s * 0.044))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let strokeGradColors = [
        CGColor(red: 0.20, green: 0.95, blue: 0.72, alpha: 1.0),
        CGColor(red: 0.34, green: 0.88, blue: 1.00, alpha: 1.0),
        CGColor(red: 0.68, green: 0.54, blue: 1.00, alpha: 1.0)
    ] as CFArray
    if let strokeGrad = CGGradient(colorsSpace: colorSpace, colors: strokeGradColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            strokeGrad,
            start: CGPoint(x: ox + w * 0.08, y: bodyRect.midY),
            end: CGPoint(x: ox + w * 0.88, y: bodyRect.midY),
            options: []
        )
    }
    ctx.restoreGState()

    // 3. Crisp bright white-mint inner core
    ctx.saveGState()
    ctx.addPath(pulsePath)
    ctx.setStrokeColor(CGColor(red: 0.92, green: 1.0, blue: 0.98, alpha: 0.86))
    ctx.setLineWidth(max(1.0, s * 0.013))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Terminal glowing pulse node at the right end of the waveform
    let tip = CGPoint(x: ox + w * 0.84, y: oy + h * 0.46)
    let tipGlowR = s * 0.052
    let tipR = s * 0.025
    ctx.saveGState()
    let tipColors = [
        CGColor(red: 0.72, green: 0.60, blue: 1.0, alpha: 0.70),
        CGColor(red: 0.68, green: 0.54, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let tipGrad = CGGradient(colorsSpace: colorSpace, colors: tipColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(tipGrad, startCenter: tip, startRadius: 0, endCenter: tip, endRadius: tipGlowR * 1.4, options: [])
    }
    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.98))
    ctx.fillEllipse(in: CGRect(x: tip.x - tipR, y: tip.y - tipR, width: tipR * 2, height: tipR * 2))
    ctx.restoreGState()

    // Bottom sleek vertical telemetry equalizer bars (E-Core cyan + P-Core mint)
    if pixelSize >= 64 {
        let barCount = 12
        let barTotalW = w * 0.58
        let startX = bodyRect.midX - barTotalW / 2
        let barBaseY = oy + h * 0.095
        let barGap = w * 0.022
        let barW = (barTotalW - barGap * CGFloat(barCount - 1)) / CGFloat(barCount)
        let heights: [CGFloat] = [0.42, 0.68, 0.52, 0.85, 0.58, 0.95, 0.76, 0.48, 0.88, 0.66, 0.50, 0.36]
        for i in 0..<barCount {
            let bh = h * 0.092 * heights[i]
            let bx = startX + CGFloat(i) * (barW + barGap)
            let rect = CGRect(x: bx, y: barBaseY, width: barW, height: bh)
            let r = min(barW * 0.45, bh * 0.45)
            let p = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
            ctx.addPath(p)
            let isE = i < 4
            ctx.setFillColor(
                isE
                ? CGColor(red: 0.36, green: 0.84, blue: 1.0, alpha: 0.72)
                : CGColor(red: 0.24, green: 0.94, blue: 0.76, alpha: 0.78)
            )
            ctx.fillPath()
        }
    }

    // Subtle glass top-edge specular highlight
    let glossRect = CGRect(x: bodyRect.minX, y: bodyRect.midY + bodyRect.height * 0.10, width: bodyRect.width, height: bodyRect.height * 0.42)
    let glossColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.14),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray
    if let glossGrad = CGGradient(colorsSpace: colorSpace, colors: glossColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            glossGrad,
            start: CGPoint(x: glossRect.midX, y: bodyRect.maxY),
            end: CGPoint(x: glossRect.midX, y: glossRect.minY),
            options: []
        )
    }

    ctx.restoreGState()

    // 4. Crisp 1px beveled glass rim around squircle
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(name: String, px: Int)] = [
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

for item in sizes {
    let rep = renderIcon(pixelSize: item.px)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed for \(item.name)")
    }
    try data.write(to: iconsetDir.appendingPathComponent(item.name))
    if item.px == 1024 {
        try data.write(to: previewPngPath)
    }
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsPath.path]
try proc.run()
proc.waitUntilExit()

if proc.terminationStatus != 0 {
    fatalError("iconutil failed with status \(proc.terminationStatus)")
}
print("✅ Generated \(icnsPath.path) and \(previewPngPath.path)")
