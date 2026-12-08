import Foundation

struct ShellResult {
    var code: Int32
    var out: String
    var err: String
    var ok: Bool { code == 0 }
    var both: String { [out, err].filter { !$0.isEmpty }.joined(separator: "\n") }
    var lastError: String { err.split(separator: "\n").last.map(String.init) ?? "" }
}

enum Shell {
    /// Runs a program to completion, killing it after `timeout` seconds; `input` is written to its stdin.
    static func run(_ executable: String, _ args: [String], cwd: String? = nil, input: String? = nil, timeout: Double = 30) async -> ShellResult {
        await withCheckedContinuation { cont in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = args
            if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + (env["PATH"] ?? "")
            process.environment = env
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            let stdin = input.map { _ in Pipe() }
            process.standardInput = stdin ?? FileHandle.nullDevice

            let outData = DataBox(), errData = DataBox()
            out.fileHandleForReading.readabilityHandler = { h in outData.append(h.availableData) }
            err.fileHandleForReading.readabilityHandler = { h in errData.append(h.availableData) }

            let once = OnceFlag()
            process.terminationHandler = { p in
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                outData.append(out.fileHandleForReading.readDataToEndOfFile())
                errData.append(err.fileHandleForReading.readDataToEndOfFile())
                if once.fire() {
                    cont.resume(returning: ShellResult(code: p.terminationStatus, out: outData.string, err: errData.string))
                }
            }
            do { try process.run() } catch {
                if once.fire() { cont.resume(returning: ShellResult(code: -1, out: "", err: error.localizedDescription)) }
                return
            }
            if let stdin, let input {
                stdin.fileHandleForWriting.write(Data(input.utf8))
                try? stdin.fileHandleForWriting.close()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning {
                    process.terminate()
                    errData.append(Data("\n(timed out after \(Int(timeout))s)".utf8))
                }
            }
        }
    }
}

final class DataBox: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
}

final class OnceFlag: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func fire() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

/// What the user pasted to reach the robot: `ssh me@host`, `ssh -i key -p 2222 me@host`, `ssh://me@host:22`
/// or a `~/.ssh/config` alias; `key` is a private key file chosen in the app.
struct RobotLink: Codable, Equatable {
    var raw: String
    var args: [String]
    var host: String
    var key: String?

    static func parse(_ text: String, key: String? = nil) -> RobotLink? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        var args: [String] = []
        var host = ""
        if s.hasPrefix("ssh://"), let url = URL(string: s), let h = url.host {
            if let port = url.port { args += ["-p", String(port)] }
            args.append(url.user.map { "\($0)@\(h)" } ?? h)
            host = h
        } else {
            if s.hasPrefix("ssh ") { s.removeFirst(4) }
            let tokens = s.split(whereSeparator: { $0 == " " || $0 == "\t" }).map { String($0).replacingOccurrences(of: "~", with: NSHomeDirectory(), options: .anchored) }
            guard let target = tokens.last(where: { !$0.hasPrefix("-") }) else { return nil }
            args = tokens
            host = target.split(separator: "@").last.map(String.init) ?? target
        }
        if let key, !key.isEmpty, !args.contains("-i") { args = ["-i", key] + args }
        if args.contains("-i") { args = ["-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none"] + args }
        return RobotLink(raw: text, args: args, host: host, key: key)
    }

    func run(_ command: String, input: String? = nil, timeout: Double = 15) async -> ShellResult {
        let base = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "StrictHostKeyChecking=accept-new", "-o", "ServerAliveInterval=15"]
        return await Shell.run("/usr/bin/ssh", base + args + [command], input: input, timeout: timeout)
    }

    /// Runs `command` as root, the password (asked once, never stored) read by sudo from stdin.
    func sudo(_ command: String, password: String, timeout: Double = 600) async -> ShellResult {
        let quoted = "'" + command.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return await run("sudo -S -p '' bash -c \(quoted)", input: password + "\n", timeout: timeout)
    }
}

/// What the robot's computer has, read without changing anything: no robot is assumed.
struct RobotProbe: Equatable {
    var hostname = ""
    var arch = ""
    var os = ""
    var cameras = 0
    var buses: [String] = []
    var gpu = ""
    var ros = ""
    var agent = ""
    var agentInstalled = false
    var sudoFree = false
    var armBusy = false
    var stopFile: String?

    static let script = #"""
    echo "host=$(hostname)"; echo "arch=$(uname -m)"
    echo "os=$( . /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")"
    n=$(ls /run/cameras 2>/dev/null | wc -l); [ "$n" -gt 0 ] || n=$(ls /dev/v4l/by-id/*index0 2>/dev/null | wc -l); echo "cameras=$n"
    echo "buses=$(ip -brief link 2>/dev/null | awk '$1 ~ /^(can|vcan|follower|leader|slcan)/ {print $1}' | tr '\n' ' ')"
    echo "gpu=$(nvidia-smi -L 2>/dev/null | head -1 | cut -d'(' -f1)"
    echo "ros=${ROS_DISTRO:-$(ls /opt/ros 2>/dev/null | head -1)}"
    echo "agent=$(systemctl is-active viper-agent 2>/dev/null)"
    echo "agentdir=$([ -e /etc/viper-agent ] && echo yes)"
    echo "sudo=$(sudo -n true 2>/dev/null && echo yes)"
    echo "busy=$(pgrep -f arm_session >/dev/null && echo yes)"
    for d in ~/viper_hanoi ~/viper; do [ -d "$d/run" ] && echo "stop=$d/run/arm.stop" && break; done
    true
    """#

    init() {}

    init(output: String) {
        var v: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { v[parts[0]] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        hostname = v["host"] ?? ""
        arch = v["arch"] ?? ""
        os = v["os"] ?? ""
        cameras = Int(v["cameras"] ?? "") ?? 0
        buses = (v["buses"] ?? "").split(separator: " ").map(String.init)
        gpu = v["gpu"] ?? ""
        ros = v["ros"] ?? ""
        agent = v["agent"] ?? ""
        agentInstalled = v["agentdir"] == "yes"
        sudoFree = v["sudo"] == "yes"
        armBusy = v["busy"] == "yes"
        stopFile = v["stop"]
    }

    var summary: String {
        var parts: [String] = []
        if cameras > 0 { parts.append("\(cameras) camera\(cameras == 1 ? "" : "s")") }
        if !buses.isEmpty { parts.append("\(buses.count) CAN bus\(buses.count == 1 ? "" : "es")") }
        if !ros.isEmpty { parts.append("ROS \(ros)") }
        if !gpu.isEmpty { parts.append("GPU") }
        return parts.isEmpty ? (os.isEmpty ? arch : os) : parts.joined(separator: " · ")
    }
}
