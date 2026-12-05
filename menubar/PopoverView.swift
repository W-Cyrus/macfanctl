import SwiftUI

struct PopoverView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var sampler: SystemMetricsSampler
    let openDashboard: () -> Void
    let openSettings: () -> Void
    var maximumHeight: CGFloat = 560
    var onHeightChange: (CGFloat) -> Void = { _ in }
    @ObservedObject private var locale = AppLocale.shared
    @ViewState var expanded = false
    @ViewState private var contentHeight: CGFloat = 405
    @ViewState private var rpm = 3600.0
    @ViewState private var duration = 300.0
    @Namespace private var modeNamespace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    private var status: StatusSnapshot? { model.online ? model.status : nil }
    private var profiles: [ProfileSnapshot] { model.profilesSnapshot?.profiles ?? [] }
    private var rpmRange: ClosedRange<Double> {
        let maxRPM = status?.fans.first?.maxRPM ?? 6800
        return min(maxRPM, max(1000, status?.fans.first?.minRPM ?? 1000))...maxRPM
    }

    private var footerHeight: CGFloat { 44 }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        hero
                        telemetryRow
                        modeSwitcher
                        quickOverride.id(Section.override)
                    }
                    .padding(13)
                    .background {
                        GeometryReader { geo in
                            Color.clear.preference(key: PopoverHeight.self, value: geo.size.height)
                        }
                    }
                }
                .frame(height: min(maximumHeight - footerHeight, contentHeight))
                .onChange(of: contentHeight) { height in
                    if expanded && height > maximumHeight - footerHeight {
                        proxy.scrollTo(Section.override, anchor: .bottom)
                    }
                }
            }

            VStack(spacing: 0) {
                Divider().opacity(contrast == .increased ? 1 : 0.45).padding(.horizontal, 14)
                HStack(spacing: 8) {
                    PearlActionPill(title: tr("打开控制台", "Open Console"), symbol: "macwindow", action: openDashboard)
                    Spacer(minLength: 4)
                    if !model.popoverError.isEmpty {
                        Text(model.popoverError)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ThermalBand.hot.color(scheme))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    CircularIconButton(symbol: "gearshape", label: tr("设置", "Settings"), size: 28, action: openSettings)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
            }
            .frame(height: footerHeight)
        }
        .id(locale.resolved)
        .onPreferenceChange(PopoverHeight.self) { height in
            guard height > 0 else { return }
            contentHeight = height
            onHeightChange(min(maximumHeight, height + footerHeight))
        }
        .frame(width: 336)
        .background {
            if solid {
                InterfaceTint.canvasBackground(scheme)
            } else if #available(macOS 26, *) {
                DashboardCanvas().opacity(scheme == .dark ? 0.90 : 0.94)
            } else {
                WindowMaterial(material: .popover)
            }
        }
        .font(.system(size: 13))
    }

    // MARK: - Compact Liquid Thermal Hero

    private var hero: some View {
        let band = ThermalBand(status: status)
        let peak = peakTemperature(status)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return ZStack {
            InterfaceTint.cardSurface(scheme).opacity(solid ? 1 : 0.96)
            LiquidThermalBackdrop(temperature: peak ?? 48)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Text(chipName)
                        .font(.system(size: 12.5, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    if let status {
                        if let hold = status.downshiftHoldRemaining, hold > 0 {
                            DownshiftReadout(remaining: hold, compact: true)
                        }
                        ThermalTag(band: band, temperature: peak)
                    } else {
                        Text(model.connection)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(temperatureText(peak))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(band == .emergency ? band.color(scheme) : .primary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text("CPU \(temperatureText(status?.tempCPU))")
                            Text("·").opacity(0.45)
                            Text("GPU \(temperatureText(status?.tempGPU))")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                        .monospacedDigit()
                        .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if let status, !status.fans.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(status.fans.prefix(2), id: \.index) { fan in
                                VStack(spacing: 2) {
                                    SkeuomorphicTurbineView(
                                        rpm: fan.actual,
                                        targetRPM: fan.mode == 0 ? nil : fan.target,
                                        maxRPM: max(1, fan.maxRPM),
                                        temperature: peak ?? 60,
                                        showProgressRing: true,
                                        animate: true,
                                        style: model.fanStyle
                                    )
                                    .frame(width: 48, height: 48)
                                    Text(fan.actual.rounded(), format: .number.precision(.fractionLength(0)).grouping(.never))
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                }
                                .accessibilityElement(children: .combine)
                                .help(tr("风扇 \(fan.index + 1) · \(noiseDescription(fan.actual))",
                                         "Fan \(fan.index + 1) · \(noiseDescription(fan.actual))"))
                            }
                        }
                    }
                }
            }
            .padding(13)
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                contrast == .increased
                    ? Color.primary.opacity(0.55)
                    : (scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.065)),
                lineWidth: 0.75
            )
            .allowsHitTesting(false)
        }
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.045), radius: 10, y: 4)
    }

    // MARK: - Unified Complication-Ring Telemetry Card

    @ViewBuilder
    private var telemetryRow: some View {
        let primaryModules: [MonitorModule] = [.cpu, .gpu, .power].filter {
            sampler.modules.contains($0) && ($0 != .power || status?.powerSystemW != nil || status?.powerChipW != nil)
        }
        let showMemoryBar = sampler.modules.contains(.memory)
        let ioModules: [MonitorModule] = [.disk, .network].filter { sampler.modules.contains($0) }

        if !primaryModules.isEmpty || showMemoryBar || !ioModules.isEmpty {
            VStack(spacing: 0) {
                if !primaryModules.isEmpty {
                    HStack(spacing: 0) {
                        if primaryModules.count <= 2 { Spacer(minLength: 4) }
                        ForEach(primaryModules) { module in
                            if module != primaryModules.first {
                                Spacer(minLength: 4)
                            }
                            ringCell(for: module)
                        }
                        if primaryModules.count <= 2 { Spacer(minLength: 4) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }

                if showMemoryBar {
                    if !primaryModules.isEmpty { telemetryHorizontalDivider }
                    memoryProgressBar
                }

                if !ioModules.isEmpty {
                    if !primaryModules.isEmpty || showMemoryBar { telemetryHorizontalDivider }
                    HStack(spacing: 0) {
                        ForEach(ioModules) { module in
                            if module != ioModules.first {
                                Rectangle()
                                    .fill(Color.primary.opacity(contrast == .increased ? 0.35 : 0.08))
                                    .frame(width: 0.75)
                                    .padding(.vertical, 7)
                                    .accessibilityHidden(true)
                            }
                            ioCell(
                                for: module,
                                leadingPadding: module == ioModules.first ? 11 : 9,
                                trailingPadding: module == ioModules.last ? 11 : 9
                            )
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .modifier(PanelSurface(padding: 0, radius: 16))
        }
    }

    private var telemetryHorizontalDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(contrast == .increased ? 0.35 : 0.075))
            .frame(height: 0.75)
            .padding(.horizontal, 12)
            .accessibilityHidden(true)
    }

    private struct RingSpec {
        let title: String
        let value: String
        let fraction: Double?
        let symbol: String
        let tint: Color
        let tooltip: String
    }

    private func ringCell(for module: MonitorModule) -> some View {
        let spec = ringSpec(for: module)
        let textSlotWidth: CGFloat = module == .power ? 40 : 35
        return HStack(spacing: 6.5) {
            ComplicationRing(fraction: spec.fraction, symbol: spec.symbol, tint: spec.tint, size: 30, stroke: 3.4)
            VStack(alignment: .leading, spacing: 1) {
                Text(spec.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                    .lineLimit(1)
                Text(spec.value)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
            }
            .frame(width: textSlotWidth, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(spec.title) \(spec.value)")
        .help(spec.tooltip)
    }

    private func ringSpec(for module: MonitorModule) -> RingSpec {
        let metrics = sampler.metrics
        switch module {
        case .cpu:
            let value = metrics.cpu.map { String(format: "%.0f%%", $0 * 100) } ?? "—"
            return RingSpec(
                title: "CPU",
                value: value,
                fraction: metrics.cpu,
                symbol: "cpu",
                tint: InterfaceTint.mint(scheme),
                tooltip: tr("CPU 负载 \(value) · 温度 \(temperatureText(status?.tempCPU))",
                            "CPU Load \(value) · Temp \(temperatureText(status?.tempCPU))")
            )
        case .gpu:
            let value = metrics.gpu.map { String(format: "%.0f%%", $0 * 100) } ?? "—"
            return RingSpec(
                title: "GPU",
                value: value,
                fraction: metrics.gpu,
                symbol: "square.3.layers.3d",
                tint: InterfaceTint.alternate(scheme),
                tooltip: tr("GPU 负载 \(value) · 温度 \(temperatureText(status?.tempGPU))",
                            "GPU Load \(value) · Temp \(temperatureText(status?.tempGPU))")
            )
        case .power:
            let currentWatts = status?.powerSystemW ?? status?.powerChipW
            let value = currentWatts.map { String(format: "%.1fW", $0) } ?? "—"
            let historyPeak = model.history.compactMap { $0.powerSystemW ?? $0.powerChipW }.max() ?? 0
            let ceiling = max(60.0, historyPeak * 1.15, (currentWatts ?? 0) * 1.15)
            let fraction = currentWatts.map { min(1, max(0, $0 / ceiling)) }
            let chipText = status?.powerChipW.map { String(format: "%.1fW", $0) } ?? "—"
            let sysText = status?.powerSystemW.map { String(format: "%.1fW", $0) } ?? "—"
            return RingSpec(
                title: tr("功耗", "Power"),
                value: value,
                fraction: fraction,
                symbol: "bolt.fill",
                tint: InterfaceTint.rgb(scheme == .dark ? 0xFBBF24 : 0xD97706),
                tooltip: tr("整机 \(sysText) · 芯片 \(chipText)", "System \(sysText) · Chip \(chipText)")
            )
        default:
            return RingSpec(
                title: module.title,
                value: "—",
                fraction: nil,
                symbol: module.symbol,
                tint: InterfaceTint.accent(scheme),
                tooltip: module.title
            )
        }
    }

    private var memoryProgressBar: some View {
        let metrics = sampler.metrics
        let unit = 1_073_741_824.0
        let total = metrics.totalMemory ?? 0
        let used = metrics.usedMemory ?? 0
        let hasValid = total > 0 && metrics.usedMemory != nil
        let fraction = hasValid ? min(1, max(0, Double(used) / Double(total))) : 0
        let usageText = hasValid
            ? String(format: "%.1f / %.0f GB", Double(used) / unit, Double(total) / unit)
            : "—"
        let percentText = hasValid ? String(format: "%.0f%%", fraction * 100) : "—"
        let tint: Color = fraction >= 0.86
            ? ThermalBand.hot.color(scheme)
            : (fraction >= 0.72 ? ThermalBand.warm.color(scheme) : InterfaceTint.accent(scheme))

        return VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text(tr("内存", "Memory"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                Text(usageText)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                Spacer(minLength: 6)
                Text(percentText)
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(fraction >= 0.72 ? tint : InterfaceTint.telemetryLabel(scheme))
                    .monospacedDigit()
            }
            GeometryReader { geo in
                let width = max(0, geo.size.width * fraction)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07))
                    if fraction > 0.005 {
                        Capsule()
                            .fill(LinearGradient(colors: [tint.opacity(0.82), tint],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4.5, width))
                            .animation(.easeOut(duration: 0.35), value: fraction)
                    }
                }
            }
            .frame(height: 4.5)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tr("内存占用 \(usageText)，\(percentText)", "Memory \(usageText), \(percentText)"))
    }

    private func ioCell(for module: MonitorModule, leadingPadding: CGFloat, trailingPadding: CGFloat) -> some View {
        let isDisk = module == .disk
        let traffic = isDisk ? sampler.metrics.disk : sampler.metrics.network
        let readTint = InterfaceTint.accent(scheme)
        let writeTint = InterfaceTint.alternate(scheme)
        let tooltip = isDisk
            ? tr("磁盘 读取 \(fullRateText(traffic?.read)) · 写入 \(fullRateText(traffic?.write))",
                 "Disk Read \(fullRateText(traffic?.read)) · Write \(fullRateText(traffic?.write))")
            : tr("网络 下行 \(fullRateText(traffic?.read)) · 上行 \(fullRateText(traffic?.write))",
                 "Network Down \(fullRateText(traffic?.read)) · Up \(fullRateText(traffic?.write))")

        return HStack(spacing: 0) {
            Text(isDisk ? tr("磁盘", "Disk") : tr("网络", "Net"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                ioReadout(diskLetter: isDisk ? "R" : nil, symbol: isDisk ? nil : "arrow.down",
                          value: traffic?.read, activeTint: readTint)
                ioReadout(diskLetter: isDisk ? "W" : nil, symbol: isDisk ? nil : "arrow.up",
                          value: traffic?.write, activeTint: writeTint)
            }
        }
        .padding(.leading, leadingPadding)
        .padding(.trailing, trailingPadding)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tooltip)
        .help(tooltip)
    }

    private func ioReadout(diskLetter: String?, symbol: String?, value: Double?, activeTint: Color) -> some View {
        let active = (value ?? 0) >= 1024
        let idleColor = InterfaceTint.mutedLabel(scheme).opacity(contrast == .increased ? 0.85 : 0.62)
        return HStack(spacing: 2.5) {
            if let diskLetter {
                DiskDirectionBadge(letter: diskLetter, tint: activeTint, active: active, size: 12.5)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(active ? activeTint.opacity(0.92) : idleColor)
                    .frame(width: 10, alignment: .center)
            }
            Text(compactRate(value))
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(active ? .primary : idleColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.88)
                .frame(width: 30, alignment: .leading)
        }
    }

    private func compactRate(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value >= 1_000_000_000 {
            return String(format: value >= 10_000_000_000 ? "%.0fG" : "%.1fG", value / 1_000_000_000)
        }
        if value >= 10_000_000 { return String(format: "%.0fM", value / 1_000_000) }
        if value >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
        return String(format: "%.0fK", value / 1000)
    }

    private func fullRateText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value >= 1_000_000_000 { return String(format: "%.2f GB/s", value / 1_000_000_000) }
        if value >= 1_000_000 { return String(format: "%.1f MB/s", value / 1_000_000) }
        return String(format: "%.0f KB/s", value / 1000)
    }

    // MARK: - Spring-Animated 3-Segment Mode Switcher (Single Chevron)

    private enum Section { case override }

    private enum ModeSlot: Hashable {
        case schedule, automatic, profile
    }

    private var activeSlot: ModeSlot? {
        if let optimistic = model.optimisticMode {
            switch optimistic {
            case .schedule: return .schedule
            case .automatic: return .automatic
            case .profile: return .profile
            case .override: return nil
            case .clearingOverride:
                if let status {
                    if status.autoOverride { return .automatic }
                    if status.profileOverride { return .profile }
                }
                return .schedule
            }
        }
        guard let status, status.overrideKind == nil else { return nil }
        if status.autoOverride { return .automatic }
        if status.profileOverride { return .profile }
        return .schedule
    }

    private var activeProfileLabel: String {
        guard activeSlot == .profile else { return tr("策略", "Profile") }
        let key: String
        if case .profile(let name) = model.optimisticMode {
            key = name
        } else {
            key = status?.activeProfile ?? status?.profile ?? ""
        }
        let match = profiles.first(where: { $0.name == key })
        return L.profileName(id: key, label: match?.label)
    }

    private var modeSwitcher: some View {
        let currentSlot = activeSlot
        return HStack(spacing: 2) {
            modePillButton(tr("跟随定时", "Schedule"), slot: .schedule, active: currentSlot == .schedule) {
                if currentSlot != .schedule {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78)) {
                        model.act("follow-schedule")
                    }
                }
            }
            modePillButton(tr("系统自动", "Auto"), slot: .automatic, active: currentSlot == .automatic) {
                if currentSlot != .automatic {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78)) {
                        model.act("restore-auto")
                    }
                }
            }

            // Single unified Menu with .menuIndicator(.hidden) so there is strictly ONE chevron.
            Menu {
                ForEach(profiles, id: \.name) { profile in
                    let isThis = currentSlot == .profile && (status?.activeProfile ?? status?.profile) == profile.name
                    let title = L.profileName(id: profile.name, label: profile.label)
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78)) {
                            model.act("set-profile", profile: profile.name)
                        }
                    } label: {
                        if isThis {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3.5) {
                    Text(activeProfileLabel)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                }
                .font(.system(size: 11.5, weight: currentSlot == .profile ? .semibold : .medium))
                .foregroundStyle(currentSlot == .profile ? Color.primary : InterfaceTint.telemetryLabel(scheme))
                .frame(maxWidth: .infinity, minHeight: 28)
                .background {
                    if currentSlot == .profile {
                        modeSelectionBackground
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel(tr("选择控温策略", "Select Fan Profile"))
        }
        .padding(3)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.72))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            contrast == .increased ? Color.primary.opacity(0.5)
                                : (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.065)),
                            lineWidth: 0.75
                        )
                }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78), value: currentSlot)
        .disabled(!model.online)
    }

    private func modePillButton(_ title: String, slot: ModeSlot, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.primary : InterfaceTint.telemetryLabel(scheme))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background {
                    if active { modeSelectionBackground }
                }
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var modeSelectionBackground: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(InterfaceTint.cardSurface(scheme).opacity(scheme == .dark ? 0.96 : 1))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        contrast == .increased ? Color.primary.opacity(0.55)
                            : (scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06)),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.30 : 0.08), radius: 5, y: 2)
            .matchedGeometryEffect(id: "pop-mode-pill", in: modeNamespace)
    }

    // MARK: - Quick Override Tiles & Precision RPM Slider

    @ViewBuilder
    private var quickOverride: some View {
        let optimisticOverride: (label: String, rpm: Double?)? = {
            guard case .override(_, let label, let rpm) = model.optimisticMode else { return nil }
            return (L.overrideLabel(label), rpm)
        }()
        let showActiveOverride = optimisticOverride != nil ||
            (status?.overrideKind != nil && model.optimisticMode != .clearingOverride)

        if showActiveOverride {
            let displayLabel = optimisticOverride?.label ?? L.overrideLabel(status?.overrideLabel)
            let displayRPM = optimisticOverride?.rpm ?? status?.overrideRPM
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayLabel)
                        .font(.system(size: 12, weight: .bold))
                    if let rpm = displayRPM {
                        Text("\(Int(rpm.rounded())) RPM")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 6)
                if optimisticOverride != nil {
                    Text(tr("生效中", "Applying"))
                        .font(.system(size: 12, weight: .bold))
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { time in
                        Text(model.overrideRemaining(at: time.date).map(countdownText) ?? tr("持续中", "Active"))
                            .font(.system(size: 12, weight: .bold))
                            .monospacedDigit()
                    }
                }
                Button(tr("还原", "Reset")) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
                        model.act("clear-override")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .modifier(PanelSurface(padding: 10, radius: 13, tint: ThermalBand.warm.color(scheme)))
        } else {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    actionTile(title: tr("极速散热", "Max Boost"), subtitle: tr("5 分钟", "5 min"), symbol: "bolt.fill") {
                        model.setOverride("fixed", rpm: rpmRange.upperBound, duration: 300, label: "极速散热")
                    }
                    actionTile(title: tr("专注静音", "Quiet Focus"), subtitle: tr("1 小时", "1 hour"), symbol: "moon.fill") {
                        if profiles.contains(where: { $0.name == "quiet" }) {
                            model.setOverride("profile", profile: "quiet", duration: 3600, label: "专注静音")
                        } else {
                            model.setOverride("fixed", rpm: rpmRange.lowerBound, duration: 3600, label: "专注静音")
                        }
                    }
                    actionTile(title: tr("手动定速", "Manual RPM"),
                               subtitle: expanded ? tr("收起 ▴", "Hide ▴") : tr("展开 ▾", "Open ▾"),
                               symbol: "slider.horizontal.3", active: expanded) {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.80)) {
                            expanded.toggle()
                        }
                    }
                    .accessibilityValue(expanded ? tr("已展开", "Expanded") : tr("已折叠", "Collapsed"))
                }

                if expanded {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text("\(Int(rpm.rounded())) RPM")
                                .font(.system(size: 12, weight: .bold))
                                .monospacedDigit()
                            Spacer()
                            Text(noiseDescription(rpm))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                        }

                        PrecisionRPMSlider(
                            value: Binding(
                                get: { min(rpmRange.upperBound, max(rpmRange.lowerBound, rpm)) },
                                set: { rpm = $0 }
                            ),
                            range: rpmRange.lowerBound...max(rpmRange.lowerBound + 100, rpmRange.upperBound),
                            step: 100
                        )

                        HStack(spacing: 8) {
                            SpringSegmentedTabs(
                                options: [
                                    .init(value: 300.0, title: "5m"),
                                    .init(value: 900.0, title: "15m"),
                                    .init(value: 3600.0, title: "1h"),
                                    .init(value: 0.0, title: tr("不限时", "Always")),
                                ],
                                selection: $duration,
                                height: 28,
                                horizontalPadding: 8
                            )
                            Spacer(minLength: 2)
                            Button(tr("应用", "Apply")) {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
                                    model.setOverride("fixed", rpm: min(rpmRange.upperBound, max(rpmRange.lowerBound, rpm)),
                                                      duration: duration > 0 ? duration : nil, label: "手动定速")
                                    expanded = false
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .modifier(PanelSurface(padding: 11, radius: 13))
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }
            }
            .disabled(!model.online)
        }
    }

    private func actionTile(title: String, subtitle: String, symbol: String,
                            active: Bool = false, action: @escaping () -> Void) -> some View {
        PopoverActionTile(title: title, subtitle: subtitle, symbol: symbol, active: active, action: action)
    }
}

private struct PopoverActionTile: View {
    let title: String
    let subtitle: String
    let symbol: String
    let active: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovered = false
    @ViewState private var cursorPushed = false

    var body: some View {
        let accent = InterfaceTint.accent(scheme)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 3.5) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? accent : Color.primary)
                Text(title)
                    .font(DesignType.control)
                    .foregroundStyle(active ? accent : Color.primary)
                Text(subtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(InterfaceTint.mutedLabel(scheme))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background {
                shape.fill(active
                    ? accent.opacity(scheme == .dark ? (hovered ? 0.22 : 0.16) : (hovered ? 0.15 : 0.11))
                    : InterfaceTint.cardSurface(scheme).opacity(hovered && enabled ? 1 : (scheme == .dark ? 0.90 : 0.94)))
            }
            .overlay {
                shape.strokeBorder(
                    active ? accent.opacity(hovered ? 0.50 : 0.34)
                        : (contrast == .increased ? Color.primary.opacity(0.55)
                            : (hovered && enabled
                                ? (scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12))
                                : (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.065)))),
                    lineWidth: 0.75
                )
            }
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.22 : (hovered ? 0.07 : 0.03)), radius: hovered ? 7 : 5, y: 2)
            .scaleEffect(hovered && enabled ? 1.015 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hovered = isHovering
            setCursor(isHovering && enabled)
        }
        .onDisappear { setCursor(false) }
    }

    private func setCursor(_ active: Bool) {
        guard cursorPushed != active else { return }
        cursorPushed = active
        if active { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}

private struct PopoverHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
