import SwiftUI

enum StageTab: String { case sim, robot }

struct StudioView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab: StageTab = .sim
    @State private var camera = ""

    var body: some View {
        VStack(spacing: 0) {
            TopBar {
                Button { model.backToTasks() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(PlainIconButtonStyle())
                    .help("换一个任务")
                Text(model.view.instruction.isEmpty ? "…" : model.view.instruction)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: 620, alignment: .leading)
            } trailing: {
                RobotBadge()
                SettingsLink { Image(systemName: "gearshape") }.buttonStyle(PlainIconButtonStyle())
            }
            Divider().overlay(Palette.line)

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    StageHeader(tab: $tab, camera: $camera)
                    stage
                    StageFooter(tab: tab)
                }
                .padding(20)
                Divider().overlay(Palette.line)
                SidePanel(agent: model.agent)
                    .frame(width: 348)
                    .background(Palette.panel)
            }
        }
        .overlay(alignment: .top) {
            if model.requestVisible() { RequestBanner().padding(.top, 60).transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.2), value: model.requestVisible())
        .onChange(of: model.view.deploying) { _, on in if on { tab = .robot } }
        .onChange(of: model.view.realFailed) { _, failed in if failed { tab = .robot } }
        .onChange(of: model.view.cameras) { _, cams in
            if !cams.contains(camera), let first = cams.first { camera = first }
        }
        .onAppear { if camera.isEmpty { camera = model.view.cameras.first ?? "" } }
    }

    private var stage: some View {
        ZStack {
            Palette.stage
            switch tab {
            case .sim: SimStage(camera: camera)
            case .robot: RobotStage(camera: camera)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

struct RobotBadge: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        HStack(spacing: 7) {
            StatusDot(color: model.view.onRobot ? Palette.red : Palette.green, size: 6)
            Text(model.probe.hostname.isEmpty ? model.robotLabel : model.probe.hostname)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.ink2)
        }
        .help("\(model.robotLabel) · \(model.engine?.isLocal == true ? "本机引擎" : "云端引擎")\n\(model.probe.summary)")
        .contextMenu { Button("断开机器人") { model.disconnect() } }
    }
}

/// Simulation or robot on the left, the cameras on the right: plain text tabs.
struct StageHeader: View {
    @EnvironmentObject private var model: AppModel
    @Binding var tab: StageTab
    @Binding var camera: String

    var body: some View {
        HStack(spacing: 0) {
            Segmented(items: [("sim", "仿真"), ("robot", model.view.onRobot ? "真机 · 直播" : "真机")],
                      selected: Binding(get: { tab.rawValue }, set: { tab = StageTab(rawValue: $0) ?? .sim }),
                      marks: model.view.realFailed ? ["robot"] : [])
            Spacer()
            if model.view.cameras.count > 1 {
                Segmented(items: model.view.cameras.map { ($0, Words.camera($0)) }, selected: $camera, marks: [])
            }
        }
    }
}

struct Segmented: View {
    var items: [(String, String)]
    @Binding var selected: String
    var marks: Set<String>

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { id, label in
                Button { selected = id } label: {
                    HStack(spacing: 5) {
                        Text(label)
                        if marks.contains(id) { StatusDot(color: Palette.amber, size: 5) }
                    }
                    .font(.system(size: 12, weight: selected == id ? .semibold : .regular))
                    .foregroundStyle(selected == id ? Palette.ink : Palette.ink2)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected == id ? Palette.panel : .clear))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(selected == id ? Palette.line : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sunken))
    }
}

struct StageFooter: View {
    @EnvironmentObject private var model: AppModel
    var tab: StageTab

    var body: some View {
        let v = model.view
        HStack(spacing: 14) {
            if tab == .sim {
                if let rate = v.simRate {
                    metric("仿真成功率", "\(Int((rate * 100).rounded()))%")
                }
                Text(v.policyReady ? "策略已就绪，可以部署" : (v.building ? "正在仿真里找策略" : ""))
            } else if let ep = v.realEpisodes.last {
                metric("真机", ep.success ? "成功" : "失败", tint: ep.success ? Palette.green : Palette.amber)
                if !ep.success, !ep.blame.isEmpty { Text("卡在「\(Words.blame(ep.blame))」") }
                Text("共 \(v.realEpisodes.count) 次")
            }
            Spacer()
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.ink2)
        .frame(height: 18)
    }

    private func metric(_ label: String, _ value: String, tint: Color = Palette.ink) -> some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(Palette.ink3)
            Text(value).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(tint)
        }
    }
}

struct SimStage: View {
    @EnvironmentObject private var model: AppModel
    var camera: String

    var body: some View {
        let v = model.view
        let name = "sim/\(camera)"
        if v.hasFeed(name) {
            LiveFeed(name: name, interval: 0.2)
        } else {
            Placeholder(title: placeholderTitle, subtitle: "仿真画面准备好后会出现在这里", busy: v.alive || v.state.isNull)
        }
    }

    private var placeholderTitle: String {
        let v = model.view
        if v.state.isNull { return "正在连接引擎" }
        if let running = v.steps.first(where: { $0.state == .running }) { return "\(running.title)中" }
        return "还没有仿真画面"
    }
}

struct RobotStage: View {
    @EnvironmentObject private var model: AppModel
    var camera: String
    @State private var selected: URL?

    var body: some View {
        let v = model.view
        if v.onRobot {
            ZStack(alignment: .topLeading) {
                LiveFeed(name: "camera/\(camera)", interval: 0.15)
                HStack(spacing: 6) {
                    StatusDot(color: Palette.red, size: 6)
                    Text("直播").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                }
                .padding(.horizontal, 9).frame(height: 22)
                .background(Capsule().fill(.black.opacity(0.55)))
                .padding(12)
            }
        } else if let film = film(v) {
            ZStack {
                if let selected { FilmPlayer(url: selected) } else { ProgressView() }
            }
            .task(id: film.id) { await load(film) }
        } else {
            Placeholder(title: "还没有上过真机", subtitle: "部署后这里直播机器人画面，失败时可以回放录像", busy: false)
        }
    }

    private func film(_ v: RunView) -> Film? {
        let films = v.realFilms
        let latest = films.last?.episode
        let ofLatest = films.filter { $0.episode == latest }
        return ofLatest.first { $0.camera == camera } ?? ofLatest.first
    }

    private func load(_ film: Film) async {
        selected = nil
        selected = await Films.local(film, root: model.view.root, engine: model.engine, runId: model.runId ?? "")
    }
}

struct Placeholder: View {
    var title: String
    var subtitle: String
    var busy: Bool

    var body: some View {
        VStack(spacing: 8) {
            if busy { ProgressView().controlSize(.small).padding(.bottom, 4) }
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
        }
    }
}

struct RequestBanner: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "hand.raised").font(.system(size: 15)).foregroundStyle(Palette.amber)
            VStack(alignment: .leading, spacing: 3) {
                Text("机器人需要你帮一下").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(model.view.pendingRequest["say"].string ?? "")
                    .font(.system(size: 12)).foregroundStyle(Palette.ink2).lineLimit(3)
            }
            .frame(maxWidth: 480, alignment: .leading)
            Button("好了，继续") { model.answerRequest() }.buttonStyle(PrimaryButtonStyle(height: 32))
        }
        .padding(14)
        .panel(12)
        .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
    }
}
