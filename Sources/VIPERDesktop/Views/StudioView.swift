import SwiftUI

enum StageTab: String { case sim, robot }

struct StudioView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab: StageTab = .sim
    @State private var camera = ""
    /// The simulation rollout picked to replay; none follows the newest.
    @State private var rollout: String?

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
                    StageHeader(tab: $tab, camera: $camera, rollout: $rollout)
                    stage
                    StageFooter(tab: tab, rollout: rollout)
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
            case .sim: SimStage(camera: camera, rollout: rollout)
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
    @Binding var rollout: String?

    var body: some View {
        let v = model.view
        HStack(spacing: 10) {
            Segmented(items: [("sim", "仿真"), ("robot", v.onRobot ? "真机 · 直播" : "真机")],
                      selected: Binding(get: { tab.rawValue }, set: { tab = StageTab(rawValue: $0) ?? .sim }),
                      marks: v.realFailed ? ["robot"] : [])
            Spacer()
            if tab == .sim, !v.hasFeed("sim/\(camera)"), v.simFilms.count > 1 {
                Menu {
                    Button("最新一次") { rollout = nil }
                    Divider()
                    ForEach(v.simFilms) { film in
                        Button(film.episode.replacingOccurrences(of: "attempt-", with: "第 ") + (film.episode.hasPrefix("attempt-") ? " 次尝试" : "")) {
                            rollout = film.id
                        }
                    }
                } label: {
                    Text(rollout == nil ? "最新一次尝试" : label(rollout!))
                        .font(.system(size: 12))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            if v.cameras.count > 1 {
                Segmented(items: v.cameras.map { ($0, Words.camera($0)) }, selected: $camera, marks: [])
            }
        }
    }

    private func label(_ id: String) -> String {
        let n = id.range(of: #"attempt-(\d+)"#, options: .regularExpression).map { String(id[$0].dropFirst(8)) }
        return n.map { "第 \($0) 次尝试" } ?? "回放"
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
    var rollout: String?

    var body: some View {
        let v = model.view
        HStack(spacing: 14) {
            if tab == .sim {
                if let rate = v.simRate {
                    metric("仿真成功率", "\(Int((rate * 100).rounded()))%")
                }
                switch v.phase {
                case .search:
                    if let a = shownAttempt(v) {
                        metric("第 \(a.n) 次尝试", "", tint: Palette.ink)
                        Text(a.text).lineLimit(1)
                    } else {
                        Text("正在仿真里找策略")
                    }
                case .scene, .survey:
                    Text("正在更新仿真场景，完成后开始找策略")
                case .ready:
                    Text("策略已就绪，可以部署")
                default:
                    EmptyView()
                }
            } else if let ep = v.realEpisodes.last {
                metric("真机", ep.success ? "成功" : "失败", tint: ep.success ? Palette.green : Palette.amber)
                if !ep.success, !ep.blame.isEmpty { Text("卡在「\(Words.blame(ep.blame))」") }
                Text("共 \(v.realEpisodes.count) 次")
            }
            Spacer()
            if tab == .sim, let e = v.elapsedText { Text(e).foregroundStyle(Palette.ink3) }
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.ink2)
        .frame(height: 18)
    }

    /// The attempt whose rollout is on screen, else the newest.
    private func shownAttempt(_ v: RunView) -> Attempt? {
        let film = rollout.flatMap { id in v.simFilms.first { $0.id == id } } ?? v.simFilms.first
        if let n = film.flatMap({ Int($0.episode.replacingOccurrences(of: "attempt-", with: "")) }),
           let a = v.attempts.last(where: { $0.n == n }) { return a }
        return v.attempts.last
    }

    private func metric(_ label: String, _ value: String, tint: Color = Palette.ink) -> some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(value.isEmpty ? Palette.ink : Palette.ink3).fontWeight(value.isEmpty ? .medium : .regular)
            if !value.isEmpty {
                Text(value).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(tint)
            }
        }
    }
}

struct SimStage: View {
    @EnvironmentObject private var model: AppModel
    var camera: String
    var rollout: String?

    var body: some View {
        let v = model.view
        let name = "sim/\(camera)"
        if v.hasFeed(name) {
            LiveFeed(name: name, interval: 0.2)
        } else if let film = rollout.flatMap({ id in v.simFilms.first { $0.id == id } }) ?? v.simFilms.first,
                  v.phase == .search || v.phase == .ready || v.phase == .idle || v.phase == .real {
            Rollout(film: film, live: v.phase == .search && rollout == nil)
        } else {
            switch v.phase {
            case .waiting:
                Placeholder(title: "正在连接引擎", subtitle: "", busy: true)
            case .survey, .scene:
                SceneProgress()
            case .search:
                Placeholder(title: "第一次尝试还在跑", subtitle: "仿真录像出来后会在这里循环播放", busy: true)
            default:
                Placeholder(title: "还没有仿真画面", subtitle: "", busy: false)
            }
        }
    }
}

/// One simulated try of the policy, looping, fetched once.
struct Rollout: View {
    @EnvironmentObject private var model: AppModel
    var film: Film
    var live: Bool
    @State private var url: URL?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let url { FilmPlayer(url: url, loop: true) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            HStack(spacing: 6) {
                if live { StatusDot(color: Palette.blue, size: 6) }
                Text(live ? "仿真 · 最新尝试" : "仿真回放").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            }
            .padding(.horizontal, 9).frame(height: 22)
            .background(Capsule().fill(.black.opacity(0.55)))
            .padding(12)
        }
        .task(id: film.id) {
            url = nil
            url = await Films.local(film, root: model.view.root, engine: model.engine, runId: model.runId ?? "")
        }
    }
}

/// While the scene is rebuilt in simulation: what is being done, in order, instead of a spinner.
struct SceneProgress: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let v = model.view
        let stages: [(String, String, [String])] = [
            ("理解场景", "认出桌上的每个物体和它们的位置", ["survey"]),
            ("重建场景", "为物体建模、对齐相机、检查物理", ["twin"]),
            ("生成任务", "写出成功的判定标准", ["task"]),
        ]
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("正在更新仿真")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                Text([v.sceneRound.map { "第 \($0) 轮" }, v.elapsedText, "完成后自动开始找策略"]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(stages, id: \.0) { title, detail, names in
                    let state = names.map { v.targetState($0) }
                    let running = v.alive && names.contains(v.whereTarget)
                    let done = state.allSatisfy { $0 == "passed" }
                    HStack(alignment: .top, spacing: 12) {
                        Group {
                            if running { ProgressView().controlSize(.mini) }
                            else if done { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
                            else { Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1.2).frame(width: 9, height: 9) }
                        }
                        .frame(width: 16, height: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.system(size: 13, weight: running ? .semibold : .regular))
                                .foregroundStyle(.white.opacity(running || done ? 0.95 : 0.45))
                            Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
                        }
                    }
                }
            }
            if !v.sceneLog.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(v.sceneLog.suffix(5).enumerated()), id: \.offset) { i, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(i == min(v.sceneLog.count, 5) - 1 ? 0.75 : 0.35))
                            .lineLimit(1)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
