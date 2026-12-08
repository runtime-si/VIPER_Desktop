import Foundation

/// What the app remembers between launches. Keys left empty are read from the VIPER config on this Mac.
struct AppSettings: Codable, Equatable {
    var engineURL = ""
    var engineKey = ""
    var anthropicKey = ""
    var anthropicBase = "https://api.anthropic.com"
    var model = "claude-sonnet-5-5"
    var stopCommand = ""
    var autoIterate = true
    var lastLink = ""
    var sshKey: String?

    private static let defaultsKey = "viper.desktop.settings"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
    }

    var resolvedAnthropicKey: String {
        anthropicKey.isEmpty ? (ViperConfig.value("ANTHROPIC_API_KEY") ?? "") : anthropicKey
    }

    /// The engines to ask about a robot: one set by hand, VIPER's cloud, then one running on this Mac.
    var engineCandidates: [(URL, String)] {
        var list: [(URL, String)] = []
        if let u = URL(string: engineURL), !engineURL.isEmpty { list.append((u, engineKey)) }
        let cloud = ViperConfig.value("VIPER_HOSTED_URL") ?? "https://api.viper.runtime.si"
        let cloudKey = engineKey.isEmpty ? (ViperConfig.apiKey ?? ViperConfig.value("VIPER_HOSTED_KEY") ?? "") : engineKey
        if let u = URL(string: cloud), cloud != engineURL { list.append((u, cloudKey)) }
        list.append((URL(string: "http://127.0.0.1:8600")!, ""))
        return list
    }
}

enum ViperConfig {
    static var apiKey: String? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/viper/api.key")
        let key = (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return key?.isEmpty == false ? key : nil
    }

    static func value(_ name: String) -> String? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/viper")
        for file in ["anthropic.env", "hosted.env", "vlm.env"] {
            guard let text = try? String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == name {
                    let v = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    if !v.isEmpty { return v }
                }
            }
        }
        return ProcessInfo.processInfo.environment[name]
    }
}

enum AppPaths {
    static var support: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VIPER Desktop", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static var films: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VIPER Desktop/films", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
