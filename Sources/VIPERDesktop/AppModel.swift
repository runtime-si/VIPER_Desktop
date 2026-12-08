import AppKit
import SwiftUI

enum Phase { case connect, task, studio }

struct ConnectCheck: Identifiable, Equatable {
    enum State { case waiting, running, ok, failed }
    let id: String
    var title: String
    var detail = ""
    var state: State = .waiting
}

/// What the robot still needs before VIPER can drive it.
enum Onboarding: Equatable {
    case none
    /// No site in VIPER for this computer: install the site agent with a pairing code.
    case install
    /// Its site agent is installed but not running.
    case start
    case working(String)
    case failed(String)
}

struct RecentTask: Identifiable {
    let id: String
    let instruction: String
    let state: String
}

@MainActor
final class AppModel: ObservableObject {
    @Published var phase: Phase = .connect
    @Published var settings = AppSettings.load() { didSet { settings.save() } }

    // Connection
    @Published var linkText = ""
    @Published var keyPath = ""
    @Published var link: RobotLink?
    @Published var probe = RobotProbe()
    @Published var checks: [ConnectCheck] = []
    @Published var connecting = false
    @Published var connectError = ""
    @Published var onboarding: Onboarding = .none
    @Published var sudoPassword = ""

    // The robot as the engine knows it
    @Published var engine: Engine?
    @Published var robotName = ""
    @Published var robotLabel = ""
    @Published var taskKind = "instructed"
    @Published var simName = ""
    @Published var examples: [String] = []
    @Published var recent: [RecentTask] = []
    private var onboardEngine: Engine?
    private var onboardSite: String?

    // Run
    @Published var runId: String?
    @Published var view = RunView(state: .null, run: .null)
    @Published var starting = false
    @Published var toast: String?
    @Published var confirmDeploy = false
    @Published var armed = false
    @Published var stopping = false

    let agent = PolicyAgent()
    private var poll: Task<Void, Never>?
    private var approved: Set<String> = []
    private var answered: Set<String> = []
    private var iteratedFor: Set<String> = []

    init() {
        linkText = settings.lastLink
        keyPath = settings.sshKey ?? ""
        let args = CommandLine.arguments
        func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        if let robot = arg("--robot") {
            let open = arg("--open")
            Task { @MainActor in
                for (url, key) in settings.engineCandidates {
                    let e = Engine(base: url, key: key)
                    guard await e.health(), let catalog = try? await e.catalog(),
                          catalog["robots"].array.contains(where: { $0["name"].string == robot }) else { continue }
                    await use(e, robot: robot, label: robot)
                    if let open { self.open(open) }
                    return
                }
            }
        } else if let link = arg("--connect") {
            linkText = link
            if let key = arg("--key") { keyPath = key }
            let open = arg("--open")
            Task { @MainActor in
                connect()
                while connecting { try? await Task.sleep(nanoseconds: 200_000_000) }
                if let open, engine != nil { self.open(open) }
            }
        }
    }

    // MARK: - Connect

    func chooseKey() {
        let panel = NSOpenPanel()
        panel.title = "选择 SSH 私钥"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let copy = Self.privateKey(url.path) { keyPath = copy } else { connectError = "读不了这个密钥文件" }
    }

    /// ssh refuses a key others can read, as a downloaded one usually is: use a copy only the user can read.
    static func privateKey(_ path: String) -> String? {
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: path) else { return nil }
        let mode = (try? fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0
        if mode & 0o077 == 0 { return path }
        let dir = AppPaths.support.appendingPathComponent("keys", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = (path as NSString).lastPathComponent.replacingOccurrences(of: " ", with: "_")
        let copy = dir.appendingPathComponent(name)
        try? fm.removeItem(at: copy)
        do {
            try fm.copyItem(atPath: path, toPath: copy.path)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
            return copy.path
        } catch {
            return nil
        }
    }

    func connect() {
        guard !connecting else { return }
        if !keyPath.isEmpty, let safe = Self.privateKey(keyPath) { keyPath = safe }
        guard var parsed = RobotLink.parse(linkText, key: keyPath.isEmpty ? nil : keyPath) else {
            connectError = "请输入机器人的 SSH 地址，例如 ssh user@robot.local"
            return
        }
        if let i = parsed.args.firstIndex(of: "-i"), i + 1 < parsed.args.count,
           let safe = Self.privateKey(parsed.args[i + 1]) {
            parsed.args[i + 1] = safe
        }
        connectError = ""
        onboarding = .none
        connecting = true
        checks = [
            ConnectCheck(id: "ssh", title: "SSH"),
            ConnectCheck(id: "robot", title: "机器人"),
            ConnectCheck(id: "engine", title: "VIPER"),
        ]
        Task {
            defer { connecting = false }
            set("ssh", .running)
            let r = await parsed.run(RobotProbe.script, timeout: 20)
            guard r.ok else {
                set("ssh", .failed, r.lastError.isEmpty ? "连不上" : r.lastError)
                connectError = "SSH 连不上机器人。检查地址、网络和密钥。"
                return
            }
            let p = RobotProbe(output: r.out)
            probe = p
            link = parsed
            settings.lastLink = linkText
            settings.sshKey = keyPath.isEmpty ? nil : keyPath
            if settings.stopCommand.isEmpty, let stop = p.stopFile { settings.stopCommand = "touch \(stop)" }
            set("ssh", .ok, "\(parsed.host)")
            set("robot", .ok, "\(p.hostname) · \(p.summary)")

            set("engine", .running)
            await locate()
        }
    }

    /// Finds the robot in an engine by the computer's hostname; failing that, sets up what it needs.
    private func locate() async {
        var reachable: [Engine] = []
        for (url, key) in settings.engineCandidates {
            let e = Engine(base: url, key: key)
            guard await e.health() else { continue }
            reachable.append(e)
            let sites = await e.sites().filter { $0["revoked"].isNull && $0["host"]["hostname"].string == probe.hostname }
            let site = sites.first { $0["connected"].bool == true } ?? sites.first
            if let site, let siteId = site["id"].string {
                if let robot = await e.robots().first(where: { $0["site_id"].string == siteId }), let id = robot["id"].string {
                    await use(e, robot: id, label: robot["name"].string ?? id)
                    return
                }
                if onboardSite == nil { onboardEngine = e; onboardSite = siteId }
                continue
            }
            if e.isLocal, onboardSite == nil {
                let catalog = (try? await e.catalog()) ?? .null
                let real = catalog["robots"].array.filter { $0["stand_in"].bool != true }
                if real.count == 1, let name = real[0]["name"].string {
                    await use(e, robot: name, label: real[0]["description"].string ?? name)
                    return
                }
            }
        }
        guard let e = onboardEngine ?? reachable.first(where: { !$0.isLocal }) ?? reachable.first else {
            set("engine", .failed, "找不到引擎")
            connectError = "连不上 VIPER 引擎。检查网络，或在设置里填写引擎地址和密钥。"
            return
        }
        onboardEngine = e
        if let siteId = onboardSite {
            let site = await e.sites().first { $0["id"].string == siteId } ?? .null
            if site["connected"].bool == true {
                set("engine", .running, "注册机器人")
                await register(e, site: siteId)
            } else {
                set("engine", .failed, "连接器未运行")
                onboarding = .start
            }
        } else {
            set("engine", .failed, "还没有接入")
            onboarding = .install
        }
    }

    /// The user gave the robot's password: install or start the site agent, then register the robot.
    func finishOnboarding() {
        guard let link, let e = onboardEngine else { return }
        let mode = onboarding
        let password = sudoPassword
        sudoPassword = ""
        Task {
            if mode == .install {
                onboarding = .working("申请配对码")
                let pairing: JSON
                do { pairing = try await e.pairing(name: probe.hostname) } catch {
                    onboarding = .failed("拿不到配对码：\(error.localizedDescription)")
                    return
                }
                guard let code = pairing["code"].string, let site = pairing["site_id"].string else {
                    onboarding = .failed("引擎没有返回配对码")
                    return
                }
                onboardSite = site
                onboarding = .working("在机器人上安装 VIPER 连接器（约 1–3 分钟）")
                let api = e.base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let r = await root(link, "curl -fsSL \(api)/install.sh | bash -s -- --pair \(code) --api \(api)", password: password, timeout: 900)
                guard r.ok else {
                    onboarding = .failed(r.lastError.isEmpty ? "安装失败" : r.lastError)
                    return
                }
            } else {
                onboarding = .working("启动 VIPER 连接器")
                let r = await root(link, "systemctl start viper-agent", password: password, timeout: 60)
                guard r.ok else {
                    onboarding = .failed(r.lastError.isEmpty ? "启动失败" : r.lastError)
                    return
                }
            }
            onboarding = .working("等待机器人上线")
            guard let site = onboardSite, await waitConnected(e, site: site) else {
                onboarding = .failed("连接器启动了，但 2 分钟内没有连上 VIPER。查看机器人上的 viper-agent 日志。")
                return
            }
            await register(e, site: site)
        }
    }

    private func root(_ link: RobotLink, _ command: String, password: String, timeout: Double) async -> ShellResult {
        probe.sudoFree ? await link.run("sudo -n bash -c '\(command)'", timeout: timeout)
            : await link.sudo(command, password: password, timeout: timeout)
    }

    private func waitConnected(_ e: Engine, site: String) async -> Bool {
        for _ in 0..<60 {
            if await e.sites().first(where: { $0["id"].string == site })?["connected"].bool == true { return true }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return false
    }

    private func register(_ e: Engine, site: String) async {
        onboarding = .working("注册机器人，运行自检")
        let robot: JSON
        do { robot = try await e.register(site: site, name: probe.hostname) } catch {
            onboarding = .failed("注册失败：\(error.localizedDescription)")
            return
        }
        guard let id = robot["id"].string else { onboarding = .failed("引擎没有返回机器人编号"); return }
        for _ in 0..<90 {
            let r = (try? await e.robot(id)) ?? .null
            switch r["check"]["state"].string {
            case "passed":
                onboarding = .none
                await use(e, robot: id, label: r["name"].string ?? id)
                return
            case "failed":
                let failed = r["check"]["results"].array.first { $0["ok"].bool == false }
                onboarding = .failed("自检没通过：\(failed?["name"].string ?? "") \(failed?["detail"].string ?? "")")
                return
            default:
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        onboarding = .failed("自检超时。机器人可能在等人确认上电。")
    }

    /// The robot is known: pick its task and simulator from what the engine offers for it.
    private func use(_ e: Engine, robot: String, label: String) async {
        engine = e
        robotName = robot
        robotLabel = label
        let catalog = (try? await e.catalog()) ?? .null
        let combos = catalog["combos"].array.filter { $0["robot"].string == robot }
        let combo = combos.first { $0["task"].string == "instructed" } ?? combos.first
        taskKind = combo?["task"].string ?? "instructed"
        simName = combo?["sim"].string ?? ""
        examples = catalog["tasks"].array.filter { $0["name"].string == taskKind }.flatMap { $0["examples"].array.compactMap(\.string) }
        set("engine", .ok, "\(e.isLocal ? "本机" : "云端") · \(label)")
        await loadRecent()
        try? await Task.sleep(nanoseconds: 400_000_000)
        withAnimation(.easeInOut(duration: 0.35)) { phase = .task }
    }

    private func set(_ id: String, _ state: ConnectCheck.State, _ detail: String = "") {
        guard let i = checks.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            checks[i].state = state
            if !detail.isEmpty { checks[i].detail = detail }
        }
    }

    func disconnect() {
        poll?.cancel()
        runId = nil
        checks = []
        onboarding = .none
        withAnimation(.easeInOut(duration: 0.35)) { phase = .connect }
    }

    func loadRecent() async {
        guard let engine else { return }
        let runs = (try? await engine.runs()) ?? []
        recent = runs.filter { r in
            let b = r["brief"]
            return b["real"].string == robotName || b["robot"].string == robotName || b.isNull
        }
        .prefix(5).compactMap { r in
            guard let id = r["id"].string else { return nil }
            return RecentTask(id: id, instruction: r["brief"]["instruction"].string ?? id, state: r["state"].string ?? "")
        }
    }

    // MARK: - Task

    func createTask(_ text: String) {
        let instruction = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, let engine, !starting else { return }
        starting = true
        Task {
            defer { starting = false }
            do {
                let made = try await engine.create(robot: robotName, task: taskKind, sim: simName, instruction: instruction)
                guard let id = made["id"].string else { throw EngineError(message: "引擎没有返回任务编号") }
                open(id)
            } catch {
                flash("没能开始：\(error.localizedDescription)")
            }
        }
    }

    func open(_ id: String) {
        runId = id
        view = RunView(state: .null, run: .null)
        armed = false
        withAnimation(.easeInOut(duration: 0.35)) { phase = .studio }
        if let engine { Task { await engine.setLanguage(id, "zh") } }
        startPolling()
    }

    func backToTasks() {
        poll?.cancel()
        Task { await loadRecent() }
        withAnimation(.easeInOut(duration: 0.35)) { phase = .task }
    }

    private func startPolling() {
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
        }
    }

    func refresh() async {
        guard let engine, let id = runId else { return }
        async let state = try? engine.watch(id)
        async let run = try? engine.run(id)
        let (s, r) = await (state, run)
        guard id == runId, let s else { return }
        view = RunView(state: s, run: r ?? .null)
        react()
    }

    /// What happens without a click: approving the robot run the user already confirmed, and iterating after a failure.
    private func react() {
        guard let engine, let id = runId else { return }
        if let aid = view.pendingApproval["id"].string, !approved.contains(aid) {
            if armed {
                approved.insert(aid)
                Task { try? await engine.approve(id, approval: aid, note: "operator at the E-stop (VIPER Desktop)") }
            } else if !confirmDeploy {
                confirmDeploy = true
            }
        }
        let mark = (view.target("real")["key"].string ?? "") + "\(view.realEpisodes.count)"
        if view.realFailed, settings.autoIterate, !agent.running, !iteratedFor.contains(mark) {
            iteratedFor.insert(mark)
            iterate(nil)
        }
    }

    // MARK: - Deploy and stop

    func requestDeploy() {
        guard view.policyReady, !view.alive else { return }
        if probe.armBusy {
            flash("有人正在使用真臂，等对方结束后再部署。")
            return
        }
        confirmDeploy = true
    }

    /// The user confirmed someone is at the E-stop: run the policy on the robot.
    func deploy() {
        confirmDeploy = false
        armed = true
        guard let engine, let id = runId else { return }
        if let aid = view.pendingApproval["id"].string {
            approved.insert(aid)
            Task { try? await engine.approve(id, approval: aid, note: "operator at the E-stop (VIPER Desktop)") }
            return
        }
        archiveRegressions()
        Task {
            do {
                try await engine.start(id, until: "real")
                flash("正在部署到真机")
            } catch {
                flash("部署失败：\(error.localizedDescription)")
            }
        }
    }

    /// A failed real episode files a regression that would send the run back to rebuild in simulation; the user
    /// iterates on the robot instead, so the regressions are set aside before going on.
    private func archiveRegressions() {
        guard let root = view.root, view.graphDir != nil else { return }
        let fm = FileManager.default
        let inbox = URL(fileURLWithPath: root).appendingPathComponent("inputs/regressions")
        let shelf = URL(fileURLWithPath: root).appendingPathComponent("inputs/regressions.desktop")
        guard let files = try? fm.contentsOfDirectory(atPath: inbox.path), !files.isEmpty else { return }
        try? fm.createDirectory(at: shelf, withIntermediateDirectories: true)
        for f in files {
            try? fm.moveItem(at: inbox.appendingPathComponent(f), to: shelf.appendingPathComponent("\(Int(Date().timeIntervalSince1970))_\(f)"))
        }
    }

    func cancelDeploy() {
        confirmDeploy = false
        guard let engine, let id = runId, let aid = view.pendingApproval["id"].string else { return }
        approved.insert(aid)
        Task { try? await engine.call("POST", "/v1/runs/\(id)/approvals/\(aid):reject", body: ["note": "not now"]) }
    }

    /// Stop the arms first (the robot's own stop, when it has one), then the run.
    func stop() {
        guard let id = runId, let engine else { return }
        stopping = true
        armed = false
        Task {
            defer { stopping = false }
            if let link, !settings.stopCommand.isEmpty {
                _ = await link.run(settings.stopCommand, timeout: 10)
            }
            try? await engine.stop(id)
            flash("已停机")
            await refresh()
        }
    }

    func answerRequest() {
        guard let engine, let id = runId, let rid = view.pendingRequest["id"].string else { return }
        answered.insert(rid)
        Task { try? await engine.answer(id, request: rid, text: "Done") }
    }

    func requestVisible() -> Bool {
        guard let rid = view.pendingRequest["id"].string else { return false }
        return !answered.contains(rid)
    }

    func rebuild() {
        guard let engine, let id = runId else { return }
        Task {
            do { try await engine.start(id, until: "release") } catch { flash(error.localizedDescription) }
        }
    }

    // MARK: - Feedback

    /// What the user typed: a stop or go said in words acts at once, anything else goes to the agent.
    func say(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let lower = t.lowercased()
        if ["停机", "停", "停止", "stop", "急停"].contains(lower) { stop(); return }
        if ["开始", "上真机", "部署", "重来", "再来一次", "start", "go", "deploy"].contains(lower) { requestDeploy(); return }
        iterate(t)
    }

    func iterate(_ feedback: String?) {
        guard let id = runId else { return }
        agent.start(feedback: feedback, context: AgentContext(runId: id, view: view, link: link, engine: engine, settings: settings))
    }

    func flash(_ message: String) {
        withAnimation(.easeOut(duration: 0.2)) { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if toast == message { withAnimation(.easeOut(duration: 0.3)) { toast = nil } }
        }
    }
}
