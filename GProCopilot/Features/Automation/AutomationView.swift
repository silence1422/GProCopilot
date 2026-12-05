import SwiftUI

/// 以三张卡片展示画质预设、定时任务与智能规则。
struct AutomationView: View {
    @EnvironmentObject private var state: AppState
    @State private var presetEditor: ProfileNameRequest?
    @State private var taskEditor: ProfileScheduleRule?

    var body: some View {
        PageScrollView {
            PageHeader(title: "自动化", subtitle: "画质预设、定时调度与智能联动")

            presetsCard
            OverviewPair {
                tasksCard
            } right: {
                rulesCard
            }
        }
        .onAppear { state.checkAutomaticTasks() }
    }

    private var presetsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "画质预设", systemImage: "slider.horizontal.3") {
                    Button("新建预设", systemImage: "plus") {
                        presetEditor = ProfileNameRequest(profile: nil)
                    }
                    .appButton(prominent: true)
                    .disabled(!state.monitorControlAllowed || state.isPresetBusy
                              || state.presetConfiguration.applicationIncomplete)
                }
                PresetList(editor: $presetEditor)
            }
        }
    }

    private var tasksCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "定时任务", systemImage: "clock.badge.checkmark") {
                    Button("新增任务", systemImage: "plus") {
                        guard let firstProfile = state.presetConfiguration.profiles.first else { return }
                        taskEditor = ProfileScheduleRule(
                            profileID: firstProfile.id,
                            window: ProfileScheduleWindow(startMinute: 18 * 60, endMinute: 20 * 60))
                    }
                    .appButton(prominent: true)
                    .disabled(state.isPresetBusy || state.presetConfiguration.profiles.isEmpty)
                    .help(state.presetConfiguration.profiles.isEmpty ? "请先新建至少一个画质预设" : "新增定时画质任务")
                }
                ScheduledTaskList(editing: $taskEditor)
            }
        }
    }

    private var rulesCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardHeader(title: "智能规则", systemImage: "brain.head.profile")
                SmartRulesSection()
            }
        }
    }
}
