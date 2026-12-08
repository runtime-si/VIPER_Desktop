import SwiftUI

/// The right column: where the run is, the one action, then the conversation about what to improve.
struct SidePanel: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var agent: PolicyAgent
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                SectionLabel(text: "PROGRESS")
                StepList(steps: model.view.steps)
                DeployButton(agent: agent)
            }
            .padding(18)

            Divider().overlay(Palette.line)

            HStack {
                SectionLabel(text: "FEEDBACK")
                Spacer()
                Toggle(isOn: $model.settings.autoIterate) {
                    Text("Auto-improve on failure").font(.system(size: 11)).foregroundStyle(Palette.ink3)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Palette.ink)
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let why = model.view.failure { RunFailureNote(reason: why) }
                        if model.view.realFailed && agent.steps.isEmpty && !agent.running { FailureNote() }
                        AgentSessionView(agent: agent)
                        ProgressFeed()
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 18).padding(.vertical, 8)
                }
                .scrollIndicators(.never)
                .onChange(of: agent.steps.count) { _, _ in withAnimation { proxy.scrollTo("end") } }
            }
            composer
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("", text: $text, prompt: Text("What should be better? e.g. \"grasp is too far left\"").foregroundStyle(Palette.ink3), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .lineLimit(1...5)
                .focused($focused)
                .onSubmit(send)
                .padding(.vertical, 9)
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.onInk)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.ink))
                    .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.25 : 1)
            }
            .buttonStyle(.plain)
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            .padding(.bottom, 6)
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .field(10, focused: focused)
        .padding(14)
    }

    private func send() {
        let t = text
        text = ""
        model.say(t)
    }
}

struct RunFailureNote: View {
    @EnvironmentObject private var model: AppModel
    var reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                StatusDot(color: Palette.red, size: 6)
                Text("Couldn't find a policy").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
            }
            Text(reason)
                .font(.system(size: 12)).foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Button("Retry") { model.rebuild() }.buttonStyle(.link).font(.system(size: 12))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(10)
    }
}

struct FailureNote: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        let ep = model.view.realEpisodes.last { !$0.success }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                StatusDot(color: Palette.amber, size: 6)
                Text("The robot run failed").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
            }
            Text((ep.map { $0.blame.isEmpty ? "" : "Stuck at \(Words.blame($0.blame)). " } ?? "") + "Replay the film on the left and say what went wrong, or let VIPER find the cause.")
                .font(.system(size: 12)).foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Button("Find the cause and fix it") { model.iterate(nil) }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(10)
    }
}

struct AgentSessionView: View {
    @ObservedObject var agent: PolicyAgent

    var body: some View {
        if !agent.steps.isEmpty || !agent.summary.isEmpty || !agent.error.isEmpty || agent.running {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(agent.steps) { step in
                    HStack(spacing: 10) {
                        Group {
                            switch step.state {
                            case .running: ProgressView().controlSize(.mini)
                            case .done: Image(systemName: step.icon).font(.system(size: 11)).foregroundStyle(Palette.ink3)
                            case .failed: Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.amber)
                            }
                        }
                        .frame(width: 16)
                        Text(step.text)
                            .font(.system(size: 12))
                            .foregroundStyle(step.state == .running ? Palette.ink : Palette.ink2)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                }
                if agent.running && agent.steps.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.mini).frame(width: 16)
                        Text("Looking at what happened…").font(.system(size: 12)).foregroundStyle(Palette.ink)
                    }
                }
                if !agent.error.isEmpty {
                    Text(agent.error).font(.system(size: 12)).foregroundStyle(Palette.red)
                }
                if !agent.summary.isEmpty && !agent.running {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(agent.summary)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if !agent.changed.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.green)
                                Text("New policy ready").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.green)
                                Spacer()
                                Button("Undo") { agent.undo() }.buttonStyle(.link).font(.system(size: 12))
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.sunken))
                }
                if agent.running {
                    Button("Stop") { agent.cancel() }.buttonStyle(.link).font(.system(size: 12))
                }
            }
        }
    }
}

struct ProgressFeed: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        let items = model.view.progress
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(i == items.count - 1 && model.view.alive ? Palette.ink : Palette.ink3.opacity(0.5))
                            .frame(width: 4, height: 4)
                            .offset(y: -2)
                        Text(item.1)
                            .font(.system(size: 12))
                            .foregroundStyle(i == items.count - 1 ? Palette.ink : Palette.ink2)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
