import Foundation

struct EngineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The VIPER engine (`viper-api`): it surveys the bench, rebuilds it in simulation, searches a policy there and runs it on the robot.
final class Engine: @unchecked Sendable {
    let base: URL
    let key: String
    private let session: URLSession

    init(base: URL, key: String) {
        self.base = base
        self.key = key
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        session = URLSession(configuration: config)
    }

    var isLocal: Bool { ["127.0.0.1", "localhost"].contains(base.host ?? "") }

    func url(_ path: String) -> URL {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.union(CharacterSet(charactersIn: "?=&:"))) ?? path
        return URL(string: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + encoded)!
    }

    private func authorize(_ request: inout URLRequest) {
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    }

    @discardableResult
    func call(_ method: String, _ path: String, body: [String: Any]? = nil, timeout: Double = 20, headers: [String: String] = [:]) async throws -> JSON {
        var request = URLRequest(url: url(path), timeoutInterval: timeout)
        request.httpMethod = method
        authorize(&request)
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        }
        let (data, response) = try await session.data(for: request)
        let json = JSON.parse(data)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = json["error"]["message"].string ?? json["detail"].string ?? json["message"].string
                ?? String(decoding: data.prefix(400), as: UTF8.self)
            throw EngineError(message: message)
        }
        return json
    }

    func data(_ url: URL, timeout: Double = 20) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        authorize(&request)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 300 {
            throw EngineError(message: "HTTP \(http.statusCode)")
        }
        return data
    }

    func health() async -> Bool { (try? await call("GET", "/v1/health", timeout: 4)) != nil }
    func catalog() async throws -> JSON { try await call("GET", "/v1/catalog") }
    func runs() async throws -> [JSON] { try await call("GET", "/v1/runs?limit=20")["runs"].array }
    func run(_ id: String) async throws -> JSON { try await call("GET", "/v1/runs/\(id)") }
    func watch(_ id: String) async throws -> JSON { try await call("GET", "/v1/runs/\(id)/watch/api/state", timeout: 10) }

    func sites() async -> [JSON] { (try? await call("GET", "/v1/sites"))?["sites"].array ?? [] }
    func robots() async -> [JSON] { (try? await call("GET", "/v1/robots"))?["robots"].array ?? [] }
    func robot(_ id: String) async throws -> JSON { try await call("GET", "/v1/robots/\(id)") }

    /// A new site with a one-time code, and the command that installs the site agent with it.
    func pairing(name: String) async throws -> JSON {
        try await call("POST", "/v1/sites/pairings", body: ["name": name, "model": ""])
    }

    func register(site: String, name: String) async throws -> JSON {
        try await call("POST", "/v1/robots", body: ["site_id": site, "name": name])
    }

    func verify(_ robot: String) async throws { try await call("POST", "/v1/robots/\(robot):verify") }

    func create(robot: String, task: String, sim: String, instruction: String) async throws -> JSON {
        try await call("POST", "/v1/runs", body: [
            "robot": robot, "task": task, "sim": sim, "instruction": instruction,
            "start": true, "until": "release",
        ], timeout: 60)
    }

    /// Tells the engine's own assistant about the run; it acts on what it may and answers.
    func say(_ id: String, _ text: String) async throws -> [JSON] {
        try await call("POST", "/v1/runs/\(id)/watch/api/say", body: ["text": text], timeout: 60, headers: ["X-Viper": "1"])["messages"].array
    }

    func start(_ id: String, until: String) async throws { try await call("POST", "/v1/runs/\(id):start", body: ["until": until], timeout: 30) }
    func stop(_ id: String) async throws { try await call("POST", "/v1/runs/\(id):stop") }
    func kill(_ id: String) async throws { try await call("POST", "/v1/runs/\(id):kill") }

    func approve(_ id: String, approval: String, note: String) async throws {
        try await call("POST", "/v1/runs/\(id)/approvals/\(approval):approve", body: ["note": note])
    }

    func answer(_ id: String, request: String, text: String) async throws {
        try await call("POST", "/v1/runs/\(id)/requests/\(request):answer", body: ["answer": text])
    }

    func setLanguage(_ id: String, _ lang: String) async {
        _ = try? await call("POST", "/v1/runs/\(id)/watch/api/lang", body: ["lang": lang], headers: ["X-Viper": "1"])
    }

    func feedURL(_ id: String, _ name: String) -> URL { url("/v1/runs/\(id)/watch/feed/\(name)") }
    func fileURL(_ id: String, _ path: String) -> URL { url("/v1/runs/\(id)/watch/run/\(path)") }
}
