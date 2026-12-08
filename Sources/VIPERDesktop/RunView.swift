import Foundation

/// A run's watch state read as the four steps a user sees.
enum StepState { case pending, running, passed, failed }

struct Step: Identifiable {
    let id: String
    let title: String
    let detail: String
    var state: StepState
}

struct Episode: Identifiable {
    let id: String
    let success: Bool
    let blame: String
    let error: String
    let stage: String
}

struct Attempt: Identifiable, Equatable {
    let n: Int
    let raw: String
    var id: Int { n }

    /// `0/1 succeeded; failures: store_sg/closing_guard x1`, `training_probe`, or a list of review notes.
    var text: String {
        if raw == "training_probe" { return "Probing the simulation" }
        if let r = raw.range(of: #"^\d+/\d+"#, options: .regularExpression) {
            let score = String(raw[r])
            if let f = raw.range(of: "failures: ") {
                let blame = raw[f.upperBound...].split(separator: " ").first.map(String.init) ?? ""
                return "\(score) succeeded, stuck at \(Words.blame(blame))"
            }
            return "\(score) succeeded"
        }
        if raw.hasPrefix("[") { return "Change rejected by review, revising" }
        return raw
    }

    var succeeded: Bool {
        guard let r = raw.range(of: #"^(\d+)/(\d+)"#, options: .regularExpression) else { return false }
        let p = raw[r].split(separator: "/")
        return p.count == 2 && p[0] == p[1] && p[0] != "0"
    }
}

struct Film: Identifiable, Hashable {
    let id: String
    let path: String
    let camera: String
    let episode: String
}

/// Everything the studio shows, derived from `GET /v1/runs/{id}/watch/api/state` and `GET /v1/runs/{id}`.
struct RunView {
    var state: JSON
    var run: JSON

    var root: String? { state["root"].string }
    var instruction: String { state["brief"]["instruction"].string ?? run["brief"]["instruction"].string ?? "" }
    var process: JSON { state["process"] }
    var alive: Bool { process["alive"].bool ?? (run["ended"].bool == false && run["state"].string != "created") }
    var whereTarget: String { process["where"]["target"].string ?? run["where"]["target"].string ?? "" }
    var reason: String { process["reason"].string ?? run["reason"].string ?? "" }

    func target(_ name: String) -> JSON { state["targets"].array.first { $0["name"].string == name } ?? .null }
    func targetState(_ name: String) -> String { target(name)["state"].string ?? "" }

    var steps: [Step] {
        let groups: [(String, String, String, [String], String)] = [
            ("survey", "Understand scene", "Cameras find every object", ["survey"], "survey"),
            ("scene", "Update simulation", "Rebuild the real scene in simulation", ["twin", "task"], "task"),
            ("policy", "Find policy", "Trial and error in simulation", ["release"], "release"),
            ("real", "Robot", "Run on the real robot", ["recoveries", "real"], "real"),
        ]
        return groups.map { id, title, detail, names, final in
            var s = StepState.pending
            if names.contains(where: { targetState($0) == "failed" }) { s = .failed }
            if targetState(final) == "passed" { s = .passed }
            if alive && names.contains(whereTarget) { s = .running }
            return Step(id: id, title: title, detail: live(id, s) ?? detail, state: s)
        }
    }

    /// What a step is doing right now, or what it came to.
    private func live(_ step: String, _ s: StepState) -> String? {
        switch (step, s) {
        case ("scene", .running):
            return [sceneRound.map { "Rebuild round \($0)" }, elapsedText].compactMap { $0 }.joined(separator: " · ")
        case ("scene", .passed):
            return twinBodies.map { "\($0) objects in the scene" }
        case ("policy", .running):
            var parts: [String] = []
            if let n = attempts.last?.n ?? searchRound { parts.append("Attempt \(n)") }
            if let best = state["search"]["best"][0]["successes"].int, let n = state["search"]["best"][0]["n"].int { parts.append("best \(best)/\(n)") }
            if parts.isEmpty, let e = elapsedText { parts.append(e) }
            return parts.joined(separator: " · ")
        case ("policy", .passed):
            return simRate.map { "\(Int(($0 * 100).rounded()))% success in simulation" }
        default:
            return nil
        }
    }

    enum Phase { case waiting, survey, scene, search, ready, real, idle }

    var phase: Phase {
        if state.isNull { return .waiting }
        if alive {
            switch whereTarget {
            case "survey": return .survey
            case "twin", "task": return .scene
            case "release": return .search
            case "recoveries", "real": return .real
            default: return .scene
            }
        }
        return policyReady ? .ready : .idle
    }

    /// Why the run stopped short of a policy, in plain words; none while it runs or once it has one.
    var failure: String? {
        guard !alive, !state.isNull, !policyReady, run["state"].string == "failed" || targetFailed != nil else { return nil }
        let raw = reason.isEmpty ? (targetFailed ?? "") : reason
        return Words.failure(raw)
    }

    private var targetFailed: String? {
        state["targets"].array.first { $0["state"].string == "failed" && $0["name"].string != "real" }
            .map { $0["reason"].string ?? "\($0["name"].string ?? "") failed" }
    }

    var sceneRound: Int? { process["where"]["scene_author_round"].int }
    var searchRound: Int? { process["where"]["search_round"].int }
    var twinBodies: Int? { target("twin")["metrics"]["bodies"].int }

    var elapsed: Double? {
        guard alive, let start = process["started"].double, let now = process["time"].double, now > start else { return nil }
        return now - start
    }

    var elapsedText: String? {
        guard let e = elapsed else { return nil }
        let m = Int(e / 60)
        return m < 1 ? "Just started" : (m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min")
    }

    /// The policy search's tries, from the engine's log: `... policy attempt 9: 0/1 succeeded; failures: store_sg/closing_guard x1`.
    var attempts: [Attempt] {
        state["log"].array.compactMap { line -> Attempt? in
            guard let m = line["message"].string, let r = m.range(of: "policy attempt ") else { return nil }
            let rest = m[r.upperBound...]
            guard let colon = rest.firstIndex(of: ":"), let n = Int(rest[..<colon]) else { return nil }
            return Attempt(n: n, raw: rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
    }

    /// The engine's recent lines while it rebuilds the scene, newest last.
    var sceneLog: [String] {
        state["log"].array.suffix(12).compactMap { $0["message"].string }
            .filter { !$0.contains("policy attempt") && $0.count < 200 && (instruction.isEmpty || !$0.hasPrefix(instruction.prefix(40))) }
            .map(Words.logLine)
    }

    /// Simulation rollouts of the policy search, newest attempt first.
    var simFilms: [Film] {
        state["films"].array.compactMap { f -> (Int, Film)? in
            guard let path = f["path"].string, path.hasSuffix(".mp4"), !path.contains("targets/real/"),
                  !path.contains("/clips/") else { return nil }
            let n = path.range(of: #"attempt-(\d+)"#, options: .regularExpression)
                .flatMap { Int(path[$0].dropFirst("attempt-".count)) } ?? 0
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            return (n, Film(id: path, path: path, camera: name, episode: n > 0 ? "attempt-\(n)" : name))
        }
        .sorted { $0.0 > $1.0 }
        .map(\.1)
    }

    var policyReady: Bool { targetState("release") == "passed" }
    var onRobot: Bool { alive && whereTarget == "real" }
    var deploying: Bool { alive && (whereTarget == "real" || whereTarget == "recoveries") }
    var building: Bool { alive && !deploying }

    var simRate: Double? {
        let best = state["search"]["best"][0]
        guard let s = best["successes"].double, let n = best["n"].double, n > 0 else { return nil }
        return s / n
    }
    var simSearching: Bool { state["search"]["live"].bool ?? false }

    var feeds: [String: JSON] {
        Dictionary(state["feeds"].array.compactMap { f in f["name"].string.map { ($0, f) } }, uniquingKeysWith: { a, _ in a })
    }
    func feedLive(_ name: String) -> Bool { feeds[name]?["current"].bool ?? false }
    func hasFeed(_ name: String) -> Bool { feeds[name] != nil }

    var realEpisodes: [Episode] {
        guard state["episodes"]["source"].string == "real" else { return [] }
        return state["episodes"]["rows"].array.enumerated().map { i, row in
            Episode(id: row["instance"].string ?? "real/\(i)",
                    success: row["success"].bool ?? false,
                    blame: row["blame"].string ?? "",
                    error: row["error"].string ?? "",
                    stage: row["stage"].string ?? "")
        }
    }
    var realFailed: Bool { !alive && (targetState("real") == "failed" || realEpisodes.contains { !$0.success }) }
    var realPassed: Bool { targetState("real") == "passed" }

    /// The real episodes' films, newest build first. A film is `real_<n>_<camera>.mp4`.
    var realFilms: [Film] {
        state["films"].array.compactMap { f -> Film? in
            guard let path = f["path"].string, path.contains("targets/real/"), path.hasSuffix(".mp4") else { return nil }
            let name = (path as NSString).lastPathComponent.replacingOccurrences(of: ".mp4", with: "")
            let parts = name.split(separator: "_", maxSplits: 2).map(String.init)
            let episode = parts.count >= 2 ? parts[0] + "_" + parts[1] : name
            let camera = parts.count == 3 ? parts[2] : name
            return Film(id: path, path: path, camera: camera, episode: episode)
        }
    }

    /// The robot's cameras, as its simulation and real feeds and films name them.
    var cameras: [String] {
        var seen: [String] = []
        let names = feeds.keys.sorted().compactMap { n -> String? in
            for prefix in ["sim/", "camera/"] where n.hasPrefix(prefix) { return String(n.dropFirst(prefix.count)) }
            return nil
        } + realFilms.map(\.camera)
        for n in names where !seen.contains(n) { seen.append(n) }
        let first = ["top", "overhead", "chest", "waist", "front"]
        return seen.sorted { a, b in
            let ia = first.firstIndex(of: a) ?? first.count, ib = first.firstIndex(of: b) ?? first.count
            return ia == ib ? a < b : ia < ib
        }
    }

    var pendingApproval: JSON {
        let a = process["approval"].isNull ? run["approval"] : process["approval"]
        return a["state"].string == "pending" ? a : .null
    }
    var pendingRequest: JSON {
        let r = process["request"].isNull ? run["request"] : process["request"]
        return alive && r["id"].string != nil ? r : .null
    }

    /// What Vi said lately, for the progress feed while the engine works.
    var progress: [(Double, String)] {
        state["vi"]["messages"].array.suffix(40).compactMap { m in
            guard m["who"].string == "vi", let t = m["text"].string, !t.isEmpty else { return nil }
            return (m["seq"].double ?? 0, t)
        }.suffix(8).map { $0 }
    }

    /// The policy graph the robot runs, as files on this Mac when the engine runs here.
    var graphDir: String? {
        guard let root, let source = state["graph"]["source"].string,
              let key = target(source)["key"].string else { return nil }
        let dir = "\(root)/targets/\(source)/\(key)/graph"
        return FileManager.default.fileExists(atPath: dir + "/workflow.json") ? dir : nil
    }

    var workerPython: String? {
        let brief = state["brief"]
        let p = brief["real_options"]["python"].string ?? brief["sim_options"]["python"].string
        return p.map { ($0 as NSString).expandingTildeInPath }
    }

    var graphFlow: [JSON] { state["graph"]["flow"].array }
    var graphSubgraphs: [String: JSON] { state["graph"]["subgraphs"].object }
}

enum Words {
    static let nodes: [String: String] = [
        "look": "Look", "relay": "Relay", "wait": "Wait",
        "pick_left": "Left pick", "pick_right": "Right pick",
        "place_left": "Left place", "place_right": "Right place",
        "catch_left": "Left catch", "catch_right": "Right catch",
        "home_right": "Right home", "home_left": "Left home",
        "done": "Done", "abort": "Abort",
    ]
    static let steps: [String: String] = [
        "plan": "plan", "open": "open gripper", "close": "close gripper", "above": "move above", "down": "descend",
        "raise": "lift", "check": "check grasp", "centre": "align", "view": "look", "watch": "watch for the part",
        "ready": "get ready", "over": "move over target", "lower": "lower", "release": "release", "up": "retreat",
        "perceive": "perceive", "observe": "capture", "squeeze": "squeeze", "still": "check still held", "ident": "identify",
        "fit": "find placement", "hand_over": "hand over", "gone": "check taken", "seen": "recheck",
    ]

    static func camera(_ name: String) -> String {
        let known = ["top": "Top", "overhead": "Top", "chest": "Chest", "waist": "Waist", "front": "Front",
                     "left_wrist": "Left wrist", "right_wrist": "Right wrist", "wrist": "Wrist", "cam_waist": "Waist",
                     "cam_wrist_l": "Left wrist", "cam_wrist_r": "Right wrist"]
        return known[name] ?? name.replacingOccurrences(of: "_", with: " ")
    }

    /// `task: the goal names objects the twin lacks: ['blue_cube']` → `The scene has no blue cube.`
    static func failure(_ raw: String) -> String {
        var text = raw
        if let colon = text.firstIndex(of: ":"), ["survey", "twin", "task", "release"].contains(String(text[..<colon])) {
            text = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        if text.hasPrefix("the goal names objects the twin lacks") {
            let quoted = text.split(separator: "'", omittingEmptySubsequences: false)
            let names = stride(from: 1, to: quoted.count, by: 2).map { quoted[$0].replacingOccurrences(of: "_", with: " ") }
            return "The scene has no \(names.joined(separator: ", ")). Describe the task with objects that are there."
        }
        if text.isEmpty { return "The run stopped before it found a policy." }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func logLine(_ line: String) -> String {
        let known: [(String, String)] = [
            ("Building uploaded scene", "Reading the uploaded scene"), ("building survey", "Scanning the scene"),
            ("building twin", "Rebuilding the scene in simulation"), ("twin passed its gate", "Scene passed its checks"),
            ("building task", "Writing the task and its success check"), ("task passed its gate", "Task check passed"),
            ("building release", "Starting the policy search"), ("survey passed its gate", "Scene understood"),
        ]
        if let hit = known.first(where: { line.hasPrefix($0.0) }) { return hit.1 }
        return line
    }

    static func node(_ id: String) -> String {
        let base = id.replacingOccurrences(of: "_sg", with: "")
        return nodes[base] ?? base.replacingOccurrences(of: "_", with: " ")
    }

    /// `pick_right_sg/close` → `Right pick · close gripper`.
    static func blame(_ blame: String) -> String {
        let parts = blame.split(separator: "/").map(String.init)
        guard let first = parts.first else { return blame }
        let step = parts.count > 1 ? (steps[parts[1].replacingOccurrences(of: "_right", with: "").replacingOccurrences(of: "_left", with: "")] ?? parts[1]) : ""
        return step.isEmpty ? node(first) : "\(node(first)) · \(step)"
    }
}
