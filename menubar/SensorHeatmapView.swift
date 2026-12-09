import SwiftUI

struct SensorHeatmapGroup: Identifiable {
    let id: String
    let isCPU: Bool
    let readings: [SensorReading]
}

enum SensorHeatmapGrouping {
    private static let cpuBuckets: [(id: String, prefix: String)] = [
        ("CPU · Tp", "Tp"),
        ("CPU · Te", "Te"),
        ("CPU · Tc", "Tc"),
        ("CPU · TPD", "TPD"),
        ("CPU · TRD", "TRD"),
    ]
    private static let gpuBuckets: [(id: String, prefix: String)] = [
        ("GPU · Tg", "Tg"),
        ("GPU · Th1", "Th1"),
        ("GPU · Ts1", "Ts1"),
    ]

    private static func grouped(
        readings: [SensorReading],
        buckets: [(id: String, prefix: String)],
        isCPU: Bool,
        otherLabel: String
    ) -> [SensorHeatmapGroup] {
        var result = buckets.map { bucket in
            SensorHeatmapGroup(id: bucket.id, isCPU: isCPU, readings: readings.filter { $0.key.hasPrefix(bucket.prefix) })
        }
        let knownPrefixes = buckets.map(\.prefix)
        let other = readings.filter { reading in
            !knownPrefixes.contains(where: { reading.key.hasPrefix($0) })
        }
        result.append(SensorHeatmapGroup(id: otherLabel, isCPU: isCPU, readings: other))
        return result
    }

    static func groups(cpu: [SensorReading], gpu: [SensorReading]) -> [SensorHeatmapGroup] {
        grouped(readings: cpu, buckets: cpuBuckets, isCPU: true, otherLabel: tr("CPU · 其他", "CPU · Other"))
            + grouped(readings: gpu, buckets: gpuBuckets, isCPU: false, otherLabel: tr("GPU · 其他", "GPU · Other"))
    }
}

struct SensorHeatmapView: View {
    let status: StatusSnapshot?
    @ObservedObject private var locale = AppLocale.shared
    @ViewState private var query = ""
    @ViewState private var familyFilter: FamilyFilter = .all
    @ViewState private var matrix = true
    @ViewState private var hotFirst = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid

    private enum FamilyFilter: Hashable { case all, cpu, gpu }

    private var groups: [SensorHeatmapGroup] {
        SensorHeatmapGrouping.groups(cpu: status?.cpuReadings ?? [], gpu: status?.gpuReadings ?? [])
    }

    private var allReadings: [SensorReading] { groups.flatMap(\.readings) }
    private var hottest: SensorReading? { allReadings.max { $0.value < $1.value } }

    private var cpuAverage: Double? {
        let values = (status?.cpuReadings ?? []).map(\.value)
        return values.isEmpty ? status?.tempCPU : values.reduce(0, +) / Double(values.count)
    }

    private var gpuAverage: Double? {
        let values = (status?.gpuReadings ?? []).map(\.value)
        return values.isEmpty ? status?.tempGPU : values.reduce(0, +) / Double(values.count)
    }

    private var filtered: [SensorHeatmapGroup] {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return groups.compactMap { group in
            if familyFilter == .cpu && !group.isCPU { return nil }
            if familyFilter == .gpu && group.isCPU { return nil }
            let readings = group.readings.filter { filter.isEmpty || $0.key.localizedCaseInsensitiveContains(filter) }
            guard !readings.isEmpty else { return nil }
            return SensorHeatmapGroup(id: group.id, isCPU: group.isCPU, readings: readings)
        }
    }

    var body: some View {
        let _ = locale.resolved
        VStack(alignment: .leading, spacing: 12) {
            kpiSummaryRow

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                    TextField(tr("搜索传感器键名", "Filter sensor keys"), text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .accessibilityLabel(tr("搜索传感器键名", "Filter sensor keys"))
                }
                .padding(.horizontal, 11).padding(.vertical, 6)
                .frame(maxWidth: 220)
                .background(InterfaceTint.cardSurface(scheme), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(contrast == .increased ? 0.5 : 0.08), lineWidth: 0.75)
                }

                SpringSegmentedTabs(
                    options: [
                        .init(value: FamilyFilter.all, title: tr("全部", "All")),
                        .init(value: FamilyFilter.cpu, title: "CPU"),
                        .init(value: FamilyFilter.gpu, title: "GPU"),
                    ],
                    selection: $familyFilter,
                    height: 30,
                    horizontalPadding: 10
                )

                Spacer(minLength: 0)

                SpringSegmentedTabs(
                    options: [
                        .init(value: true, title: tr("热力矩阵", "Heatmap")),
                        .init(value: false, title: tr("明细列表", "List")),
                    ],
                    selection: $matrix,
                    height: 30,
                    horizontalPadding: 11
                )
            }

            if filtered.isEmpty {
                Text(status == nil ? tr("等待后台遥测", "Waiting for telemetry") : tr("没有匹配的传感器", "No matching sensors"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .instrumentPanel()
            } else if matrix {
                ForEach(filtered) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(group.id, systemImage: group.isCPU ? "cpu" : "rectangle.3.group")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Text(tr("\(group.readings.count) 个探头", "\(group.readings.count) Sensors"))
                                .font(.system(size: 11))
                                .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 108), spacing: 8)], spacing: 8) {
                            ForEach(group.readings, id: \.key) { tile($0) }
                        }
                    }
                    .modifier(PanelSurface(padding: 14, radius: 18))
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(tr("传感器明细", "Sensor List"), systemImage: "list.bullet")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Picker(tr("排序", "Sort"), selection: $hotFirst) {
                            Text(tr("温度降序", "Hottest First")).tag(true)
                            Text(tr("名称", "Name")).tag(false)
                        }.labelsHidden().frame(width: 116)
                    }
                    ForEach(filtered.flatMap(\.readings).sorted(by: {
                        hotFirst && $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key
                    }), id: \.key) { reading in
                        let pal = ThermalSpectrum.palette(for: reading.value, scheme: scheme)
                        let fraction = min(1, max(0.05, (reading.value - 35) / 65))
                        HStack(spacing: 12) {
                            HStack(spacing: 5) {
                                Text(reading.key).monospaced().font(.system(size: 12, weight: .semibold))
                                if reading.key == hottest?.key {
                                    Image(systemName: "scope").font(.system(size: 11)).foregroundStyle(pal.ink)
                                        .accessibilityLabel(tr("最热", "Hottest"))
                                }
                            }
                            .frame(width: 90, alignment: .leading)

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.06))
                                    Capsule()
                                        .fill(LinearGradient(colors: [pal.primary, pal.secondary],
                                                             startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(8, geo.size.width * fraction))
                                }
                            }
                            .frame(height: 6)

                            Text(temperatureText(reading.value))
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(pal.ink)
                                .frame(width: 56, alignment: .trailing)
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                }
                .modifier(PanelSurface(padding: 15, radius: 18))
            }
        }
    }

    private var kpiSummaryRow: some View {
        let hotPal = ThermalSpectrum.palette(for: hottest?.value ?? 48, scheme: scheme)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            kpiCard(tr("峰值热点", "Hotspot"), value: temperatureText(hottest?.value),
                    sub: hottest.map { tr("\($0.key) · 实时最高", "\($0.key) · Peak") } ?? tr("等待采样", "Waiting"),
                    accent: hottest == nil ? .primary : hotPal.ink)
            kpiCard(tr("CPU 传感器均值", "CPU Avg"), value: temperatureText(cpuAverage),
                    sub: tr("\(status?.cpuReadings?.count ?? 0) 路核心与周边探头",
                            "\(status?.cpuReadings?.count ?? 0) Core & Proximity"),
                    accent: .primary)
            kpiCard(tr("GPU 传感器均值", "GPU Avg"), value: temperatureText(gpuAverage),
                    sub: tr("\(status?.gpuReadings?.count ?? 0) 路图形阵列探头",
                            "\(status?.gpuReadings?.count ?? 0) GPU Die Sensors"),
                    accent: .primary)
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("连续温控色谱", "Thermal Spectrum"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                Capsule()
                    .fill(LinearGradient(
                        stops: [
                            .init(color: InterfaceTint.rgb(0x3B82F6), location: 0.0),
                            .init(color: InterfaceTint.rgb(0x14B8A6), location: 0.35),
                            .init(color: InterfaceTint.rgb(0xF59E0B), location: 0.68),
                            .init(color: InterfaceTint.rgb(0xEF4444), location: 1.0),
                        ],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .frame(height: 6)
                    .padding(.top, 4)
                HStack {
                    Text(tr("40° 静息", "40° Idle"))
                    Spacer()
                    Text("60°")
                    Spacer()
                    Text("75°")
                    Spacer()
                    Text("90°+")
                }
                .font(.system(size: 10))
                .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                .monospacedDigit()
            }
            .modifier(PanelSurface(padding: 12, radius: 16))
        }
    }

    private func kpiCard(_ title: String, value: String, sub: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(accent)
            Text(sub)
                .font(.system(size: 10.5))
                .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                .lineLimit(1)
        }
        .modifier(PanelSurface(padding: 12, radius: 16))
    }

    private func tile(_ reading: SensorReading) -> some View {
        let pal = ThermalSpectrum.palette(for: reading.value, scheme: scheme)
        let active = reading.key == hottest?.key
        let fraction = min(1, max(0.05, (reading.value - 35) / 65))
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(reading.key)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if active {
                    Image(systemName: "scope")
                        .font(.system(size: 10))
                        .foregroundStyle(pal.ink)
                        .accessibilityHidden(true)
                }
            }
            Text(temperatureText(reading.value))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(pal.ink)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.09 : 0.07))
                    Capsule()
                        .fill(LinearGradient(colors: [pal.primary, pal.secondary],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 3)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            solid ? InterfaceTint.cardSurface(scheme) : pal.primary.opacity(scheme == .dark ? (active ? 0.16 : 0.10) : (active ? 0.13 : 0.085)),
            in: shape
        )
        .overlay {
            if active {
                shape.strokeBorder(pal.ink.opacity(contrast == .increased ? 0.95 : 0.80), lineWidth: 1.5)
            } else {
                shape.strokeBorder(pal.ink.opacity(contrast == .increased ? 0.72 : 0.14), lineWidth: 0.65)
            }
        }
        .shadow(
            color: active && !solid ? pal.primary.opacity(scheme == .dark ? 0.28 : 0.16) : .clear,
            radius: 7,
            y: 2
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(reading.key), \(temperatureText(reading.value))\(active ? tr("，最热", ", Hottest") : "")")
        .help("\(reading.key) · \(temperatureText(reading.value))C")
    }
}
