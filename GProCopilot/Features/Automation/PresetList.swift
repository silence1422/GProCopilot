import SwiftUI

/// 展示用户创建的画质预设，空状态显示「无预设」。
struct PresetList: View {
    @EnvironmentObject private var state: AppState
    @Binding var editor: ProfileNameRequest?
    @Environment(\.windowLayoutClass) private var layoutClass
    @State private var deleting: DisplayProfile?
    @State private var showDelete = false
    @State private var inspectingProfile: DisplayProfile?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            if state.isPresetBusy {
                StatusBanner(
                    title: "正在应用预设",
                    message: "请等待当前写入完成后再继续操作。",
                    level: .info
                )
            }

            if state.presetConfiguration.profiles.isEmpty {
                Text("无预设")
                    .font(AppTypography.controlLabel)
                    .foregroundStyle(AppColors.secondaryText)
                    .padding(.vertical, AppSpacing.xs)
            } else {
                ForEach(Array(state.presetConfiguration.profiles.enumerated()), id: \.element.id) { index, profile in
                    if index > 0 { CardDivider() }
                    profileRow(profile)
                }
            }
        }
        .disabled(state.isPresetBusy)
        .sheet(item: $editor) { request in
            ProfileNameSheet(profile: request.profile) { name in
                if let profile = request.profile {
                    state.renamePreset(id: profile.id, name: name)
                } else {
                    state.createPreset(name: name)
                }
            }
        }
        .sheet(item: $inspectingProfile) { profile in
            ProfileDetailSheet(profile: profile, isCurrent: isCurrent(profile))
        }
        .alert("删除预设？", isPresented: $showDelete, presenting: deleting) { profile in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { state.deletePreset(id: profile.id) }
        } message: { profile in
            Text("删除「\(profile.name)」及引用它的自动任务。")
        }
    }

    private func profileRow(_ profile: DisplayProfile) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                HStack(spacing: AppSpacing.xs) {
                    Text(profile.name)
                        .font(AppTypography.cardTitle)
                        .foregroundStyle(AppColors.primaryText)
                    if isCurrent(profile) {
                        StatusPill(text: "当前使用", level: .success)
                    } else if isIncomplete(profile) {
                        StatusPill(text: "应用未完成", level: .warning)
                    }
                }
                Text(ProfileSummaryFormatter.summary(for: profile))
                    .font(AppTypography.cardSubtitle)
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: AppSpacing.sm)
            rowActions {
                Button("详情") { inspectingProfile = profile }
                    .appButton()

                Button("应用") { state.applyPreset(id: profile.id) }
                    .appButton(prominent: true)
                    .disabled(!state.isConnected || isCurrent(profile))

                Menu {
                    Button("前往显示页编辑") {
                        state.applyPreset(id: profile.id, edit: true)
                    }
                    .disabled(!state.isConnected)
                    Button("重命名") { editor = ProfileNameRequest(profile: profile) }
                    Divider()
                    Button("删除…", role: .destructive) {
                        deleting = profile
                        showDelete = true
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("预设操作")
            }
        }
        .padding(.vertical, AppSpacing.sm)
    }

    @ViewBuilder
    private func rowActions<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if layoutClass == .compact {
            VStack(alignment: .trailing, spacing: AppSpacing.xs) { content() }
        } else {
            HStack(spacing: AppSpacing.xs) { content() }
        }
    }

    private func isCurrent(_ profile: DisplayProfile) -> Bool {
        state.isConnected && state.activePresetID == profile.id
            && !state.presetConfiguration.applicationIncomplete
    }

    private func isIncomplete(_ profile: DisplayProfile) -> Bool {
        state.activePresetID == profile.id
            && state.presetConfiguration.applicationIncomplete
    }
}

struct ProfileNameRequest: Identifiable {
    let id = UUID()
    let profile: DisplayProfile?
}

private struct ProfileNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let profile: DisplayProfile?
    let save: (String) -> Void
    @State private var name: String

    init(profile: DisplayProfile?, save: @escaping (String) -> Void) {
        self.profile = profile
        self.save = save
        _name = State(initialValue: profile?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Text(profile == nil ? "新建预设" : "重命名预设")
                .font(AppTypography.cardTitle)
            TextField("预设名称", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    save(name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .appButton(prominent: true)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(AppSpacing.xl)
        .frame(width: 420)
    }
}
