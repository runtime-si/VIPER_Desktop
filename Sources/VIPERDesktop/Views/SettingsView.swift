import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("VIPER engine") {
                TextField("Address", text: $model.settings.engineURL, prompt: Text("Automatic: cloud (api.viper.runtime.si), then this Mac"))
                SecureField("Key", text: $model.settings.engineKey, prompt: Text(ViperConfig.apiKey == nil ? "Cloud engine API key" : "Read from ~/.config/viper/api.key"))
            }
            Section("AI improvement") {
                SecureField("Anthropic API Key", text: $model.settings.anthropicKey,
                            prompt: Text(ViperConfig.value("ANTHROPIC_API_KEY") == nil ? "sk-ant-…" : "Read from this Mac's VIPER config"))
                TextField("Model", text: $model.settings.model)
                TextField("Base URL", text: $model.settings.anthropicBase)
                Toggle("Improve automatically after a failed robot run", isOn: $model.settings.autoIterate)
            }
            Section {
                TextField("Stop command", text: $model.settings.stopCommand, prompt: Text("Runs on the robot; optional"))
            } header: {
                Text("Robot")
            } footer: {
                Text("Stop runs this on the robot first to halt the arms at once, then stops the run.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 470)
    }
}
