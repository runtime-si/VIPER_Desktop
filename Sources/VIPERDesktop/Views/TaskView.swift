import SwiftUI

struct TaskView: View {
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TopBar { EmptyView() } trailing: {
                RobotBadge()
                SettingsLink { Image(systemName: "gearshape") }.buttonStyle(PlainIconButtonStyle())
            }
            Spacer()
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("要机器人做什么？")
                        .font(.system(size: 28, weight: .semibold))
                        .tracking(-0.4)
                        .foregroundStyle(Palette.ink)
                    Text("用任何语言描述任务。VIPER 会重建仿真、找到策略，你确认后一键部署。")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.ink2)
                }

                composer

                if !model.examples.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.examples.prefix(3), id: \.self) { ex in
                            Button { text = ex; focused = true } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.turn.down.right").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                                    Text(ex).lineLimit(1).font(.system(size: 12)).foregroundStyle(Palette.ink2)
                                }
                                .frame(height: 24)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !model.recent.isEmpty { recent }
            }
            .frame(width: 620)
            Spacer()
            Spacer()
        }
        .onAppear { focused = true }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("", text: $text, prompt: Text("例如：用桌上的卷尺量出盒子的长宽高").foregroundStyle(Palette.ink3), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(Palette.ink)
                .lineLimit(3...8)
                .focused($focused)
                .onSubmit { model.createTask(text) }
                .padding(.horizontal, 14).padding(.top, 14)
            HStack(spacing: 6) {
                Text(model.robotLabel)
                if !model.simName.isEmpty {
                    Text("·")
                    Text("仿真 \(model.simName)")
                }
                Spacer()
                Button { model.createTask(text) } label: {
                    if model.starting { ProgressView().controlSize(.small) } else { Text("开始") }
                }
                .buttonStyle(PrimaryButtonStyle(height: 30))
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.starting)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .font(.system(size: 12))
            .foregroundStyle(Palette.ink3)
            .padding(10)
            .padding(.leading, 4)
        }
        .field(12, focused: focused)
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "最近")
            VStack(spacing: 0) {
                ForEach(Array(model.recent.prefix(4).enumerated()), id: \.element.id) { i, r in
                    Button { model.open(r.id) } label: {
                        HStack(spacing: 10) {
                            StatusDot(color: color(r.state), size: 6)
                            Text(r.instruction).lineLimit(1).font(.system(size: 13)).foregroundStyle(Palette.ink)
                            Spacer()
                            Text(stateLabel(r.state)).font(.system(size: 11)).foregroundStyle(Palette.ink3)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if i < min(model.recent.count, 4) - 1 { Divider().overlay(Palette.line) }
                }
            }
            .panel(10)
        }
        .padding(.top, 12)
    }

    private func color(_ state: String) -> Color {
        switch state {
        case "running", "starting": return Palette.blue
        case "done", "succeeded", "passed": return Palette.green
        case "failed": return Palette.amber
        default: return Palette.ink3
        }
    }

    private func stateLabel(_ state: String) -> String {
        ["running": "进行中", "starting": "启动中", "done": "完成", "succeeded": "完成", "failed": "失败",
         "stopped": "已停", "created": "未开始", "paused": "暂停"][state] ?? state
    }
}
