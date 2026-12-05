import SwiftUI

struct ImageEnhancementCard: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                CardTitle(title: "画面优化", systemImage: "wand.and.stars")

                ControlSlider(
                    title: "锐度",
                    systemImage: "triangle",
                    range: 0...100,
                    value: state.uiIntValue("picture_sharpness"),
                    isEnabled: state.monitorControlAllowed,
                    unknownText: state.isConnected ? "正在读取设备值…" : "设备未连接"
                ) { value in
                    state.setPictureSlider(
                        title: "锐度",
                        value: value,
                        jniKey: nil,
                        settingsKeys: ["picture_sharpness"]
                    )
                }

                ControlPicker(
                    title: "动态清晰度",
                    systemImage: "wind",
                    options: ControlOptionCatalog.Picture.dynamicDefinition,
                    selection: state.dynamicDefinitionBinding,
                    isEnabled: state.monitorControlAllowed,
                )

                ControlPicker(
                    title: "灰阶响应时间",
                    systemImage: "speedometer",
                    options: ControlOptionCatalog.Picture.responseTime,
                    selection: state.responseTimeBinding,
                    isEnabled: state.monitorControlAllowed,
                )
            }
        }
    }
}
