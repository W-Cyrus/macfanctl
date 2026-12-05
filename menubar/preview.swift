import AppKit

@main
struct StatusPreview {
    static func main() throws {
        let width = 840
        let rowsPerPanel = MenuBarDisplay.allCases.count * MenuBarGlyph.allCases.count
        let panelHeight = rowsPerPanel * 29 + 40
        let height = 34 + panelHeight * 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * 2, pixelsHigh: height * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = CGSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        defer { NSGraphicsContext.restoreGraphicsState() }

        var status = StatusSnapshot.stopped()
        status.running = true
        status.tempOverall = 68
        status.powerSystemW = 18
        status.fans = [FanSnapshot(index: 0, actual: 3200, target: 3500, minRPM: 2300, maxRPM: 6500, mode: 1)]
        var manual = status
        manual.overrideKind = "fixed"
        var emergency = status
        emergency.mode = "emergency"
        emergency.tempOverall = 96
        var missingPower = status
        missingPower.powerSystemW = nil

        let cases: [(String, MenuBarTextSource, StatusSnapshot?)] = [
            ("温度", .temperature, status), ("转速", .rpm, status), ("功耗", .power, status),
            ("无功耗键", .power, missingPower), ("手动接管", .temperature, manual),
            ("紧急满转", .temperature, emergency), ("离线", .temperature, nil)
        ]
        for (panel, dark) in [false, true].enumerated() {
            let top = CGFloat(height - panel * panelHeight)
            let ink = dark ? NSColor.white : .black
            (dark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.94, alpha: 1)).setFill()
            NSBezierPath(rect: CGRect(x: 0, y: panel == 0 ? top - CGFloat(panelHeight) : 0,
                                      width: CGFloat(width), height: CGFloat(panelHeight))).fill()
            func label(_ value: String, x: CGFloat, y: CGFloat, font: NSFont = .systemFont(ofSize: 12)) {
                (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: ink])
            }
            label(dark ? "深色菜单栏" : "浅色菜单栏", x: 18, y: top - 24, font: .boldSystemFont(ofSize: 14))
            for (column, item) in cases.enumerated() {
                label(item.0, x: 166 + CGFloat(column) * 94, y: top - 26)
            }
            var row = 0
            for display in MenuBarDisplay.allCases {
                for glyph in MenuBarGlyph.allCases {
                    let y = top - 43 - CGFloat(row) * 29
                    NSColor(white: dark ? 1 : 0, alpha: row.isMultiple(of: 2) ? 0.055 : 0.02).setFill()
                    NSBezierPath(rect: CGRect(x: 12, y: y - 17, width: 816, height: 26)).fill()
                    label("\(display.rawValue) · \(glyph.rawValue)", x: 20, y: y - 10)
                    for (column, item) in cases.enumerated() {
                        let spec = MenuBarStatusSpec(display: display.rawValue, glyph: glyph.rawValue,
                                                     source: item.1.rawValue, status: item.2)
                        makeStatusImage(spec, lightInk: dark).draw(at: CGPoint(x: 169 + CGFloat(column) * 94, y: y - 13),
                                                                  from: .zero, operation: .sourceOver, fraction: 1)
                    }
                    row += 1
                }
            }
        }
        let output = CommandLine.arguments.dropFirst().first ?? "build/status-preview.png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
    }
}
