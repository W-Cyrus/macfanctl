import SwiftUI

enum ProfileDraftName {
    static func normalizedLabel(_ name: String) -> String? {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...24).contains(label.count), !containsUnsafeScalars(label),
              label.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else { return nil }
        return label
    }

    static func uniqueID(for label: String, existing: Set<String>) -> String {
        let latin = label.applyingTransform(.toLatin, reverse: false) ?? label
        let folded = latin.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX")).lowercased()
        let slug = folded.replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let expanded = slug.isEmpty ? "custom" : "custom-\(slug)"
        let base = String(expanded.prefix(32)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if !existing.contains(base) { return base }
        var index = 2
        while true {
            let suffix = "-\(index)"
            let prefix = String(base.prefix(32 - suffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let id = prefix + suffix
            if !existing.contains(id) { return id }
            index += 1
        }
    }
}

struct ProfilesView: View {
    @ObservedObject var model: DashboardModel
    @Binding var document: PolicyDocument
    var compact: Bool
    @ObservedObject private var locale = AppLocale.shared
    @ViewState private var creating = false
    @ViewState private var newLabel = ""
    @ViewState private var showAdvanced = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var policy: FanPolicy { document.policy }
    private var ordered: [String] {
        builtinFanProfileOrder.filter { policy.profiles[$0] != nil } +
            policy.profiles.keys.filter { !builtinFanProfileOrder.contains($0) }.sorted()
    }

    var body: some View {
        let _ = locale.resolved
        if let id = model.selectedProfileID, let original = policy.profiles[id] {
            let binding = Binding(get: { document.policy.profiles[id] ?? original },
                                  set: { document.policy.profiles[id] = $0 })
            Group {
                if compact {
                    VStack(spacing: 11) {
                        compactList(id)
                        editor(id, profile: binding)
                    }
                } else {
                    HStack(alignment: .top, spacing: 13) {
                        profileList(id).frame(width: 210)
                        editor(id, profile: binding)
                    }
                }
            }.sheet(isPresented: $creating) { createSheet }
        }
    }

    private func compactList(_ selected: String) -> some View {
        HStack(spacing: 8) {
            Picker(tr("策略", "Profile"), selection: Binding(get: { selected }, set: { model.profileID = $0 })) {
                ForEach(ordered, id: \.self) { id in
                    Text(L.profileName(id: id, label: policy.profiles[id]?.label)).tag(id)
                }
            }.labelsHidden().frame(maxWidth: 195)
            defaultButton(selected)
            Spacer()
            addButton
        }.instrumentPanel()
    }

    private var missingBuiltins: [String] {
        builtinFanProfileOrder.filter { policy.profiles[$0] == nil }
    }

    private func profileList(_ selected: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("控温策略", "Fan Profiles"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                addButton
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)

            ForEach(ordered, id: \.self) { id in
                if let profile = policy.profiles[id] {
                    let active = model.effectiveActiveProfileID == id
                    let linear = (profile.control?.strategy ?? policy.strategy) == "linear"
                    let isSelected = selected == id
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                model.profileID = id
                            }
                        } label: {
                            HStack(spacing: 7) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(L.profileName(id: id, label: profile.label))
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    HStack(spacing: 5) {
                                        if active {
                                            Circle()
                                                .fill(InterfaceTint.emerald(scheme))
                                                .frame(width: 5.5, height: 5.5)
                                        }
                                        Text(linear ? tr("平滑曲线", "Linear Curve") : tr("阶梯控制", "Stepped"))
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                                    }
                                }
                                Spacer(minLength: 2)
                                CurveThumbnail(steps: profile.steps, linear: linear)
                                    .frame(width: 30, height: 18)
                                    .foregroundStyle(InterfaceTint.accent(scheme))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityHint(active ? tr("运行中", "Active") : "")

                        defaultButton(id)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 8)
                    .background(
                        isSelected && !solid
                            ? InterfaceTint.accent(scheme).opacity(scheme == .dark ? 0.15 : 0.10)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    InterfaceTint.accent(scheme).opacity(contrast == .increased || solid ? 0.80 : 0.34),
                                    lineWidth: contrast == .increased ? 1 : 0.75
                                )
                                .allowsHitTesting(false)
                        }
                    }
                }
            }

            if !missingBuiltins.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        for id in missingBuiltins {
                            if let preset = builtinFanProfiles[id] {
                                document.policy.profiles[id] = preset
                            }
                        }
                    }
                } label: {
                    Label(tr("补全 \(missingBuiltins.count) 套推荐预设", "Add \(missingBuiltins.count) Recommended"),
                          systemImage: "sparkles")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .modifier(PanelSurface(padding: 12, radius: 18))
    }

    private var addButton: some View {
        CircularIconButton(symbol: "plus", label: tr("新建策略", "New Profile"), size: 26) {
            newLabel = ""
            creating = true
        }
        .disabled(ordered.count >= 20)
    }

    private func defaultButton(_ id: String) -> some View {
        Button { document.policy.activeProfile = id } label: {
            Image(systemName: policy.activeProfile == id ? "star.fill" : "star")
                .font(.system(size: 11.5))
                .foregroundStyle(policy.activeProfile == id ? ThermalBand.warm.color(scheme) : InterfaceTint.mutedLabel(scheme))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(policy.activeProfile == id ? tr("默认策略", "Default Profile") : tr("设为默认策略", "Set as Default"))
        .help(policy.activeProfile == id ? tr("默认策略", "Default Profile") : tr("设为默认策略", "Set as Default"))
    }

    private var createSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("新建策略", "New Profile")).font(.headline)
            TextField(tr("策略名称", "Profile Name"), text: $newLabel).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(tr("取消", "Cancel")) { creating = false }.keyboardShortcut(.cancelAction)
                Button(tr("新建", "Create")) {
                    guard let label = ProfileDraftName.normalizedLabel(newLabel),
                          let source = model.selectedProfileID.flatMap({ policy.profiles[$0] }) else { return }
                    let id = ProfileDraftName.uniqueID(for: label, existing: Set(policy.profiles.keys))
                    document.policy.profiles[id] = Profile(label: label, steps: source.steps,
                                                          autoBelowC: source.autoBelowC, control: source.control)
                    model.profileID = id
                    creating = false
                }.disabled(ProfileDraftName.normalizedLabel(newLabel) == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 320)
    }

    private func editor(_ id: String, profile: Binding<Profile>) -> some View {
        let current = profile.wrappedValue
        let defaults = model.settings?.settings
        let strategy = current.control?.strategy ?? policy.strategy
        let autoBelow = current.autoBelowC ?? defaults?.autoBelowC ?? model.profilesSnapshot?.autoBelowC ?? 58
        let hardwareMax = model.status?.fans.map(\.maxRPM).max() ?? 6800
        let runningThis = model.effectiveActiveProfileID == id
        let live = runningThis ? model.status : nil
        let coolAuto = runningThis && model.optimisticMode == nil && model.status?.mode == "auto"

        let strategyBinding = Binding<String>(
            get: { profile.wrappedValue.control?.strategy ?? policy.strategy },
            set: { value in
                var control = profile.wrappedValue.control ?? ProfileControl()
                control.strategy = value
                profile.wrappedValue.control = control
            }
        )

        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                TextField(tr("策略名称", "Profile Name"), text: Binding(
                    get: { L.profileName(id: id, label: profile.wrappedValue.label) },
                    set: { profile.wrappedValue.label = $0 }
                ))
                    .accessibilityLabel(tr("策略名称", "Profile Name"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .frame(maxWidth: 190)
                    .background(InterfaceTint.cardSubtle(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    }

                if runningThis {
                    let badgeColor = coolAuto ? InterfaceTint.accent(scheme) : InterfaceTint.emerald(scheme)
                    HStack(spacing: 5) {
                        Circle().fill(badgeColor).frame(width: 5.5, height: 5.5)
                        Text(coolAuto ? tr("当前策略 · 低温自动", "Active · Auto") : tr("当前运行中", "Active Now"))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(badgeColor.opacity(scheme == .dark ? 0.16 : 0.11), in: Capsule())
                } else if model.online && !model.policyDirty {
                    Button(tr("立即启用", "Activate")) {
                        model.act("set-profile", profile: id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.busy)
                }

                Spacer(minLength: 4)

                SpringSegmentedTabs(
                    options: [
                        .init(value: "step", title: tr("阶梯控制", "Stepped")),
                        .init(value: "linear", title: tr("平滑曲线", "Linear")),
                    ],
                    selection: strategyBinding,
                    height: 30,
                    horizontalPadding: 11
                )

                if let recommended = builtinFanProfiles[id], current != recommended {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            profile.wrappedValue = recommended
                        }
                    } label: {
                        Label(tr("恢复推荐参数", "Reset Defaults"), systemImage: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(tr("恢复此内置策略的调优曲线、防抖与系统交还参数",
                             "Restore tuned curve, hysteresis, and hand-back defaults"))
                }

                if !builtinFanProfileOrder.contains(id) {
                    let cannotDelete = policy.activeProfile == id || policy.schedule.contains { $0.profile == id || $0.mode == id }
                    CircularIconButton(symbol: "trash", label: tr("删除策略", "Delete Profile"), size: 30) {
                        document.policy.profiles.removeValue(forKey: id)
                        model.profileID = document.policy.activeProfile
                    }
                    .disabled(cannotDelete)
                    .opacity(cannotDelete ? 0.4 : 1)
                }
            }

            CurveCanvasView(
                steps: profile.steps,
                strategy: strategy,
                autoBelow: autoBelow,
                autoHysteresis: current.control?.autoHysteresisC ?? defaults?.autoHysteresisC ?? 2,
                emergency: defaults?.emergencyTempC ?? model.status?.emergencyTempC ?? 95,
                stepHysteresis: current.control?.stepHysteresisC ?? defaults?.stepHysteresisC ?? 3,
                holdDuration: current.control?.downshiftHoldSeconds ?? defaults?.downshiftHoldSeconds ?? 30,
                hardwareMax: hardwareMax,
                live: live,
                compact: compact
            )
            .id(id)

            controlPoints(profile)

            Divider().opacity(0.55)

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                        showAdvanced.toggle()
                    }
                } label: {
                    HStack {
                        Text(tr("高级防抖与系统交还参数", "Advanced Hysteresis & Hand-Back"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                        Spacer()
                        Image(systemName: showAdvanced ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAdvanced {
                    let columns = [GridItem(.adaptive(minimum: 220), spacing: 14)]
                    LazyVGrid(columns: columns, spacing: 8) {
                        HStack {
                            Text(tr("系统交还温度 °C", "Auto Hand-Back °C")).font(.system(size: 11.5)).foregroundStyle(InterfaceTint.telemetryLabel(scheme))
                            Spacer()
                            TextField(tr("系统交还温度", "Auto Hand-Back °C"), value: Binding(get: { profile.wrappedValue.autoBelowC ?? autoBelow },
                                set: { profile.wrappedValue.autoBelowC = $0 }), format: .number)
                                .labelsHidden().precisionInput(width: 68)
                        }
                        controlField(tr("回升滞回 °C", "Re-Engage Hysteresis °C"), \.autoHysteresisC, profile, defaults?.autoHysteresisC ?? 2)
                        controlField(tr("降档回差 °C", "Step Hysteresis °C"), \.stepHysteresisC, profile, defaults?.stepHysteresisC ?? 3)
                        controlField(tr("降档确认秒数", "Downshift Hold (s)"), \.downshiftHoldSeconds, profile, defaults?.downshiftHoldSeconds ?? 30)
                        controlField(tr("每秒降速 RPM", "Downshift Slew RPM/s"), \.downshiftRpmPerSecond, profile, defaults?.downshiftRpmPerSecond ?? 800)
                        controlField(tr("曲线平滑秒数", "Linear Smoothing (s)"), \.linearSmoothingSeconds, profile, defaults?.linearSmoothingSeconds ?? 4)
                        controlField(tr("转速回差 RPM", "RPM Deadband"), \.hysteresisRpm, profile, defaults?.hysteresisRpm ?? 150)
                    }
                    .padding(.top, 4)
                }
            }
        }
        .modifier(PanelSurface(padding: compact ? 14 : 18, radius: 18))
    }

    private func controlPoints(_ profile: Binding<Profile>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("控制点参数", "Control Points"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button {
                    if let proposed = CurveDraft.newPoint(in: profile.wrappedValue.steps) {
                        profile.wrappedValue.steps.insert(proposed.point, at: proposed.index)
                    }
                } label: {
                    Label(tr("添加控制点", "Add Point"), systemImage: "plus")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(CurveDraft.newPoint(in: profile.wrappedValue.steps) == nil)
            }

            let columns = [GridItem(.adaptive(minimum: 186), spacing: 8)]
            LazyVGrid(columns: columns, spacing: 7) {
                ForEach(profile.wrappedValue.steps.indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        TextField(tr("温度", "Temp"), value: coordinate(profile, index: index, temperature: true),
                                  format: .number.precision(.fractionLength(0...2)))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 40)
                            .accessibilityLabel(tr("控制点 \(index + 1) 温度", "Point \(index + 1) temperature"))
                        Text("°C").font(.system(size: 10.5)).foregroundStyle(InterfaceTint.mutedLabel(scheme))
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 12).padding(.horizontal, 2)
                        TextField(tr("转速", "RPM"), value: coordinate(profile, index: index, temperature: false),
                                  format: .number.grouping(.never))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 46)
                            .accessibilityLabel(tr("控制点 \(index + 1) 转速", "Point \(index + 1) RPM"))
                        Text("RPM").font(.system(size: 10)).foregroundStyle(InterfaceTint.mutedLabel(scheme))
                        Spacer(minLength: 2)
                        Button {
                            if profile.wrappedValue.steps.indices.contains(index) {
                                profile.wrappedValue.steps.remove(at: index)
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(InterfaceTint.mutedLabel(scheme))
                        }
                        .buttonStyle(.plain)
                        .disabled(profile.wrappedValue.steps.count <= 1)
                        .opacity(profile.wrappedValue.steps.count <= 1 ? 0.3 : 0.85)
                        .accessibilityLabel(tr("移除控制点 \(index + 1)", "Remove point \(index + 1)"))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(InterfaceTint.cardSubtle(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.65)
                    }
                }
            }
        }
    }

    private func coordinate(_ profile: Binding<Profile>, index: Int, temperature: Bool) -> Binding<Double> {
        Binding(get: {
            guard profile.wrappedValue.steps.indices.contains(index) else { return 0 }
            let value = profile.wrappedValue.steps[index]
            return temperature ? value.temp : value.rpm
        }, set: { value in
            guard profile.wrappedValue.steps.indices.contains(index) else { return }
            let original = profile.wrappedValue.steps[index]
            CurveDraft.move(index, in: &profile.wrappedValue.steps, temperature: temperature ? value : original.temp,
                            rpm: temperature ? original.rpm : value)
        })
    }

    private func controlField(_ title: String, _ key: WritableKeyPath<ProfileControl, Double?>,
                              _ profile: Binding<Profile>, _ fallback: Double) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(InterfaceTint.telemetryLabel(scheme))
            Spacer()
            if profile.wrappedValue.control?[keyPath: key] != nil {
                Button(tr("默认", "Default")) { setControl(nil, key: key, profile: profile) }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
            }
            TextField(title, value: Binding(get: { profile.wrappedValue.control?[keyPath: key] ?? fallback },
                set: { setControl($0, key: key, profile: profile) }), format: .number)
                .labelsHidden().precisionInput(width: 68)
        }
    }

    private func setControl(_ value: Double?, key: WritableKeyPath<ProfileControl, Double?>, profile: Binding<Profile>) {
        var control = profile.wrappedValue.control ?? ProfileControl()
        control[keyPath: key] = value
        profile.wrappedValue.control = control
    }
}
