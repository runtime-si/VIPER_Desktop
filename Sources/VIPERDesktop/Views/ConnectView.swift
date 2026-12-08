import SwiftUI

struct ConnectView: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TopBar { EmptyView() } trailing: {
                SettingsLink { Image(systemName: "gearshape") }.buttonStyle(PlainIconButtonStyle())
            }
            Spacer()
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    LogoMark(size: 34)
                    Text("连接机器人")
                        .font(.system(size: 28, weight: .semibold))
                        .tracking(-0.4)
                        .foregroundStyle(Palette.ink)
                    Text("输入机器人电脑的 SSH 地址。任何机械臂都可以，VIPER 会自动识别。")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.ink2)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        TextField("", text: $model.linkText, prompt: Text("ssh user@robot.local").foregroundStyle(Palette.ink3))
                            .textFieldStyle(.plain)
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(Palette.ink)
                            .focused($focused)
                            .onSubmit { model.connect() }
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .field(focused: focused)
                        Button {
                            model.connect()
                        } label: {
                            if model.connecting { ProgressView().controlSize(.small) } else { Text("连接") }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(model.linkText.trimmingCharacters(in: .whitespaces).isEmpty || model.connecting)
                        .keyboardShortcut(.defaultAction)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "key").font(.system(size: 11))
                        Text(model.keyPath.isEmpty ? "使用本机默认密钥" : (model.keyPath as NSString).lastPathComponent)
                        Button(model.keyPath.isEmpty ? "选择密钥文件…" : "更换") { model.chooseKey() }
                            .buttonStyle(.link)
                        if !model.keyPath.isEmpty {
                            Button("清除") { model.keyPath = "" }.buttonStyle(.link)
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink3)
                }

                if !model.checks.isEmpty { checklist }

                if model.onboarding != .none { OnboardingCard() }

                if !model.connectError.isEmpty && model.onboarding == .none {
                    Text(model.connectError)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.red)
                }
            }
            .frame(width: 480)
            Spacer()
            Spacer()
        }
        .onAppear { focused = true }
        .animation(.easeOut(duration: 0.2), value: model.checks)
        .animation(.easeOut(duration: 0.2), value: model.onboarding)
    }

    private var checklist: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.checks.enumerated()), id: \.element.id) { i, check in
                HStack(spacing: 12) {
                    CheckIcon(state: check.state)
                    Text(check.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(check.state == .waiting ? Palette.ink3 : Palette.ink)
                        .frame(width: 64, alignment: .leading)
                    Text(check.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                if i < model.checks.count - 1 { Divider().overlay(Palette.line) }
            }
        }
        .panel(10)
    }
}

struct CheckIcon: View {
    var state: ConnectCheck.State
    var body: some View {
        Group {
            switch state {
            case .waiting: Circle().strokeBorder(Palette.line, lineWidth: 1.5)
            case .running: ProgressView().controlSize(.mini)
            case .ok: Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.green)
            case .failed: Image(systemName: "minus").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.amber)
            }
        }
        .frame(width: 14, height: 14)
    }
}

/// The robot is reachable but not yet part of VIPER: one password, then VIPER takes over.
struct OnboardingCard: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.onboarding {
            case .install, .start:
                Text(model.onboarding == .install ? "这台机器人还没接入 VIPER" : "VIPER 连接器没有在运行")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(model.onboarding == .install
                     ? "将在机器人电脑上安装 VIPER 连接器：自动识别机械臂和相机，不会给机械臂上电。需要一次管理员密码，不会保存。"
                     : "连接器已安装但没有启动。启动后 VIPER 会识别机械臂和相机，不会给机械臂上电。需要一次管理员密码，不会保存。")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if !model.probe.sudoFree {
                        SecureField("", text: $model.sudoPassword, prompt: Text("\(model.link.map { userOf($0) } ?? "") 的密码").foregroundStyle(Palette.ink3))
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .focused($focused)
                            .onSubmit { model.finishOnboarding() }
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .field(focused: focused)
                    }
                    Button(model.onboarding == .install ? "安装并接入" : "启动并接入") { model.finishOnboarding() }
                        .buttonStyle(PrimaryButtonStyle(height: 36))
                        .disabled(!model.probe.sudoFree && model.sudoPassword.isEmpty)
                }
            case .working(let what):
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(what).font(.system(size: 13)).foregroundStyle(Palette.ink)
                }
            case .failed(let why):
                Text(why).font(.system(size: 12)).foregroundStyle(Palette.red).fixedSize(horizontal: false, vertical: true)
                Button("重试") { model.connect() }.buttonStyle(SecondaryButtonStyle())
            case .none:
                EmptyView()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(10)
    }

    private func userOf(_ link: RobotLink) -> String {
        let target = link.args.last(where: { !$0.hasPrefix("-") }) ?? ""
        return target.contains("@") ? String(target.split(separator: "@")[0]) : "机器人"
    }
}
