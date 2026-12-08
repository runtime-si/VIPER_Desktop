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
                    Text("What should the robot do?")
                        .font(.system(size: 28, weight: .semibold))
                        .tracking(-0.4)
                        .foregroundStyle(Palette.ink)
                    Text("Describe the task in any language. VIPER rebuilds the scene in simulation, finds a policy, and deploys it when you say so.")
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
        .onAppear {
            if !model.draft.isEmpty { text = model.draft; model.draft = "" }
            focused = true
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("", text: $text, prompt: Text("e.g. Put the red cube on the plate").foregroundStyle(Palette.ink3), axis: .vertical)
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
                    Text("Simulation: \(model.simName)")
                }
                Spacer()
                Button { model.createTask(text) } label: {
                    if model.starting { ProgressView().controlSize(.small) } else { Text("Start") }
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
            SectionLabel(text: "Recent")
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
        ["running": "Running", "starting": "Starting", "done": "Done", "succeeded": "Done", "failed": "Failed",
         "stopped": "Stopped", "created": "Not started", "paused": "Paused"][state] ?? state
    }
}
