import AppKit
import CoreGraphics
import Foundation

// Renders 1024x1024 macOS AppIcon.icns using the exact check-frame.svg geometry (color-adapted only).
// Reference coordinate space (y grows DOWN, matching SVG):
// Frame outer rect: x in [0, 100], y in [0, 77], stroke thickness T = 15.4
// Outer corner radius: 14.5, Inner corner radius: 2.8
// Left leg ends horizontally at y = 77 - 15.4 = 61.6 (flush with inner bottom edge)
// Checkmark top flat edge sits at y = 61.6, from x = 45.5 to x = 67.3 (horizontal width = T * sqrt(2) = 21.8)
// Checkmark right diagonal goes down-left 45° from (67.3, 61.6) to bottom tip (24.5, 104.4)

func makeCheckFramePaths(in rect: CGRect, flippedToCG: Bool) -> (frame: CGPath, check: CGPath) {
    // SVG bounds: x in [0, 100], y in [0, 105] -> fit uniformly centered inside rect
    let svgW: CGFloat = 100.0
    let svgH: CGFloat = 105.0
    let scale = min(rect.width / svgW, rect.height / svgH)
    let offX = rect.minX + (rect.width - svgW * scale) / 2.0
    let offY = rect.minY + (rect.height - svgH * scale) / 2.0

    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let px = offX + x * scale
        let py = flippedToCG ? (rect.maxY - (offY - rect.minY) - y * scale) : (offY + y * scale)
        return CGPoint(x: px, y: py)
    }

    let T: CGFloat = 15.4
    let H: CGFloat = 77.0
    let yInnerBot: CGFloat = H - T // 61.6
    let R: CGFloat = 14.8          // generous outer corner radius
    let r: CGFloat = 2.8           // crisp inner corner radius
    let xCheckRightTop: CGFloat = 67.3
    let xCheckRightBot: CGFloat = xCheckRightTop - T // 51.9 (45° seam down to y = 77)

    // 1. Frame filled shape (exact outer-rounded, inner-crisp contour)
    let frame = CGMutablePath()
    // Start at bottom-left of left leg (0, 61.6) -> go UP
    frame.move(to: pt(0, yInnerBot))
    frame.addLine(to: pt(0, R))
    frame.addQuadCurve(to: pt(R, 0), control: pt(0, 0))
    frame.addLine(to: pt(100 - R, 0))
    frame.addQuadCurve(to: pt(100, R), control: pt(100, 0))
    frame.addLine(to: pt(100, H - R))
    frame.addQuadCurve(to: pt(100 - R, H), control: pt(100, H))
    // Bottom edge runs left to the 45° diagonal seam where checkmark sits
    frame.addLine(to: pt(xCheckRightBot, H))
    frame.addLine(to: pt(xCheckRightTop, yInnerBot))
    // Inner bottom edge going right to inner bottom-right corner
    frame.addLine(to: pt(100 - T - r, yInnerBot))
    frame.addQuadCurve(to: pt(100 - T, yInnerBot - r), control: pt(100 - T, yInnerBot))
    // Inner right edge going UP
    frame.addLine(to: pt(100 - T, T + r))
    frame.addQuadCurve(to: pt(100 - T - r, T), control: pt(100 - T, T))
    // Inner top edge going LEFT
    frame.addLine(to: pt(T + r, T))
    frame.addQuadCurve(to: pt(T, T + r), control: pt(T, T))
    // Inner left edge going DOWN to (T, 61.6)
    frame.addLine(to: pt(T, yInnerBot))
    frame.closeSubpath()

    // 2. Checkmark filled polygon (exact 45° flat-ended, stroke thickness T)
    let diagSpan = T * sqrt(2.0) // ~21.78
    let xTopLeft = xCheckRightTop - diagSpan // 45.52
    let xBottomTip: CGFloat = 24.5
    let yBottomTip: CGFloat = yInnerBot + (xCheckRightTop - xBottomTip) // 104.4
    let xInnerV: CGFloat = xBottomTip
    let yInnerV: CGFloat = yBottomTip - diagSpan // 82.62
    let shortArm: CGFloat = 10.6
    let xLeftTop = xInnerV - shortArm
    let yLeftTop = yInnerV - shortArm
    let armHalf = T / sqrt(2.0) // 10.89
    let xLeftBot = xLeftTop - armHalf
    let yLeftBot = yLeftTop + armHalf

    let check = CGMutablePath()
    check.move(to: pt(xCheckRightTop, yInnerBot))
    check.addLine(to: pt(xBottomTip, yBottomTip))
    check.addLine(to: pt(xLeftBot, yLeftBot))
    check.addLine(to: pt(xLeftTop, yLeftTop))
    check.addLine(to: pt(xInnerV, yInnerV))
    check.addLine(to: pt(xTopLeft, yInnerBot))
    check.closeSubpath()

    return (frame, check)
}

func renderIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let s = size
    let inset = s * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225

    // Outer ambient drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.020),
        blur: s * 0.042,
        color: NSColor.black.withAlphaComponent(0.28).cgColor
    )
    let outerPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.addPath(outerPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.965, green: 0.961, blue: 0.945, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Ceramic White matte gradient (#FCFBF9 -> #F4F3EE -> #EBE9E2)
    let bgColors = [
        NSColor(calibratedRed: 0.988, green: 0.985, blue: 0.976, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.957, green: 0.953, blue: 0.935, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.918, green: 0.912, blue: 0.888, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.58, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY),
            options: []
        )
    }

    // Draw exact check-frame.svg geometry optically centered inside squircle
    // Shift slightly downward (~4.6% of card height) to compensate for the heavy top frame vs. lower checkmark tip
    let glyphRect = cardRect
        .insetBy(dx: cardRect.width * 0.18, dy: cardRect.height * 0.17)
        .offsetBy(dx: 0, dy: -cardRect.height * 0.046)
    let (framePath, checkPath) = makeCheckFramePaths(in: glyphRect, flippedToCG: true)

    // Pure Matte Black Frame (#121316)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.006),
        blur: s * 0.014,
        color: NSColor.black.withAlphaComponent(0.14).cgColor
    )
    ctx.addPath(framePath)
    ctx.setFillColor(NSColor(calibratedRed: 0.071, green: 0.075, blue: 0.086, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Swiss / Braun International Signal Orange Checkmark (#FF5526)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.006),
        blur: s * 0.016,
        color: NSColor(calibratedRed: 1.0, green: 0.333, blue: 0.149, alpha: 0.28).cgColor
    )
    ctx.addPath(checkPath)
    ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.333, blue: 0.149, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

    // Subtle ceramic rim border
    let rimPath = CGPath(
        roundedRect: cardRect.insetBy(dx: s * 0.003, dy: s * 0.003),
        cornerWidth: cornerRadius - s * 0.002,
        cornerHeight: cornerRadius - s * 0.002,
        transform: nil
    )
    ctx.saveGState()
    ctx.addPath(rimPath)
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.08).cgColor)
    ctx.setLineWidth(s * 0.005)
    ctx.strokePath()
    ctx.restoreGState()

    image.unlockFocus()
    return image
}

func pngData(from image: NSImage, pixelSize: Int) -> Data? {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    image.draw(in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize), from: .zero, operation: .copy, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()

    guard let cgImage = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    return rep.representation(using: .png, properties: [:])
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

func writeICNS(from master: NSImage, to url: URL) throws {
    let chunks: [(String, Int)] = [
        ("icp4", 16),
        ("icp5", 32),
        ("ic11", 32),
        ("ic12", 64),
        ("ic07", 128),
        ("ic13", 256),
        ("ic08", 256),
        ("ic14", 512),
        ("ic09", 512),
        ("ic10", 1024)
    ]

    var body = Data()
    for (fourCC, px) in chunks {
        guard let png = pngData(from: master, pixelSize: px) else { continue }
        body.append(contentsOf: fourCC.utf8)
        appendUInt32BE(&body, UInt32(8 + png.count))
        body.append(png)
    }

    var fileData = Data()
    fileData.append(contentsOf: "icns".utf8)
    appendUInt32BE(&fileData, UInt32(8 + body.count))
    fileData.append(body)
    try fileData.write(to: url, options: .atomic)
}

let args = CommandLine.arguments
let outDir = args.count > 1 ? args[1] : "."
let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

let master = renderIcon(size: 1024)
let icnsURL = dirURL.appendingPathComponent("AppIcon.icns")
try writeICNS(from: master, to: icnsURL)
if let png = pngData(from: master, pixelSize: 1024) {
    try png.write(to: dirURL.appendingPathComponent("AppIcon_1024.png"), options: .atomic)
}
print("Generated \(icnsURL.path)")
