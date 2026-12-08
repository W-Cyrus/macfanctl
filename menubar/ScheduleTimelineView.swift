import AppKit
import SwiftUI

enum ScheduleTimeline {
    static func segments(start: Int, end: Int) -> [Range<Int>] {
        if start == end { return [0..<1440] }
        if start < end { return [start..<end] }
        return [start..<1440, 0..<end].filter { !$0.isEmpty }
    }

    static func isOvernight(start: Int, end: Int) -> Bool {
        start > end && end > 0
    }

    static func duration(start: Int, end: Int) -> Int {
        if start == end { return 1440 }
        if start < end { return end - start }
        return (1440 - start) + end
    }

    static func snapped(_ minute: Double) -> Int { Int(min(1440, max(0, (minute / 15).rounded() * 15))) }

    static func moved(originStart: Int, originEnd: Int, deltaMinutes: Int) -> (start: Int, end: Int) {
        let dur = duration(start: originStart, end: originEnd)
        if dur >= 1440 { return (originStart, originEnd) }
        let nextStart = ((originStart + deltaMinutes) % 1440 + 1440) % 1440
        let rawEnd = nextStart + dur
        let nextEnd = rawEnd == 1440 ? 1440 : (rawEnd % 1440)
        return (nextStart, nextEnd)
    }

    static func resized(originStart: Int, originEnd: Int, draggingStart: Bool, targetMinute: Int) -> (start: Int, end: Int) {
        let snappedValue = snapped(Double(targetMinute))
        let normalizedEnd = (originEnd == 0 && originStart > 0) ? 1440 : originEnd
        if draggingStart {
            var nextStart = min(1425, max(0, snappedValue))
            if nextStart == normalizedEnd {
                nextStart = nextStart >= 15 ? nextStart - 15 : nextStart + 15
            }
            return (nextStart, normalizedEnd)
        } else {
            var nextEnd = snappedValue
            if nextEnd == 0 && originStart > 0 {
                nextEnd = 1440
            }
            if nextEnd == originStart {
                nextEnd = originStart + 15 <= 1440 ? originStart + 15 : max(0, originStart - 15)
            }
            return (originStart, nextEnd)
        }
    }

    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }
}

private struct SegmentBarShape: InsettableShape {
    let radius: CGFloat
    let roundLeading: Bool
    let roundTrailing: Bool
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> SegmentBarShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard r.width > 0, r.height > 0 else { return Path() }
        let maxR = min(r.width / 2, r.height / 2)
        let tl = roundLeading ? min(radius, maxR) : 0
        let bl = roundLeading ? min(radius, maxR) : 0
        let tr = roundTrailing ? min(radius, maxR) : 0
        let br = roundTrailing ? min(radius, maxR) : 0

        var p = Path()
        p.move(to: CGPoint(x: r.minX + tl, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY))
        if tr > 0 {
            p.addArc(center: CGPoint(x: r.maxX - tr, y: r.minY + tr), radius: tr,
                     startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
        if br > 0 {
            p.addArc(center: CGPoint(x: r.maxX - br, y: r.maxY - br), radius: br,
                     startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        }
        p.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
        if bl > 0 {
            p.addArc(center: CGPoint(x: r.minX + bl, y: r.maxY - bl), radius: bl,
                     startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        }
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + tl))
        if tl > 0 {
            p.addArc(center: CGPoint(x: r.minX + tl, y: r.minY + tl), radius: tl,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        }
        p.closeSubpath()
        return p
    }
}

struct ScheduleTimelineView: View {
    @Binding var document: PolicyDocument
    var compact = false
    let focusRule: (Int) -> Void
    @ObservedObject private var locale = AppLocale.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ViewState private var focused: Int?
    @ViewState private var activeDrag: ActiveDrag?
    @ViewState private var activeCursor: NSCursor?

    private struct ActiveDrag {
        enum Kind { case start, end, move }
        let index: Int
        let kind: Kind
        let originStart: Int
        let originEnd: Int
        var currentStart: Int
        var currentEnd: Int
    }

    private static let timelineSpace = "schedule-timeline-space"
    private var entries: [ScheduleEntry] { document.policy.schedule }
    private var barHeight: CGFloat { compact ? 20 : 26 }

    var body: some View {
        let _ = locale.resolved
        VStack(alignment: .leading, spacing: compact ? 10 : 13) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Text(tr("24 小时昼夜生态时间轴", "24-Hour Circadian Schedule"))
                        .font(DesignType.heading)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(tr("支持跨天时段 · 拖动时段条或边缘手柄按 15 分钟微调",
                            "Overnight supported · Drag bars or handles in 15-min steps"))
                        .font(DesignType.caption)
                        .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                }

                timeline

                HStack(spacing: 12) {
                    ForEach(Mode.allCases) { mode in
                        HStack(spacing: 5) {
                            Circle().fill(mode.accent(scheme)).frame(width: 6.5, height: 6.5)
                            Text(mode.title)
                        }
                        .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                    }
                    Spacer()
                    Text(tr("首条匹配规则生效", "First matching rule applies")).foregroundStyle(InterfaceTint.mutedLabel(scheme))
                }
                .font(.system(size: 11))
            }
            .modifier(PanelSurface(padding: compact ? 13 : 17, radius: 18))

            HStack {
                Text(tr("时段规则列表", "Schedule Rules")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    let next = entries.count
                    document.policy.schedule.append(ScheduleEntry(start: "08:00", end: "18:00", mode: "auto"))
                    focus(next)
                } label: {
                    Label(tr("添加时段", "Add Rule"), systemImage: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 4)

            if !entries.isEmpty {
                VStack(spacing: 4) {
                    ForEach(entries.indices, id: \.self) { index in
                        rule(index).id(index)
                    }
                }
                .modifier(PanelSurface(padding: 6, radius: 18))
            }
        }
        .onDisappear { updateCursor(nil) }
    }

    private enum Mode: String, CaseIterable, Identifiable {
        case auto, profile, fixed, steps
        var id: Self { self }
        var title: String {
            switch self {
            case .auto: return tr("系统自动", "System Auto")
            case .profile: return tr("指定策略", "Profile")
            case .fixed: return tr("固定转速", "Fixed RPM")
            case .steps: return tr("定时曲线", "Custom Curve")
            }
        }
        func accent(_ scheme: ColorScheme) -> Color {
            switch self {
            case .auto: return InterfaceTint.accent(scheme)
            case .profile: return InterfaceTint.mint(scheme)
            case .fixed: return ThermalBand.warm.color(scheme)
            case .steps: return InterfaceTint.alternate(scheme)
            }
        }
        init(_ entry: ScheduleEntry) {
            let raw = entry.mode?.lowercased()
            if raw == "auto" { self = .auto }
            else if raw == "fixed" { self = .fixed }
            else if entry.curve != nil { self = .steps }
            else { self = .profile }
        }
    }

    private func displayedTimes(for index: Int) -> (start: Int, end: Int)? {
        if let drag = activeDrag, drag.index == index {
            return (drag.currentStart, drag.currentEnd)
        }
        guard entries.indices.contains(index),
              let start = parseClock(entries[index].start),
              let end = parseClock(entries[index].end) else { return nil }
        return (start, end)
    }

    private var timeline: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let minute = minutesOfDay(context.date)
            let active = entries.firstIndex { entry in
                guard let start = parseClock(entry.start), let end = parseClock(entry.end) else { return false }
                return timeInRange(minute, start: start, end: end)
            }
            let lane: CGFloat = compact ? 27 : 33
            let headerHeight: CGFloat = 50
            let lanesHeight = lane * CGFloat(max(1, entries.count))

            GeometryReader { proxy in
                let width = max(1, proxy.size.width - 28)
                ZStack(alignment: .topLeading) {
                    // Circadian day/night atmospheric backdrop
                    circadianBackdrop
                        .frame(width: proxy.size.width, height: headerHeight + lanesHeight + 10)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.35 : 0.065), lineWidth: 0.75)
                        }

                    // 3-hour subtle vertical grid lines + 6-hour ruler icons
                    ForEach([0, 180, 360, 540, 720, 900, 1080, 1260, 1440], id: \.self) { tick in
                        let x = xPosition(tick, width: width)
                        let major = tick.isMultiple(of: 360)
                        if major {
                            VStack(spacing: 2) {
                                Image(systemName: tick == 720 ? "sun.max" : tick == 360 ? "sunrise" :
                                    tick == 1080 ? "sunset" : "moon")
                                    .font(.system(size: 10))
                                Text(String(format: "%02d", tick / 60))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                            .position(x: x, y: 16)
                        } else {
                            Text(String(format: "%02d", tick / 60))
                                .font(.system(size: 10.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(InterfaceTint.mutedLabel(scheme).opacity(0.75))
                                .position(x: x, y: 22)
                        }
                        Rectangle()
                            .fill(.primary.opacity(major ? 0.08 : 0.035))
                            .frame(width: 1, height: lanesHeight)
                            .position(x: x, y: headerHeight + lanesHeight / 2)
                    }

                    // Schedule Lanes
                    ForEach(entries.indices, id: \.self) { index in
                        if let times = displayedTimes(for: index) {
                            let y = headerHeight + 5 + lane * CGFloat(index)
                            let isDraggingThis = activeDrag?.index == index
                            let highlighted = focused == index || active == index || isDraggingThis
                            let normalizedEnd = (times.end == 0 && times.start > 0) ? 1440 : times.end
                            let segments = ScheduleTimeline.segments(start: times.start, end: normalizedEnd)
                            let overnight = ScheduleTimeline.isOvernight(start: times.start, end: normalizedEnd)

                            // Stable full-lane host container per rule so moving or splitting across midnight
                            // stays strictly within bounds and never tears down the active DragGesture.
                            ZStack(alignment: .leading) {
                                ForEach(Array(segments.enumerated()), id: \.offset) { segIdx, segment in
                                    let roundLeading = !overnight || segIdx == 0
                                    let roundTrailing = !overnight || segIdx == segments.count - 1
                                    segmentVisual(
                                        index,
                                        span: segment,
                                        width: width,
                                        highlighted: highlighted,
                                        roundLeading: roundLeading,
                                        roundTrailing: roundTrailing,
                                        showsWrapCue: overnight && segIdx == 0
                                    )
                                    .onTapGesture { focus(index) }
                                    .onHover { hovering in
                                        if activeDrag == nil { updateCursor(hovering ? .openHand : nil) }
                                    }
                                    .padding(.leading, xPosition(segment.lowerBound, width: width))
                                }
                            }
                            .frame(width: proxy.size.width, height: barHeight, alignment: .leading)
                            .position(x: proxy.size.width / 2, y: y + barHeight / 2)
                            .gesture(
                                DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.timelineSpace))
                                    .onChanged { event in
                                        guard document.policy.schedule.indices.contains(index) else { return }
                                        if activeDrag == nil {
                                            let hitMin = (event.startLocation.x - 14) * 1440 / width
                                            guard segments.contains(where: {
                                                hitMin >= Double($0.lowerBound) - 10 && hitMin <= Double($0.upperBound) + 10
                                            }) else { return }
                                            activeDrag = ActiveDrag(
                                                index: index, kind: .move,
                                                originStart: times.start, originEnd: normalizedEnd,
                                                currentStart: times.start, currentEnd: normalizedEnd
                                            )
                                            focused = index
                                            updateCursor(.closedHand)
                                        }
                                        guard var drag = activeDrag else { return }
                                        let rawDelta = Int((event.translation.width * 1440 / width / 15).rounded()) * 15
                                        let moved = ScheduleTimeline.moved(
                                            originStart: drag.originStart,
                                            originEnd: drag.originEnd,
                                            deltaMinutes: rawDelta
                                        )
                                        if drag.currentStart != moved.start || drag.currentEnd != moved.end {
                                            drag.currentStart = moved.start
                                            drag.currentEnd = moved.end
                                            activeDrag = drag
                                        }
                                    }
                                    .onEnded { _ in
                                        commitDrag()
                                    }
                            )

                            let left = xPosition(times.start, width: width)
                            let right = xPosition(normalizedEnd, width: width)
                            handle(index, start: true, startMin: times.start, endMin: normalizedEnd, width: width)
                                .position(x: left, y: y + barHeight / 2)
                            handle(index, start: false, startMin: times.start, endMin: normalizedEnd, width: width)
                                .position(x: times.start == normalizedEnd ? min(width + 14, right + 8) : right, y: y + barHeight / 2)
                        }
                    }

                    // Glowing "Now" Indicator Needle + Floating Clock Pill (clear of ruler ticks)
                    let nowX = xPosition(minute, width: width)
                    let hotColor = ThermalBand.hot.color(scheme)
                    Rectangle()
                        .fill(hotColor)
                        .frame(width: 1.5, height: lanesHeight + 4)
                        .position(x: nowX, y: headerHeight + lanesHeight / 2)
                        .allowsHitTesting(false)
                    Text("\(tr("现在", "Now")) \(ScheduleTimeline.clock(minute))")
                        .font(.system(size: 10.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(hotColor, in: Capsule())
                        .overlay { Capsule().strokeBorder(InterfaceTint.cardSurface(scheme), lineWidth: 1.5) }
                        .shadow(color: hotColor.opacity(0.35), radius: 5, y: 2)
                        .position(x: min(width - 20, max(36, nowX)), y: headerHeight - 8)
                        .allowsHitTesting(false)

                    // Floating Drag Time Tooltip
                    if let drag = activeDrag {
                        let anchorMin = drag.kind == .end ? drag.currentEnd : drag.currentStart
                        let ax = xPosition(anchorMin, width: width)
                        let ay = max(14, headerHeight + 4 + lane * CGFloat(drag.index) - 14)
                        let isOvernight = ScheduleTimeline.isOvernight(start: drag.currentStart, end: drag.currentEnd)
                        let endLabel = isOvernight
                            ? "\(tr("次日 ", "+1d "))\(ScheduleTimeline.clock(drag.currentEnd))"
                            : ScheduleTimeline.clock(drag.currentEnd)
                        let pillText: String = {
                            if drag.kind == .move || isOvernight {
                                return "\(ScheduleTimeline.clock(drag.currentStart)) – \(endLabel)"
                            }
                            return ScheduleTimeline.clock(anchorMin)
                        }()
                        Text(pillText)
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(InterfaceTint.cardSurface(scheme).opacity(0.96), in: Capsule())
                            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75) }
                            .shadow(color: Color.black.opacity(0.16), radius: 8, y: 3)
                            .position(x: min(width - 54, max(64, ax)), y: ay)
                            .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: Self.timelineSpace)
            }
            .frame(height: headerHeight + lanesHeight + 10)
        }
        .accessibilityLabel(tr("24 小时时间轴", "24-hour schedule timeline"))
    }

    private var circadianBackdrop: some View {
        let dark = scheme == .dark
        return LinearGradient(
            stops: [
                .init(color: InterfaceTint.accent(scheme).opacity(dark ? 0.14 : 0.08), location: 0.0),
                .init(color: InterfaceTint.accent(scheme).opacity(dark ? 0.06 : 0.035), location: 0.23),
                .init(color: InterfaceTint.cardSurface(scheme).opacity(dark ? 0.22 : 0.58), location: 0.48),
                .init(color: ThermalBand.warm.color(scheme).opacity(dark ? 0.08 : 0.05), location: 0.76),
                .init(color: InterfaceTint.accent(scheme).opacity(dark ? 0.14 : 0.08), location: 1.0),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private func xPosition(_ minute: Int, width: CGFloat) -> CGFloat { 14 + width * CGFloat(minute) / 1440 }

    private func segmentVisual(
        _ index: Int,
        span: Range<Int>,
        width: CGFloat,
        highlighted: Bool,
        roundLeading: Bool,
        roundTrailing: Bool,
        showsWrapCue: Bool
    ) -> some View {
        let mode = Mode(entries[index])
        let color = mode.accent(scheme)
        let spanWidth = max(12, CGFloat(span.count) * width / 1440)
        let shape = SegmentBarShape(radius: 9, roundLeading: roundLeading, roundTrailing: roundTrailing)

        return ZStack {
            shape
                .fill(solid ? InterfaceTint.cardSurface(scheme) : color.opacity(scheme == .dark ? 0.22 : 0.15))
            shape
                .strokeBorder(
                    color.opacity(highlighted || contrast == .increased || solid ? 0.92 : 0.45),
                    lineWidth: highlighted ? 1.4 : 0.85
                )
            if spanWidth >= 56 {
                let label = mode == .fixed && spanWidth < 92 ? compactRPM(entries[index].rpm) : shortLabel(index)
                HStack(spacing: 3) {
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                        .lineLimit(1)
                    if showsWrapCue && spanWidth >= 78 {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(color.opacity(0.8))
                    }
                }
                .padding(.horizontal, 10)
            }
        }
        .frame(width: spanWidth, height: barHeight)
        .shadow(color: highlighted ? color.opacity(0.20) : .clear, radius: 6, y: 2)
        .contentShape(shape)
        .accessibilityLabel(tr("时段 \(index + 1)，\(entries[index].start) 到 \(entries[index].end)，\(shortLabel(index))",
                               "Rule \(index + 1), \(entries[index].start) to \(entries[index].end), \(shortLabel(index))"))
        .help(tr("\(entries[index].start)–\(entries[index].end) · \(shortLabel(index))（可拖动整体平移或拖拽边缘手柄，支持跨天）",
                 "\(entries[index].start)–\(entries[index].end) · \(shortLabel(index)) (Drag bar or edges; supports overnight)"))
    }

    private func handle(_ index: Int, start: Bool, startMin: Int, endMin: Int, width: CGFloat) -> some View {
        let color = Mode(entries[index]).accent(scheme)
        return Capsule()
            .fill(color.opacity(0.88))
            .frame(width: 2.5, height: 12)
            .frame(width: 18, height: barHeight + 4)
            .contentShape(Rectangle())
            .onHover { hovering in
                if activeDrag == nil { updateCursor(hovering ? .resizeLeftRight : nil) }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.timelineSpace))
                    .onChanged { event in
                        guard document.policy.schedule.indices.contains(index) else { return }
                        if activeDrag == nil {
                            activeDrag = ActiveDrag(
                                index: index,
                                kind: start ? .start : .end,
                                originStart: startMin,
                                originEnd: endMin,
                                currentStart: startMin,
                                currentEnd: endMin
                            )
                            focused = index
                            updateCursor(.resizeLeftRight)
                        }
                        guard var drag = activeDrag else { return }
                        let targetMinute = Int(((event.location.x - 14) * 1440 / width).rounded())
                        let resized = ScheduleTimeline.resized(
                            originStart: drag.originStart,
                            originEnd: drag.originEnd,
                            draggingStart: start,
                            targetMinute: targetMinute
                        )
                        if drag.currentStart != resized.start || drag.currentEnd != resized.end {
                            drag.currentStart = resized.start
                            drag.currentEnd = resized.end
                            activeDrag = drag
                        }
                    }
                    .onEnded { _ in
                        commitDrag()
                    }
            )
            .accessibilityHidden(true)
    }

    private func commitDrag() {
        defer {
            activeDrag = nil
            updateCursor(nil)
        }
        guard let drag = activeDrag, document.policy.schedule.indices.contains(drag.index) else { return }
        document.policy.schedule[drag.index].start = ScheduleTimeline.clock(drag.currentStart)
        document.policy.schedule[drag.index].end = ScheduleTimeline.clock(drag.currentEnd)
    }

    private func updateCursor(_ next: NSCursor?) {
        guard activeCursor !== next else { return }
        if activeCursor != nil { NSCursor.pop() }
        activeCursor = next
        next?.push()
    }

    private func focus(_ index: Int) {
        focused = index
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { focusRule(index) }
        }
    }

    private func shortLabel(_ index: Int) -> String {
        let entry = entries[index]
        switch Mode(entry) {
        case .profile:
            if let profile = chosenProfile(entry) {
                return L.profileName(id: profile, label: document.policy.profiles[profile]?.label)
            }
            return tr("默认策略", "Default Profile")
        case .fixed: return "\(Int(entry.rpm ?? 0)) RPM"
        case let mode: return mode.title
        }
    }

    private func chosenProfile(_ entry: ScheduleEntry) -> String? {
        entry.profile ?? entry.mode.flatMap { mode in
            if document.policy.profiles[mode] != nil { return mode }
            return document.policy.profiles[mode.lowercased()] == nil ? nil : mode.lowercased()
        }
    }

    private func rule(_ index: Int) -> some View {
        let original = entries[index]
        let binding = Binding(get: { document.policy.schedule.indices.contains(index) ?
            document.policy.schedule[index] : original }, set: {
                if document.policy.schedule.indices.contains(index) { document.policy.schedule[index] = $0 }
            })
        let mode = Mode(original)
        let color = mode.accent(scheme)
        let isFocused = focused == index

        return HStack(spacing: 9) {
            Text(String(index + 1))
                .font(.system(size: 11, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(isFocused ? .white : InterfaceTint.telemetryLabel(scheme))
                .frame(width: 22, height: 22)
                .background(isFocused ? InterfaceTint.accent(scheme) : InterfaceTint.cardSubtle(scheme), in: Circle())

            timeField(tr("开始", "Start"), binding.start)
            Text("–").foregroundStyle(InterfaceTint.mutedLabel(scheme))
            timeField(tr("结束", "End"), binding.end)
            if let s = parseClock(original.start), let e = parseClock(original.end),
               ScheduleTimeline.isOvernight(start: s, end: e) {
                Text(tr("跨天", "+1d"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(InterfaceTint.accent(scheme))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(InterfaceTint.accent(scheme).opacity(scheme == .dark ? 0.16 : 0.10), in: Capsule())
                    .help(tr("跨越午夜至次日 \(original.end)", "Spans midnight to next day \(original.end)"))
            }

            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Picker(tr("模式", "Mode"), selection: Binding(get: { Mode(binding.wrappedValue) }, set: {
                    let previous = binding.wrappedValue
                    binding.wrappedValue.mode = $0 == .steps ? "curve" : $0.rawValue
                    binding.wrappedValue.rpm = $0 == .fixed ? previous.rpm ?? 3200 : nil
                    binding.wrappedValue.profile = $0 == .profile ? chosenProfile(previous) : nil
                    binding.wrappedValue.curve = $0 == .steps ? previous.curve ?? [
                        StepPoint(temp: 58, rpm: 2317), StepPoint(temp: 88, rpm: 5700)] : nil
                })) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: locale.resolved == .en ? 114 : 98)
            }

            if mode == .profile {
                Picker(tr("时段策略", "Rule Profile"), selection: Binding(get: { chosenProfile(binding.wrappedValue) ?? "" }, set: {
                    binding.wrappedValue.mode = "profile"
                    binding.wrappedValue.profile = $0.isEmpty ? nil : $0
                })) {
                    Text(tr("默认策略", "Default Profile")).tag("")
                    let orderedProfiles = builtinFanProfileOrder.filter { document.policy.profiles[$0] != nil } +
                        document.policy.profiles.keys.filter { !builtinFanProfileOrder.contains($0) }.sorted()
                    ForEach(orderedProfiles, id: \.self) {
                        Text(L.profileName(id: $0, label: document.policy.profiles[$0]?.label)).tag($0)
                    }
                }.labelsHidden().frame(maxWidth: 128)
            } else if mode == .fixed {
                HStack(spacing: 4) {
                    TextField("RPM", value: Binding(get: { binding.wrappedValue.rpm ?? 3200 },
                        set: { binding.wrappedValue.rpm = min(20000, max(0, $0)) }), format: .number.grouping(.never))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .frame(width: 52)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(InterfaceTint.cardSubtle(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityLabel(tr("固定转速", "Fixed RPM"))
                    Text("RPM").font(.system(size: 10.5)).foregroundStyle(InterfaceTint.mutedLabel(scheme))
                }
            } else if mode == .steps {
                Text(tr("\(original.curve?.count ?? 0) 个控制点", "\(original.curve?.count ?? 0) Points"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
            }

            Spacer(minLength: 0)

            ruleButton(tr("上移", "Move Up"), icon: "arrow.up", disabled: index == 0) { moveRule(index, index - 1) }
            ruleButton(tr("下移", "Move Down"), icon: "arrow.down", disabled: index + 1 == entries.count) { moveRule(index, index + 1) }
            ruleButton(tr("删除", "Delete"), icon: "trash") {
                document.policy.schedule.remove(at: index)
                focused = nil
            }
        }
        .controlSize(compact ? .small : .regular)
        .padding(.horizontal, 10).padding(.vertical, compact ? 7 : 8)
        .background {
            if isFocused && !solid {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(InterfaceTint.accent(scheme).opacity(scheme == .dark ? 0.14 : 0.09))
            }
        }
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(InterfaceTint.accent(scheme).opacity(contrast == .increased || solid ? 0.82 : 0.35),
                                  lineWidth: contrast == .increased ? 1 : 0.75)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = index }
    }

    private func timeField(_ label: String, _ value: Binding<String>) -> some View {
        TextField("HH:mm", text: value)
            .textFieldStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .frame(width: 54)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(InterfaceTint.cardSubtle(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.65)
            }
            .accessibilityLabel(label)
            .foregroundStyle(parseClock(value.wrappedValue) == nil ? Color.red : Color.primary)
    }

    private func ruleButton(_ label: String, icon: String, disabled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        ScheduleRuleActionButton(label: label, icon: icon, disabled: disabled, action: action)
    }

    private func moveRule(_ source: Int, _ destination: Int) {
        guard entries.indices.contains(source), entries.indices.contains(destination) else { return }
        document.policy.schedule.swapAt(source, destination)
        focused = destination
    }
}

private struct ScheduleRuleActionButton: View {
    let label: String
    let icon: String
    let disabled: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @ViewState private var hovered = false
    @ViewState private var cursorPushed = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(
                    disabled ? InterfaceTint.mutedLabel(scheme).opacity(0.35)
                        : (hovered ? Color.primary : InterfaceTint.telemetryLabel(scheme))
                )
                .frame(width: 25, height: 25)
                .background(
                    hovered && !disabled
                        ? InterfaceTint.cardSurface(scheme)
                        : InterfaceTint.cardSubtle(scheme),
                    in: Circle()
                )
                .overlay {
                    if hovered && !disabled {
                        Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                    }
                }
                .scaleEffect(hovered && !disabled ? 1.05 : 1.0)
                .animation(.easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
        .help(label)
        .onHover { isHovering in
            hovered = isHovering
            setCursor(isHovering && !disabled)
        }
        .onDisappear { setCursor(false) }
    }

    private func setCursor(_ active: Bool) {
        guard cursorPushed != active else { return }
        cursorPushed = active
        if active { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}
