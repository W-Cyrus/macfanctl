import Combine
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case en = "en"

    var id: String { rawValue }

    func displayTitle(in language: ResolvedLanguage) -> String {
        switch self {
        case .system: return tr("跟随系统", "Follow System", language: language)
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

enum ResolvedLanguage: Equatable {
    case zhHans
    case en
}

extension Notification.Name {
    static let appLanguageDidChange = Notification.Name("MacFanCtl.appLanguageDidChange")
}

final class AppLocale: ObservableObject {
    static let shared = AppLocale()
    static let storageKey = "ui.appearance.language"

    @Published private(set) var selection: AppLanguage
    @Published private(set) var resolved: ResolvedLanguage
    private let preferences: UserDefaults

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        let stored = preferences.string(forKey: Self.storageKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
        self.selection = stored
        self.resolved = Self.resolve(stored)
    }

    func setLanguage(_ language: AppLanguage) {
        let nextResolved = Self.resolve(language)
        guard language != selection || nextResolved != resolved else { return }
        selection = language
        resolved = nextResolved
        preferences.set(language.rawValue, forKey: Self.storageKey)
        NotificationCenter.default.post(name: .appLanguageDidChange, object: self)
    }

    static func resolve(
        _ selection: AppLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        switch selection {
        case .zhHans: return .zhHans
        case .en: return .en
        case .system:
            let first = preferredLanguages.first?.lowercased() ?? "zh"
            return first.hasPrefix("zh") ? .zhHans : .en
        }
    }
}

func tr(_ zh: String, _ en: String, language: ResolvedLanguage = AppLocale.shared.resolved) -> String {
    language == .en ? en : zh
}

enum L {
    private static let builtinDefaults: [String: (defaults: Set<String>, zh: String, en: String)] = [
        "quiet": (["静音优先", "静音省电", "quiet", "Quiet"], "静音优先", "Quiet"),
        "balanced": (["日常均衡", "均衡", "balanced", "Balanced"], "日常均衡", "Balanced"),
        "performance": (["性能释放", "性能", "performance", "Performance"], "性能释放", "Performance"),
        "sustained": (["持续高载", "持续高负载", "sustained", "Sustained"], "持续高载", "Sustained"),
        "max": (["全速散热", "满载散热", "满转", "全速", "max", "Max Cooling", "Full Speed"], "全速散热", "Max Cooling"),
    ]

    static func profileName(
        id: String,
        label: String?,
        language: ResolvedLanguage = AppLocale.shared.resolved
    ) -> String {
        if let entry = builtinDefaults[id] {
            let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty || entry.defaults.contains(trimmed) {
                return tr(entry.zh, entry.en, language: language)
            }
        }
        return label ?? id
    }

    static func modeLabel(
        status: StatusSnapshot,
        language: ResolvedLanguage = AppLocale.shared.resolved
    ) -> String {
        switch status.mode {
        case "emergency": return tr("紧急满转", "Emergency", language: language)
        case "auto": return tr("系统自动", "System Auto", language: language)
        case "fixed": return tr("固定转速", "Fixed RPM", language: language)
        case "profile":
            return status.effectiveStrategy == "linear"
                ? tr("曲线控制", "Linear Curve", language: language)
                : tr("阶梯控温", "Stepped", language: language)
        case "stopped": return tr("已停止", "Stopped", language: language)
        default: return status.modeLabel
        }
    }

    static func overrideLabel(
        _ raw: String?,
        language: ResolvedLanguage = AppLocale.shared.resolved
    ) -> String {
        switch raw {
        case nil, "", "临时接管", "Override":
            return tr("临时接管", "Override", language: language)
        case "极速散热", "Max Boost":
            return tr("极速散热", "Max Boost", language: language)
        case "专注静音", "Quiet Focus":
            return tr("专注静音", "Quiet Focus", language: language)
        case "手动定速", "Manual RPM":
            return tr("手动定速", "Manual RPM", language: language)
        default:
            return raw ?? tr("临时接管", "Override", language: language)
        }
    }
}
