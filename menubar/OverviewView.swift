import Charts
import SwiftUI

enum OverviewChartMath {
    struct SeriesPoint: Identifiable, Equatable {
        let id: String
        let segment: String
        let time: Date
        let value: Double
    }

    /// Rejects implausible GPU power-gated diode dropouts (< 15°C or far colder than
    /// the warm CPU on the same Apple Silicon die) so charts never plummet off-axis.
    static func sanitizedGPUTemp(gpu: Double?, cpu: Double?) -> Double? {
        guard let gpu, gpu.isFinite, gpu >= 15.0, gpu <= 125.0 else { return nil }
        if let cpu, cpu.isFinite, cpu >= 25.0, gpu < 20.0, cpu - gpu >= 15.0 {
            return nil
        }
        return gpu
    }

    /// Guarantees every plotted temperature point sits strictly inside the returned domain.
    static func temperatureDomain(history: [StatusSnapshot], autoBelow: Double?) -> ClosedRange<Double> {
        var values: [Double] = []
        values.reserveCapacity(history.count * 2 + 1)
        for sample in history {
            if let cpu = sample.tempCPU, cpu.isFinite { values.append(cpu) }
            if let gpu = sanitizedGPUTemp(gpu: sample.tempGPU, cpu: sample.tempCPU) { values.append(gpu) }
        }
        if let threshold = autoBelow, threshold.isFinite, threshold > 0 { values.append(threshold) }
        guard let low = values.min(), let high = values.max() else { return 30...100 }
        let lower = max(0, (low / 5).rounded(.down) * 5 - 5)
        let upper = max(lower + 20, min(120, (high / 5).rounded(.up) * 5 + 5))
        return lower...upper
    }

    /// Splits a sampled series into contiguous runs, breaking lines across nil gaps
    /// or long sampling pauses so Swift Charts never draws misleading diagonal bridges.
    static func contiguousSegments(
        from history: [StatusSnapshot],
        prefix: String,
        value: (StatusSnapshot) -> Double?
    ) -> [SeriesPoint] {
        var points: [SeriesPoint] = []
        points.reserveCapacity(history.count)
        var segmentIndex = 0
        var inSegment = false
        var lastTimestamp: Double?

        for (idx, sample) in history.enumerated() {
            guard let reading = value(sample), reading.isFinite else {
                if inSegment {
                    segmentIndex += 1
                    inSegment = false
                }
                lastTimestamp = nil
                continue
            }
            if let prev = lastTimestamp {
                let gapThreshold = max(12.0, sample.poll * 4.0)
                if sample.timestamp - prev > gapThreshold {
                    segmentIndex += 1
                }
            }
            let segKey = "\(prefix)-\(segmentIndex)"
            points.append(SeriesPoint(
                id: "\(segKey)-\(idx)",
                segment: segKey,
                time: Date(timeIntervalSince1970: sample.timestamp),
                value: reading
            ))
            inSegment = true
            lastTimestamp = sample.timestamp
        }
        return points
    }
}

private struct ChartPlotClipModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.chartPlotStyle { $0.clipped() }.clipped()
        } else {
            content.clipped()
        }
    }
}

struct OverviewView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var sampler: SystemMetricsSampler
    let install: () -> Void
    var compact = false
    @ObservedObject private var locale = AppLocale.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ViewState private var inspected: Date?

    private var status: StatusSnapshot? { model.online ? model.status : nil }

    var body: some View {
        let _ = locale.resolved
        VStack(spacing: compact ? 10 : 12) {
            hero
            if sampler.showInOverview {
                MetricsCards(sampler: sampler, status: status, short: compact)
            }
            if !model.history.isEmpty {
                if compact {
                    VStack(spacing: 10) {
                        temperatureChart
                        speedChart
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        temperatureChart
                        speedChart
                    }
                }
            }
        }
    }

    // MARK: - Full-Width Immersive Liquid Glass Hero

    private var hero: some View {
        let band = ThermalBand(status: status)
        let peak = peakTemperature(status)
        let shape = RoundedRectangle(cornerRadius: compact ? 18 : 20, style: .continuous)

        return ZStack {
            InterfaceTint.cardSurface(scheme).opacity(solid ? 1 : 0.96)
            LiquidThermalBackdrop(temperature: peak ?? 48)
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                heroHeader(band: band, peak: peak)
                if compact {
                    VStack(alignment: .leading, spacing: 12) {
                        thermalDialCluster(peak: peak, band: band)
                        fansCluster
                    }
                } else {
                    HStack(spacing: 20) {
                        thermalDialCluster(peak: peak, band: band)
                            .frame(maxWidth: status?.fans.isEmpty == false ? 320 : .infinity, alignment: .leading)
                        if let status, !status.fans.isEmpty {
                            Rectangle()
                                .fill(Color.primary.opacity(contrast == .increased ? 0.35 : 0.08))
                                .frame(width: 1, height: 108)
                                .accessibilityHidden(true)
                            fansCluster
                        } else if !model.online {
                            Spacer()
                            Button(tr("安装或修复后台服务", "Install or Repair Daemon"), action: install).buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .padding(compact ? 14 : 20)
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                contrast == .increased
                    ? Color.primary.opacity(0.55)
                    : (scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.065)),
                lineWidth: contrast == .increased ? 1 : 0.75
            )
            .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            if !solid && contrast == .standard {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(scheme == .dark ? 0.09 : 0.95), .clear],
                        startPoint: .top, endPoint: .center
                    ),
                    lineWidth: 0.85
                )
                .allowsHitTesting(false)
            }
        }
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.30 : 0.055), radius: 16, x: 0, y: 7)
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.16 : 0.025), radius: 3, x: 0, y: 1)
    }

    private var controlStatusSummary: String {
        if let optimistic = model.optimisticMode {
            switch optimistic {
            case .schedule:
                return tr("跟随定时", "Schedule")
            case .automatic:
                return tr("系统自动", "System Auto")
            case .profile(let id):
                let label = model.profilesSnapshot?.profiles.first(where: { $0.name == id })?.label
                    ?? model.policy?.policy.profiles[id]?.label
                return "\(tr("手动", "Manual")) · \(L.profileName(id: id, label: label))"
            case .override(_, let label, _):
                return L.overrideLabel(label)
            case .clearingOverride:
                return tr("正在还原…", "Resetting…")
            }
        }
        guard let status else { return model.connection }
        if status.autoOverride {
            return tr("系统自动", "System Auto")
        }
        let profileName = L.profileName(id: status.profile, label: status.profileLabel)
        if status.profileOverride {
            if status.mode == "auto" {
                return "\(tr("手动", "Manual")) · \(profileName) (\(tr("低温自动", "Auto")))"
            }
            return "\(tr("手动", "Manual")) · \(profileName)"
        }
        if status.mode == "fixed" {
            return "\(tr("定时", "Schedule")) · \(L.modeLabel(status: status))"
        }
        if status.mode == "auto" && status.effectiveAutoBelowC == nil {
            return "\(tr("定时", "Schedule")) · \(tr("系统自动", "System Auto"))"
        }
        return "\(tr("定时", "Schedule")) · \(profileName)"
    }

    private func heroHeader(band: ThermalBand, peak: Double?) -> some View {
        let profiles = model.profilesSnapshot?.profiles ?? []
        let activeProfileID = model.effectiveActiveProfileID
        let isOverride = status?.overrideKind != nil && model.optimisticMode != .clearingOverride

        return HStack(spacing: 8) {
            Text(tr("实时监控", "Live Monitor"))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            if status != nil {
                ThermalTag(band: band, temperature: peak)
            }
            if let hold = status?.downshiftHoldRemaining, hold > 0 {
                DownshiftReadout(remaining: hold, compact: compact)
            }
            Spacer(minLength: 6)
            if let status {
                if isOverride {
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: "timer")
                            Text(L.overrideLabel(status.overrideLabel))
                            TimelineView(.periodic(from: .now, by: 1)) { time in
                                Text(model.overrideRemaining(at: time.date).map(countdownText) ?? tr("持续中", "Active"))
                                    .monospacedDigit()
                            }
                        }
                        Button(tr("还原", "Reset")) {
                            model.act("clear-override")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(model.busy)
                    }
                } else {
                    Menu {
                        Button {
                            model.act("follow-schedule")
                        } label: {
                            if !model.effectiveAutoOverride && !status.profileOverride && model.optimisticMode != .profile(activeProfileID ?? "") {
                                Label(tr("跟随定时", "Follow Schedule"), systemImage: "checkmark")
                            } else {
                                Text(tr("跟随定时", "Follow Schedule"))
                            }
                        }
                        Button {
                            model.act("restore-auto")
                        } label: {
                            if model.effectiveAutoOverride {
                                Label(tr("系统自动", "System Auto"), systemImage: "checkmark")
                            } else {
                                Text(tr("系统自动", "System Auto"))
                            }
                        }
                        if !profiles.isEmpty {
                            Divider()
                            ForEach(profiles, id: \.name) { profile in
                                let isManualThis = (model.optimisticMode == .profile(profile.name))
                                    || (model.optimisticMode == nil && status.profileOverride && !status.autoOverride && status.profile == profile.name)
                                let title = L.profileName(id: profile.name, label: profile.label)
                                Button {
                                    model.act("set-profile", profile: profile.name)
                                } label: {
                                    if isManualThis {
                                        Label(title, systemImage: "checkmark")
                                    } else {
                                        Text(title)
                                    }
                                }
                            }
                        }
                    } label: {
                        Text("\(controlStatusSummary) ▾")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(InterfaceTint.cardSubtle(scheme), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(
                            scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06),
                            lineWidth: 0.75
                        )
                    }
                    .disabled(model.busy)
                    .help(status.schedule)
                }
            } else {
                Text(model.connection)
            }

            telemetryOptionsMenu
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
        .lineLimit(1)
    }

    private var telemetryOptionsMenu: some View {
        Menu {
            Toggle(tr("在控制台显示监控卡片", "Show Cards in Console"), isOn: Binding(
                get: { sampler.showInOverview },
                set: { sampler.setShowInOverview($0) }
            ))
            Toggle(tr("在菜单栏面板显示", "Show in Menu Bar Popover"), isOn: Binding(
                get: { sampler.showInPopover },
                set: { sampler.setShowInPopover($0) }
            ))
            Divider()
            ForEach(MonitorModule.allCases) { module in
                Toggle(module.title, isOn: Binding(
                    get: { sampler.modules.contains(module) },
                    set: { sampler.setModule(module, enabled: $0) }
                ))
            }
            Divider()
            Button(tr("全部开启", "Show All")) { sampler.setAllModules(enabled: true) }
            Button(tr("全部隐藏", "Hide All")) { sampler.setAllModules(enabled: false) }
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 24, height: 24)
        .background(InterfaceTint.cardSubtle(scheme), in: Circle())
        .overlay {
            Circle().strokeBorder(
                scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06),
                lineWidth: 0.75
            )
        }
        .help(tr("自定义 CPU、GPU 等显示项", "Customize CPU, GPU, and system metrics"))
        .accessibilityLabel(tr("自定义监控显示项", "Customize displayed metrics"))
    }

    private func thermalDialCluster(peak: Double?, band: ThermalBand) -> some View {
        let limit = status?.emergencyTempC.flatMap { $0 > 0 ? $0 : nil }
        let fraction = peak.flatMap { reading in limit.map { reading / $0 } }
        let size: CGFloat = compact ? 112 : 140

        return HStack(spacing: compact ? 14 : 18) {
            ZStack {
                LiquidThermalRing(fraction: fraction, temperature: peak ?? 48, stroke: compact ? 6.5 : 8.5)
                VStack(spacing: 2) {
                    Text(tr("峰值温度", "Peak Temp"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                    Text(temperatureText(peak))
                        .font(.system(size: compact ? 31 : 38, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(band == .emergency ? band.color(scheme) : .primary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 10)
                .offset(y: -2)
                .accessibilityElement(children: .combine)
            }
            .frame(width: size, height: size)

            VStack(alignment: .leading, spacing: compact ? 7 : 10) {
                sensorLine(tr("CPU 封装", "CPU Die"), value: status?.tempCPU)
                sensorLine(tr("GPU 核心", "GPU Die"), value: status?.tempGPU)
                if let limit, let peak {
                    let reached = peak >= limit
                    Label(reached ? tr("已达保护阈值", "Limit Reached") : String(format: tr("距保护 %.1f°", "%.1f° Headroom"), limit - peak),
                          systemImage: reached ? "exclamationmark.shield" : "shield")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(reached ? ThermalBand.emergency.color(scheme) : InterfaceTint.telemetryLabel(scheme))
                        .monospacedDigit().lineLimit(1)
                        .help(tr("紧急保护阈值 \(temperatureText(limit))", "Emergency limit \(temperatureText(limit))"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sensorLine(_ name: String, value: Double?) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
            Spacer(minLength: 4)
            Text(temperatureText(value))
                .font(.system(size: compact ? 19 : 21, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var fansCluster: some View {
        if let status, !status.fans.isEmpty {
            let columns = [GridItem(.adaptive(minimum: compact ? 210 : 176), spacing: 12, alignment: .leading)]
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(status.fans, id: \.index) { fan in
                    fanUnitCard(fan)
                }
            }
        }
    }

    private func fanUnitCard(_ fan: FanSnapshot) -> some View {
        let peak = peakTemperature(status) ?? 60
        let automatic = fan.mode == 0
        let targetText = automatic
            ? (fan.actual == 0 ? tr("停转 · 系统自动", "Off · Auto") : tr("系统自动", "System Auto"))
            : tr("目标 \(Int(fan.target.rounded())) RPM", "Target \(Int(fan.target.rounded())) RPM")
        let fanSize: CGFloat = compact ? 62 : 76
        let roleLabel = fan.index == 0
            ? tr("风扇 1 · 左侧", "Fan 1 · Left")
            : (fan.index == 1 ? tr("风扇 2 · 右侧", "Fan 2 · Right") : tr("风扇 \(fan.index + 1)", "Fan \(fan.index + 1)"))
        let cardShape = RoundedRectangle(cornerRadius: 15, style: .continuous)

        return HStack(spacing: compact ? 10 : 12) {
            SkeuomorphicTurbineView(
                rpm: fan.actual,
                targetRPM: automatic ? nil : fan.target,
                maxRPM: max(1, fan.maxRPM),
                temperature: peak,
                showProgressRing: true,
                animate: true,
                style: model.fanStyle
            )
            .frame(width: fanSize, height: fanSize)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(roleLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(fan.actual.rounded(), format: .number.precision(.fractionLength(0)).grouping(.never))
                        .font(.system(size: compact ? 20 : 24, weight: .bold, design: .rounded))
                    Text("RPM")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                Text(targetText)
                    .font(.system(size: 11))
                    .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
                Text(noiseDescription(fan.actual))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(InterfaceTint.cardSubtle(scheme), in: Capsule())
                    .padding(.top, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, compact ? 9 : 11)
        .padding(.vertical, compact ? 8 : 10)
        .background {
            cardShape.fill(
                scheme == .dark
                    ? Color.white.opacity(0.03)
                    : Color.white.opacity(0.58)
            )
        }
        .overlay {
            cardShape.strokeBorder(
                scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06),
                lineWidth: 0.75
            )
        }
        .accessibilityElement(children: .combine)
        .help(tr("\(targetText) · 上限 \(Int(fan.maxRPM.rounded())) RPM", "\(targetText) · Max \(Int(fan.maxRPM.rounded())) RPM"))
    }

    // MARK: - Rigorous Zero-Jump Dual 2-Minute Charts

    private var temperatureDomain: ClosedRange<Double> {
        OverviewChartMath.temperatureDomain(history: model.history, autoBelow: status?.effectiveAutoBelowC)
    }

    private var speedUpperBound: Double {
        let maxActual = model.history.flatMap { $0.fans.map(\.actual) }.max() ?? 0
        let maxTarget = model.history.compactMap(\.targetRPM).max() ?? 0
        let hardware = status?.fans.map(\.maxRPM).max() ?? 6800
        return max(3000, hardware, maxActual, maxTarget)
    }

    private var historyRange: ClosedRange<Date> {
        let end = model.history.last.map { Date(timeIntervalSince1970: $0.timestamp) } ?? Date()
        return end.addingTimeInterval(-120)...end
    }

    private var nearest: StatusSnapshot? {
        guard let inspected else { return nil }
        return model.history.min {
            abs($0.timestamp - inspected.timeIntervalSince1970) < abs($1.timestamp - inspected.timeIntervalSince1970)
        }
    }

    private static let clockFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        return fmt
    }()

    private func relativeTimeTag(for sample: StatusSnapshot) -> String {
        guard let end = model.history.last?.timestamp else { return "" }
        let delta = max(0, Int((end - sample.timestamp).rounded()))
        return delta == 0 ? tr("现在", "Now") : "-\(delta)s"
    }

    private var temperatureChart: some View {
        let latest = model.history.last
        let active = nearest ?? latest
        let domain = temperatureDomain
        let cpuSeries = OverviewChartMath.contiguousSegments(from: model.history, prefix: "CPU") { $0.tempCPU }
        let gpuSeries = OverviewChartMath.contiguousSegments(from: model.history, prefix: "GPU") {
            OverviewChartMath.sanitizedGPUTemp(gpu: $0.tempGPU, cpu: $0.tempCPU)
        }
        let cpuValues = cpuSeries.map(\.value)
        let peakCPU = cpuValues.max()
        let avgCPU = cpuValues.isEmpty ? nil : cpuValues.reduce(0, +) / Double(cpuValues.count)
        let accent = InterfaceTint.accent(scheme)
        let alternate = InterfaceTint.alternate(scheme)
        let cool = ThermalBand.cool.color(scheme)

        let readoutText: String = {
            guard let active else { return "—" }
            let cleanGPU = OverviewChartMath.sanitizedGPUTemp(gpu: active.tempGPU, cpu: active.tempCPU)
            if nearest != nil {
                let timeStr = Self.clockFormatter.string(from: Date(timeIntervalSince1970: active.timestamp))
                return "\(timeStr) (\(relativeTimeTag(for: active))) · CPU \(temperatureText(active.tempCPU))"
            }
            return "CPU \(temperatureText(active.tempCPU)) · GPU \(temperatureText(cleanGPU))"
        }()

        return chartPanel(tr("近两分钟温度", "2m Temperature"), unit: "°C", readout: readoutText, inspecting: nearest != nil) {
            Chart {
                ForEach(cpuSeries) { pt in
                    AreaMark(
                        x: .value("Time", pt.time),
                        yStart: .value("Base", domain.lowerBound),
                        yEnd: .value("C", pt.value),
                        series: .value("Series", pt.segment)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(
                        colors: [accent.opacity(0.22), accent.opacity(0.0)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    LineMark(
                        x: .value("Time", pt.time),
                        y: .value("C", pt.value),
                        series: .value("Series", pt.segment)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                }
                ForEach(gpuSeries) { pt in
                    LineMark(
                        x: .value("Time", pt.time),
                        y: .value("C", pt.value),
                        series: .value("Series", pt.segment)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(alternate)
                    .lineStyle(StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                }
                if let threshold = status?.effectiveAutoBelowC, threshold > 0 {
                    RuleMark(y: .value("Auto", threshold))
                        .foregroundStyle(cool.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 1.1, dash: [3, 4]))
                        .accessibilityLabel(tr("系统交还阈值 \(Int(threshold)) 度", "Auto hand-back \(Int(threshold))°C"))
                }
                if let sample = nearest {
                    let time = Date(timeIntervalSince1970: sample.timestamp)
                    RuleMark(x: .value("Time", time))
                        .foregroundStyle(Color.secondary.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    if let cpu = sample.tempCPU {
                        PointMark(x: .value("Time", time), y: .value("C", cpu))
                            .foregroundStyle(accent)
                            .symbolSize(52)
                    }
                    if let gpu = OverviewChartMath.sanitizedGPUTemp(gpu: sample.tempGPU, cpu: sample.tempCPU) {
                        PointMark(x: .value("Time", time), y: .value("C", gpu))
                            .foregroundStyle(alternate)
                            .symbolSize(42)
                    }
                }
            }
            .chartLegend(.hidden)
            .chartYScale(domain: domain)
            .chartXScale(domain: historyRange)
            .chartXAxis { relativeTimeAxis }
            .chartYAxis { integerAxis }
            .modifier(ChartPlotClipModifier())
            .chartOverlay { proxy in
                hoverOverlay(proxy) { sample in
                    let time = Self.clockFormatter.string(from: Date(timeIntervalSince1970: sample.timestamp))
                    let cleanGPU = OverviewChartMath.sanitizedGPUTemp(gpu: sample.tempGPU, cpu: sample.tempCPU)
                    return ("\(time) \(relativeTimeTag(for: sample))",
                            "CPU \(temperatureText(sample.tempCPU)) · GPU \(temperatureText(cleanGPU))")
                }
            }
            .frame(height: compact ? 116 : 144)
        } footer: {
            HStack(spacing: 11) {
                legendDot("CPU", color: accent)
                legendDot("GPU", color: alternate)
                if let threshold = status?.effectiveAutoBelowC, threshold > 0 {
                    legendDash(tr("交还 \(Int(threshold))°", "Auto \(Int(threshold))°"), color: cool)
                }
                Spacer(minLength: 4)
                if let peakCPU, let avgCPU {
                    Text(String(format: tr("峰值 %.1f° · 均值 %.1f°", "Peak %.1f° · Avg %.1f°"), peakCPU, avgCPU))
                        .monospacedDigit()
                }
            }
        }
    }

    private var speedChart: some View {
        let latest = model.history.last
        let active = nearest ?? latest
        let peakRPM = model.history.flatMap { $0.fans.map(\.actual) }.max()
        let mint = InterfaceTint.mint(scheme)
        let alternate = InterfaceTint.alternate(scheme)
        let warm = ThermalBand.warm.color(scheme)
        let fan1Key = tr("风扇 1", "Fan 1")
        let fan2Key = tr("风扇 2", "Fan 2")
        let targetKey = tr("目标", "Target")
        let fanIndices = Array(Set(model.history.flatMap { $0.fans.map(\.index) })).sorted()
        let primaryFanIndex = fanIndices.first
        let primaryArea = primaryFanIndex.map { idx in
            OverviewChartMath.contiguousSegments(from: model.history, prefix: "FanArea-\(idx)") { sample in
                sample.fans.first(where: { $0.index == idx })?.actual
            }
        } ?? []
        let targetSeries = OverviewChartMath.contiguousSegments(from: model.history, prefix: "Target") { $0.targetRPM }

        let readoutText: String = {
            guard let active else { return "—" }
            if nearest != nil {
                let timeStr = Self.clockFormatter.string(from: Date(timeIntervalSince1970: active.timestamp))
                let tgt = active.targetRPM.map { tr(" · 目标 \(Int($0.rounded()))", " · Target \(Int($0.rounded()))") } ?? ""
                return "\(timeStr) (\(relativeTimeTag(for: active)))\(tgt)"
            }
            let summary = active.fans.map {
                tr("风扇\($0.index + 1) \(Int($0.actual.rounded()))", "Fan \($0.index + 1) \(Int($0.actual.rounded()))")
            }.joined(separator: " · ")
            return summary.isEmpty ? "—" : summary
        }()

        return chartPanel(tr("近两分钟转速", "2m Fan Speed"), unit: "RPM", readout: readoutText, inspecting: nearest != nil) {
            Chart {
                ForEach(primaryArea) { pt in
                    AreaMark(
                        x: .value("Time", pt.time),
                        yStart: .value("Base", 0),
                        yEnd: .value("RPM", pt.value),
                        series: .value("Series", pt.segment)
                    )
                    .foregroundStyle(LinearGradient(
                        colors: [mint.opacity(0.20), mint.opacity(0.0)],
                        startPoint: .top, endPoint: .bottom
                    ))
                }
                ForEach(fanIndices, id: \.self) { fanIndex in
                    let series = OverviewChartMath.contiguousSegments(from: model.history, prefix: "Fan-\(fanIndex)") { sample in
                        sample.fans.first(where: { $0.index == fanIndex })?.actual
                    }
                    ForEach(series) { pt in
                        LineMark(
                            x: .value("Time", pt.time),
                            y: .value("RPM", pt.value),
                            series: .value("Series", pt.segment)
                        )
                        .foregroundStyle(fanIndex == 0 ? mint : alternate)
                        .lineStyle(StrokeStyle(lineWidth: fanIndex == 0 ? 2.1 : 1.7, lineCap: .round, lineJoin: .round))
                    }
                }
                ForEach(targetSeries) { pt in
                    LineMark(
                        x: .value("Time", pt.time),
                        y: .value("RPM", pt.value),
                        series: .value("Series", pt.segment)
                    )
                    .foregroundStyle(warm)
                    .lineStyle(StrokeStyle(lineWidth: 1.35, dash: [4, 3]))
                    .interpolationMethod(status?.effectiveStrategy == "step" ? .stepEnd : .linear)
                }
                if let sample = nearest {
                    let time = Date(timeIntervalSince1970: sample.timestamp)
                    RuleMark(x: .value("Time", time))
                        .foregroundStyle(Color.secondary.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    ForEach(sample.fans, id: \.index) { fan in
                        PointMark(x: .value("Time", time), y: .value("RPM", fan.actual))
                            .foregroundStyle(fan.index == 0 ? mint : alternate)
                            .symbolSize(fan.index == 0 ? 52 : 42)
                    }
                }
            }
            .chartLegend(.hidden)
            .chartYScale(domain: 0...speedUpperBound)
            .chartXScale(domain: historyRange)
            .chartXAxis { relativeTimeAxis }
            .chartYAxis { rpmAxis }
            .modifier(ChartPlotClipModifier())
            .chartOverlay { proxy in
                hoverOverlay(proxy) { sample in
                    let time = Self.clockFormatter.string(from: Date(timeIntervalSince1970: sample.timestamp))
                    let fans = sample.fans.map {
                        tr("风扇\($0.index + 1) \(Int($0.actual.rounded()))", "Fan \($0.index + 1) \(Int($0.actual.rounded()))")
                    }.joined(separator: " · ")
                    return ("\(time) \(relativeTimeTag(for: sample))", fans.isEmpty ? tr("无数据", "No Data") : "\(fans) RPM")
                }
            }
            .frame(height: compact ? 116 : 144)
        } footer: {
            HStack(spacing: 11) {
                legendDot(fan1Key, color: mint)
                if (status?.fans.count ?? 0) > 1 {
                    legendDot(fan2Key, color: alternate)
                }
                legendDash(targetKey, color: warm)
                Spacer(minLength: 4)
                if let peakRPM {
                    Text(tr("峰值 \(Int(peakRPM.rounded())) · 上限 \(Int(speedUpperBound.rounded()))",
                            "Peak \(Int(peakRPM.rounded())) · Max \(Int(speedUpperBound.rounded()))"))
                        .monospacedDigit()
                }
            }
        }
    }

    private func chartPanel<Content: View, Footer: View>(
        _ title: String,
        unit: String,
        readout: String,
        inspecting: Bool,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) -> some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            // Fixed 26pt header height eliminates layout jump on hover.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(DesignType.subhead).accessibilityAddTraits(.isHeader)
                Text("· \(unit)")
                    .font(DesignType.caption)
                    .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                Spacer(minLength: 6)
                Text(readout)
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(inspecting ? .primary : InterfaceTint.telemetryLabel(scheme))
                    .lineLimit(1)
                    .padding(.horizontal, inspecting ? 9 : 0)
                    .padding(.vertical, 3)
                    .background(inspecting ? InterfaceTint.cardSubtle(scheme) : Color.clear, in: Capsule())
            }
            .frame(height: 26)
            content()
            footer()
                .font(DesignType.caption)
                .foregroundStyle(InterfaceTint.mutedLabel(scheme))
        }
        .modifier(PanelSurface(padding: compact ? 12 : 16, radius: 18))
    }

    private func legendDot(_ label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6.5, height: 6.5)
            Text(label)
        }
    }

    private func legendDash(_ label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Rectangle().fill(color).frame(width: 11, height: 1.5)
            Text(label)
        }
    }

    private var relativeTimeAxis: some AxisContent {
        let end = historyRange.upperBound
        let marks = [-116.0, -60.0, -4.0].map { end.addingTimeInterval($0) }
        return AxisMarks(values: marks) { value in
            if let date = value.as(Date.self) {
                let delta = Int((end.timeIntervalSince1970 - date.timeIntervalSince1970).rounded())
                let label = delta >= 100 ? "-2m" : (delta >= 45 ? "-1m" : tr("现在", "Now"))
                AxisValueLabel(anchor: delta < 15 ? .topTrailing : (delta >= 100 ? .topLeading : .top)) {
                    Text(label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                        .monospacedDigit()
                }
            }
        }
    }

    private var integerAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
            if let val = value.as(Double.self) {
                AxisValueLabel {
                    Text("\(Int(val.rounded()))°")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                        .monospacedDigit()
                }
            }
        }
    }

    private var rpmAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
            if let val = value.as(Double.self) {
                let text = val == 0 ? "0" : (val >= 1000 ? String(format: "%.1fk", val / 1000).replacingOccurrences(of: ".0k", with: "k") : "\(Int(val.rounded()))")
                AxisValueLabel {
                    Text(text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                        .monospacedDigit()
                }
            }
        }
    }

    private func hoverOverlay(
        _ proxy: ChartProxy,
        callout: @escaping (StatusSnapshot) -> (title: String, detail: String)
    ) -> some View {
        GeometryReader { geometry in
            let plot = geometry[proxy.plotAreaFrame]
            ZStack(alignment: .topLeading) {
                if let sample = nearest,
                   let xPos = proxy.position(forX: Date(timeIntervalSince1970: sample.timestamp)) {
                    let info = callout(sample)
                    let clampedX = min(max(plot.minX + 76, plot.minX + xPos), max(plot.minX + 76, plot.maxX - 76))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.title)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(info.detail)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .monospacedDigit()
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(
                        InterfaceTint.cardSurface(scheme).opacity(0.92),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09), lineWidth: 0.75)
                    }
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.35 : 0.10), radius: 10, y: 4)
                    .position(x: clampedX, y: max(plot.minY + 24, 24))
                    .allowsHitTesting(false)
                }

                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            if plot.contains(location) {
                                inspected = proxy.value(atX: location.x - plot.minX)
                            } else {
                                inspected = nil
                            }
                        case .ended:
                            inspected = nil
                        }
                    }
            }
        }
        .accessibilityHidden(true)
    }
}
