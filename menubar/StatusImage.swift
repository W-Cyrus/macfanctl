import AppKit

enum MenuBarDisplay: String, CaseIterable {
    case icon, both, stack, text

    static func normalize(_ raw: String?) -> Self { Self(rawValue: raw ?? "") ?? .icon }
}

enum MenuBarGlyph: String, CaseIterable {
    case fan = "fan"
    case fanClassic = "fan-classic"
    case fanRinged = "fan-ringed"
    case fanTri = "fan-tri"
    case ring = "ring"
    case temperature = "temperature"

    var isAnimatedFan: Bool {
        switch self {
        case .fan, .fanClassic, .fanRinged, .fanTri: return true
        case .ring, .temperature: return false
        }
    }

    static func normalize(_ raw: String?) -> Self {
        if raw == "gauge" { return .ring }
        return Self(rawValue: raw ?? "") ?? .fan
    }
}

enum MenuBarTextSource: String, CaseIterable {
    case temperature, rpm, power

    static func normalize(_ raw: String?) -> Self { Self(rawValue: raw ?? "") ?? .temperature }
}

struct MenuBarStatusSpec: Hashable {
    var display: MenuBarDisplay
    let glyph: MenuBarGlyph
    let primary: String
    let secondary: String?
    let marked: Bool
    let level: Int
    var phase: Int

    init(display: String?, glyph: String?, source: String?, status: StatusSnapshot?, phase: Int = 0) {
        let live = status?.running == true ? status : nil
        let emergency = live?.mode == "emergency"
        let temperature = live?.tempOverall
        let tempText = temperature.map { String(format: "%.0f°", $0) } ?? "—"
        let rpmText = compactRPM(live?.fans.first?.actual)
        let powerText = live?.powerSystemW.map { String(format: "%.0fW", $0) }
        var textSource = MenuBarTextSource.normalize(source)
        if textSource == .power, powerText == nil { textSource = .temperature }
        let text: String
        switch textSource {
        case .temperature: text = tempText
        case .rpm: text = rpmText
        case .power: text = powerText ?? tempText
        }

        self.display = glyph == "text" && display == nil ? .text : .normalize(display)
        if self.display == .icon, emergency || live == nil { self.display = .both }
        self.glyph = .normalize(glyph)
        primary = (live == nil ? "—" : text) + (emergency ? "!" : "")
        secondary = self.display == .stack && live != nil ? (textSource == .temperature ? rpmText : tempText) : nil
        marked = self.display != .text &&
            (live?.autoOverride == true || live?.profileOverride == true || live?.overrideKind != nil)
        let ratio = min(1, max(0, ((temperature ?? 40) - 40) / 55))
        level = Int((ratio * (self.glyph == .ring ? 20 : 4)).rounded())
        self.phase = self.glyph.isAnimatedFan && self.display != .text ? phase % 6 : 0
    }

    static func frameInterval(status: StatusSnapshot?, glyph: MenuBarGlyph, display: MenuBarDisplay,
                              animate: Bool, reduceMotion: Bool) -> TimeInterval? {
        guard animate, !reduceMotion, glyph.isAnimatedFan, display != .text, status?.running == true,
              let rpm = status?.fans.map(\.actual).max(), rpm > 0 else { return nil }
        return rpm > 3500 ? 0.09 : 0.15
    }
}

func compactRPM(_ rpm: Double?) -> String {
    guard let rpm, rpm > 0 else { return "—" }
    return rpm >= 1000 ? String(format: "%.1fk", rpm / 1000) : String(format: "%.0f", rpm)
}

func menuBarContextSummary(
    status: StatusSnapshot?,
    connection: String,
    overrideRemaining: Double?,
    language: ResolvedLanguage = AppLocale.shared.resolved
) -> String {
    guard let status, status.running else { return connection }
    let prefix: String
    if status.mode == "emergency" {
        prefix = tr("紧急满转", "Emergency", language: language)
    } else if status.overrideKind != nil {
        let base = L.overrideLabel(status.overrideLabel, language: language)
        if let rem = overrideRemaining, rem > 0 {
            let sec = Int(rem.rounded(.down))
            let timeText = sec >= 3600
                ? String(format: "%dh%02dm", sec / 3600, (sec % 3600) / 60)
                : String(format: "%d:%02d", sec / 60, sec % 60)
            prefix = "\(base) \(timeText)"
        } else {
            prefix = base
        }
    } else if status.autoOverride {
        prefix = tr("系统自动", "System Auto", language: language)
    } else {
        prefix = L.profileName(id: status.profile, label: status.profileLabel, language: language)
    }

    let tempText = status.tempOverall.map { String(format: "%.1f°C", $0) } ?? "—"
    let fanText: String?
    if status.fans.isEmpty {
        fanText = nil
    } else if status.fans.allSatisfy({ $0.actual < 1 }) {
        fanText = tr("风扇停转", "Fans Off", language: language)
    } else if status.fans.count == 1 {
        fanText = "\(Int(status.fans[0].actual.rounded())) RPM"
    } else {
        fanText = status.fans.map { "\(Int($0.actual.rounded()))" }.joined(separator: " / ") + " RPM"
    }
    return [prefix, tempText, fanText].compactMap { $0 }.joined(separator: " · ")
}

func popoverNeedsReanchor(
    popoverFrame: CGRect,
    buttonScreenFrame: CGRect,
    visibleFrame: CGRect,
    sameScreen: Bool
) -> Bool {
    guard sameScreen else { return true }
    let inset: CGFloat = 8
    let minX = visibleFrame.minX + inset
    let maxX = max(minX, visibleFrame.maxX - popoverFrame.width - inset)
    let centeredX = buttonScreenFrame.midX - popoverFrame.width / 2
    let expectedMinX = min(maxX, max(minX, centeredX))
    if abs(popoverFrame.minX - expectedMinX) > 36 {
        return true
    }
    if popoverFrame.maxY < buttonScreenFrame.minY - 60 || popoverFrame.minY > buttonScreenFrame.minY {
        return true
    }
    return false
}

func turbineBlades(center: CGPoint, radius: CGFloat, angle: CGFloat = 0) -> CGPath {
    // Crisp 6-blade swept precision turbine + solid center hub, proportioned
    // with broader curved paddles so it reads unmistakably as a fan at 14x16pt.
    let blade = CGMutablePath()
    blade.move(to: CGPoint(x: 0.18, y: -0.05))
    blade.addCurve(to: CGPoint(x: 0.94, y: -0.22),
                   control1: CGPoint(x: 0.40, y: -0.34), control2: CGPoint(x: 0.78, y: -0.44))
    blade.addCurve(to: CGPoint(x: 0.74, y: 0.14),
                   control1: CGPoint(x: 0.98, y: -0.06), control2: CGPoint(x: 0.89, y: 0.10))
    blade.addCurve(to: CGPoint(x: 0.22, y: 0.11),
                   control1: CGPoint(x: 0.56, y: 0.18), control2: CGPoint(x: 0.36, y: 0.14))
    blade.closeSubpath()

    let result = CGMutablePath()
    let hubRadius = radius * 0.21
    result.addEllipse(in: CGRect(x: center.x - hubRadius, y: center.y - hubRadius,
                                 width: hubRadius * 2, height: hubRadius * 2))
    for index in 0..<6 {
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle + CGFloat(index) * .pi / 3)
            .scaledBy(x: radius, y: radius)
        result.addPath(blade, transform: transform)
    }
    return result
}

private func classicFourBlades(center: CGPoint, radius: CGFloat, angle: CGFloat = 0) -> CGPath {
    // Soft broad 4-leaf rounded fan blades for clean legibility at 14x16pt.
    let blade = CGMutablePath()
    blade.move(to: CGPoint(x: 0.22, y: -0.09))
    blade.addCurve(to: CGPoint(x: 0.96, y: -0.26),
                   control1: CGPoint(x: 0.44, y: -0.44), control2: CGPoint(x: 0.80, y: -0.52))
    blade.addCurve(to: CGPoint(x: 0.72, y: 0.34),
                   control1: CGPoint(x: 1.02, y: -0.02), control2: CGPoint(x: 0.94, y: 0.26))
    blade.addCurve(to: CGPoint(x: 0.20, y: 0.16),
                   control1: CGPoint(x: 0.52, y: 0.36), control2: CGPoint(x: 0.34, y: 0.24))
    blade.closeSubpath()

    let result = CGMutablePath()
    let hubRadius = radius * 0.22
    result.addEllipse(in: CGRect(x: center.x - hubRadius, y: center.y - hubRadius,
                                 width: hubRadius * 2, height: hubRadius * 2))
    for index in 0..<4 {
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle + CGFloat(index) * .pi / 2)
            .scaledBy(x: radius, y: radius)
        result.addPath(blade, transform: transform)
    }
    return result
}

private func ringedFiveBlades(center: CGPoint, radius: CGFloat, angle: CGFloat = 0) -> CGPath {
    // 5 crisp inner turbine blades designed to sit inside a precision shroud ring.
    let blade = CGMutablePath()
    blade.move(to: CGPoint(x: 0.22, y: -0.05))
    blade.addCurve(to: CGPoint(x: 0.96, y: -0.18),
                   control1: CGPoint(x: 0.44, y: -0.34), control2: CGPoint(x: 0.78, y: -0.40))
    blade.addCurve(to: CGPoint(x: 0.76, y: 0.18),
                   control1: CGPoint(x: 1.00, y: -0.02), control2: CGPoint(x: 0.90, y: 0.14))
    blade.addCurve(to: CGPoint(x: 0.24, y: 0.12),
                   control1: CGPoint(x: 0.56, y: 0.22), control2: CGPoint(x: 0.38, y: 0.16))
    blade.closeSubpath()

    let result = CGMutablePath()
    let hubRadius = radius * 0.24
    result.addEllipse(in: CGRect(x: center.x - hubRadius, y: center.y - hubRadius,
                                 width: hubRadius * 2, height: hubRadius * 2))
    for index in 0..<5 {
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle + CGFloat(index) * (2 * .pi / 5))
            .scaledBy(x: radius, y: radius)
        result.addPath(blade, transform: transform)
    }
    return result
}

private func triRotorBlades(center: CGPoint, radius: CGFloat, angle: CGFloat = 0) -> CGPath {
    // Minimalist high-contrast 3-blade rotor silhouette.
    let blade = CGMutablePath()
    blade.move(to: CGPoint(x: 0.20, y: -0.08))
    blade.addCurve(to: CGPoint(x: 0.97, y: -0.22),
                   control1: CGPoint(x: 0.46, y: -0.42), control2: CGPoint(x: 0.84, y: -0.46))
    blade.addCurve(to: CGPoint(x: 0.70, y: 0.24),
                   control1: CGPoint(x: 1.02, y: 0.00), control2: CGPoint(x: 0.92, y: 0.20))
    blade.addCurve(to: CGPoint(x: 0.22, y: 0.13),
                   control1: CGPoint(x: 0.50, y: 0.26), control2: CGPoint(x: 0.34, y: 0.18))
    blade.closeSubpath()

    let result = CGMutablePath()
    let hubRadius = radius * 0.21
    result.addEllipse(in: CGRect(x: center.x - hubRadius, y: center.y - hubRadius,
                                 width: hubRadius * 2, height: hubRadius * 2))
    for index in 0..<3 {
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle + CGFloat(index) * (2 * .pi / 3))
            .scaledBy(x: radius, y: radius)
        result.addPath(blade, transform: transform)
    }
    return result
}

private struct GlyphTile {
    let image: NSImage
    let ink: CGRect
}

private struct GlyphKey: Hashable {
    let glyph: MenuBarGlyph
    let level: Int
    let phase: Int
    let marked: Bool
    let lightInk: Bool
}

private struct ImageKey: Hashable {
    let spec: MenuBarStatusSpec
    let lightInk: Bool
}

private var glyphTiles: [GlyphKey: GlyphTile] = [:]
private var statusImages: [ImageKey: NSImage] = [:]

private func bitmap(width: CGFloat, height: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: Int(height * 2),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = CGSize(width: width, height: height)
    return rep
}

private func withBitmap(_ rep: NSBitmapImageRep, draw: (CGContext) -> Void) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let graphics = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = graphics
    draw(graphics.cgContext)
}

private func template(_ rep: NSBitmapImageRep) -> NSImage {
    let image = NSImage(size: rep.size)
    image.addRepresentation(rep)
    image.isTemplate = true
    return image
}

private func glyphTile(_ key: GlyphKey) -> GlyphTile {
    if let cached = glyphTiles[key] { return cached }
    let rep = bitmap(width: 14, height: 16)
    let color = key.lightInk ? NSColor.white : .black
    withBitmap(rep) { context in
        let center = CGPoint(x: 7, y: 8)
        context.setFillColor(color.cgColor)
        context.setStrokeColor(color.cgColor)
        context.setLineCap(.round)
        let rim = CGRect(x: 5.55, y: 6.55, width: 2.9, height: 2.9)
        switch key.glyph {
        case .fan:
            context.addPath(turbineBlades(center: center, radius: 6.7, angle: CGFloat(key.phase) * .pi / 18))
            context.fillPath()
        case .fanClassic:
            context.addPath(classicFourBlades(center: center, radius: 6.6, angle: CGFloat(key.phase) * .pi / 12))
            context.fillPath()
        case .fanRinged:
            context.setLineWidth(1.1)
            context.addEllipse(in: CGRect(x: center.x - 6.1, y: center.y - 6.1, width: 12.2, height: 12.2))
            context.strokePath()
            context.addPath(ringedFiveBlades(center: center, radius: 4.85, angle: CGFloat(key.phase) * .pi / 15))
            context.fillPath()
        case .fanTri:
            context.addPath(triRotorBlades(center: center, radius: 6.7, angle: CGFloat(key.phase) * .pi / 9))
            context.fillPath()
        case .ring:
            let start = CGFloat(220) * .pi / 180
            let sweep = CGFloat(260) * .pi / 180
            context.setAlpha(0.37)
            context.setLineWidth(1.1)
            context.addArc(center: center, radius: 5.7, startAngle: start, endAngle: start - sweep, clockwise: true)
            context.strokePath()
            context.setAlpha(1)
            if key.level > 0 {
                context.setLineWidth(1.55)
                context.addArc(center: center, radius: 5.7, startAngle: start,
                               endAngle: start - sweep * CGFloat(key.level) / 20, clockwise: true)
                context.strokePath()
            }
            context.fillEllipse(in: rim.insetBy(dx: 0.35, dy: 0.35))
        case .temperature:
            let tube = CGRect(x: 5.38, y: 4.7, width: 3.24, height: 9.3)
            context.setLineWidth(0.95)
            context.addPath(CGPath(roundedRect: tube, cornerWidth: 1.62, cornerHeight: 1.62, transform: nil))
            context.strokePath()
            context.fillEllipse(in: CGRect(x: 4.35, y: 2, width: 5.3, height: 5.3))
            context.setLineWidth(1.13)
            context.move(to: CGPoint(x: 7, y: 5))
            context.addLine(to: CGPoint(x: 7, y: 7.6 + 1.17 * CGFloat(key.level)))
            context.strokePath()
        }
        if key.marked {
            let dot = CGRect(x: key.glyph == .temperature ? 8.7 : 10.4, y: 1, width: 3, height: 3)
            context.setBlendMode(.clear)
            context.fillEllipse(in: dot.insetBy(dx: -0.8, dy: -0.8))
            context.setBlendMode(.normal)
            context.fillEllipse(in: dot)
        }
    }
    var minX = rep.pixelsWide, minY = rep.pixelsHigh, maxX = -1, maxY = -1
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 {
            minX = min(minX, x)
            minY = min(minY, y)
            maxX = max(maxX, x)
            maxY = max(maxY, y)
        }
    }
    let ink = CGRect(x: CGFloat(minX) / 2, y: CGFloat(rep.pixelsHigh - maxY - 1) / 2,
                      width: CGFloat(maxX - minX + 1) / 2, height: CGFloat(maxY - minY + 1) / 2)
    let tile = GlyphTile(image: template(rep), ink: ink)
    glyphTiles[key] = tile
    return tile
}

func makeStatusImage(_ spec: MenuBarStatusSpec, lightInk: Bool = false) -> NSImage {
    let key = ImageKey(spec: spec, lightInk: lightInk)
    if let cached = statusImages[key] { return cached }
    let tile = spec.display == .text ? nil : glyphTile(GlyphKey(
        glyph: spec.glyph, level: spec.glyph.isAnimatedFan ? 0 : spec.level, phase: spec.phase,
        marked: spec.marked, lightInk: lightInk))
    let stacked = spec.secondary != nil
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: stacked ? 8.5 : 12, weight: .semibold),
        .foregroundColor: lightInk ? NSColor.white : .black
    ]
    let lines = (spec.display == .icon ? [] : [spec.primary] + (spec.secondary.map { [$0] } ?? []))
        .map { NSAttributedString(string: $0, attributes: attributes) }
    // Keep the fan's slot constant across animation frames, while using the
    // measured ink for alignment and for the other two glyphs.
    let glyphWidth = tile.map { spec.glyph.isAnimatedFan ? 14 : $0.ink.width } ?? 0
    let gap: CGFloat = tile != nil && !lines.isEmpty ? 2.5 : 0
    let textWidth = lines.map { $0.size().width }.max() ?? 0
    let innerWidth = glyphWidth + gap + textWidth
    let rep = bitmap(width: max(15, ceil(innerWidth + 1)), height: 18)
    withBitmap(rep) { _ in
        let x = (rep.size.width - innerWidth) / 2
        if let tile {
            tile.image.draw(at: CGPoint(x: x + (glyphWidth - tile.ink.width) / 2 - tile.ink.minX,
                                        y: 9 - tile.ink.midY),
                            from: .zero, operation: .sourceOver, fraction: 1)
        }
        for (index, line) in lines.enumerated() {
            let y = stacked ? (index == 0 ? 13.2 : 4.6) : 9
            line.draw(at: CGPoint(x: x + glyphWidth + gap, y: y - line.size().height / 2))
        }
    }
    let image = template(rep)
    if statusImages.count >= 384 { statusImages.removeAll(keepingCapacity: true) }
    statusImages[key] = image
    return image
}
