// Draws the A · Grafite artwork as a complete iconset. The small artwork uses optical weights from the canvas.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

private let space = CGColorSpace(name: CGColorSpace.sRGB)!

private func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

private func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

/// The design's 824 pt squircle uses a fifth-power superellipse centered on the 1024 pt canvas.
private func squircle() -> CGPath {
    let path = CGMutablePath()
    func offset(_ component: CGFloat) -> CGFloat {
        abs(component) < 1e-12 ? 0 : copysign(412 * pow(abs(component), 0.4), component)
    }
    for index in 0..<256 {
        let angle = CGFloat(index) * .pi / 128
        let point = CGPoint(x: 512 + offset(cos(angle)), y: 512 + offset(sin(angle)))
        if index == 0 { path.move(to: point) }
        else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

private func circle(radius: CGFloat, y: CGFloat = 512) -> CGRect {
    CGRect(x: 512 - radius, y: y - radius, width: radius * 2, height: radius * 2)
}

private func draw(_ c: CGContext, pixels: Int) {
    let body = squircle()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -max(0.3, CGFloat(pixels) * 0.012)),
                blur: max(0.5, CGFloat(pixels) * 0.044), color: color(0, alpha: 0.32))
    c.addPath(body)
    c.setFillColor(color(0x1A1A1C))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(body)
    c.clip()
    c.drawLinearGradient(gradient([color(0x4C4C51), color(0x1A1A1C)]),
                         start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
    c.drawLinearGradient(gradient([color(0xFFFFFF, alpha: 0.16), color(0xFFFFFF, alpha: 0)]),
                         start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 512), options: [])
    c.restoreGState()

    let weights: (ring: CGFloat, stroke: CGFloat, dot: CGFloat) = switch pixels {
    case ...16: (236, 104, 118)
    case ...32: (236, 74, 110)
    case ...64: (234, 58, 104)
    default: (232, 50, 100)
    }
    if pixels > 32 {
        c.setStrokeColor(color(0xFFFFFF, alpha: 0.16))
        c.setLineWidth(6)
        c.addPath(body)
        c.strokePath()
        c.setLineWidth(weights.stroke)
        c.setStrokeColor(color(0, alpha: 0.35))
        c.strokeEllipse(in: circle(radius: weights.ring, y: 522))
        c.setFillColor(color(0, alpha: 0.35))
        c.fillEllipse(in: circle(radius: weights.dot, y: 522))
    }

    c.setLineWidth(weights.stroke)
    c.setStrokeColor(color(0xFFFFFF))
    c.strokeEllipse(in: circle(radius: weights.ring))
    c.addEllipse(in: circle(radius: weights.dot))
    c.clip()
    let focus = CGPoint(x: 512 - weights.dot * 0.16, y: 512 - weights.dot * 0.32)
    c.drawRadialGradient(gradient([color(0xFF6A5E), color(0xE0241A)]),
                         startCenter: focus, startRadius: 0, endCenter: focus,
                         endRadius: weights.dot * 1.5, options: [.drawsAfterEndLocation])
}

private func render(pixels: Int, to file: URL) throws {
    let scale = CGFloat(pixels) / 1024
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(pixels))
    c.scaleBy(x: scale, y: -scale)
    draw(c, pixels: pixels)
    let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, c.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: icon.swift AppIcon.iconset\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let suffix = factor == 2 ? "@2x" : ""
        let png = folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        try render(pixels: points * factor, to: png)
    }
}
