import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("VIPER 引擎") {
                TextField("地址", text: $model.settings.engineURL, prompt: Text("自动：先云端 api.viper.runtime.si，其次本机"))
                SecureField("密钥", text: $model.settings.engineKey, prompt: Text(ViperConfig.apiKey == nil ? "云端引擎的 API Key" : "已从 ~/.config/viper/api.key 读取"))
            }
            Section("AI 改进") {
                SecureField("Anthropic API Key", text: $model.settings.anthropicKey,
                            prompt: Text(ViperConfig.value("ANTHROPIC_API_KEY") == nil ? "sk-ant-…" : "已从本机 VIPER 配置读取"))
                TextField("模型", text: $model.settings.model)
                TextField("接口地址", text: $model.settings.anthropicBase)
                Toggle("真机失败后自动迭代", isOn: $model.settings.autoIterate)
            }
            Section {
                TextField("停机命令", text: $model.settings.stopCommand, prompt: Text("在机器人上执行，可留空"))
            } header: {
                Text("机器人")
            } footer: {
                Text("按下停机时先在机器人上执行这条命令让机械臂立刻停下，再停止任务。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 470)
    }
}
