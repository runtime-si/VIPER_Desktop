import SwiftUI

/// The run's four steps, top to bottom.
struct StepList: View {
    var steps: [Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { i, step in
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 0) {
                        StepMark(state: step.state)
                        if i < steps.count - 1 {
                            Rectangle().fill(step.state == .passed ? Palette.ink.opacity(0.35) : Palette.line)
                                .frame(width: 1).frame(maxHeight: .infinity)
                        }
                    }
                    .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title)
                            .font(.system(size: 13, weight: step.state == .running ? .semibold : .medium))
                            .foregroundStyle(step.state == .pending ? Palette.ink3 : Palette.ink)
                        Text(step.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.ink3)
                            .lineLimit(1)
                    }
                    .padding(.bottom, i < steps.count - 1 ? 12 : 0)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

struct StepMark: View {
    var state: StepState
    var body: some View {
        ZStack {
            switch state {
            case .pending: Circle().strokeBorder(Palette.ink3.opacity(0.6), lineWidth: 1.2).frame(width: 10, height: 10)
            case .running: ProgressView().controlSize(.mini)
            case .passed:
                Circle().fill(Palette.ink).frame(width: 14, height: 14)
                Image(systemName: "checkmark").font(.system(size: 7, weight: .black)).foregroundStyle(Palette.onInk)
            case .failed:
                Circle().fill(Palette.amber).frame(width: 14, height: 14)
                Image(systemName: "exclamationmark").font(.system(size: 7, weight: .black)).foregroundStyle(.white)
            }
        }
        .frame(width: 16, height: 18)
    }
}

/// The one action that matters at each moment: wait, deploy, or stop.
struct DeployButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var agent: PolicyAgent

    var body: some View {
        let v = model.view
        if model.stopping {
            Button {} label: { Text("停机中…") }
                .buttonStyle(PrimaryButtonStyle(tint: Palette.red, full: true))
                .disabled(true)
        } else if v.deploying || v.onRobot {
            Button { model.stop() } label: {
                HStack { Image(systemName: "stop.fill"); Text("停机"); Spacer(); Text("⌘.").opacity(0.7) }
            }
            .buttonStyle(PrimaryButtonStyle(tint: Palette.red, full: true))
        } else if v.policyReady {
            Button { model.requestDeploy() } label: { Text(label(v)) }
                .buttonStyle(PrimaryButtonStyle(full: true))
                .disabled(agent.running)
        } else if v.building || v.state.isNull {
            Button {} label: {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(v.phase == .search ? "正在找策略" : (v.phase == .waiting ? "正在连接" : "正在更新仿真"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle(height: 40))
            .disabled(true)
        } else {
            Button { model.rebuild() } label: { Text("继续仿真") }
                .buttonStyle(PrimaryButtonStyle(full: true))
        }
    }

    private func label(_ v: RunView) -> String {
        if !agent.changed.isEmpty { return "部署新策略" }
        if !v.realEpisodes.isEmpty { return "再上一次真机" }
        return "部署到真机"
    }
}

/// The one question before the arms get power: someone must be at the E-stop.
struct DeployConfirm: View {
    @EnvironmentObject private var model: AppModel
    @State private var atStop = false
    @State private var clear = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
                .onTapGesture { model.cancelDeploy() }
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("部署到真机").font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("机械臂将上电并执行当前策略。").font(.system(size: 13)).foregroundStyle(Palette.ink2)
                }
                VStack(spacing: 0) {
                    check($atStop, "有人守在急停按钮旁")
                    Divider().overlay(Palette.line)
                    check($clear, "物体已摆好，工作范围内没有人")
                }
                .panel(10)
                HStack {
                    Spacer()
                    Button("取消") { model.cancelDeploy() }
                        .buttonStyle(SecondaryButtonStyle(height: 36))
                        .keyboardShortcut(.cancelAction)
                    Button("部署") { model.deploy() }
                        .buttonStyle(PrimaryButtonStyle(height: 36))
                        .disabled(!(atStop && clear))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(width: 420)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.bg))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 30, y: 12)
        }
    }

    private func check(_ on: Binding<Bool>, _ text: String) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(on.wrappedValue ? .clear : Palette.ink3, lineWidth: 1.2)
                    if on.wrappedValue {
                        RoundedRectangle(cornerRadius: 4).fill(Palette.ink)
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .black)).foregroundStyle(Palette.onInk)
                    }
                }
                .frame(width: 16, height: 16)
                Text(text).font(.system(size: 13)).foregroundStyle(Palette.ink)
                Spacer()
            }
            .padding(.horizontal, 14).frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
