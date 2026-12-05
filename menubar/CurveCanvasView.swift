import AppKit
import SwiftUI

enum CurveDraft {
    static let minimumGap = 0.5

    static func move(_ index: Int, in steps: inout [StepPoint], temperature: Double, rpm: Double) {
        guard steps.indices.contains(index), temperature.isFinite, rpm.isFinite else { return }
        let lower = index > 0 ? steps[index - 1].temp + minimumGap : -20
        let upper = index + 1 < steps.count ? steps[index + 1].temp - minimumGap : 120
        let temperature = lower <= upper ? min(upper, max(lower, temperature)) : steps[index].temp
        steps[index] = StepPoint(temp: temperature, rpm: min(20000, max(0, rpm)))
    }

    static func newPoint(in steps: [StepPoint]) -> (index: Int, point: StepPoint)? {
        guard steps.count < 12, let last = steps.last else { return nil }
        if last.temp <= 119.5 {
            return (steps.count, StepPoint(temp: min(120, last.temp + 5), rpm: last.rpm))
        }
        for index in steps.indices.dropFirst() where steps[index].temp - steps[index - 1].temp >= 1 {
            let previous = steps[index - 1]
            let next = steps[index]
            return (index, StepPoint(temp: (previous.temp + next.temp) / 2,
                                     rpm: ((previous.rpm + next.rpm) / 2).rounded()))
        }
        guard let first = steps.first, first.temp >= -19.5 else { return nil }
        return (0, StepPoint(temp: max(-20, first.temp - 5), rpm: first.rpm))
    }
}

struct CurveCanvasView: View {
    @Binding var steps: [StepPoint]
    let strategy: String
    let autoBelow: Double
    let autoHysteresis: Double
    let emergency: Double
    let stepHysteresis: Double
    let holdDuration: Double
    let hardwareMax: Double
    let live: StatusSnapshot?
    var compact = false
    @ObservedObject private var locale = AppLocale.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid

    // Keep dragging strictly in local ViewState so every pointer pixel does NOT
    // re-diff DashboardModel's policy document until .onEnded.
    @ViewState private var dragSteps: [StepPoint]?
    @ViewState private var draggedIndex: Int?
    @ViewState private var hoveredIndex: Int?
    @ViewState private var hover: CGPoint?
    @ViewState private var activeCursor: NSCursor?

    private var displayedSteps: [StepPoint] { dragSteps ?? steps }
    private var linear: Bool { strategy == "linear" }
    private var lowerTemp: Double { min(35, displayedSteps.first?.temp ?? 35) }
    private var upperTemp: Double {
        max(100, displayedSteps.last?.temp ?? 100, emergency, autoBelow + autoHysteresis)
    }
    private var lowerRPM: Double { min(1500, displayedSteps.map(\.rpm).min() ?? 1500) }
    private var upperRPM: Double { max(lowerRPM + 1, hardwareMax, displayedSteps.map(\.rpm).max() ?? 0) }

    var body: some View {
        let _ = locale.resolved
        VStack(alignment: .leading, spacing: 9) {
            GeometryReader { proxy in
                let plot = CGRect(x: 46, y: 26, width: max(1, proxy.size.width - 64),
                                  height: max(1, proxy.size.height - 52))
                ZStack(alignment: .topLeading) {
                    Canvas { graphics, _ in draw(graphics, plot: plot) }

                    // Clean margin-docked threshold captions clear of curves
                    if autoBelow > 0 {
                        let autoX = point(autoBelow, lowerRPM, plot).x
                        let clampedX = min(plot.maxX - 38, max(plot.minX + 30, autoX))
                        Text(tr("自动 <\(Int(autoBelow))°", "Auto <\(Int(autoBelow))°"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(ThermalBand.cool.color(scheme))
                            .position(x: clampedX, y: 12)
                            .allowsHitTesting(false)
                    }

                    if (lowerTemp...upperTemp).contains(emergency) {
                        let ex = point(emergency, lowerRPM, plot).x
                        Text(tr("满转 \(Int(emergency))°", "Max \(Int(emergency))°"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(ThermalBand.hot.color(scheme))
                            .position(x: min(plot.maxX - 28, max(plot.minX + 74, ex)), y: 12)
                            .allowsHitTesting(false)
                    }

                    if let live, let temp = live.tempOverall, let rpm = live.targetRPM {
                        livePoint(live).position(point(temp, rpm, plot))
                    }

                    if let hover, draggedIndex == nil, hoveredIndex == nil, plot.contains(hover) {
                        let temp = reportedTemp(at: hover.x, plot: plot)
                        let target = predictedRPM(temp)
                        Path { path in
                            path.move(to: CGPoint(x: hover.x, y: plot.minY))
                            path.addLine(to: CGPoint(x: hover.x, y: plot.maxY))
                        }
                        .stroke(Color.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .allowsHitTesting(false)
                        if let target {
                            Circle()
                                .fill(ThermalSpectrum.palette(for: temp, scheme: scheme).primary)
                                .frame(width: 7, height: 7)
                                .position(point(temp, target, plot))
                                .allowsHitTesting(false)
                        }
                        callout(temperature: temp, rpm: target, at: hover, plot: plot)
                    }

                    if let index = draggedIndex ?? hoveredIndex, displayedSteps.indices.contains(index) {
                        let step = displayedSteps[index]
                        callout(temperature: step.temp, rpm: step.rpm, at: point(step.temp, step.rpm, plot), plot: plot)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        hover = location
                        let hit = nearestNode(to: location, plot: plot, threshold: 26)
                        hoveredIndex = hit
                        if draggedIndex == nil {
                            updateCursor(hit != nil ? .openHand : (plot.contains(location) ? .crosshair : nil))
                        }
                    case .ended:
                        hover = nil
                        hoveredIndex = nil
                        if draggedIndex == nil { updateCursor(nil) }
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { event in
                            if draggedIndex == nil {
                                guard let index = nearestNode(to: event.startLocation, plot: plot, threshold: 26) else {
                                    return
                                }
                                draggedIndex = index
                                dragSteps = steps
                                updateCursor(.closedHand)
                            }
                            guard let index = draggedIndex, var draft = dragSteps else { return }
                            let temp = (reportedTemp(at: event.location.x, plot: plot) * 2).rounded() / 2
                            let rpm = (reportedRPM(at: event.location.y, plot: plot) / 50).rounded() * 50
                            CurveDraft.move(index, in: &draft, temperature: temp, rpm: rpm)
                            dragSteps = draft
                        }
                        .onEnded { _ in
                            if let committed = dragSteps {
                                steps = committed
                            }
                            dragSteps = nil
                            draggedIndex = nil
                            updateCursor(hoveredIndex != nil ? .openHand : nil)
                        }
                )
            }
            .frame(height: compact ? 190 : 234)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(InterfaceTint.cardSubtle(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.45 : 0.06), lineWidth: 0.75)
            }
            .accessibilityHidden(true)

            HStack(spacing: 12) {
                if autoBelow > 0 {
                    legend(tr("系统自动区", "Auto Zone"), symbol: "square.fill", color: .cool)
                }
                if !linear && stepHysteresis > 0 {
                    legend(tr("降档回差 \(Int(stepHysteresis))°", "Hysteresis \(Int(stepHysteresis))°"),
                           symbol: "arrow.left.and.right", color: .normal)
                }
                legend(tr("紧急满转", "Emergency"), symbol: "line.diagonal", color: .hot)
                Spacer()
                Text(tr("拖拽圆点调校 · 步进 0.5°C / 50 RPM", "Drag nodes · 0.5°C / 50 RPM steps"))
                    .foregroundStyle(InterfaceTint.mutedLabel(scheme))
            }
            .font(.system(size: 11))
        }
        .onDisappear { updateCursor(nil) }
    }

    private func updateCursor(_ next: NSCursor?) {
        guard activeCursor !== next else { return }
        if activeCursor != nil { NSCursor.pop() }
        activeCursor = next
        next?.push()
    }

    private func nearestNode(to location: CGPoint, plot: CGRect, threshold: CGFloat) -> Int? {
        displayedSteps.indices.min {
            distance(displayedSteps[$0], to: location, plot: plot) < distance(displayedSteps[$1], to: location, plot: plot)
        }.flatMap { distance(displayedSteps[$0], to: location, plot: plot) <= threshold ? $0 : nil }
    }

    private func legend(_ caption: String, symbol: String, color: ThermalBand) -> some View {
        Label(caption, systemImage: symbol).foregroundStyle(color.color(scheme))
    }

    private func point(_ temp: Double, _ rpm: Double, _ plot: CGRect) -> CGPoint {
        let x = min(1, max(0, (temp - lowerTemp) / (upperTemp - lowerTemp)))
        let y = min(1, max(0, (rpm - lowerRPM) / (upperRPM - lowerRPM)))
        return CGPoint(x: plot.minX + plot.width * x, y: plot.maxY - plot.height * y)
    }

    private func reportedTemp(at x: CGFloat, plot: CGRect) -> Double {
        lowerTemp + (upperTemp - lowerTemp) * min(1, max(0, (x - plot.minX) / plot.width))
    }

    private func reportedRPM(at y: CGFloat, plot: CGRect) -> Double {
        lowerRPM + (upperRPM - lowerRPM) * min(1, max(0, (plot.maxY - y) / plot.height))
    }

    private func distance(_ step: StepPoint, to location: CGPoint, plot: CGRect) -> Double {
        let node = point(step.temp, step.rpm, plot)
        return hypot(node.x - location.x, node.y - location.y)
    }

    private func predictedRPM(_ temperature: Double) -> Double? {
        if temperature >= emergency { return hardwareMax }
        if autoBelow > 0 && temperature < autoBelow { return nil }
        if live?.autoLatched == true && temperature < autoBelow + autoHysteresis { return nil }
        guard !displayedSteps.isEmpty else { return nil }
        if linear { return ControlMath.linearTarget(steps: displayedSteps, temp: temperature) }
        return displayedSteps.last(where: { $0.temp <= temperature })?.rpm ?? displayedSteps.first?.rpm
    }

    private func draw(_ graphics: GraphicsContext, plot: CGRect) {
        let grid = Color.primary.opacity(contrast == .increased ? 0.32 : 0.08)
        let blue = ThermalBand.cool.color(scheme)
        let teal = InterfaceTint.mint(scheme)
        let red = ThermalBand.hot.color(scheme)

        // Subtle automatic zone tint
        let autoWidth = point(autoBelow, lowerRPM, plot).x - plot.minX
        if autoBelow > 0, autoWidth > 0 {
            graphics.fill(
                Path(roundedRect: CGRect(x: plot.minX, y: plot.minY, width: autoWidth, height: plot.height),
                     cornerRadius: 6),
                with: .color(blue.opacity(solid ? 0.05 : 0.07))
            )
            line(at: autoBelow + autoHysteresis, color: blue.opacity(0.65), graphics: graphics, plot: plot)
        }

        // Only reveal step hysteresis band on the actively hovered/dragged point to keep canvas serene
        if !linear && stepHysteresis > 0, let activeIdx = draggedIndex ?? hoveredIndex,
           displayedSteps.indices.contains(activeIdx), activeIdx > 0 {
            let step = displayedSteps[activeIdx]
            let start = point(step.temp - stepHysteresis, lowerRPM, plot).x
            let end = point(step.temp, lowerRPM, plot).x
            graphics.fill(
                Path(CGRect(x: start, y: plot.minY, width: max(0, end - start), height: plot.height)),
                with: .color(teal.opacity(0.11))
            )
        }

        for index in 0...4 {
            let rpm = lowerRPM + (upperRPM - lowerRPM) * Double(index) / 4
            let y = point(lowerTemp, rpm, plot).y
            graphics.stroke(Path { path in
                path.move(to: CGPoint(x: plot.minX, y: y))
                path.addLine(to: CGPoint(x: plot.maxX, y: y))
            }, with: .color(grid))
            graphics.draw(
                Text("\(Int(rpm.rounded()))").font(.system(size: 10, weight: .medium)).foregroundColor(.secondary),
                at: CGPoint(x: plot.minX - 7, y: y), anchor: .trailing
            )
        }

        for index in 0...5 {
            let temperature = lowerTemp + (upperTemp - lowerTemp) * Double(index) / 5
            let x = point(temperature, lowerRPM, plot).x
            graphics.draw(
                Text("\(Int(temperature.rounded()))°").font(.system(size: 10, weight: .medium)).foregroundColor(.secondary),
                at: CGPoint(x: x, y: plot.maxY + 13)
            )
        }

        line(at: emergency, color: red.opacity(0.70), graphics: graphics, plot: plot)
        guard let first = displayedSteps.first, let last = displayedSteps.last else { return }

        let curve = Path { path in
            var prior = point(lowerTemp, first.rpm, plot)
            path.move(to: prior)
            for step in displayedSteps {
                let next = point(step.temp, step.rpm, plot)
                if !linear { path.addLine(to: CGPoint(x: next.x, y: prior.y)) }
                path.addLine(to: next)
                prior = next
            }
            path.addLine(to: point(upperTemp, last.rpm, plot))
        }

        // Translucent vertical area wash under the curve
        var area = curve
        area.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
        area.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
        area.closeSubpath()
        graphics.fill(
            area,
            with: .linearGradient(
                Gradient(colors: [teal.opacity(scheme == .dark ? 0.22 : 0.18), teal.opacity(0.01)]),
                startPoint: CGPoint(x: plot.midX, y: plot.minY),
                endPoint: CGPoint(x: plot.midX, y: plot.maxY)
            )
        )

        // Thermal-spectrum horizontal gradient stroke
        let curveGrad = Gradient(stops: [
            .init(color: InterfaceTint.accent(scheme), location: 0),
            .init(color: teal, location: 0.44),
            .init(color: InterfaceTint.rgb(0xF59E0B), location: 0.78),
            .init(color: InterfaceTint.rgb(0xEF4444), location: 1),
        ])
        graphics.stroke(
            curve,
            with: .linearGradient(
                curveGrad,
                startPoint: CGPoint(x: plot.minX, y: plot.midY),
                endPoint: CGPoint(x: plot.maxX, y: plot.midY)
            ),
            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
        )

        // Machined pearl-white draggable nodes with thermal ring
        for (index, step) in displayedSteps.enumerated() {
            let p = point(step.temp, step.rpm, plot)
            let isDragged = draggedIndex == index
            let isHovered = hoveredIndex == index
            let radius: CGFloat = isDragged ? 7.5 : (isHovered ? 6.5 : 5.5)
            let nodeColor = ThermalSpectrum.palette(for: step.temp, scheme: scheme).primary

            if isDragged || isHovered {
                let haloR = radius + 5
                graphics.fill(
                    Path(ellipseIn: CGRect(x: p.x - haloR, y: p.y - haloR, width: haloR * 2, height: haloR * 2)),
                    with: .color(nodeColor.opacity(0.22))
                )
            }
            let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
            graphics.fill(Path(ellipseIn: rect), with: .color(.white))
            graphics.stroke(Path(ellipseIn: rect), with: .color(nodeColor), lineWidth: 2.4)
        }
    }

    private func line(at temperature: Double, color: Color, graphics: GraphicsContext, plot: CGRect) {
        guard (lowerTemp...upperTemp).contains(temperature) else { return }
        let x = point(temperature, lowerRPM, plot).x
        let line = Path { path in
            path.move(to: CGPoint(x: x, y: plot.minY))
            path.addLine(to: CGPoint(x: x, y: plot.maxY))
        }
        graphics.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.15, dash: [4, 4]))
    }

    private func livePoint(_ live: StatusSnapshot) -> some View {
        let color = ThermalBand.warm.color(scheme)
        return ZStack {
            Circle().fill(color.opacity(0.22)).frame(width: 18, height: 18)
            Circle().fill(color).frame(width: 8, height: 8)
                .overlay { Circle().strokeBorder(.white, lineWidth: 1.6) }
            if let hold = live.downshiftHoldRemaining, hold > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let seconds = max(0, hold - max(0, time.date.timeIntervalSince1970 - live.timestamp))
                    Circle().trim(from: 0, to: min(1, seconds / max(1, holdDuration)))
                        .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 24, height: 24)
                }
            }
        }.allowsHitTesting(false)
    }

    private func callout(temperature: Double, rpm: Double?, at position: CGPoint, plot: CGRect) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(temperatureText(temperature) + (rpm.map { " · \(Int($0.rounded())) RPM" } ?? tr(" · 系统自动", " · System Auto")))
                .font(.system(size: 11, weight: .bold))
            if let rpm {
                Text(noiseDescription(rpm))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(InterfaceTint.cardSurface(scheme).opacity(0.93), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.primary.opacity(contrast == .increased ? 0.55 : 0.12), lineWidth: 0.75)
        }
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.35 : 0.10), radius: 10, y: 4)
        .position(
            x: min(plot.maxX - 64, max(plot.minX + 64, position.x)),
            y: min(plot.maxY - 24, max(plot.minY + 26, position.y - 34))
        )
        .allowsHitTesting(false)
    }
}
