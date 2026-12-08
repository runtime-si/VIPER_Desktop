import Foundation

struct AgentStep: Identifiable, Equatable {
    enum State { case running, done, failed }
    let id = UUID()
    var icon: String
    var text: String
    var state: State = .running
}

/// Everything the agent needs about the run it works on, fixed when it starts.
struct AgentContext {
    var runId: String
    var view: RunView
    var link: RobotLink?
    var engine: Engine?
    var settings: AppSettings
}

/// Reads a failed real run (films, logs, the graph) and changes the policy graph the robot runs, the smallest change that fixes it.
@MainActor
final class PolicyAgent: ObservableObject {
    @Published var steps: [AgentStep] = []
    @Published var running = false
    @Published var summary = ""
    @Published var error = ""
    @Published var changed: [String] = []
    @Published var snapshot: URL?

    private var task: Task<Void, Never>?
    private var ctx: AgentContext?

    func start(feedback: String?, context: AgentContext) {
        guard !running else { return }
        ctx = context
        steps = []; summary = ""; error = ""; changed = []; snapshot = nil
        running = true
        task = Task { [weak self] in
            if context.view.graphDir == nil, context.engine != nil {
                await self?.relay(feedback: feedback)
            } else {
                await self?.loop(feedback: feedback)
            }
            self?.running = false
        }
    }

    /// The policy lives with a remote engine: its own assistant takes the feedback and iterates there.
    private func relay(feedback: String?) async {
        guard let ctx, let engine = ctx.engine else { return }
        let text = feedback ?? "The last real run failed. Review the films and logs, find the cause, improve the policy, and tell me when it is ready."
        steps.append(AgentStep(icon: "icloud.and.arrow.up", text: "Handed to the cloud engine"))
        do {
            let replies = try await engine.say(ctx.runId, text)
            steps[steps.count - 1].state = .done
            summary = replies.compactMap { $0["who"].string == "vi" ? $0["text"].string : nil }.joined(separator: "\n\n")
            if summary.isEmpty { summary = "The cloud engine has it and will report back in Progress when the policy is updated." }
        } catch {
            steps[steps.count - 1].state = .failed
            self.error = "The cloud engine did not respond: \(error.localizedDescription)"
        }
    }

    func cancel() {
        task?.cancel()
        running = false
        if let i = steps.lastIndex(where: { $0.state == .running }) { steps[i].state = .failed }
    }

    /// Puts the graph back as it was before this session's first change.
    func undo() {
        guard let snapshot, let dir = ctx?.view.graphDir else { return }
        let fm = FileManager.default
        let target = URL(fileURLWithPath: dir)
        try? fm.removeItem(at: target)
        try? fm.copyItem(at: snapshot, to: target)
        changed = []
        summary = "Change undone. The policy is back to how it was."
        self.snapshot = nil
    }

    // MARK: - The loop

    private func loop(feedback: String?) async {
        guard let ctx else { return }
        let key = ctx.settings.resolvedAnthropicKey
        guard !key.isEmpty else {
            error = "No AI key yet: add an Anthropic API key in Settings."
            return
        }
        guard ctx.view.graphDir != nil else {
            error = "This run has no policy yet, so there is nothing to edit."
            return
        }

        let ask = feedback.map { "The user watched the robot and says:\n\"\($0)\"\n\nFix the policy so this is solved." }
            ?? "The last real run did not succeed. Find out why from the replay frames and the log, and fix the policy."
        var messages: [[String: Any]] = [["role": "user", "content": [["type": "text", "text": ask]]]]

        for _ in 0..<40 {
            if Task.isCancelled { return }
            let reply: JSON
            do {
                reply = try await callModel(messages: messages, key: key)
            } catch {
                self.error = "Could not reach the AI: \(error.localizedDescription)"
                return
            }
            let content = reply["content"].array
            messages.append(["role": "assistant", "content": content.map { $0.any }])

            let uses = content.filter { $0["type"].string == "tool_use" }
            if uses.isEmpty {
                let text = content.compactMap { $0["type"].string == "text" ? $0["text"].string : nil }.joined(separator: "\n")
                if summary.isEmpty { summary = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                break
            }

            var results: [[String: Any]] = []
            var finished = false
            for use in uses {
                let name = use["name"].string ?? ""
                let input = use["input"]
                let stepIndex = begin(name, input)
                let (blocks, ok) = await runTool(name, input)
                if stepIndex < steps.count { steps[stepIndex].state = ok ? .done : .failed }
                results.append(["type": "tool_result", "tool_use_id": use["id"].string ?? "", "content": blocks, "is_error": !ok])
                if name == "finish" { finished = true }
            }
            messages.append(["role": "user", "content": results])
            messages = Self.trimImages(messages)
            if finished { break }
        }
        remember()
    }

    private func callModel(messages: [[String: Any]], key: String) async throws -> JSON {
        guard let ctx else { throw EngineError(message: "no run") }
        let base = ctx.settings.anthropicBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var request = URLRequest(url: URL(string: base + "/v1/messages")!, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": ctx.settings.model,
            "max_tokens": 8000,
            "system": systemPrompt(),
            "tools": Self.tools,
            "messages": messages,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        for attempt in 0..<3 {
            let (data, response) = try await URLSession.shared.data(for: request)
            let json = JSON.parse(data)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 { return json }
            if [429, 500, 502, 503, 529].contains(status), attempt < 2 {
                try await Task.sleep(nanoseconds: UInt64(4 + attempt * 6) * 1_000_000_000)
                continue
            }
            throw EngineError(message: json["error"]["message"].string ?? "HTTP \(status)")
        }
        throw EngineError(message: "no reply")
    }

    /// Images cost the most context: only the latest two tool results keep theirs.
    private static func trimImages(_ messages: [[String: Any]]) -> [[String: Any]] {
        let keepFrom = max(0, messages.count - 4)
        return messages.enumerated().map { i, m in
            guard i < keepFrom, var content = m["content"] as? [[String: Any]] else { return m }
            for j in content.indices {
                guard var blocks = content[j]["content"] as? [[String: Any]] else { continue }
                blocks = blocks.map { $0["type"] as? String == "image" ? ["type": "text", "text": "(frame shown earlier)"] : $0 }
                content[j]["content"] = blocks
            }
            var copy = m
            copy["content"] = content
            return copy
        }
    }

    // MARK: - Memory across sessions

    private var notesURL: URL? {
        guard let id = ctx?.runId else { return nil }
        let dir = AppPaths.support.appendingPathComponent("notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(id).md")
    }

    private func remember() {
        guard let url = notesURL, !summary.isEmpty else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = "\n## \(stamp)\nchanged: \(changed.joined(separator: ", "))\n\(summary)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(Data(entry.utf8)); try? handle.close()
        } else {
            try? entry.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private var notes: String {
        guard let url = notesURL, let text = try? String(contentsOf: url, encoding: .utf8) else { return "(none yet)" }
        return String(text.suffix(6000))
    }

    // MARK: - Prompt

    private func systemPrompt() -> String {
        let v = ctx?.view
        return """
        You are the policy engineer inside VIPER Desktop. A user who never sees code describes a robot task; VIPER \
        surveyed the bench, rebuilt it in simulation and found a policy there. Now the policy runs on the real robot, \
        and your job is to make it succeed there, iterating like a senior robotics engineer who sits next to the user.

        Task: \(v?.instruction ?? "")

        The policy is a graph you can edit (paths are relative to its folder):
        - workflow.json: `nodes` (type script | tool | subgraph | end), `edges`, `conditional_edges` routing on a \
        node's outcome, and `subgraphs`, each a small graph of skills (plan, open, above, down, close, raise, check …). \
        Tool nodes call the robot (go_to_pose, open_gripper, close_gripper, get_observation, look, wait_steps).
        - scripts/*.py: one script per skill node; they share helpers (e.g. grasp.py, perceive.py, kinds.py). \
        Tunable numbers are module constants, each followed by a one-line docstring saying what it is for and the \
        evidence behind it (for example "(real, 2026-12-08)"). Keep that style.
        - params.json: ranges the simulation search may tune.

        How to work:
        1. run_overview first. Then view_replay on the cameras that show the failure: look at the frames before \
        deciding anything, and narrow the time window to the moment it went wrong. read_log around the failing node.
        2. State one concrete cause. The user's words are ground truth about what the robot did; numbers they give \
        (e.g. "3.5 cm further forward", "8 cm lower") are applied exactly.
        3. Make the smallest change that removes that cause. Keep everything that works: do not touch other \
        arms, other skills or tuned constants unless the failure is there. Earlier sessions' changes are listed \
        below; do not undo one that fixed something unless the user asks.
        4. Prefer closed-loop skills over timing: confirm a grasp (gripper width, wrist camera) before moving on, \
        try again when a grasp misses instead of giving up or stopping, decide from what the cameras see now rather \
        than from where things were earlier, never close on a place where perception saw nothing, keep the two \
        arms' decisions independent so one never waits on the other without need, and stay within the robot's \
        limits in the brief (lowest z, speed).
        5. check_policy after every change and fix what it reports.
        6. finish with a summary for the user: 2-4 short sentences in the language the user wrote in (English if \
        unsure), about what the robot did wrong and what it will now do differently, in plain words. Never show \
        code, file names, variable names or JSON to the user.

        You never start or stop the robot; the user deploys with one click after you finish. Be quick: a person is \
        standing at the robot waiting.

        Robot limits from the brief: \(v?.state["brief"]["real_options"]["limits"].text() ?? "{}")

        Earlier sessions on this task:
        \(notes)
        """
    }

    static let tools: [[String: Any]] = [
        tool("run_overview", "Where the run is: steps, simulation success, each real episode's result and the node blamed, the graph's flow, recent engine messages.", [:]),
        tool("view_replay", "Frames from the latest real episode's film of one camera (run_overview lists the cameras), evenly spread over [from, to] (fractions of the film's length). Look before you decide.", [
            "camera": ["type": "string"],
            "frames": ["type": "integer", "description": "1-12, default 6"],
            "from": ["type": "number", "description": "0-1, default 0"],
            "to": ["type": "number", "description": "0-1, default 1"],
        ], required: ["camera"]),
        tool("read_log", "Lines of the latest real episode's worker log: the last `tail` lines, or those matching `pattern` (a regular expression).", [
            "pattern": ["type": "string"], "tail": ["type": "integer", "description": "default 120"],
        ]),
        tool("list_policy", "The policy graph: top-level nodes and routes, each subgraph's skills and the script it calls, the scripts' sizes and params.json.", [:]),
        tool("read_policy_file", "A file of the policy folder with line numbers.", [
            "path": ["type": "string"], "start": ["type": "integer"], "end": ["type": "integer"],
        ], required: ["path"]),
        tool("edit_policy_file", "Replace `old` (which must occur exactly once) with `new` in a file of the policy folder.", [
            "path": ["type": "string"], "old": ["type": "string"], "new": ["type": "string"],
        ], required: ["path", "old", "new"]),
        tool("write_policy_file", "Write a whole file of the policy folder (a new skill script, or workflow.json).", [
            "path": ["type": "string"], "content": ["type": "string"],
        ], required: ["path", "content"]),
        tool("check_policy", "Validate workflow.json against its scripts and compile every script.", [:]),
        tool("robot_look", "A read-only command on the robot's computer over SSH (ls, cat, tail, grep, tmux ls, ss, pgrep …).", [
            "command": ["type": "string"],
        ], required: ["command"]),
        tool("finish", "End the session with the summary the user reads.", [
            "summary": ["type": "string"],
        ], required: ["summary"]),
    ]

    private static func tool(_ name: String, _ description: String, _ props: [String: Any], required: [String] = []) -> [String: Any] {
        ["name": name, "description": description,
         "input_schema": ["type": "object", "properties": props, "required": required]]
    }

    // MARK: - Steps the user sees

    private func begin(_ name: String, _ input: JSON) -> Int {
        let path = input["path"].string ?? ""
        let (icon, text): (String, String) = {
            switch name {
            case "run_overview": return ("list.bullet.rectangle", "Reviewing the run")
            case "view_replay":
                return ("film", "Watching the real film · \(Words.camera(input["camera"].string ?? ""))")
            case "read_log": return ("text.magnifyingglass", "Reading the run log")
            case "list_policy": return ("point.3.connected.trianglepath.dotted", "Reading the policy graph")
            case "read_policy_file": return ("eye", "Studying \(skillName(path))")
            case "edit_policy_file", "write_policy_file": return ("wand.and.stars", "Adjusting \(skillName(path))")
            case "check_policy": return ("checkmark.shield", "Checking the new policy runs")
            case "robot_look": return ("cpu", "Looking at the robot")
            case "finish": return ("sparkles", "Summing up")
            default: return ("circle", name)
            }
        }()
        if let last = steps.last, last.text == text, last.state != .running {
            steps[steps.count - 1].state = .running
            return steps.count - 1
        }
        steps.append(AgentStep(icon: icon, text: text))
        return steps.count - 1
    }

    /// `scripts/watch_left.py` → `Left catch · Watch for the part`, from which subgraph node calls it.
    private func skillName(_ path: String) -> String {
        let file = (path as NSString).lastPathComponent
        if file == "workflow.json" { return "Policy flow" }
        if file == "params.json" { return "Parameters" }
        for (sg, body) in ctx?.view.graphSubgraphs ?? [:] {
            for node in body["nodes"].array where node["calls"].string == file {
                let id = node["id"].string ?? ""
                return "\(Words.node(sg)) · \(Words.steps[id] ?? id)"
            }
        }
        let stem = file.replacingOccurrences(of: ".py", with: "")
        let shared = ["grasp": "Grasp geometry", "perceive": "Perception", "kinds": "Object classes", "relay": "Relay", "vlm": "Vision model check"]
        return shared[stem] ?? Words.node(stem)
    }

    // MARK: - Tools

    private func runTool(_ name: String, _ input: JSON) async -> ([[String: Any]], Bool) {
        do {
            switch name {
            case "run_overview": return (text(overview()), true)
            case "view_replay": return (try await viewReplay(input), true)
            case "read_log": return (text(try readLog(input)), true)
            case "list_policy": return (text(try listPolicy()), true)
            case "read_policy_file": return (text(try readFile(input)), true)
            case "edit_policy_file": return (text(try editFile(input)), true)
            case "write_policy_file": return (text(try writeFile(input)), true)
            case "check_policy": let (out, ok) = await checkPolicy(); return (text(out), ok)
            case "robot_look": return (text(try await robotLook(input)), true)
            case "finish":
                summary = input["summary"].string ?? ""
                return (text("ok"), true)
            default: return (text("unknown tool \(name)"), false)
            }
        } catch {
            return (text("error: \(error.localizedDescription)"), false)
        }
    }

    private func text(_ s: String) -> [[String: Any]] {
        [["type": "text", "text": s.count > 16000 ? String(s.prefix(16000)) + "\n… (cut)" : s]]
    }

    private var graph: URL {
        get throws {
            guard let dir = ctx?.view.graphDir else { throw EngineError(message: "the policy folder is not on this Mac") }
            return URL(fileURLWithPath: dir)
        }
    }

    private func resolve(_ path: String) throws -> URL {
        let clean = path.trimmingCharacters(in: .whitespaces)
        guard !clean.contains(".."), !clean.hasPrefix("/") else { throw EngineError(message: "paths stay inside the policy folder") }
        return try graph.appendingPathComponent(clean)
    }

    private func overview() -> String {
        guard let v = ctx?.view else { return "" }
        var lines = ["instruction: \(v.instruction)"]
        lines.append("steps: " + v.steps.map { "\($0.id)=\($0.state)" }.joined(separator: ", "))
        for t in v.state["targets"].array {
            lines.append("target \(t["name"].string ?? ""): \(t["state"].string ?? "") \(t["reason"].string ?? "")")
        }
        if let r = v.simRate { lines.append(String(format: "simulation success: %.0f%%", r * 100)) }
        for e in v.realEpisodes {
            lines.append("real episode \(e.id): \(e.success ? "success" : "FAILED") blame=\(e.blame) stage=\(e.stage) error=\(e.error)")
        }
        if !v.reason.isEmpty { lines.append("run reason: \(v.reason)") }
        lines.append("cameras: \(v.cameras.joined(separator: ", "))")
        lines.append("graph flow:")
        for n in v.graphFlow {
            let exits = n["exits"].object.map { "\($0.key)->\($0.value.string ?? "")" }.sorted().joined(separator: " ")
            lines.append("  \(n["id"].string ?? "") [\(n["type"].string ?? "") \(n["ref"].string ?? "")] \(exits)")
        }
        lines.append("blames: \(v.state["graph"]["blames"].text())")
        lines.append("recent engine messages:")
        lines += v.progress.map { "  - \($0.1.prefix(300))" }
        return lines.joined(separator: "\n")
    }

    private func viewReplay(_ input: JSON) async throws -> [[String: Any]] {
        guard let ctx else { return [] }
        let camera = input["camera"].string ?? "top"
        let films = ctx.view.realFilms.filter { $0.camera == camera }
        guard let film = films.first else { throw EngineError(message: "no real film of \(camera) yet") }
        guard let url = await Films.local(film, root: ctx.view.root, engine: ctx.engine, runId: ctx.runId) else {
            throw EngineError(message: "could not fetch the film")
        }
        let frames = await Films.frames(url, count: input["frames"].int ?? 6,
                                        from: input["from"].double ?? 0, to: input["to"].double ?? 1)
        guard !frames.isEmpty else { throw EngineError(message: "could not read frames from the film") }
        var blocks: [[String: Any]] = [["type": "text", "text": "\(film.episode) \(camera): \(frames.count) frames"]]
        for (t, jpeg) in frames {
            blocks.append(["type": "text", "text": String(format: "t=%.1fs", t)])
            blocks.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]])
        }
        return blocks
    }

    private func readLog(_ input: JSON) throws -> String {
        guard let root = ctx?.view.root else { throw EngineError(message: "the run's files are not on this Mac") }
        let jobs = URL(fileURLWithPath: root).appendingPathComponent("jobs/real")
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: jobs, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let latest = dirs.max { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        let log = latest?.appendingPathComponent("worker-0.log")
        let fallback = URL(fileURLWithPath: root).appendingPathComponent("live/run.log")
        guard let file = [log, fallback].compactMap({ $0 }).first(where: { fm.fileExists(atPath: $0.path) }),
              let content = try? String(contentsOf: file, encoding: .utf8) else { throw EngineError(message: "no log yet") }
        var lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let pattern = input["pattern"].string, !pattern.isEmpty,
           let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
            lines = lines.filter { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        }
        let tail = max(1, min(input["tail"].int ?? 120, 400))
        return lines.suffix(tail).map { $0.count > 400 ? String($0.prefix(400)) + "…" : $0 }.joined(separator: "\n")
    }

    private func listPolicy() throws -> String {
        let dir = try graph
        let workflow = JSON.parse((try? Data(contentsOf: dir.appendingPathComponent("workflow.json"))) ?? Data())
        var lines = ["top-level nodes:"]
        for (id, n) in workflow["nodes"].object.sorted(by: { $0.key < $1.key }) {
            lines.append("  \(id): \(n["type"].string ?? "") \(n["ref"].string ?? n["script"].string ?? "")")
        }
        lines.append("edges: \(workflow["edges"].text())")
        lines.append("conditional_edges: \(workflow["conditional_edges"].text(limit: 3000))")
        for (sg, body) in workflow["subgraphs"].object.sorted(by: { $0.key < $1.key }) {
            let nodes = body["nodes"].object.map { id, n in
                "\(id)(\(n["script"].string ?? n["tool"].string ?? n["type"].string ?? ""))"
            }.sorted().joined(separator: " ")
            lines.append("subgraph \(sg): \(nodes)")
        }
        let scripts = dir.appendingPathComponent("scripts")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: scripts.path)) ?? []).filter { $0.hasSuffix(".py") }.sorted()
        lines.append("scripts:")
        for f in files {
            let n = (try? String(contentsOf: scripts.appendingPathComponent(f), encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0
            lines.append("  scripts/\(f) (\(n) lines)")
        }
        return lines.joined(separator: "\n")
    }

    private func readFile(_ input: JSON) throws -> String {
        let url = try resolve(input["path"].string ?? "")
        let content = try String(contentsOf: url, encoding: .utf8)
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        let start = max(1, input["start"].int ?? 1)
        let end = min(lines.count, input["end"].int ?? (start + 599))
        guard start <= end else { return "(\(lines.count) lines)" }
        return (start...end).map { String(format: "%5d| ", $0) + lines[$0 - 1] }.joined(separator: "\n")
            + (end < lines.count ? "\n… \(lines.count - end) more lines" : "")
    }

    private func snapshotOnce() throws {
        guard snapshot == nil, let ctx else { return }
        let stamp = DateFormatter.stamp.string(from: Date())
        let dest = AppPaths.support.appendingPathComponent("snapshots/\(ctx.runId)/\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: try graph, to: dest)
        snapshot = dest
    }

    private func editFile(_ input: JSON) throws -> String {
        let path = input["path"].string ?? ""
        let url = try resolve(path)
        let content = try String(contentsOf: url, encoding: .utf8)
        let old = input["old"].string ?? "", new = input["new"].string ?? ""
        let count = content.components(separatedBy: old).count - 1
        guard !old.isEmpty, count == 1 else { throw EngineError(message: "`old` occurs \(count) times; give a unique snippet") }
        try snapshotOnce()
        try content.replacingOccurrences(of: old, with: new).write(to: url, atomically: true, encoding: .utf8)
        if !changed.contains(path) { changed.append(path) }
        return "edited \(path)"
    }

    private func writeFile(_ input: JSON) throws -> String {
        let path = input["path"].string ?? ""
        let url = try resolve(path)
        try snapshotOnce()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (input["content"].string ?? "").write(to: url, atomically: true, encoding: .utf8)
        if !changed.contains(path) { changed.append(path) }
        return "wrote \(path)"
    }

    private func checkPolicy() async -> (String, Bool) {
        guard let dir = try? graph.path else { return ("no policy folder", false) }
        let python = ctx?.view.workerPython.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil } ?? "/usr/bin/python3"
        let script = """
        import json, glob, py_compile, sys
        problems = []
        try:
            json.load(open('workflow.json'))
        except Exception as e:
            problems.append(f'workflow.json: {e}')
        for f in sorted(glob.glob('scripts/*.py')):
            try:
                py_compile.compile(f, doraise=True)
            except Exception as e:
                problems.append(str(e))
        try:
            from gap.runtime import executor
            for r in executor.validate_workflow(executor.load_workflow('workflow.json')):
                if 'error' in str(r).lower():
                    problems.append(str(r))
        except ImportError:
            pass
        except Exception as e:
            problems.append(f'validate: {e}')
        print('\\n'.join(problems) or 'OK')
        sys.exit(1 if problems else 0)
        """
        let r = await Shell.run(python, ["-c", script], cwd: dir, timeout: 90)
        return (r.both.isEmpty ? (r.ok ? "OK" : "failed") : r.both, r.ok)
    }

    private func robotLook(_ input: JSON) async throws -> String {
        guard let link = ctx?.link else { throw EngineError(message: "no robot connected") }
        let command = input["command"].string ?? ""
        let allowed: Set<String> = ["ls", "cat", "tail", "head", "grep", "rg", "tmux", "ss", "pgrep", "ps", "df", "uptime",
                                    "test", "stat", "find", "wc", "date", "hostname", "nvidia-smi", "free", "echo", "sort", "uniq", "cut"]
        let forbidden = [">", "rm ", "kill", "reboot", "shutdown", "sudo", "mv ", "cp ", "chmod", "tee ", "dd ", "poweroff",
                         "systemctl", "touch", "new-session", "send-keys", "kill-session", "`", "$("]
        if forbidden.contains(where: { command.contains($0) }) { throw EngineError(message: "only read-only commands") }
        let segments = command.components(separatedBy: CharacterSet(charactersIn: ";|&")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for s in segments {
            let first = s.split(separator: " ").first.map(String.init) ?? ""
            guard allowed.contains(first) else { throw EngineError(message: "`\(first)` is not allowed; read-only commands only") }
            if first == "tmux", !s.hasPrefix("tmux ls") { throw EngineError(message: "only `tmux ls`") }
        }
        let r = await link.run(command, timeout: 20)
        return r.both
    }
}

extension DateFormatter {
    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()
}
