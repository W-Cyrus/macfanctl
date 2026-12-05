import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let canvas = 1024
let center = CGPoint(x: 512, y: 512)
let tileHalf: CGFloat = 418
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((rgb >> 16) & 255) / 255,
        CGFloat((rgb >> 8) & 255) / 255,
        CGFloat(rgb & 255) / 255,
        alpha,
    ])!
}

func gradient(_ stops: [(UInt32, CGFloat, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { color($0.0, $0.1) } as CFArray,
               locations: stops.map { $0.2 })!
}

func squirclePath(half: CGFloat) -> CGPath {
    let path = CGMutablePath()
    for index in 0...960 {
        let angle = CGFloat(index) / 960 * 2 * .pi
        let x = cos(angle)
        let y = sin(angle)
        let point = CGPoint(x: center.x + half * copysign(pow(abs(x), 0.44), x),
                            y: center.y + half * copysign(pow(abs(y), 0.44), y))
        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

func rgbColor(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, a])!
}

let context = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.setAllowsAntialiasing(true)
context.setShouldAntialias(true)

// 1. Pearl-silver aluminum squircle base with studio shadow
let tile = squirclePath(half: tileHalf)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -24), blur: 42, color: color(0x0F172A, 0.24))
context.setFillColor(color(0xE2E8F0))
context.addPath(tile)
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(tile)
context.clip()
// Brushed pearl-silver linear gradient (top-left bright white to bottom-right cool aluminum)
context.drawLinearGradient(
    gradient([(0xFFFFFF, 1, 0), (0xEDF2F8, 1, 0.50), (0xCFD9E6, 1, 1)]),
    start: CGPoint(x: center.x - tileHalf, y: center.y + tileHalf),
    end: CGPoint(x: center.x + tileHalf, y: center.y - tileHalf),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)
// Subtle top-left ice-blue ambient glint (CG coordinates have y=up)
let iceOrigin = CGPoint(x: center.x - tileHalf * 0.52, y: center.y + tileHalf * 0.52)
context.drawRadialGradient(
    gradient([(0x38BDF8, 0.17, 0), (0x38BDF8, 0, 1)]),
    startCenter: iceOrigin, startRadius: 0,
    endCenter: iceOrigin, endRadius: tileHalf * 1.32,
    options: [.drawsAfterEndLocation]
)
// Crisp specular inner rim bevel
let innerTile = squirclePath(half: tileHalf - 6)
context.saveGState()
context.addPath(innerTile)
context.setLineWidth(7)
context.replacePathWithStrokedPath()
context.clip()
context.drawLinearGradient(
    gradient([(0xFFFFFF, 0.96, 0), (0x94A3B8, 0.28, 0.55), (0x38BDF8, 0.36, 1)]),
    start: CGPoint(x: center.x - tileHalf, y: center.y + tileHalf),
    end: CGPoint(x: center.x + tileHalf, y: center.y - tileHalf),
    options: []
)
context.restoreGState()
context.restoreGState()

// 2. Outer chamfered anodized aluminum housing ring
let housingR: CGFloat = 332
let housingRect = CGRect(x: center.x - housingR, y: center.y - housingR, width: housingR * 2, height: housingR * 2)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x0F172A, 0.18))
context.setFillColor(color(0xDDE4EE))
context.fillEllipse(in: housingRect)
context.restoreGState()

context.saveGState()
context.addEllipse(in: housingRect)
context.clip()
context.drawLinearGradient(
    gradient([(0xFFFFFF, 1, 0), (0xDDE4EE, 1, 0.48), (0xAEB9C9, 1, 1)]),
    start: CGPoint(x: center.x - housingR, y: center.y + housingR),
    end: CGPoint(x: center.x + housingR, y: center.y - housingR),
    options: []
)
context.restoreGState()

// Specular housing edge stroke
context.saveGState()
context.addEllipse(in: housingRect.insetBy(dx: 2, dy: 2))
context.setLineWidth(4)
context.replacePathWithStrokedPath()
context.clip()
context.drawLinearGradient(
    gradient([(0xFFFFFF, 0.95, 0), (0x0F172A, 0.14, 1)]),
    start: CGPoint(x: center.x - housingR, y: center.y + housingR),
    end: CGPoint(x: center.x + housingR, y: center.y - housingR),
    options: []
)
context.restoreGState()

// 3. Deep recessed machined airflow cavity
let wellR: CGFloat = housingR * 0.875
let wellRect = CGRect(x: center.x - wellR, y: center.y - wellR, width: wellR * 2, height: wellR * 2)
context.saveGState()
context.addEllipse(in: wellRect)
context.clip()
context.drawRadialGradient(
    gradient([(0x2D3648, 1, 0), (0x1E2534, 1, 0.72), (0x141925, 1, 1)]),
    startCenter: CGPoint(x: center.x - wellR * 0.18, y: center.y + wellR * 0.18),
    startRadius: wellR * 0.08,
    endCenter: center,
    endRadius: wellR,
    options: [.drawsAfterEndLocation]
)
// Inner chamfer shadow along top-left well wall
context.setStrokeColor(color(0x000000, 0.42))
context.setLineWidth(wellR * 0.06)
context.addEllipse(in: wellRect.offsetBy(dx: wellR * 0.02, dy: -wellR * 0.02))
context.strokePath()

// Subtle metallic backing disc around hub to smooth root transitions
context.drawRadialGradient(
    gradient([(0x3E4A60, 1, 0), (0x141925, 0, 1)]),
    startCenter: center, startRadius: wellR * 0.15,
    endCenter: center, endRadius: wellR * 0.45,
    options: []
)

// 4. 9 curved swept metallic airfoil blades with fixed top-left studio reflection
// In CoreGraphics y=up, top-left corresponds to +2.35 rad (135 deg).
let bladeCount = 9
let hubR = wellR * 0.31
let tipR = wellR * 0.945
let lightDir: CGFloat = 2.35
let baseAngle: CGFloat = 0.35

for index in 0..<bladeCount {
    let theta = baseAngle + CGFloat(index) * (2 * .pi / CGFloat(bladeCount))
    let lit = 0.5 + 0.5 * cos(theta - lightDir)

    let blade = CGMutablePath()
    blade.move(to: CGPoint(x: hubR * 0.78, y: hubR * 0.22))
    blade.addCurve(
        to: CGPoint(x: tipR, y: -wellR * 0.08),
        control1: CGPoint(x: wellR * 0.50, y: wellR * 0.39),
        control2: CGPoint(x: wellR * 0.84, y: wellR * 0.24)
    )
    blade.addCurve(
        to: CGPoint(x: hubR * 0.78, y: -hubR * 0.24),
        control1: CGPoint(x: wellR * 0.89, y: -wellR * 0.28),
        control2: CGPoint(x: wellR * 0.58, y: -wellR * 0.18)
    )
    blade.closeSubpath()

    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.rotate(by: -theta)

    let hi = 218 + lit * 37
    let mid = 158 + lit * 56
    let lo = 88 + lit * 58
    let bladeGrad = CGGradient(
        colorsSpace: space,
        colors: [
            rgbColor(r: hi, g: min(255, hi + 3), b: min(255, hi + 7)),
            rgbColor(r: mid, g: min(255, mid + 5), b: min(255, mid + 11)),
            rgbColor(r: lo, g: min(255, lo + 8), b: min(255, lo + 16))
        ] as CFArray,
        locations: [0, 0.55, 1]
    )!

    context.saveGState()
    context.setShadow(offset: CGSize(width: 2, height: -4), blur: wellR * 0.07, color: color(0x000000, 0.38))
    context.addPath(blade)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(blade)
    context.clip()
    context.drawLinearGradient(
        bladeGrad,
        start: CGPoint(x: hubR, y: wellR * 0.20),
        end: CGPoint(x: tipR, y: -wellR * 0.20),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    context.addPath(blade)
    context.setStrokeColor(rgbColor(r: 255, g: 255, b: 255, a: 0.25 + lit * 0.55))
    context.setLineWidth(wellR * 0.018)
    context.strokePath()
    context.restoreGState()
}
context.restoreGState() // end well clip

// 5. CNC-machined spun-metal bearing hub cap
let hubRect = CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -wellR * 0.04), blur: wellR * 0.14, color: color(0x000000, 0.42))
context.setFillColor(color(0xDCE3EC))
context.fillEllipse(in: hubRect)
context.restoreGState()

context.saveGState()
context.addEllipse(in: hubRect)
context.clip()
context.drawRadialGradient(
    gradient([(0xFFFFFF, 1, 0), (0xDCE3EC, 1, 0.42), (0x8E9BAE, 1, 0.85), (0x5B677A, 1, 1)]),
    startCenter: CGPoint(x: center.x - hubR * 0.35, y: center.y + hubR * 0.35),
    startRadius: 0,
    endCenter: center,
    endRadius: hubR,
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)
context.restoreGState()

// Inner CNC micro-ring groove & dimple
context.setStrokeColor(color(0xFFFFFF, 0.65))
context.setLineWidth(wellR * 0.015)
let grooveR = hubR * 0.66
context.strokeEllipse(in: CGRect(x: center.x - grooveR, y: center.y - grooveR, width: grooveR * 2, height: grooveR * 2))

let centerDimpleR = hubR * 0.24
context.setFillColor(color(0x0F172A, 0.12))
context.fillEllipse(in: CGRect(x: center.x - centerDimpleR, y: center.y - centerDimpleR,
                               width: centerDimpleR * 2, height: centerDimpleR * 2))

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/icon-1024.png")
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fatalError("Cannot create icon PNG") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write icon PNG") }
print(output.path)
