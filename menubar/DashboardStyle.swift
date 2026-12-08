import AppKit
import SwiftUI

// Select the SwiftUI property wrapper when building without Xcode's macro plug-in.
typealias ViewState<Value> = SwiftUI.State<Value>

enum AppAppearance: String, CaseIterable, Identifiable {
    case light = "light"
    case dark = "dark"
    case system = "system"

    var id: String { rawValue }

    func displayTitle(in language: ResolvedLanguage) -> String {
        switch self {
        case .light: return tr("浅色", "Light", language: language)
        case .dark: return tr("深色", "Dark", language: language)
        case .system: return tr("跟随系统", "System", language: language)
        }
    }

    var symbol: String {
        switch self {
        case .light: return "sun.max"
        case .dark: return "moon"
        case .system: return "circle.lefthalf.filled"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

extension Notification.Name {
    static let appAppearanceDidChange = Notification.Name("MacFanCtl.appAppearanceDidChange")
}

final class AppTheme: ObservableObject {
    static let shared = AppTheme()
    static let storageKey = "ui.appearance.theme"

    @Published private(set) var selection: AppAppearance
    private let preferences: UserDefaults

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        self.selection = preferences.string(forKey: Self.storageKey)
            .flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    func setAppearance(_ appearance: AppAppearance) {
        guard appearance != selection else { return }
        selection = appearance
        preferences.set(appearance.rawValue, forKey: Self.storageKey)
        NotificationCenter.default.post(name: .appAppearanceDidChange, object: self)
    }
}

enum InterfaceTint {
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x38BDF8) : rgb(0x0EA5E9)
    }

    static func alternate(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x818CF8) : rgb(0x6366F1)
    }

    static func mint(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x2DD4BF) : rgb(0x14B8A6)
    }

    static func emerald(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x34D399) : rgb(0x10B981)
    }

    static func canvasBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x0F1219) : rgb(0xF2F5F9)
    }

    static func cardSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x181C26) : rgb(0xFFFFFF)
    }

    static func cardSubtle(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x141822) : rgb(0xECEFF5)
    }

    static func telemetryLabel(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0xCBD5E1) : rgb(0x334155)
    }

    static func mutedLabel(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x94A3B8) : rgb(0x556378)
    }

    static func rgb(_ value: UInt32, opacity: Double = 1) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
              blue: Double(value & 255) / 255, opacity: opacity)
    }
}

enum DesignType {
    static let brand = Font.system(size: 14, weight: .bold)
    static let heading = Font.system(size: 14, weight: .semibold)
    static let subhead = Font.system(size: 13, weight: .semibold)
    static let body = Font.system(size: 13, weight: .regular)
    static let control = Font.system(size: 12, weight: .semibold)
    static let caption = Font.system(size: 11, weight: .medium)
}

enum ThermalSpectrum {
    struct Palette {
        let label: String
        let primary: Color
        let secondary: Color
        let highlight: Color
        let ink: Color
        let primaryRGB: (Double, Double, Double)
        let secondaryRGB: (Double, Double, Double)
        let highlightRGB: (Double, Double, Double)
    }

    private struct Stop {
        let temp: Double
        let zh: String
        let en: String
        let c1: UInt32
        let c2: UInt32
        let c3: UInt32
        let inkLight: UInt32
        let inkDark: UInt32
    }

    private static let stops: [Stop] = [
        Stop(temp: 40, zh: "静息", en: "Idle", c1: 0x3B82F6, c2: 0x60A5FA, c3: 0xBAE6FD, inkLight: 0x0369A1, inkDark: 0x56CCF2),
        Stop(temp: 55, zh: "正常", en: "Normal", c1: 0x0EA5E9, c2: 0x14B8A6, c3: 0x99F6E4, inkLight: 0x0D766E, inkDark: 0x53DBC9),
        Stop(temp: 72, zh: "温热", en: "Warm", c1: 0xF59E0B, c2: 0xFB923C, c3: 0xFDE68A, inkLight: 0xB45309, inkDark: 0xFBBF24),
        Stop(temp: 85, zh: "高热", en: "Hot", c1: 0xEF4444, c2: 0xF97316, c3: 0xFCA5A5, inkLight: 0xB91C1C, inkDark: 0xFC8181),
        Stop(temp: 94, zh: "过热告警", en: "Critical", c1: 0xDC2626, c2: 0xF43F5E, c3: 0xFDA4AF, inkLight: 0xBE123C, inkDark: 0xFB7185),
    ]

    static func palette(for temperature: Double, scheme: ColorScheme) -> Palette {
        var index = 0
        for candidate in 0..<(stops.count - 1) where temperature >= stops[candidate].temp {
            index = candidate
        }
        let s0 = stops[index]
        let s1 = stops[min(stops.count - 1, index + 1)]
        let fraction = min(1, max(0, (temperature - s0.temp) / max(1, s1.temp - s0.temp)))
        let band: Stop
        if temperature >= 94 { band = stops[4] }
        else if temperature >= 85 { band = stops[3] }
        else if temperature >= 72 { band = stops[2] }
        else if temperature >= 55 { band = stops[1] }
        else { band = stops[0] }

        func blend(_ a: UInt32, _ b: UInt32) -> (Double, Double, Double) {
            let r = (Double((a >> 16) & 255) + (Double((b >> 16) & 255) - Double((a >> 16) & 255)) * fraction) / 255
            let g = (Double((a >> 8) & 255) + (Double((b >> 8) & 255) - Double((a >> 8) & 255)) * fraction) / 255
            let bl = (Double(a & 255) + (Double(b & 255) - Double(a & 255)) * fraction) / 255
            return (r, g, bl)
        }

        let p = blend(s0.c1, s1.c1)
        let s = blend(s0.c2, s1.c2)
        let h = blend(s0.c3, s1.c3)
        let ink = blend(scheme == .dark ? s0.inkDark : s0.inkLight, scheme == .dark ? s1.inkDark : s1.inkLight)

        return Palette(
            label: tr(band.zh, band.en),
            primary: Color(red: p.0, green: p.1, blue: p.2),
            secondary: Color(red: s.0, green: s.1, blue: s.2),
            highlight: Color(red: h.0, green: h.1, blue: h.2),
            ink: Color(red: ink.0, green: ink.1, blue: ink.2),
            primaryRGB: p,
            secondaryRGB: s,
            highlightRGB: h
        )
    }
}

enum ThermalBand: Int, Comparable {
    case cool, normal, warm, hot, emergency

    init(_ temperature: Double) {
        self = temperature >= 85 ? .hot : temperature >= 72 ? .warm : temperature >= 55 ? .normal : .cool
    }

    init(status: StatusSnapshot?, system: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) {
        if status?.mode == "emergency" || status?.thermalState == "emergency" || system == .critical {
            self = .emergency
        } else {
            let local = ThermalBand(peakTemperature(status) ?? 0)
            self = system == .serious ? max(.hot, local) : system == .fair ? max(.warm, local) : local
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        let zh = ["静息", "正常", "温热", "高热", "过热告警"]
        let en = ["Idle", "Normal", "Warm", "Hot", "Critical"]
        return tr(zh[rawValue], en[rawValue])
    }

    func color(_ scheme: ColorScheme) -> Color {
        let light: [UInt32] = [0x0369A1, 0x0D766E, 0xB45309, 0xB91C1C, 0xBE123C]
        let dark: [UInt32] = [0x56CCF2, 0x53DBC9, 0xFBBF24, 0xFC8181, 0xFB7185]
        let value = (scheme == .dark ? dark : light)[rawValue]
        return InterfaceTint.rgb(value)
    }
}

func noiseDescription(_ rpm: Double) -> String {
    switch rpm {
    case ..<1000: return tr("停转静默", "Silent (Off)")
    case ..<2400: return tr("几乎静音", "Whisper Quiet")
    case ..<3200: return tr("轻柔耳语", "Very Quiet")
    case ..<4200: return tr("轻风拂过", "Gentle Breeze")
    case ..<5400: return tr("明显风声", "Audible")
    default: return tr("强劲全速", "Full Blast")
    }
}

func temperatureText(_ value: Double?) -> String {
    value.map { String(format: "%.1f°", $0) } ?? "—"
}

func peakTemperature(_ status: StatusSnapshot?) -> Double? {
    guard let status else { return nil }
    let cpu = status.cpuReadings?.map(\.value).max()
    let gpu = status.gpuReadings?.map(\.value).max()
    return [cpu, gpu].compactMap { $0 }.max()
        ?? [status.tempOverall, status.tempCPU, status.tempGPU].compactMap { $0 }.max()
}

func countdownText(_ seconds: Double) -> String {
    let remainder = max(0, Int(ceil(seconds)))
    if remainder >= 3600 {
        return String(format: "%d:%02d:%02d", remainder / 3600, remainder / 60 % 60, remainder % 60)
    }
    return String(format: "%02d:%02d", remainder / 60, remainder % 60)
}

struct DownshiftReadout: View {
    let remaining: Double
    var compact = false
    @ObservedObject private var locale = AppLocale.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let _ = locale.resolved
        let color = ThermalBand.warm.color(scheme)
        let full = tr("降档确认 \(countdownText(remaining))", "Hold \(countdownText(remaining))")
        Label(compact ? countdownText(remaining) : full, systemImage: "timer")
            .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3.5)
            .background(color.opacity(scheme == .dark ? 0.16 : 0.11), in: Capsule())
            .accessibilityLabel(full)
            .help(tr("降档确认倒计时", "Downshift Hold Countdown"))
    }
}

let chipName: String = {
    var size = 0
    guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else {
        return "Apple Silicon"
    }
    var bytes = [CChar](repeating: 0, count: size)
    guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return "Apple Silicon" }
    let name = String(cString: bytes).trimmingCharacters(in: .whitespacesAndNewlines)
    return name.hasPrefix("Apple ") ? name : "Apple Silicon"
}()

struct DashboardCanvas: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            InterfaceTint.canvasBackground(scheme)
            if !solid && contrast == .standard {
                RadialGradient(
                    colors: [
                        InterfaceTint.accent(scheme).opacity(scheme == .dark ? 0.08 : 0.06),
                        .clear
                    ],
                    center: UnitPoint(x: 0.14, y: 0.04),
                    startRadius: 10,
                    endRadius: 560
                )
                RadialGradient(
                    colors: [
                        InterfaceTint.alternate(scheme).opacity(scheme == .dark ? 0.06 : 0.045),
                        .clear
                    ],
                    center: UnitPoint(x: 0.90, y: 0.95),
                    startRadius: 10,
                    endRadius: 500
                )
            }
        }.ignoresSafeArea().accessibilityHidden(true)
    }
}

struct PanelSurface: ViewModifier {
    var padding: CGFloat = 14
    var radius: CGFloat = 18
    var tint: Color? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(InterfaceTint.cardSurface(scheme).opacity(solid ? 1 : (scheme == .dark ? 0.92 : 0.94)))
                    if !solid, contrast == .standard, let tint {
                        shape.fill(LinearGradient(colors: [tint.opacity(scheme == .dark ? 0.14 : 0.09), .clear],
                                                  startPoint: .topLeading, endPoint: .trailing))
                    }
                }
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.28 : 0.045), radius: 14, x: 0, y: 6)
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.15 : 0.025), radius: 2, x: 0, y: 1)
            }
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
                            colors: [Color.white.opacity(scheme == .dark ? 0.08 : 0.95), .clear],
                            startPoint: .top, endPoint: .center
                        ),
                        lineWidth: 0.8
                    )
                    .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func instrumentPanel() -> some View { modifier(PanelSurface()) }

    func glassControl() -> some View { modifier(GlassControlStyle()) }

    func precisionInput(width: CGFloat? = nil, alignment: TextAlignment = .trailing) -> some View {
        modifier(PrecisionInputModifier(width: width, alignment: alignment))
    }
}

struct PrecisionInputModifier: ViewModifier {
    var width: CGFloat? = nil
    var alignment: TextAlignment = .trailing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, weight: .semibold))
            .monospacedDigit()
            .multilineTextAlignment(alignment)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(width: width)
            .background(InterfaceTint.cardSubtle(scheme),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        contrast == .increased
                            ? Color.primary.opacity(0.45)
                            : (scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.075)),
                        lineWidth: 0.75
                    )
            }
    }
}

private struct GlassControlStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), !solid, contrast == .standard {
            content.buttonStyle(FloatingGlassButton())
        } else {
            content.buttonStyle(.bordered)
        }
        #else
        content.buttonStyle(.bordered)
        #endif
    }
}

#if compiler(>=6.2)
@available(macOS 26, *)
private struct FloatingGlassButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.65))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .frame(minHeight: 24)
            .background {
                Capsule().fill(Color(nsColor: .controlBackgroundColor).opacity(configuration.isPressed ? 0.84 : 0.46))
            }
            .glassEffect(.regular.interactive(), in: .capsule)
    }
}
#endif

struct GlassControlGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), !solid, contrast == .standard {
            GlassEffectContainer(spacing: 7, content: content)
        } else { content() }
        #else
        content()
        #endif
    }
}

struct TelemetryRing: View {
    let fraction: Double?
    let color: Color
    var marker: Double? = nil
    var stroke: CGFloat = 3.5
    var sweep = 1.0
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let start = sweep == 1 ? -90.0 : 135.0
        let line = StrokeStyle(lineWidth: stroke, lineCap: .round)
        ZStack {
            Circle().trim(from: 0, to: sweep)
                .stroke(.primary.opacity(contrast == .increased ? 0.32 : 0.10), style: line)
                .rotationEffect(.degrees(start))
            if let fraction, fraction > 0 {
                Circle().trim(from: 0, to: sweep * min(1, fraction))
                    .stroke(color, style: line)
                    .rotationEffect(.degrees(start))
            }
            if let marker {
                GeometryReader { geometry in
                    let angle = (start + 360 * sweep * min(1, max(0, marker))) * .pi / 180
                    let radius = min(geometry.size.width, geometry.size.height) / 2
                    Circle()
                        .fill(Color.primary)
                        .frame(width: stroke + 2, height: stroke + 2)
                        .position(x: geometry.size.width / 2 + radius * cos(angle),
                                  y: geometry.size.height / 2 + radius * sin(angle))
                }
            }
        }
        .padding(stroke / 2 + 1)
        .accessibilityHidden(true)
    }
}

struct ThermalTag: View {
    let band: ThermalBand
    var temperature: Double? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let color = temperature.map { ThermalSpectrum.palette(for: $0, scheme: scheme).ink } ?? band.color(scheme)
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 5.5, height: 5.5).accessibilityHidden(true)
            Text(band.title).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(color.opacity(contrast == .increased ? 0.16 : 0.11), in: Capsule())
    }
}

struct InstrumentSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: Content

    init(_ title: String, _ symbol: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(.secondary)
            }
            .font(.system(size: 13.5, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
            content
        }.instrumentPanel()
    }
}

struct ConnectionIndicator: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject private var locale = AppLocale.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let _ = locale.resolved
        let stale = !model.online && model.connectionKind == .stale
        let color: Color = model.online ? InterfaceTint.emerald(scheme)
            : (stale ? ThermalBand.warm.color(scheme) : InterfaceTint.mutedLabel(scheme))
        let label = model.online ? tr("运行中", "Running") : (stale ? tr("数据过期", "Stale Data") : tr("未连接", "Offline"))
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(DesignType.control)
                .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
        }
        .help(model.connection)
        .accessibilityElement(children: .combine)
    }
}

struct BreathingStatusPill: View {
    @ObservedObject var model: DashboardModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ConnectionIndicator(model: model)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(InterfaceTint.cardSurface(scheme).opacity(scheme == .dark ? 0.90 : 0.92), in: Capsule())
            .overlay {
                Capsule().strokeBorder(
                    contrast == .increased ? Color.primary.opacity(0.5)
                        : (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.065)),
                    lineWidth: 0.75
                )
            }
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.04), radius: 6, y: 2)
    }
}

struct PearlActionPill: View {
    let title: String
    let symbol: String
    var highlighted = false
    var disabled = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var hovered = false
    @ViewState private var cursorPushed = false

    var body: some View {
        let accent = InterfaceTint.accent(scheme)
        Button(action: action) {
            HStack(spacing: 5.5) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(highlighted ? accent : (disabled ? Color.secondary.opacity(0.55) : Color.primary))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background {
                Capsule()
                    .fill(
                        highlighted
                            ? accent.opacity(scheme == .dark ? 0.16 : 0.11)
                            : InterfaceTint.cardSurface(scheme).opacity(hovered && !disabled ? 1 : (scheme == .dark ? 0.90 : 0.94))
                    )
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : (hovered ? 0.08 : 0.04)), radius: hovered ? 8 : 5, y: 2)
            }
            .overlay {
                Capsule().strokeBorder(
                    highlighted ? accent.opacity(0.32)
                        : (contrast == .increased ? Color.primary.opacity(0.55)
                            : (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.065))),
                    lineWidth: 0.75
                )
            }
            .scaleEffect(hovered && !disabled ? 1.015 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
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

struct CircularIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 30
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewState private var hovered = false
    @ViewState private var cursorPushed = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.43, weight: .medium))
                .foregroundStyle(hovered ? Color.primary : InterfaceTint.telemetryLabel(scheme))
                .frame(width: size, height: size)
                .background(InterfaceTint.cardSurface(scheme).opacity(hovered ? 1 : (scheme == .dark ? 0.90 : 0.94)), in: Circle())
                .overlay {
                    Circle().strokeBorder(
                        contrast == .increased ? Color.primary.opacity(0.55)
                            : (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.065)),
                        lineWidth: 0.75
                    )
                }
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : (hovered ? 0.09 : 0.04)), radius: hovered ? 8 : 5, y: 2)
                .scaleEffect(hovered ? 1.04 : 1.0)
                .animation(.easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
        .onHover { isHovering in
            hovered = isHovering
            setCursor(isHovering)
        }
        .onDisappear { setCursor(false) }
    }

    private func setCursor(_ active: Bool) {
        guard cursorPushed != active else { return }
        cursorPushed = active
        if active { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    }
}

struct SpringSegmentedTabs<Item: Hashable>: View {
    struct Option: Identifiable {
        let value: Item
        let title: String
        var symbol: String? = nil
        var id: Item { value }
    }

    let options: [Option]
    @Binding var selection: Item
    var height: CGFloat = 34
    var horizontalPadding: CGFloat = 12
    @Namespace private var namespace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hoveredValue: Item?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let active = option.value == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78)) {
                        selection = option.value
                    }
                } label: {
                    HStack(spacing: 5.5) {
                        if let symbol = option.symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? InterfaceTint.accent(scheme) : InterfaceTint.telemetryLabel(scheme))
                        }
                        Text(option.title)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Color.primary : (hoveredValue == option.value ? Color.primary : InterfaceTint.telemetryLabel(scheme)))
                    }
                    .padding(.horizontal, horizontalPadding)
                    .frame(height: height - 6)
                    .background {
                        if active {
                            Capsule()
                                .fill(InterfaceTint.cardSurface(scheme).opacity(scheme == .dark ? 0.96 : 1))
                                .overlay {
                                    Capsule().strokeBorder(
                                        contrast == .increased ? Color.primary.opacity(0.55)
                                            : (scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06)),
                                        lineWidth: 0.75
                                    )
                                }
                                .shadow(color: Color.black.opacity(scheme == .dark ? 0.32 : 0.08), radius: 6, y: 2)
                                .matchedGeometryEffect(id: "spring-tab-pill", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovering in hoveredValue = hovering ? option.value : (hoveredValue == option.value ? nil : hoveredValue) }
            }
        }
        .padding(3)
        .frame(height: height)
        .background {
            Capsule()
                .fill(scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.72))
                .overlay {
                    Capsule().strokeBorder(
                        contrast == .increased ? Color.primary.opacity(0.5)
                            : (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.065)),
                        lineWidth: 0.75
                    )
                }
        }
    }
}

struct PulseOutline: View {
    let color: Color
    var radius: CGFloat = 11
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: reduceMotion)) { time in
            let pulse = reduceMotion ? 1 : 0.76 + 0.23 * sin(time.date.timeIntervalSinceReferenceDate * 3.4)
            RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(color.opacity(pulse), lineWidth: 1.5)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct PolicySaveBar: View {
    @ObservedObject var model: DashboardModel
    let activate: String?
    @ObservedObject private var locale = AppLocale.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let _ = locale.resolved
        HStack(spacing: 10) {
            Label(tr("有未保存修改", "Unsaved Changes"), systemImage: "pencil.line")
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button(tr("放弃", "Discard")) { model.discardPolicyChanges() }
                .buttonStyle(.bordered).controlSize(.small).disabled(model.busy)
            Button(activate == nil ? tr("保存定时", "Save Schedule") : tr("仅保存", "Save")) { model.savePolicy() }
                .buttonStyle(.bordered).controlSize(.small).disabled(!model.online || model.busy)
            if let activate {
                Button(tr("保存并立即启用", "Save & Activate")) { model.savePolicy(activate: activate) }
                    .buttonStyle(.borderedProminent).controlSize(.small).disabled(!model.online || model.busy)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .frame(maxWidth: 500)
        .background { surface }
        .overlay { Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.55 : 0.11), lineWidth: 0.75) }
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.45 : 0.12), radius: 18, y: 6)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var surface: some View {
        if solid {
            Capsule().fill(InterfaceTint.cardSurface(scheme))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                Capsule().fill(InterfaceTint.cardSurface(scheme).opacity(0.88)).glassEffect(in: .capsule)
            } else {
                WindowMaterial(material: .hudWindow).clipShape(Capsule())
            }
            #else
            WindowMaterial(material: .hudWindow).clipShape(Capsule())
            #endif
        }
    }
}

struct WindowMaterial: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .withinWindow
        view.state = .active
        view.material = material
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) { view.material = material }
}
