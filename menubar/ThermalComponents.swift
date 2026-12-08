import AppKit
import SwiftUI

// MARK: - Flowing Liquid Thermal Backdrop

struct LiquidThermalBackdrop: View {
    let temperature: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if !solid && contrast == .standard {
            let palette = ThermalSpectrum.palette(for: temperature, scheme: scheme)
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { time in
                let phase = reduceMotion ? 0 : time.date.timeIntervalSinceReferenceDate * 0.52
                Canvas { context, size in
                    let w = size.width
                    let h = size.height
                    let dim = max(w * 0.65, h)
                    let blobs: [(x: Double, y: Double, r: Double, color: Color, alpha: Double)] = [
                        (0.14 + sin(phase * 0.7) * 0.06, 0.28 + cos(phase * 0.6) * 0.12, 0.56,
                         palette.primary, scheme == .dark ? 0.34 : 0.24),
                        (0.34 + cos(phase * 0.5) * 0.08, 0.76 + sin(phase * 0.8) * 0.12, 0.52,
                         palette.secondary, scheme == .dark ? 0.28 : 0.20),
                        (0.08 + cos(phase * 0.9) * 0.05, 0.85 + sin(phase * 0.5) * 0.08, 0.44,
                         palette.highlight, scheme == .dark ? 0.20 : 0.25),
                    ]
                    for blob in blobs {
                        let center = CGPoint(x: blob.x * w, y: blob.y * h)
                        let radius = blob.r * dim
                        let grad = Gradient(colors: [
                            blob.color.opacity(blob.alpha),
                            blob.color.opacity(blob.alpha * 0.38),
                            blob.color.opacity(0),
                        ])
                        let rect = CGRect(x: center.x - radius, y: center.y - radius,
                                          width: radius * 2, height: radius * 2)
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .radialGradient(grad, center: center, startRadius: 0, endRadius: radius)
                        )
                    }
                }
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black.opacity(0.75), location: 0.34),
                            .init(color: .black.opacity(0.16), location: 0.64),
                            .init(color: .clear, location: 0.86),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Flowing Gradient 270-deg Thermal Arc Ring

struct LiquidThermalRing: View {
    let fraction: Double?
    let temperature: Double
    var stroke: CGFloat = 8.5
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let palette = ThermalSpectrum.palette(for: temperature, scheme: scheme)
        let sweep = 0.75
        let start = 135.0
        let style = StrokeStyle(lineWidth: stroke, lineCap: .round)
        let fillGradient = AngularGradient(
            gradient: Gradient(colors: [palette.primary, palette.secondary, palette.highlight, palette.primary]),
            center: .center,
            startAngle: .degrees(start),
            endAngle: .degrees(start + 360 * sweep)
        )
        ZStack {
            Circle()
                .trim(from: 0, to: sweep)
                .stroke(.primary.opacity(contrast == .increased ? 0.30 : (scheme == .dark ? 0.10 : 0.085)), style: style)
                .rotationEffect(.degrees(start))
            if let fraction, fraction > 0 {
                let clamped = min(1, max(0, fraction))
                Circle()
                    .trim(from: 0, to: sweep * clamped)
                    .stroke(fillGradient, style: style)
                    .rotationEffect(.degrees(start))
                    .shadow(color: palette.primary.opacity(scheme == .dark ? 0.45 : 0.32), radius: 5, y: 1)
                    .animation(.easeOut(duration: 0.32), value: clamped)
            }
        }
        .padding(stroke / 2 + 2)
        .accessibilityHidden(true)
    }
}

// MARK: - Apple Skeuomorphic 9-Blade Precision Turbine

final class RotorPhaseClock: ObservableObject {
    private var lastSample: TimeInterval?
    private var accumulatedAngle: Double = 0.35

    func angle(at date: Date, rpm: Double) -> Double {
        let now = date.timeIntervalSinceReferenceDate
        defer { lastSample = now }
        guard let lastSample else { return accumulatedAngle }
        let dt = min(0.05, max(0, now - lastSample))
        if rpm > 0 {
            let omega = (rpm / 6800.0) * 16.5
            accumulatedAngle = (accumulatedAngle + dt * omega).truncatingRemainder(dividingBy: .pi * 2)
        }
        return accumulatedAngle
    }
}

enum FanVisualStyle: String, CaseIterable, Identifiable {
    case turbine
    case glass
    case aero

    var id: Self { self }

    var title: String {
        switch self {
        case .turbine: return tr("精工涡轮", "Precision Turbine")
        case .glass: return tr("霜白液态玻璃", "Frosted Glass")
        case .aero: return tr("哑光银翼四叶", "Matte Aero")
        }
    }

    var subtitle: String {
        switch self {
        case .turbine: return tr("阳极铝框 · 9 叶金属", "Anodized · 9 Blades")
        case .glass: return tr("玻璃光环 · 7 叶珠白", "Frosted Halo · 7 Blades")
        case .aero: return tr("哑光铝壳 · 4 叶宽翼", "Matte Alloy · 4 Blades")
        }
    }
}

struct SkeuomorphicTurbineView: View {
    let rpm: Double
    var targetRPM: Double? = nil
    var maxRPM: Double = 6800
    var temperature: Double = 68
    var showProgressRing = true
    var animate = true
    var style: FanVisualStyle = .turbine
    @StateObject private var clock = RotorPhaseClock()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moves = animate && !reduceMotion && rpm > 0
        let palette = ThermalSpectrum.palette(for: temperature, scheme: scheme)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { context in
            let angle = moves ? clock.angle(at: context.date, rpm: rpm) : clock.angle(at: context.date, rpm: 0)
            Canvas { graphics, size in
                switch style {
                case .turbine:
                    drawTurbine(graphics: &graphics, size: size, angle: angle, palette: palette)
                case .glass:
                    drawFrostGlassFan(graphics: &graphics, size: size, angle: angle, palette: palette)
                case .aero:
                    drawAeroFourFan(graphics: &graphics, size: size, angle: angle, palette: palette)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func drawProgressArc(graphics: inout GraphicsContext, center: CGPoint, outerR: CGFloat,
                                 dim: CGFloat, palette: ThermalSpectrum.Palette) {
        guard showProgressRing else { return }
        let isDark = scheme == .dark
        let ringR = outerR * 0.94
        let lineWidth = max(2.2, dim * 0.032)
        let start = Angle.degrees(135)
        let totalSweep = 270.0
        let trackPath = Path { path in
            path.addArc(center: center, radius: ringR, startAngle: start,
                        endAngle: .degrees(135 + totalSweep), clockwise: false)
        }
        graphics.stroke(
            trackPath,
            with: .color(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.085)),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        )

        let frac = min(1, max(0, rpm / max(1, maxRPM)))
        if frac > 0.01 {
            let activePath = Path { path in
                path.addArc(center: center, radius: ringR, startAngle: start,
                            endAngle: .degrees(135 + totalSweep * frac), clockwise: false)
            }
            graphics.stroke(
                activePath,
                with: .linearGradient(
                    Gradient(colors: [palette.primary, palette.secondary]),
                    startPoint: CGPoint(x: center.x - ringR, y: center.y + ringR),
                    endPoint: CGPoint(x: center.x + ringR, y: center.y - ringR)
                ),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )
        }

        if let targetRPM, targetRPM > 0 {
            let markerFrac = min(1, max(0, targetRPM / max(1, maxRPM)))
            let rad = (135 + totalSweep * markerFrac) * .pi / 180
            let dotR = max(1.8, dim * 0.024)
            let pt = CGPoint(x: center.x + cos(rad) * ringR, y: center.y + sin(rad) * ringR)
            graphics.fill(
                Path(ellipseIn: CGRect(x: pt.x - dotR, y: pt.y - dotR, width: dotR * 2, height: dotR * 2)),
                with: .color(isDark ? Color.white : Color(red: 0.06, green: 0.09, blue: 0.16))
            )
        }
    }

    private func drawTurbine(graphics: inout GraphicsContext, size: CGSize, angle: Double, palette: ThermalSpectrum.Palette) {
        let dim = min(size.width, size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outerR = dim * 0.48
        let isDark = scheme == .dark
        let housingR = showProgressRing ? outerR * 0.80 : outerR * 0.93

        // 1. Optional 270-deg Outer RPM Progress Ring + Target Marker
        drawProgressArc(graphics: &graphics, center: center, outerR: outerR, dim: dim, palette: palette)

        // 2. Machined Anodized Aluminum Outer Bezel
        let housingRect = CGRect(x: center.x - housingR, y: center.y - housingR,
                                 width: housingR * 2, height: housingR * 2)
        let bezelColors: [Color] = isDark
            ? [InterfaceTint.rgb(0x515A6B), InterfaceTint.rgb(0x2C323F), InterfaceTint.rgb(0x181C24)]
            : [.white, InterfaceTint.rgb(0xDDE4EE), InterfaceTint.rgb(0xAEB9C9)]
        graphics.drawLayer { layer in
            layer.addFilter(.shadow(color: Color.black.opacity(isDark ? 0.55 : 0.16), radius: dim * 0.05, y: dim * 0.02))
            layer.fill(
                Path(ellipseIn: housingRect),
                with: .linearGradient(
                    Gradient(colors: bezelColors),
                    startPoint: CGPoint(x: center.x - housingR, y: center.y - housingR),
                    endPoint: CGPoint(x: center.x + housingR, y: center.y + housingR)
                )
            )
        }
        // Specular bezel rim stroke
        let rimWidth = max(0.8, dim * 0.011)
        graphics.stroke(
            Path(ellipseIn: housingRect.insetBy(dx: rimWidth * 0.5, dy: rimWidth * 0.5)),
            with: .linearGradient(
                Gradient(colors: [Color.white.opacity(isDark ? 0.28 : 0.95),
                                  isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.14)]),
                startPoint: CGPoint(x: center.x - housingR, y: center.y - housingR),
                endPoint: CGPoint(x: center.x + housingR, y: center.y + housingR)
            ),
            lineWidth: rimWidth
        )

        // 3. Recessed Airflow Cavity & 9 Blades
        let wellR = housingR * 0.875
        let wellRect = CGRect(x: center.x - wellR, y: center.y - wellR, width: wellR * 2, height: wellR * 2)
        let wellColors: [Color] = isDark
            ? [InterfaceTint.rgb(0x1F2633), InterfaceTint.rgb(0x131822), InterfaceTint.rgb(0x0A0D13)]
            : [InterfaceTint.rgb(0x2D3648), InterfaceTint.rgb(0x1E2534), InterfaceTint.rgb(0x141925)]

        graphics.drawLayer { wellLayer in
            wellLayer.clip(to: Path(ellipseIn: wellRect))
            wellLayer.fill(
                Path(ellipseIn: wellRect),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: wellColors[0], location: 0),
                        .init(color: wellColors[1], location: 0.72),
                        .init(color: wellColors[2], location: 1),
                    ]),
                    center: CGPoint(x: center.x - wellR * 0.18, y: center.y - wellR * 0.18),
                    startRadius: wellR * 0.08,
                    endRadius: wellR
                )
            )
            // Inner chamfer shadow along top-left well edge
            wellLayer.stroke(
                Path(ellipseIn: wellRect.offsetBy(dx: wellR * 0.02, dy: wellR * 0.02)),
                with: .color(Color.black.opacity(0.42)),
                lineWidth: max(1.5, wellR * 0.06)
            )
            // Subtle backing disc around hub to smooth root transitions
            let discR = wellR * 0.45
            wellLayer.fill(
                Path(ellipseIn: CGRect(x: center.x - discR, y: center.y - discR, width: discR * 2, height: discR * 2)),
                with: .radialGradient(
                    Gradient(colors: [
                        isDark ? InterfaceTint.rgb(0x2A3242) : InterfaceTint.rgb(0x3E4A60),
                        InterfaceTint.rgb(0x141925, opacity: 0)
                    ]),
                    center: center, startRadius: wellR * 0.15, endRadius: discR
                )
            )

            // 4. High-RPM Velocity Airflow Streaks
            if rpm > 2200 {
                let intensity = min(1, (rpm - 2200) / 4600)
                for ringIndex in 0..<4 {
                    let arcR = wellR * (0.58 + CGFloat(ringIndex) * 0.095)
                    let startRad = angle * 1.4 + Double(ringIndex) * 1.57
                    let arcPath = Path { path in
                        path.addArc(center: center, radius: arcR,
                                    startAngle: .radians(startRad), endAngle: .radians(startRad + 1.35), clockwise: false)
                    }
                    wellLayer.stroke(
                        arcPath,
                        with: .color(palette.secondary.opacity(intensity * (0.15 - Double(ringIndex) * 0.025))),
                        style: StrokeStyle(lineWidth: max(1.0, wellR * 0.032), lineCap: .round)
                    )
                }
            }

            // 5. 9 Curved Swept Airfoil Metallic Blades with Fixed Top-Left Studio Light Reflection
            let bladeCount = 9
            let hubR = wellR * 0.31
            let tipR = wellR * 0.945
            let lightDir = -2.35 // top-left studio key light in screen coords (y=down)

            var unitBlade = Path()
            unitBlade.move(to: CGPoint(x: hubR * 0.78, y: -hubR * 0.22))
            unitBlade.addCurve(
                to: CGPoint(x: tipR, y: wellR * 0.08),
                control1: CGPoint(x: wellR * 0.50, y: -wellR * 0.39),
                control2: CGPoint(x: wellR * 0.84, y: -wellR * 0.24)
            )
            unitBlade.addCurve(
                to: CGPoint(x: hubR * 0.78, y: hubR * 0.24),
                control1: CGPoint(x: wellR * 0.89, y: wellR * 0.28),
                control2: CGPoint(x: wellR * 0.58, y: wellR * 0.18)
            )
            unitBlade.closeSubpath()

            for index in 0..<bladeCount {
                let theta = angle + Double(index) * (2 * .pi / Double(bladeCount))
                let lit = 0.5 + 0.5 * cos(theta - lightDir)
                let hi = (218.0 + lit * 37.0) / 255.0
                let mid = (158.0 + lit * 56.0) / 255.0
                let lo = (88.0 + lit * 58.0) / 255.0

                let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: theta)
                let bladePath = unitBlade.applying(transform)

                let p0 = CGPoint(x: hubR, y: -wellR * 0.20).applying(transform)
                let p1 = CGPoint(x: tipR, y: wellR * 0.20).applying(transform)

                wellLayer.fill(
                    bladePath,
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: Color(red: hi, green: min(1, hi + 0.012), blue: min(1, hi + 0.027)), location: 0),
                            .init(color: Color(red: mid, green: min(1, mid + 0.020), blue: min(1, mid + 0.043)), location: 0.55),
                            .init(color: Color(red: lo, green: min(1, lo + 0.031), blue: min(1, lo + 0.063)), location: 1),
                        ]),
                        startPoint: p0,
                        endPoint: p1
                    )
                )
                wellLayer.stroke(
                    bladePath,
                    with: .color(Color.white.opacity(0.24 + lit * 0.54)),
                    lineWidth: max(0.7, wellR * 0.018)
                )
            }
        }

        // 6. CNC-Machined Spun-Metal Bearing Hub Cap
        let hubR = wellR * 0.31
        let hubRect = CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2)
        graphics.drawLayer { hubLayer in
            hubLayer.addFilter(.shadow(color: Color.black.opacity(0.40), radius: wellR * 0.08, y: wellR * 0.02))
            hubLayer.fill(
                Path(ellipseIn: hubRect),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: .white, location: 0),
                        .init(color: InterfaceTint.rgb(0xDCE3EC), location: 0.42),
                        .init(color: InterfaceTint.rgb(0x8E9BAE), location: 0.85),
                        .init(color: InterfaceTint.rgb(0x5B677A), location: 1),
                    ]),
                    center: CGPoint(x: center.x - hubR * 0.35, y: center.y - hubR * 0.35),
                    startRadius: 0,
                    endRadius: hubR
                )
            )
        }
        let grooveR = hubR * 0.66
        graphics.stroke(
            Path(ellipseIn: CGRect(x: center.x - grooveR, y: center.y - grooveR, width: grooveR * 2, height: grooveR * 2)),
            with: .color(Color.white.opacity(0.65)),
            lineWidth: max(0.7, wellR * 0.016)
        )
        let dimpleR = hubR * 0.24
        graphics.fill(
            Path(ellipseIn: CGRect(x: center.x - dimpleR, y: center.y - dimpleR, width: dimpleR * 2, height: dimpleR * 2)),
            with: .color(InterfaceTint.rgb(0x0F172A, opacity: 0.14))
        )
    }

    // MARK: - Style 2: Frosted Liquid Glass 7-Blade Fan

    private func drawFrostGlassFan(graphics: inout GraphicsContext, size: CGSize, angle: Double,
                                   palette: ThermalSpectrum.Palette) {
        let dim = min(size.width, size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outerR = dim * 0.48
        let isDark = scheme == .dark
        let housingR = showProgressRing ? outerR * 0.80 : outerR * 0.93

        drawProgressArc(graphics: &graphics, center: center, outerR: outerR, dim: dim, palette: palette)

        // Translucent frosted glass outer bezel
        let housingRect = CGRect(x: center.x - housingR, y: center.y - housingR,
                                 width: housingR * 2, height: housingR * 2)
        graphics.drawLayer { layer in
            layer.addFilter(.shadow(color: Color.black.opacity(isDark ? 0.42 : 0.12), radius: dim * 0.05, y: dim * 0.02))
            layer.fill(
                Path(ellipseIn: housingRect),
                with: .linearGradient(
                    Gradient(colors: isDark
                        ? [Color.white.opacity(0.24), InterfaceTint.rgb(0x64748B, opacity: 0.34), InterfaceTint.rgb(0x1E293B, opacity: 0.80)]
                        : [Color.white.opacity(0.98), InterfaceTint.rgb(0xEAF1FA, opacity: 0.94), InterfaceTint.rgb(0xCFDCEB, opacity: 0.90)]),
                    startPoint: CGPoint(x: center.x - housingR, y: center.y - housingR),
                    endPoint: CGPoint(x: center.x + housingR, y: center.y + housingR)
                )
            )
        }
        // Specular liquid glass edge sheen
        let rimWidth = max(0.85, dim * 0.013)
        graphics.stroke(
            Path(ellipseIn: housingRect.insetBy(dx: rimWidth * 0.5, dy: rimWidth * 0.5)),
            with: .linearGradient(
                Gradient(colors: [Color.white.opacity(isDark ? 0.48 : 1.0),
                                  palette.highlight.opacity(0.32),
                                  Color.black.opacity(isDark ? 0.25 : 0.10)]),
                startPoint: CGPoint(x: center.x - housingR, y: center.y - housingR),
                endPoint: CGPoint(x: center.x + housingR, y: center.y + housingR)
            ),
            lineWidth: rimWidth
        )

        // Recessed frosted glass cavity
        let wellR = housingR * 0.86
        let wellRect = CGRect(x: center.x - wellR, y: center.y - wellR, width: wellR * 2, height: wellR * 2)
        graphics.drawLayer { wellLayer in
            wellLayer.clip(to: Path(ellipseIn: wellRect))
            wellLayer.fill(
                Path(ellipseIn: wellRect),
                with: .radialGradient(
                    Gradient(stops: isDark ? [
                        .init(color: InterfaceTint.rgb(0x283244), location: 0),
                        .init(color: InterfaceTint.rgb(0x171D28), location: 0.72),
                        .init(color: InterfaceTint.rgb(0x0F141D), location: 1),
                    ] : [
                        .init(color: InterfaceTint.rgb(0xCAD6E6), location: 0),
                        .init(color: InterfaceTint.rgb(0xAEBDCE), location: 0.76),
                        .init(color: InterfaceTint.rgb(0x94A6BC), location: 1),
                    ]),
                    center: CGPoint(x: center.x - wellR * 0.20, y: center.y - wellR * 0.20),
                    startRadius: wellR * 0.06,
                    endRadius: wellR
                )
            )
            wellLayer.stroke(
                Path(ellipseIn: wellRect.offsetBy(dx: wellR * 0.02, dy: wellR * 0.02)),
                with: .color(Color.black.opacity(isDark ? 0.36 : 0.14)),
                lineWidth: max(1.4, wellR * 0.055)
            )

            // 7 wide frosted translucent glass blades
            let bladeCount = 7
            let hubR = wellR * 0.30
            let tipR = wellR * 0.94
            let lightDir = -2.35

            var unitBlade = Path()
            unitBlade.move(to: CGPoint(x: hubR * 0.78, y: -hubR * 0.25))
            unitBlade.addCurve(
                to: CGPoint(x: tipR, y: -wellR * 0.04),
                control1: CGPoint(x: wellR * 0.44, y: -wellR * 0.48),
                control2: CGPoint(x: wellR * 0.80, y: -wellR * 0.36)
            )
            unitBlade.addCurve(
                to: CGPoint(x: tipR * 0.89, y: wellR * 0.26),
                control1: CGPoint(x: tipR * 1.01, y: wellR * 0.08),
                control2: CGPoint(x: tipR * 0.97, y: wellR * 0.21)
            )
            unitBlade.addCurve(
                to: CGPoint(x: hubR * 0.80, y: hubR * 0.28),
                control1: CGPoint(x: wellR * 0.66, y: wellR * 0.30),
                control2: CGPoint(x: wellR * 0.44, y: wellR * 0.22)
            )
            unitBlade.closeSubpath()

            for index in 0..<bladeCount {
                let theta = angle + Double(index) * (2 * .pi / Double(bladeCount))
                let lit = 0.5 + 0.5 * cos(theta - lightDir)
                let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: theta)
                let bladePath = unitBlade.applying(transform)
                let p0 = CGPoint(x: hubR, y: -wellR * 0.22).applying(transform)
                let p1 = CGPoint(x: tipR, y: wellR * 0.24).applying(transform)

                let topColor = Color.white.opacity(isDark ? (0.58 + lit * 0.32) : (0.90 + lit * 0.10))
                let endColor = isDark
                    ? InterfaceTint.rgb(0x9FB1C8, opacity: 0.40 + lit * 0.22)
                    : InterfaceTint.rgb(0xDDE7F4, opacity: 0.78 + lit * 0.16)

                wellLayer.fill(
                    bladePath,
                    with: .linearGradient(
                        Gradient(colors: [topColor, endColor]),
                        startPoint: p0,
                        endPoint: p1
                    )
                )
                wellLayer.stroke(
                    bladePath,
                    with: .color(Color.white.opacity(isDark ? (0.32 + lit * 0.45) : (0.55 + lit * 0.40))),
                    lineWidth: max(0.75, wellR * 0.018)
                )
            }
        }

        // Frosted pearl glass center dome
        let hubR = wellR * 0.30
        let hubRect = CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2)
        graphics.drawLayer { hubLayer in
            hubLayer.addFilter(.shadow(color: Color.black.opacity(isDark ? 0.36 : 0.16), radius: wellR * 0.08, y: wellR * 0.02))
            hubLayer.fill(
                Path(ellipseIn: hubRect),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: .white, location: 0),
                        .init(color: InterfaceTint.rgb(0xEAF1FA), location: 0.55),
                        .init(color: InterfaceTint.rgb(0xBCCBDD), location: 1),
                    ]),
                    center: CGPoint(x: center.x - hubR * 0.32, y: center.y - hubR * 0.32),
                    startRadius: 0,
                    endRadius: hubR
                )
            )
        }
        graphics.stroke(
            Path(ellipseIn: hubRect.insetBy(dx: 0.5, dy: 0.5)),
            with: .color(Color.white.opacity(0.85)),
            lineWidth: max(0.7, wellR * 0.015)
        )
    }

    // MARK: - Style 3: Minimal Matte Silver 4-Blade Aero Fan

    private func drawAeroFourFan(graphics: inout GraphicsContext, size: CGSize, angle: Double,
                                 palette: ThermalSpectrum.Palette) {
        let dim = min(size.width, size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outerR = dim * 0.48
        let isDark = scheme == .dark
        let housingR = showProgressRing ? outerR * 0.80 : outerR * 0.93

        drawProgressArc(graphics: &graphics, center: center, outerR: outerR, dim: dim, palette: palette)

        // Bead-blasted matte aluminum outer bezel
        let housingRect = CGRect(x: center.x - housingR, y: center.y - housingR,
                                 width: housingR * 2, height: housingR * 2)
        graphics.drawLayer { layer in
            layer.addFilter(.shadow(color: Color.black.opacity(isDark ? 0.46 : 0.12), radius: dim * 0.045, y: dim * 0.018))
            layer.fill(
                Path(ellipseIn: housingRect),
                with: .linearGradient(
                    Gradient(colors: isDark
                        ? [InterfaceTint.rgb(0x414856), InterfaceTint.rgb(0x2D333F), InterfaceTint.rgb(0x1E222C)]
                        : [InterfaceTint.rgb(0xF9FBFD), InterfaceTint.rgb(0xEAEEF5), InterfaceTint.rgb(0xD3DCE7)]),
                    startPoint: CGPoint(x: center.x - housingR, y: center.y - housingR),
                    endPoint: CGPoint(x: center.x + housingR, y: center.y + housingR)
                )
            )
        }
        let rimWidth = max(0.75, dim * 0.010)
        graphics.stroke(
            Path(ellipseIn: housingRect.insetBy(dx: rimWidth * 0.5, dy: rimWidth * 0.5)),
            with: .color(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)),
            lineWidth: rimWidth
        )

        // Airy satin matte airflow cavity
        let wellR = housingR * 0.88
        let wellRect = CGRect(x: center.x - wellR, y: center.y - wellR, width: wellR * 2, height: wellR * 2)
        graphics.drawLayer { wellLayer in
            wellLayer.clip(to: Path(ellipseIn: wellRect))
            wellLayer.fill(
                Path(ellipseIn: wellRect),
                with: .radialGradient(
                    Gradient(colors: isDark
                        ? [InterfaceTint.rgb(0x191E28), InterfaceTint.rgb(0x11151D)]
                        : [InterfaceTint.rgb(0x3B4454), InterfaceTint.rgb(0x28303E)]),
                    center: center,
                    startRadius: wellR * 0.1,
                    endRadius: wellR
                )
            )
            wellLayer.stroke(
                Path(ellipseIn: wellRect.offsetBy(dx: wellR * 0.015, dy: wellR * 0.015)),
                with: .color(Color.black.opacity(0.28)),
                lineWidth: max(1.2, wellR * 0.05)
            )

            // 4 wide sculptural swept blades for clear silhouette even at low RPM
            let bladeCount = 4
            let hubR = wellR * 0.27
            let tipR = wellR * 0.935
            let lightDir = -2.35

            var unitBlade = Path()
            unitBlade.move(to: CGPoint(x: hubR * 0.72, y: -hubR * 0.34))
            unitBlade.addCurve(
                to: CGPoint(x: tipR, y: -wellR * 0.18),
                control1: CGPoint(x: wellR * 0.42, y: -wellR * 0.58),
                control2: CGPoint(x: wellR * 0.78, y: -wellR * 0.50)
            )
            unitBlade.addCurve(
                to: CGPoint(x: tipR * 0.80, y: wellR * 0.44),
                control1: CGPoint(x: tipR * 1.03, y: wellR * 0.06),
                control2: CGPoint(x: tipR * 0.94, y: wellR * 0.34)
            )
            unitBlade.addCurve(
                to: CGPoint(x: hubR * 0.78, y: hubR * 0.36),
                control1: CGPoint(x: wellR * 0.56, y: wellR * 0.44),
                control2: CGPoint(x: wellR * 0.38, y: wellR * 0.32)
            )
            unitBlade.closeSubpath()

            for index in 0..<bladeCount {
                let theta = angle + Double(index) * (.pi / 2)
                let lit = 0.5 + 0.5 * cos(theta - lightDir)
                let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: theta)
                let bladePath = unitBlade.applying(transform)
                let p0 = CGPoint(x: hubR, y: -wellR * 0.32).applying(transform)
                let p1 = CGPoint(x: tipR, y: wellR * 0.36).applying(transform)

                let c0 = Color(white: 0.88 + lit * 0.12)
                let c1 = Color(red: 0.74 + lit * 0.10, green: 0.78 + lit * 0.10, blue: 0.84 + lit * 0.09)
                let c2 = Color(red: 0.54 + lit * 0.10, green: 0.59 + lit * 0.10, blue: 0.67 + lit * 0.09)

                wellLayer.fill(
                    bladePath,
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: c0, location: 0),
                            .init(color: c1, location: 0.52),
                            .init(color: c2, location: 1),
                        ]),
                        startPoint: p0,
                        endPoint: p1
                    )
                )
                wellLayer.stroke(
                    bladePath,
                    with: .color(Color.white.opacity(0.28 + lit * 0.42)),
                    lineWidth: max(0.7, wellR * 0.016)
                )
            }
        }

        // Matte domed pearl-aluminum bearing cap
        let hubR = wellR * 0.275
        let hubRect = CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2)
        graphics.drawLayer { hubLayer in
            hubLayer.addFilter(.shadow(color: Color.black.opacity(0.26), radius: wellR * 0.07, y: wellR * 0.02))
            hubLayer.fill(
                Path(ellipseIn: hubRect),
                with: .linearGradient(
                    Gradient(colors: [.white, InterfaceTint.rgb(0xE2E8F0), InterfaceTint.rgb(0x94A3B8)]),
                    startPoint: CGPoint(x: center.x - hubR, y: center.y - hubR),
                    endPoint: CGPoint(x: center.x + hubR, y: center.y + hubR)
                )
            )
        }
        graphics.stroke(
            Path(ellipseIn: hubRect.insetBy(dx: 0.6, dy: 0.6)),
            with: .color(Color.white.opacity(0.65)),
            lineWidth: max(0.6, wellR * 0.014)
        )
    }
}

// MARK: - Custom Tactile Precision RPM Slider (Apple Control Center Style)

struct PrecisionRPMSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 100
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var hovering = false
    @ViewState private var dragging = false

    private var fraction: Double {
        let span = max(1, range.upperBound - range.lowerBound)
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    private var activeGradient: LinearGradient {
        let simulatedTemp = 48 + fraction * 42
        let pal = ThermalSpectrum.palette(for: simulatedTemp, scheme: scheme)
        return LinearGradient(
            colors: [InterfaceTint.accent(scheme), pal.primary, pal.secondary],
            startPoint: .leading, endPoint: .trailing
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let thumbSize: CGFloat = 20
            let travel = max(1, width - thumbSize)
            let thumbX = thumbSize / 2 + travel * fraction

            ZStack(alignment: .leading) {
                // Recessed Track
                Capsule()
                    .fill(scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07))
                    .frame(height: 8)
                    .overlay {
                        Capsule().strokeBorder(
                            contrast == .increased ? Color.primary.opacity(0.45) : Color.primary.opacity(0.06),
                            lineWidth: 0.6
                        )
                    }

                // Subtle 2k / 4k / 6k reference ticks
                ForEach([2000.0, 4000.0, 6000.0], id: \.self) { mark in
                    if range.contains(mark) {
                        let markFrac = (mark - range.lowerBound) / max(1, range.upperBound - range.lowerBound)
                        Rectangle()
                            .fill(Color.primary.opacity(scheme == .dark ? 0.22 : 0.16))
                            .frame(width: 1, height: 4)
                            .position(x: thumbSize / 2 + travel * markFrac, y: geometry.size.height / 2)
                    }
                }

                // Active RPM Thermal Fill
                Capsule()
                    .fill(activeGradient)
                    .frame(width: max(8, thumbX), height: 8)

                // Machined Pearl Thumb Knob
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.white, InterfaceTint.rgb(0xE8EEF5)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay {
                        Circle().strokeBorder(
                            contrast == .increased ? Color.primary.opacity(0.75) : Color.black.opacity(0.12),
                            lineWidth: 0.75
                        )
                    }
                    .shadow(color: Color.black.opacity(dragging ? 0.24 : 0.16), radius: dragging ? 6 : 4, y: 2)
                    .scaleEffect(dragging ? 1.12 : (hovering ? 1.06 : 1.0))
                    .animation(.spring(response: 0.22, dampingFraction: 0.75), value: dragging || hovering)
                    .position(x: thumbX, y: geometry.size.height / 2)
            }
            .contentShape(Rectangle())
            .onHover { isHovering in
                hovering = isHovering
                if isHovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        dragging = true
                        let norm = min(1, max(0, (event.location.x - thumbSize / 2) / travel))
                        let raw = range.lowerBound + norm * (range.upperBound - range.lowerBound)
                        let snapped = (raw / step).rounded() * step
                        value = min(range.upperBound, max(range.lowerBound, snapped))
                    }
                    .onEnded { _ in dragging = false }
            )
        }
        .frame(height: 24)
        .accessibilityElement()
        .accessibilityLabel(tr("手动定速转速", "Manual fan speed"))
        .accessibilityValue("\(Int(value.rounded())) RPM")
    }
}


// MARK: - Shared Curve Thumbnail & Telemetry Strip

struct CurveThumbnail: View {
    let steps: [StepPoint]
    let linear: Bool
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                guard let first = steps.first, let last = steps.last else { return }
                let width = proxy.size.width
                let height = proxy.size.height
                let minRPM = steps.map(\.rpm).min() ?? 0
                let maxRPM = steps.map(\.rpm).max() ?? 1
                func point(_ step: StepPoint) -> CGPoint {
                    CGPoint(x: 2 + (width - 4) * (step.temp - first.temp) / max(1, last.temp - first.temp),
                            y: height - 3 - (height - 6) * (step.rpm - minRPM) / max(1, maxRPM - minRPM))
                }
                var previous = point(first)
                path.move(to: previous)
                for step in steps.dropFirst() {
                    let next = point(step)
                    if !linear { path.addLine(to: CGPoint(x: next.x, y: previous.y)) }
                    path.addLine(to: next)
                    previous = next
                }
                if steps.count == 1 { path.addLine(to: CGPoint(x: width - 2, y: previous.y)) }
            }.stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
    }
}

struct ComplicationRing: View {
    let fraction: Double?
    let symbol: String
    let tint: Color
    var size: CGFloat = 30
    var stroke: CGFloat = 3.4
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let clamped = fraction.map { min(1, max(0, $0.isFinite ? $0 : 0)) }
        let visible = clamped.map { $0 > 0.005 ? max(0.04, $0) : 0 } ?? 0
        ZStack {
            Circle()
                .fill(tint.opacity(scheme == .dark ? 0.16 : 0.11))
                .frame(width: max(4, size - stroke * 2.1), height: max(4, size - stroke * 2.1))
            Circle()
                .stroke(
                    Color.primary.opacity(contrast == .increased ? 0.28 : (scheme == .dark ? 0.12 : 0.085)),
                    lineWidth: stroke
                )
            if visible > 0 {
                Circle()
                    .trim(from: 0, to: visible)
                    .stroke(tint, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.35), value: visible)
            }
            Image(systemName: symbol)
                .font(.system(size: size * 0.37, weight: .semibold))
                .foregroundStyle(fraction == nil ? InterfaceTint.mutedLabel(scheme) : tint)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct DiskDirectionBadge: View {
    let letter: String
    let tint: Color
    var active: Bool = true
    var size: CGFloat = 13
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let idleColor = InterfaceTint.mutedLabel(scheme).opacity(contrast == .increased ? 0.85 : 0.62)
        Text(letter)
            .font(.system(size: size * 0.65, weight: .bold, design: .rounded))
            .foregroundStyle(active ? tint : idleColor)
            .frame(width: size, height: size)
            .background(
                active
                    ? tint.opacity(scheme == .dark ? 0.22 : 0.14)
                    : Color.primary.opacity(scheme == .dark ? 0.08 : 0.055),
                in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

struct MetricsCards: View {
    @ObservedObject var sampler: SystemMetricsSampler
    var status: StatusSnapshot?
    var compact = false
    var short = false
    var modules = MonitorModule.allCases
    @ObservedObject private var locale = AppLocale.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private struct Reading {
        let value: String
        let detail: String
        let progress: Double?
        let valueSymbol: String?
        let detailSymbol: String?
        var tooltip: String? = nil
    }

    var body: some View {
        let _ = locale.resolved
        let supported = modules.filter {
            sampler.modules.contains($0) && ($0 != .power || status?.powerSystemW != nil || status?.powerChipW != nil)
        }
        if !supported.isEmpty {
            let maxColumnsPerRow = short ? 3 : 4
            Group {
                if supported.count <= maxColumnsPerRow {
                    metricRow(supported)
                } else {
                    let split = (supported.count + 1) / 2
                    let firstRow = Array(supported.prefix(split))
                    let secondRow = Array(supported.dropFirst(split))
                    VStack(spacing: 0) {
                        metricRow(firstRow)
                        Rectangle()
                            .fill(.primary.opacity(contrast == .increased ? 0.37 : 0.08))
                            .frame(height: 0.75)
                            .padding(.horizontal, 12)
                            .accessibilityHidden(true)
                        metricRow(secondRow)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .modifier(PanelSurface(padding: 0, radius: compact ? 14 : 18))
        }
    }

    private func metricRow(_ rowModules: [MonitorModule]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(rowModules) { module in
                if module != rowModules.first {
                    Rectangle().fill(.primary.opacity(contrast == .increased ? 0.37 : 0.08))
                        .frame(width: 0.75).padding(.vertical, 12).accessibilityHidden(true)
                }
                let values = readings(module)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Text(module.title)
                            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let progress = values.progress {
                            TelemetryRing(
                                fraction: progress,
                                color: ringColor(for: module),
                                stroke: 2.5
                            )
                            .frame(width: 18, height: 18)
                        } else {
                            Image(systemName: module.symbol)
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(InterfaceTint.mutedLabel(scheme))
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(height: 18)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if let valueSymbol = values.valueSymbol {
                            if module == .disk {
                                DiskDirectionBadge(
                                    letter: valueSymbol,
                                    tint: InterfaceTint.accent(scheme),
                                    size: compact ? 15 : 16
                                )
                            } else {
                                Image(systemName: valueSymbol)
                                    .font(.system(size: compact ? 13 : 14, weight: .semibold))
                                    .foregroundStyle(InterfaceTint.accent(scheme))
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(values.value)
                            .font(.system(size: compact ? 19 : 21, weight: .bold, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.71)
                    }
                    HStack(spacing: 4) {
                        if let detailSymbol = values.detailSymbol {
                            if module == .disk {
                                DiskDirectionBadge(
                                    letter: detailSymbol,
                                    tint: InterfaceTint.alternate(scheme),
                                    size: 12
                                )
                            } else {
                                Image(systemName: detailSymbol)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(InterfaceTint.alternate(scheme))
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(values.detail)
                            .font(.system(size: 11)).foregroundStyle(InterfaceTint.mutedLabel(scheme))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.76)
                    }
                }
                .padding(.horizontal, compact ? 10 : 14).padding(.vertical, compact || short ? 9 : 12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .accessibilityElement(children: .combine)
                .help(values.tooltip ?? "")
            }
        }
    }

    private func ringColor(for module: MonitorModule) -> Color {
        switch module {
        case .cpu: return InterfaceTint.mint(scheme)
        case .gpu: return InterfaceTint.alternate(scheme)
        default: return InterfaceTint.accent(scheme)
        }
    }

    private func readings(_ module: MonitorModule) -> Reading {
        let metrics = sampler.metrics
        switch module {
        case .cpu:
            let peak = status?.cpuReadings?.map(\.value).max() ?? status?.tempCPU
            return Reading(
                value: metrics.cpu.map { String(format: "%.0f%%", $0 * 100) } ?? "—",
                detail: tr("核心峰值 \(temperatureText(peak))", "Peak \(temperatureText(peak))"),
                progress: metrics.cpu,
                valueSymbol: nil,
                detailSymbol: nil
            )
        case .gpu:
            let peak = status?.gpuReadings?.map(\.value).max() ?? status?.tempGPU
            return Reading(
                value: metrics.gpu.map { String(format: "%.0f%%", $0 * 100) } ?? "—",
                detail: tr("核心峰值 \(temperatureText(peak))", "Peak \(temperatureText(peak))"),
                progress: metrics.gpu,
                valueSymbol: nil,
                detailSymbol: nil
            )
        case .memory:
            guard let used = metrics.usedMemory, let total = metrics.totalMemory, total > 0 else {
                return Reading(value: "—", detail: tr("已用 / 总量", "Used / Total"), progress: nil,
                               valueSymbol: nil, detailSymbol: nil)
            }
            let fraction = Double(used) / Double(total)
            let unit = 1_073_741_824.0
            let tooltip: String? = metrics.memoryBreakdown.map { b in
                String(format: tr("App %.1f GB · 联动 %.1f GB · 压缩 %.1f GB · 缓存 %.1f GB",
                                  "App %.1f GB · Wired %.1f GB · Compressed %.1f GB · Cached %.1f GB"),
                       Double(b.app) / unit, Double(b.wired) / unit,
                       Double(b.compressed) / unit, Double(b.cached) / unit)
            }
            return Reading(
                value: String(format: "%.1f GB", Double(used) / unit),
                detail: String(format: "%.0f GB · %.0f%%", Double(total) / unit, fraction * 100),
                progress: fraction,
                valueSymbol: nil,
                detailSymbol: nil,
                tooltip: tooltip
            )
        case .power:
            let chip = status?.powerChipW
            let system = status?.powerSystemW
            let watts = (system ?? chip).map { String(format: "%.1f W", $0) } ?? "—"
            let detail = system == nil
                ? tr("芯片封装", "Package")
                : (chip.map { String(format: tr("芯片 %.1f W", "Chip %.1f W"), $0) } ?? tr("整机", "System"))
            return Reading(value: watts, detail: detail, progress: nil, valueSymbol: nil, detailSymbol: nil)
        case .disk, .network:
            let isDisk = module == .disk
            let traffic = isDisk ? metrics.disk : metrics.network
            func rate(_ value: Double?) -> String {
                guard let value else { return "—" }
                if value >= 1_000_000 { return String(format: "%.1f MB/s", value / 1_000_000) }
                return String(format: "%.0f KB/s", value / 1000)
            }
            return Reading(
                value: rate(traffic?.read),
                detail: rate(traffic?.write),
                progress: nil,
                valueSymbol: isDisk ? "R" : "arrow.down",
                detailSymbol: isDisk ? "W" : "arrow.up"
            )
        }
    }
}
