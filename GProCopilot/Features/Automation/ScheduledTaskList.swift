import SwiftUI

/// 展示调度状态与定时任务列表。
struct ScheduledTaskList: View {
    @EnvironmentObject private var state: AppState
    @Binding var editing: ProfileScheduleRule?
    @State private var deleting: ProfileScheduleRule?
    @State private var showDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            statusLine

            if state.presetConfiguration.rules.isEmpty {
                Text(state.presetConfiguration.profiles.isEmpty
                     ? "请先新建至少一个画质预设"
                     : "暂无自动任务")
                    .font(AppTypography.controlLabel)
                    .foregroundStyle(AppColors.secondaryText)
                    .padding(.vertical, AppSpacing.xs)
            } else {
                ForEach(Array(state.presetConfiguration.rules.enumerated()),
                        id: \.element.id) { index, rule in
                    if index > 0 { CardDivider() }
                    ruleRow(rule, index: index)
                }
            }
        }
        .disabled(state.isPresetBusy)
        .sheet(item: $editing) { rule in
            ScheduleRuleSheet(rule: rule, profiles: state.presetConfiguration.profiles) {
                state.saveAutomaticTask($0)
            }
        }
        .alert("删除自动任务？", isPresented: $showDelete, presenting: deleting) { rule in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { state.deleteAutomaticTask(id: rule.id) }
        } message: { _ in
            Text("若它正在生效，会重新判断剩余任务。")
        }
    }

    private var statusLine: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: AppSpacing.xs) {
                Image(systemName: "clock.arrow.2.circlepath")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppColors.tertiaryText)
                Text(state.automaticTaskStatus)
                    .font(AppTypography.helper)
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let session = state.presetConfiguration.session,
               let previousID = session.previousProfileID,
               let previous = state.presetConfiguration.profiles.first(where: { $0.id == previousID })?.name {
                Text("本轮任务结束后返回：\(previous)")
                    .font(AppTypography.helper)
                    .foregroundStyle(AppColors.tertiaryText)
            }
        }
    }

    private func ruleRow(_ rule: ProfileScheduleRule, index: Int) -> some View {
        HStack(alignment: .center, spacing: AppSpacing.sm) {
            Toggle("启用", isOn: Binding(
                get: { rule.enabled },
                set: { enabled in
                    var updated = rule
                    updated.enabled = enabled
                    state.saveAutomaticTask(updated)
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .help("启用或停用此任务")

            VStack(alignment: .leading, spacing: 2) {
                Text("\(rule.window.startText) – \(rule.window.endText)\(rule.window.isOvernight ? " · 跨午夜" : "")")
                    .font(AppTypography.controlLabel)
                    .fixedSize(horizontal: false, vertical: true)
                if state.presetConfiguration.session?.ruleID == rule.id,
                   state.presetConfiguration.session?.appliedTargetID == rule.profileID {
                    StatusPill(text: "已执行", level: .success)
                }
                Text(profileName(rule.profileID))
                    .font(AppTypography.helper)
                    .foregroundStyle(AppColors.secondaryText)
            }

            Spacer(minLength: AppSpacing.sm)

            HStack(spacing: AppSpacing.xs) { ruleActions(rule, index: index) }
                .fixedSize()
        }
        .padding(.vertical, AppSpacing.sm)
    }

    @ViewBuilder
    private func ruleActions(_ rule: ProfileScheduleRule, index: Int) -> some View {
        Button("编辑") { editing = rule }
            .appButton()

        Menu {
            Button("上移", systemImage: "arrow.up") {
                state.moveAutomaticTask(id: rule.id, offset: -1)
            }
            .disabled(index == 0)
            Button("下移", systemImage: "arrow.down") {
                state.moveAutomaticTask(id: rule.id, offset: 1)
            }
            .disabled(index == state.presetConfiguration.rules.count - 1)
            Divider()
            Button("删除…", role: .destructive) {
                deleting = rule
                showDelete = true
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("任务操作")
    }

    private func profileName(_ id: String) -> String {
        state.presetConfiguration.profiles.first { $0.id == id }?.name ?? "预设已删除"
    }
}

private struct ScheduleRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rule: ProfileScheduleRule
    let profiles: [DisplayProfile]
    let save: (ProfileScheduleRule) -> Void

    init(rule: ProfileScheduleRule, profiles: [DisplayProfile],
         save: @escaping (ProfileScheduleRule) -> Void) {
        var initial = rule
        if !profiles.contains(where: { $0.id == initial.profileID }),
           let first = profiles.first {
            initial.profileID = first.id
        }
        _rule = State(initialValue: initial)
        self.profiles = profiles
        self.save = save
    }

    private var hasValidTarget: Bool {
        profiles.contains { $0.id == rule.profileID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Text("自动任务")
                .font(AppTypography.cardTitle)

            VStack(spacing: AppSpacing.sm) {
                SettingsRow(title: "时段内使用") {
                    Picker("时段内使用", selection: $rule.profileID) {
                        ForEach(profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    .disabled(profiles.isEmpty)
                }
                SettingsRow(title: "开始时间") {
                    DatePicker("开始时间", selection: timeBinding(isStart: true),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                SettingsRow(title: "结束时间") {
                    DatePicker("结束时间", selection: timeBinding(isStart: false),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                ControlToggle(title: "启用任务", systemImage: "clock", isOn: $rule.enabled)
            }

            if !hasValidTarget {
                Text("请先新建至少一个画质预设。")
                    .font(AppTypography.helper)
                    .foregroundStyle(AppColors.warning)
            } else if !rule.isValid {
                Text("请填写有效且不同的开始、结束时间。")
                    .font(AppTypography.helper)
                    .foregroundStyle(AppColors.warning)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    save(rule)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .appButton(prominent: true)
                .disabled(!rule.isValid || !hasValidTarget)
            }
        }
        .padding(AppSpacing.xl)
        .frame(width: 440)
    }

    private func timeBinding(isStart: Bool) -> Binding<Date> {
        Binding(
            get: {
                ProfileScheduleWindow.date(forMinute: isStart ? rule.window.startMinute : rule.window.endMinute)
            },
            set: { date in
                let minute = ProfileScheduleWindow.minute(from: date)
                if isStart { rule.window.startMinute = minute } else { rule.window.endMinute = minute }
            }
        )
    }
}
