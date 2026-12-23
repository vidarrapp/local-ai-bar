import AppKit
import Darwin
import Foundation
import SwiftUI

enum EngineKind: String, Sendable {
    case botdev
    case splash
    case stopped
}

struct BotdevTier: Identifiable, Sendable, Equatable {
    var id: String { tier }
    let tier: String
    let displayName: String
    let ramLabel: String
    let vision: String
    let installed: Bool
}

struct TurnMetric: Identifiable, Sendable {
    let id: Int
    let promptTokens: Int
    let genTokens: Int
    let prefillTps: Double
    let cachedTokens: Int
    let totalPromptTokens: Int
    let decodeTps: Double
    let stopReason: String

    var cachePct: Double {
        guard totalPromptTokens > 0 else { return 0 }
        return Double(cachedTokens) / Double(totalPromptTokens) * 100.0
    }
}

struct SplashConfig: Sendable {
    let plistPath: String
    let label: String
    let servedModel: String
    let displayName: String
}

struct HermesStatus: Sendable {
    var installed: Bool = false
    var agentName: String = "Hermes"
    var running: Bool = false
    var pid: Int = 0
    var activeAgents: Int = 0
    var discordConnected: Bool = false
    var whatsappConnected: Bool = false
    var configuredProvider: String = "unknown"
    var configuredModel: String = "unknown"
}

struct OpenClawStatus: Sendable {
    var installed: Bool = false
    var agentName: String = "OpenClaw"
    var running: Bool = false
    var pid: Int = 0
    var plistPath: String? = nil
    var label: String? = nil
}

struct AppConfig: Sendable {
    let endpoint: String
    let botdevDir: String
    let botdevLog: String
    let botdevBin: String?
    let hfHome: String
    let splash: SplashConfig?
    let hermesDir: String
    let hermesPlist: String?
    let hermesLabel: String
    let hermesNameOverride: String?
    let openclawDir: String
    let openclawPlist: String?
    let openclawLabel: String?
    let openclawNameOverride: String?
    let terminalApp: String?
    let agentsDashboardBin: String?
    let splashTopBin: String?
    let totalRAMFallbackGiB: Double

    static var appBinary: String {
        Bundle.main.executablePath ?? "/Applications/LocalAIBar.app/Contents/MacOS/LocalAIBar"
    }
    static let loginLabel = "io.github.localaibar"
    static var loginPlist: String {
        "\(NSHomeDirectory())/Library/LaunchAgents/\(loginLabel).plist"
    }

    static func expand(_ path: String) -> String {
        if path.hasPrefix("~/") {
            return NSHomeDirectory() + String(path.dropFirst(1))
        }
        return path
    }

    private static func readZshrcExport(_ key: String) -> String? {
        let rcPath = NSHomeDirectory() + "/.zshrc"
        guard let text = try? String(contentsOfFile: rcPath, encoding: .utf8) else { return nil }
        let pattern = #"^\s*export\s+\#(key)=["']?([^"'\n]+)["']?\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return nil }
        let ns = text as NSString
        guard let m = re.matches(in: text, range: NSRange(location: 0, length: ns.length)).last,
              m.numberOfRanges == 2 else { return nil }
        let raw = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        return raw.replacingOccurrences(of: "$HOME", with: NSHomeDirectory())
    }

    private static func readPlistLabel(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let label = plist["Label"] as? String else { return nil }
        return label
    }

    private static func readPlistProgramArgs(_ path: String) -> [String] {
        guard let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String] else { return [] }
        return args
    }

    private static func findLaunchAgent(matching substring: String) -> String? {
        let dir = NSHomeDirectory() + "/Library/LaunchAgents"
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
        let matches = items
            .filter { $0.lowercased().contains(substring.lowercased()) && $0.hasSuffix(".plist") }
            .sorted()
        guard let first = matches.first else { return nil }
        return dir + "/" + first
    }

    private static func firstExisting(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) || FileManager.default.fileExists(atPath: $0) }
    }

    private static func discoverSplash(plistOverride: String?, labelOverride: String?, modelOverride: String?) -> SplashConfig? {
        let plistPath = plistOverride.map(expand) ?? findLaunchAgent(matching: "splash")
        guard let path = plistPath, FileManager.default.fileExists(atPath: path) else { return nil }
        let label = labelOverride ?? readPlistLabel(path) ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent

        var servedModel = modelOverride ?? ""
        if servedModel.isEmpty {
            let args = readPlistProgramArgs(path)
            let scriptText = args
                .filter { $0.hasSuffix(".sh") }
                .compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
                .joined(separator: "\n")
            for pattern in [#"--served-model-name\s+([^\s\\]+)"#, #"--model\s+([^\s\\]+)"#] {
                if let re = try? NSRegularExpression(pattern: pattern),
                   let m = re.firstMatch(in: scriptText, range: NSRange(location: 0, length: (scriptText as NSString).length)),
                   m.numberOfRanges == 2 {
                    servedModel = (scriptText as NSString).substring(with: m.range(at: 1))
                    break
                }
            }
        }
        if servedModel.isEmpty { servedModel = "splash-model" }
        let display = servedModel.components(separatedBy: "/").last ?? servedModel
        return SplashConfig(plistPath: path, label: label, servedModel: servedModel, displayName: display)
    }

    static func load() -> AppConfig {
        let home = NSHomeDirectory()
        let configPath = home + "/.config/local-ai-bar/config.json"
        var json: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: configPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            json = obj
        }

        let endpoint = ((json["endpoint"] as? String) ?? "http://127.0.0.1:8080")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        let env = ProcessInfo.processInfo.environment
        let botdevDir = (json["botdev_dir"] as? String).map(expand)
            ?? env["BOTDEV_LOCAL_DIR"]
            ?? readZshrcExport("BOTDEV_LOCAL_DIR")
            ?? (home + "/.botdev")

        let hfHome = (json["hf_home"] as? String).map(expand)
            ?? env["HF_HOME"]
            ?? readZshrcExport("HF_HOME")
            ?? (home + "/.cache/huggingface")

        let botdevBin = (json["botdev_bin"] as? String).map(expand) ?? firstExisting([
            home + "/.local/bin/botdev",
            home + "/.local/bin/botdev-local",
            "/opt/homebrew/bin/botdev",
            "/usr/local/bin/botdev"
        ])

        let splash = discoverSplash(
            plistOverride: json["splash_plist"] as? String,
            labelOverride: json["splash_label"] as? String,
            modelOverride: json["splash_model"] as? String
        )

        let hermesDir = (json["hermes_dir"] as? String).map(expand) ?? (home + "/.hermes")
        let hermesPlist = (json["hermes_plist"] as? String).map(expand) ?? findLaunchAgent(matching: "hermes.gateway")
        let hermesLabel = hermesPlist.flatMap(readPlistLabel) ?? "ai.hermes.gateway"

        let openclawDir = (json["openclaw_dir"] as? String).map(expand) ?? (home + "/.openclaw")
        let openclawPlist = (json["openclaw_plist"] as? String).map(expand) ?? findLaunchAgent(matching: "openclaw")
        let openclawLabel = openclawPlist.flatMap(readPlistLabel)

        let terminalApp = (json["terminal_app"] as? String).map(expand) ?? firstExisting([
            "/Applications/Ghostty.app",
            "/Applications/iTerm.app",
            "/System/Applications/Utilities/Terminal.app"
        ])

        let agentsDashboardBin = (json["agents_dashboard_bin"] as? String).map(expand) ?? firstExisting([
            home + "/.local/bin/agents-dashboard"
        ])

        let splashTopBin = (json["splash_top_bin"] as? String).map(expand) ?? firstExisting([
            home + "/.local/bin/splash-top"
        ])

        let totalGiB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0

        return AppConfig(
            endpoint: endpoint,
            botdevDir: botdevDir,
            botdevLog: botdevDir + "/logs/mlx-serve.log",
            botdevBin: botdevBin,
            hfHome: hfHome,
            splash: splash,
            hermesDir: hermesDir,
            hermesPlist: hermesPlist,
            hermesLabel: hermesLabel,
            hermesNameOverride: json["hermes_agent_name"] as? String,
            openclawDir: openclawDir,
            openclawPlist: openclawPlist,
            openclawLabel: openclawLabel,
            openclawNameOverride: json["openclaw_agent_name"] as? String,
            terminalApp: terminalApp,
            agentsDashboardBin: agentsDashboardBin,
            splashTopBin: splashTopBin,
            totalRAMFallbackGiB: totalGiB
        )
    }
}

struct SystemSnapshot: Sendable {
    var engine: EngineKind = .stopped
    var modelName: String = "No local model running"
    var activeBotdevTier: String? = nil
    var contextTokens: Int = 0
    var modelBytesGiB: Double = 0
    var freeRAMGiB: Double = 0
    var totalRAMGiB: Double = 64
    var avgDecodeTps: Double? = nil
    var lastDecodeTps: Double? = nil
    var peakDecodeTps: Double? = nil
    var avgPrefillTps: Double? = nil
    var lastPrefillTps: Double? = nil
    var cacheHitPct: Double? = nil
    var hotCacheMB: Double? = nil
    var hotCacheCapMB: Double? = nil
    var specAcceptPct: Double? = nil
    var specAvgPerRound: Double? = nil
    var specLabel: String = "Spec"
    var thermalState: String? = nil
    var memoryPressure: String? = nil
    var visionMode: String = ""
    var turnsParsed: Int = 0
    var recentTurns: [TurnMetric] = []
    var sparklineValues: [Double] = []
    var totalDecodeTokens: Int = 0
    var totalPrefillTokens: Int = 0
    var pid: Int = 0
    var ready: Bool = false
    var hermes: HermesStatus = HermesStatus()
    var openclaw: OpenClawStatus = OpenClawStatus()
    var launchAtLogin: Bool = false
    var updatedAt: Date = Date()
}

private enum Shell {
    @discardableResult
    static func run(_ executable: String, _ args: [String], config: AppConfig) -> (Int32, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        env["HOME"] = home
        env["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:\(home)/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["BOTDEV_LOCAL_DIR"] = config.botdevDir
        env["HF_HOME"] = config.hfHome
        proc.environment = env

        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = out
        do {
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            return (proc.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (127, error.localizedDescription)
        }
    }

    static func uid() -> String {
        String(getuid())
    }
}

private enum AgentIdentity {
    private static let ignoredWords: Set<String> = [
        "Hermes", "OpenClaw", "AI", "Assistant", "Agent", "An", "A", "The", "My", "Your"
    ]

    static func extractName(fromFiles paths: [String], override: String?, fallback: String) -> String {
        if let override, !override.trimmingCharacters(in: .whitespaces).isEmpty {
            return override.trimmingCharacters(in: .whitespaces)
        }
        let patterns = [
            #"Your name(?:\s+here)?\s+is\s+\*{0,2}([A-Z][A-Za-z0-9_-]+)\*{0,2}"#,
            #"^\s*(?:-\s*)?\*{0,2}Name\*{0,2}:\s*\*{0,2}([A-Z][A-Za-z0-9_-]+)"#,
            #"channeling(?:\s+the\s+personality\s+of)?\s+([A-Z][A-Za-z0-9_-]+)"#,
            #"You are\s+\*{0,2}([A-Z][A-Za-z0-9_-]+)\*{0,2}"#
        ]
        for path in paths {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let ns = text as NSString
            let range = NSRange(location: 0, length: ns.length)
            for pattern in patterns {
                guard let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { continue }
                for match in re.matches(in: text, range: range) where match.numberOfRanges == 2 {
                    let candidate = ns.substring(with: match.range(at: 1))
                    if !ignoredWords.contains(candidate) {
                        return candidate
                    }
                }
            }
        }
        return fallback
    }
}

private enum Telemetry {
    static func fetchJSON(urlString: String, timeout: TimeInterval) -> [String: Any]? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let sem = DispatchSemaphore(value: 0)
        var result: [String: Any]? = nil
        let task = URLSession.shared.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), let data else { return }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                result = obj
            }
        }
        task.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.3)
        return result
    }

    static func systemMemoryGiB() -> (free: Double, total: Double) {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGiB = totalBytes / 1_073_741_824.0
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, totalGiB) }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let availPages = Double(stats.free_count) + Double(stats.inactive_count) + Double(stats.purgeable_count)
        let freeGiB = (availPages * Double(pageSize)) / 1_073_741_824.0
        return (min(freeGiB, totalGiB), totalGiB)
    }

    static func processRSSGiB(pid: Int, config: AppConfig) -> Double {
        guard pid > 0 else { return 0 }
        let (code, out) = Shell.run("/bin/ps", ["-o", "rss=", "-p", String(pid)], config: config)
        guard code == 0, let kb = Double(out.trimmingCharacters(in: .whitespacesAndNewlines)) else { return 0 }
        return kb / 1_048_576.0
    }

    static func readTail(path: String, maxBytes: Int = 131_072) -> String {
        guard let fh = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? fh.close() }
        let end = (try? fh.seekToEnd()) ?? 0
        let start = end > UInt64(maxBytes) ? end - UInt64(maxBytes) : 0
        try? fh.seek(toOffset: start)
        let data = fh.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func stripANSI(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\x1B\[[0-9;?]*[a-zA-Z]"#) else { return s }
        let ns = s as NSString
        return re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
    }

    static func discoverBotdevTiers(config: AppConfig) -> [BotdevTier] {
        guard let bin = config.botdevBin else { return [] }
        let (code, raw) = Shell.run(bin, ["models"], config: config)
        guard code == 0, !raw.isEmpty else { return [] }
        let clean = stripANSI(raw)
        let pattern = #"^\s*\d+\s+(\S+)\s+(.+?)\s{2,}([\d.]+\s+GiB)\s+(\S+)\s+(yes|no)\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return [] }
        let ns = clean as NSString
        var tiers: [BotdevTier] = []
        for m in re.matches(in: clean, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges == 6 {
            let tier = ns.substring(with: m.range(at: 1))
            let name = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let ram = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
            let vision = ns.substring(with: m.range(at: 4)).trimmingCharacters(in: .whitespaces)
            let installed = ns.substring(with: m.range(at: 5)) == "yes"
            tiers.append(BotdevTier(tier: tier, displayName: name, ramLabel: ram, vision: vision, installed: installed))
        }
        return tiers
    }

    static func detectActiveBotdevTier(config: AppConfig) -> String? {
        guard let bin = config.botdevBin else { return nil }
        let (code, raw) = Shell.run(bin, ["status"], config: config)
        guard code == 0 else { return nil }
        let clean = stripANSI(raw)
        let pattern = #"^\s*Tier\s+(\S+)\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return nil }
        let ns = clean as NSString
        guard let m = re.firstMatch(in: clean, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges == 2 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    static func parseMlxServeLog(config: AppConfig, into snap: inout SystemSnapshot) {
        let tail = readTail(path: config.botdevLog)
        guard !tail.isEmpty else { return }

        let turnPattern = #"<- (\d+)\+(\d+) tokens streamed \[prefill: ([\d.]+) tok/s \((\d+) cached / (\d+) total\), decode: ([\d.]+) tok/s\] \[([^\]]+)\]"#
        if let re = try? NSRegularExpression(pattern: turnPattern) {
            let ns = tail as NSString
            let matches = re.matches(in: tail, range: NSRange(location: 0, length: ns.length))
            var parsed: [TurnMetric] = []
            var sumDec = 0.0
            var sumPre = 0.0
            var sumCached = 0.0
            var sumTotalP = 0.0
            var totDecTok = 0
            var totPreTok = 0
            var peakDec = 0.0
            for (idx, m) in matches.enumerated() where m.numberOfRanges == 8 {
                let pTok = Int(ns.substring(with: m.range(at: 1))) ?? 0
                let gTok = Int(ns.substring(with: m.range(at: 2))) ?? 0
                let preTps = Double(ns.substring(with: m.range(at: 3))) ?? 0
                let cached = Int(ns.substring(with: m.range(at: 4))) ?? 0
                let totalP = Int(ns.substring(with: m.range(at: 5))) ?? 0
                let decTps = Double(ns.substring(with: m.range(at: 6))) ?? 0
                let reason = ns.substring(with: m.range(at: 7))
                parsed.append(TurnMetric(
                    id: idx,
                    promptTokens: pTok,
                    genTokens: gTok,
                    prefillTps: preTps,
                    cachedTokens: cached,
                    totalPromptTokens: totalP,
                    decodeTps: decTps,
                    stopReason: reason
                ))
                sumDec += decTps
                sumPre += preTps
                sumCached += Double(cached)
                sumTotalP += Double(totalP)
                totDecTok += gTok
                totPreTok += pTok
                if decTps > peakDec { peakDec = decTps }
            }
            if !parsed.isEmpty {
                snap.turnsParsed = parsed.count
                snap.avgDecodeTps = sumDec / Double(parsed.count)
                snap.lastDecodeTps = parsed.last?.decodeTps
                snap.peakDecodeTps = peakDec
                snap.avgPrefillTps = sumPre / Double(parsed.count)
                snap.lastPrefillTps = parsed.last?.prefillTps
                if sumTotalP > 0 {
                    snap.cacheHitPct = (sumCached / sumTotalP) * 100.0
                }
                snap.totalDecodeTokens = totDecTok
                snap.totalPrefillTokens = totPreTok
                snap.sparklineValues = Array(parsed.suffix(24).map(\.decodeTps))
                snap.recentTurns = Array(parsed.suffix(3).reversed())
            }
        }

        let specPattern = #"\[spec-stats\] mode=mtp .*?avg_per_round=([\d.]+) per_draft_pct=([\d.]+)%"#
        if let re = try? NSRegularExpression(pattern: specPattern) {
            let ns = tail as NSString
            if let m = re.matches(in: tail, range: NSRange(location: 0, length: ns.length)).last, m.numberOfRanges == 3 {
                snap.specAvgPerRound = Double(ns.substring(with: m.range(at: 1)))
                snap.specAcceptPct = Double(ns.substring(with: m.range(at: 2)))
                snap.specLabel = "MTP"
            }
        }

        let hcPattern = #"\[hot-cache\] resident=([\d.]+) / ([\d.]+) MB"#
        if let re = try? NSRegularExpression(pattern: hcPattern) {
            let ns = tail as NSString
            if let m = re.matches(in: tail, range: NSRange(location: 0, length: ns.length)).last, m.numberOfRanges == 3 {
                snap.hotCacheMB = Double(ns.substring(with: m.range(at: 1)))
                snap.hotCacheCapMB = Double(ns.substring(with: m.range(at: 2)))
            }
        }
    }

    static func readHermesStatus(config: AppConfig) -> HermesStatus {
        var h = HermesStatus()
        let fm = FileManager.default
        h.installed = fm.fileExists(atPath: config.hermesDir) || config.hermesPlist != nil
        guard h.installed else { return h }

        h.agentName = AgentIdentity.extractName(
            fromFiles: [
                config.hermesDir + "/SOUL.md",
                config.hermesDir + "/IDENTITY.md"
            ],
            override: config.hermesNameOverride,
            fallback: "Hermes"
        )

        let statePath = config.hermesDir + "/gateway_state.json"
        if let data = fm.contents(atPath: statePath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let pid = (obj["pid"] as? Int) ?? 0
            let alive = pid > 0 && kill(pid_t(pid), 0) == 0
            let stateRunning = (obj["gateway_state"] as? String) == "running"
            h.pid = alive ? pid : 0
            h.running = alive && stateRunning
            if h.running {
                h.activeAgents = (obj["active_agents"] as? Int) ?? 0
                if let plats = obj["platforms"] as? [String: Any] {
                    if let disc = plats["discord"] as? [String: Any] {
                        h.discordConnected = (disc["state"] as? String) == "connected"
                    }
                    if let wa = plats["whatsapp"] as? [String: Any] {
                        h.whatsappConnected = (wa["state"] as? String) == "connected"
                    }
                }
            }
        }

        let cfgPath = config.hermesDir + "/config.yaml"
        if let cfg = try? String(contentsOfFile: cfgPath, encoding: .utf8) {
            var inModel = false
            for line in cfg.components(separatedBy: .newlines) {
                if line == "model:" {
                    inModel = true
                    continue
                }
                if inModel {
                    if !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                        break
                    }
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("provider:") {
                        h.configuredProvider = trimmed.dropFirst("provider:".count).trimmingCharacters(in: .whitespaces)
                    } else if trimmed.hasPrefix("default:") {
                        h.configuredModel = trimmed.dropFirst("default:".count).trimmingCharacters(in: .whitespaces)
                    }
                }
            }
        }
        return h
    }

    static func readOpenClawStatus(config: AppConfig) -> OpenClawStatus {
        var o = OpenClawStatus()
        let fm = FileManager.default
        o.installed = fm.fileExists(atPath: config.openclawDir) || config.openclawPlist != nil
        guard o.installed else { return o }

        o.plistPath = config.openclawPlist
        o.label = config.openclawLabel
        o.agentName = AgentIdentity.extractName(
            fromFiles: [
                config.openclawDir + "/IDENTITY.md",
                config.openclawDir + "/SOUL.md",
                config.openclawDir + "/workspace/IDENTITY.md",
                config.openclawDir + "/workspace/SOUL.md"
            ],
            override: config.openclawNameOverride,
            fallback: "OpenClaw"
        )

        if let label = o.label {
            let (code, out) = Shell.run("/bin/launchctl", ["print", "gui/\(Shell.uid())/\(label)"], config: config)
            if code == 0 {
                if let re = try? NSRegularExpression(pattern: #"\bpid\s*=\s*(\d+)"#),
                   let m = re.firstMatch(in: out, range: NSRange(location: 0, length: (out as NSString).length)),
                   m.numberOfRanges == 2,
                   let pid = Int((out as NSString).substring(with: m.range(at: 1))) {
                    o.pid = pid
                    o.running = pid > 0
                }
            }
        }
        return o
    }

    static func collect(config: AppConfig) -> SystemSnapshot {
        var snap = SystemSnapshot()
        let mem = systemMemoryGiB()
        snap.freeRAMGiB = mem.free
        snap.totalRAMGiB = mem.total
        snap.hermes = readHermesStatus(config: config)
        snap.openclaw = readOpenClawStatus(config: config)
        snap.launchAtLogin = FileManager.default.fileExists(atPath: AppConfig.loginPlist)
        snap.updatedAt = Date()

        // 1. Check Splash /status first
        if let status = fetchJSON(urlString: "\(config.endpoint)/status", timeout: 1.0),
           let metrics = status["metrics"] as? [String: Any] {
            snap.engine = .splash
            snap.ready = (status["ready"] as? Bool) ?? false
            snap.contextTokens = (status["maximum_context_tokens"] as? Int) ?? 131072
            snap.thermalState = status["thermal_state"] as? String
            snap.memoryPressure = status["memory_pressure"] as? String
            snap.visionMode = ((status["vision"] as? Bool) ?? false) ? "on" : "off"
            if let inst = status["instance"] as? [String: Any] {
                let rawModel = (inst["model"] as? String) ?? config.splash?.displayName ?? "splash-model"
                snap.modelName = rawModel.components(separatedBy: "/").last ?? rawModel
                snap.pid = (inst["pid"] as? Int) ?? 0
            } else {
                snap.modelName = config.splash?.displayName ?? "Splash"
            }
            snap.modelBytesGiB = processRSSGiB(pid: snap.pid, config: config)
            snap.avgDecodeTps = metrics["decode_tokens_per_second"] as? Double
            snap.avgPrefillTps = metrics["prefill_tokens_per_second"] as? Double
            if let curDec = metrics["current_decode_batch"] as? [String: Any] {
                snap.lastDecodeTps = curDec["tokens_per_second"] as? Double
            }
            if let rate = metrics["draft_acceptance_rate"] as? Double {
                snap.specAcceptPct = rate * 100.0
                snap.specLabel = "DFlash 2"
            }
            snap.totalDecodeTokens = (metrics["decode_output_tokens"] as? Int) ?? 0
            snap.totalPrefillTokens = (metrics["prefill_input_tokens"] as? Int) ?? 0
            return snap
        }

        // 2. Check OpenAI /v1/models (botdev mlx-serve)
        if let modelsResp = fetchJSON(urlString: "\(config.endpoint)/v1/models", timeout: 1.5),
           let items = modelsResp["data"] as? [[String: Any]],
           let first = items.first {
            let owner = (first["owned_by"] as? String) ?? ""
            if owner == "mlx-serve" {
                snap.engine = .botdev
                snap.modelName = (first["id"] as? String) ?? "botdev-model"
                snap.activeBotdevTier = detectActiveBotdevTier(config: config)
                snap.ready = (first["state"] as? String) == "ready"
                snap.contextTokens = (first["context_length"] as? Int) ?? 131072
                if let bytes = first["bytes_resident"] as? NSNumber {
                    snap.modelBytesGiB = bytes.doubleValue / 1_073_741_824.0
                }
                if let machine = modelsResp["machine"] as? [String: Any] {
                    if let freeMib = machine["free_mib"] as? Double {
                        snap.freeRAMGiB = freeMib / 1024.0
                    }
                    if let totMib = machine["total_mib"] as? Double {
                        snap.totalRAMGiB = totMib / 1024.0
                    }
                }
                if let caps = first["capabilities"] as? [String], caps.contains("vision") {
                    snap.visionMode = "lazy"
                }
                parseMlxServeLog(config: config, into: &snap)
                return snap
            }
        }

        snap.engine = .stopped
        snap.modelName = "No local model running"
        return snap
    }

    static func updateHermesModel(config: AppConfig, provider: String, model: String, contextLength: Int? = nil) {
        let cfgPath = config.hermesDir + "/config.yaml"
        guard let original = try? String(contentsOfFile: cfgPath, encoding: .utf8) else { return }
        var lines = original.components(separatedBy: "\n")
        var inModel = false
        var inProviders = false
        var inTargetProvider = false
        for i in lines.indices {
            let line = lines[i]
            if line == "model:" {
                inModel = true
                inProviders = false
                inTargetProvider = false
                continue
            }
            if line == "providers:" {
                inModel = false
                inProviders = true
                inTargetProvider = false
                continue
            }
            if inModel {
                if !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                    inModel = false
                } else {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("default:") {
                        lines[i] = "  default: \(model)"
                    } else if trimmed.hasPrefix("provider:") {
                        lines[i] = "  provider: \(provider)"
                    } else if let ctx = contextLength, trimmed.hasPrefix("context_length:") {
                        lines[i] = "  context_length: \(ctx)"
                    }
                }
            }
            if inProviders {
                if !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                    inProviders = false
                    inTargetProvider = false
                } else if line.hasPrefix("  ") && !line.hasPrefix("    ") && line.trimmingCharacters(in: .whitespaces).hasSuffix(":") {
                    let key = line.trimmingCharacters(in: .whitespaces).dropLast()
                    inTargetProvider = (key == provider)
                } else if inTargetProvider {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("default_model:") {
                        lines[i] = "    default_model: \(model)"
                    }
                }
            }
        }
        let updated = lines.joined(separator: "\n")
        try? updated.write(toFile: cfgPath, atomically: true, encoding: .utf8)
    }

    static func setLaunchAtLogin(_ enabled: Bool, config: AppConfig) {
        let uid = Shell.uid()
        if enabled {
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key>
                <string>\(AppConfig.loginLabel)</string>
                <key>ProgramArguments</key>
                <array>
                    <string>\(AppConfig.appBinary)</string>
                </array>
                <key>RunAtLoad</key>
                <true/>
                <key>KeepAlive</key>
                <false/>
            </dict>
            </plist>
            """
            let agentsDir = NSHomeDirectory() + "/Library/LaunchAgents"
            try? FileManager.default.createDirectory(atPath: agentsDir, withIntermediateDirectories: true)
            try? plist.write(toFile: AppConfig.loginPlist, atomically: true, encoding: .utf8)
            _ = Shell.run("/bin/launchctl", ["bootstrap", "gui/\(uid)", AppConfig.loginPlist], config: config)
        } else {
            _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)", AppConfig.loginPlist], config: config)
            try? FileManager.default.removeItem(atPath: AppConfig.loginPlist)
        }
    }
}

@MainActor
final class MonitorModel: ObservableObject {
    let config: AppConfig
    @Published var snapshot = SystemSnapshot()
    @Published var botdevTiers: [BotdevTier] = []
    @Published var busyMessage: String? = nil
    @Published var lastError: String? = nil
    @Published var splashSparkline: [Double] = []
    @Published var splashPeak: Double = 0
    @AppStorage("autoSyncHermes") var autoSyncHermes: Bool = true
    @AppStorage("botdevCtxK") var botdevCtxK: Int = 128

    private var timer: Timer? = nil
    private var polling = false
    private var catalogLastRefresh: Date = .distantPast
    private var catalogRefreshing = false

    init() {
        self.config = AppConfig.load()
        refreshCatalog()
        refreshNow()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    deinit {
        timer?.invalidate()
    }

    private func tick() {
        refreshNow()
        if Date().timeIntervalSince(catalogLastRefresh) > 30.0 {
            refreshCatalog()
        }
    }

    private var endpointPort: String {
        URL(string: config.endpoint)?.port.map(String.init) ?? "8080"
    }

    func refreshCatalog() {
        guard !catalogRefreshing, config.botdevBin != nil else { return }
        catalogRefreshing = true
        let cfg = config
        Task.detached(priority: .utility) {
            let tiers = Telemetry.discoverBotdevTiers(config: cfg)
            await MainActor.run { [weak self] in
                if !tiers.isEmpty {
                    self?.botdevTiers = tiers
                }
                self?.catalogLastRefresh = Date()
                self?.catalogRefreshing = false
            }
        }
    }

    func refreshNow() {
        guard !polling else { return }
        polling = true
        let cfg = config
        Task.detached(priority: .utility) {
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if snap.engine == .splash {
                    let sample = snap.lastDecodeTps ?? snap.avgDecodeTps ?? 0
                    if sample > 0 {
                        self.splashSparkline.append(sample)
                        if self.splashSparkline.count > 24 {
                            self.splashSparkline.removeFirst(self.splashSparkline.count - 24)
                        }
                        if sample > self.splashPeak { self.splashPeak = sample }
                    }
                    var enriched = snap
                    enriched.sparklineValues = self.splashSparkline
                    enriched.peakDecodeTps = max(self.splashPeak, snap.avgDecodeTps ?? 0)
                    self.snapshot = enriched
                } else {
                    self.snapshot = snap
                }
                self.polling = false
            }
        }
    }

    private func shortModelTag(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("mistral") { return "Mistral" }
        if lower.contains("muse") { return "Muse" }
        if lower.contains("qwen4") { return "Qwen4" }
        if lower.contains("qwen3") { return "Qwen3" }
        if lower.contains("deepseek") { return "DeepSeek" }
        return String(name.prefix(10))
    }

    var menuBarSymbol: String {
        if busyMessage != nil { return "arrow.triangle.2.circlepath" }
        switch snapshot.engine {
        case .botdev: return "cpu.fill"
        case .splash: return "bolt.fill"
        case .stopped: return "moon.zzz"
        }
    }

    var menuBarLabel: String {
        if busyMessage != nil { return "Switching" }
        switch snapshot.engine {
        case .botdev:
            let tag = shortModelTag(snapshot.modelName)
            if let tps = snapshot.avgDecodeTps ?? snapshot.lastDecodeTps, tps > 0 {
                return String(format: "%@ %.0f t/s", tag, tps)
            }
            return tag
        case .splash:
            let tag = shortModelTag(snapshot.modelName)
            if let tps = snapshot.avgDecodeTps, tps > 0 {
                return String(format: "%@ %.0f t/s", tag, tps)
            }
            return tag
        case .stopped:
            return "AI Off"
        }
    }

    func switchToBotdev(tier: String, displayName: String) {
        guard busyMessage == nil, let botdevBin = config.botdevBin else { return }
        lastError = nil
        busyMessage = "Loading \(displayName)..."
        let syncHermes = autoSyncHermes
        let ctxTokens = max(4096, botdevCtxK * 1024)
        let cfg = config
        let port = endpointPort
        Task.detached(priority: .userInitiated) {
            let uid = Shell.uid()
            if let splash = cfg.splash {
                _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)", splash.plistPath], config: cfg)
            }
            _ = Shell.run(botdevBin, ["stop", "--port", port], config: cfg)
            try? await Task.sleep(for: .milliseconds(1500))
            let (code, out) = Shell.run(
                botdevBin,
                ["start", tier, "--port", port, "--ctx-size", String(ctxTokens), "--max-concurrent", "1"],
                config: cfg
            )
            if code != 0 {
                await MainActor.run { [weak self] in
                    self?.lastError = "\(tier) start failed: \(out.suffix(180))"
                    self?.busyMessage = nil
                    self?.refreshNow()
                }
                return
            }
            var servedId = ""
            var servedCtx = ctxTokens
            if let models = Telemetry.fetchJSON(urlString: "\(cfg.endpoint)/v1/models", timeout: 3.0),
               let items = models["data"] as? [[String: Any]],
               let first = items.first {
                servedId = (first["id"] as? String) ?? ""
                servedCtx = (first["context_length"] as? Int) ?? ctxTokens
            }
            if syncHermes && !servedId.isEmpty && FileManager.default.fileExists(atPath: cfg.hermesDir + "/config.yaml") {
                await MainActor.run { [weak self] in self?.busyMessage = "Syncing agent..." }
                let wasRunning = Telemetry.readHermesStatus(config: cfg).running
                Telemetry.updateHermesModel(config: cfg, provider: "botdev", model: servedId, contextLength: servedCtx)
                if wasRunning {
                    _ = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(uid)/\(cfg.hermesLabel)"], config: cfg)
                }
            }
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                self?.snapshot = snap
                self?.busyMessage = nil
                self?.refreshCatalog()
            }
        }
    }

    func switchToSplash() {
        guard busyMessage == nil, let splash = config.splash else { return }
        lastError = nil
        busyMessage = "Loading \(splash.displayName)..."
        let syncHermes = autoSyncHermes
        let cfg = config
        let port = endpointPort
        Task.detached(priority: .userInitiated) {
            let uid = Shell.uid()
            if let botdevBin = cfg.botdevBin {
                _ = Shell.run(botdevBin, ["stop", "--port", port], config: cfg)
            }
            try? await Task.sleep(for: .milliseconds(1500))
            let (bCode, _) = Shell.run("/bin/launchctl", ["bootstrap", "gui/\(uid)", splash.plistPath], config: cfg)
            if bCode != 0 {
                _ = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(uid)/\(splash.label)"], config: cfg)
            }
            var ready = false
            var servedCtx = 131072
            for _ in 0..<25 {
                if let s = Telemetry.fetchJSON(urlString: "\(cfg.endpoint)/status", timeout: 1.0),
                   (s["ready"] as? Bool) == true {
                    servedCtx = (s["maximum_context_tokens"] as? Int) ?? servedCtx
                    ready = true
                    break
                }
                try? await Task.sleep(for: .milliseconds(1500))
            }
            if !ready {
                await MainActor.run { [weak self] in
                    self?.lastError = "Splash did not report ready within 35s."
                }
            }
            if syncHermes && FileManager.default.fileExists(atPath: cfg.hermesDir + "/config.yaml") {
                await MainActor.run { [weak self] in self?.busyMessage = "Syncing agent..." }
                let wasRunning = Telemetry.readHermesStatus(config: cfg).running
                Telemetry.updateHermesModel(config: cfg, provider: "splash", model: splash.servedModel, contextLength: servedCtx)
                if wasRunning {
                    _ = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(uid)/\(cfg.hermesLabel)"], config: cfg)
                }
            }
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                self?.snapshot = snap
                self?.busyMessage = nil
                self?.refreshCatalog()
            }
        }
    }

    func pauseAllAI() {
        guard busyMessage == nil else { return }
        lastError = nil
        busyMessage = "Freeing RAM..."
        let cfg = config
        let port = endpointPort
        Task.detached(priority: .userInitiated) {
            let uid = Shell.uid()
            if let botdevBin = cfg.botdevBin {
                _ = Shell.run(botdevBin, ["stop", "--port", port], config: cfg)
            }
            if let splash = cfg.splash {
                _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)", splash.plistPath], config: cfg)
            }
            try? await Task.sleep(for: .milliseconds(1500))
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                self?.snapshot = snap
                self?.busyMessage = nil
            }
        }
    }

    func pauseHermes() {
        guard busyMessage == nil, let plist = config.hermesPlist else { return }
        lastError = nil
        busyMessage = "Pausing \(snapshot.hermes.agentName)..."
        let cfg = config
        Task.detached(priority: .userInitiated) {
            _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(Shell.uid())", plist], config: cfg)
            try? await Task.sleep(for: .milliseconds(1500))
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                self?.snapshot = snap
                self?.busyMessage = nil
            }
        }
    }

    func startHermes() {
        guard busyMessage == nil else { return }
        lastError = nil
        busyMessage = "Starting \(snapshot.hermes.agentName)..."
        let cfg = config
        Task.detached(priority: .userInitiated) {
            let uid = Shell.uid()
            if let plist = cfg.hermesPlist {
                let (bCode, _) = Shell.run("/bin/launchctl", ["bootstrap", "gui/\(uid)", plist], config: cfg)
                if bCode != 0 {
                    _ = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(uid)/\(cfg.hermesLabel)"], config: cfg)
                }
            } else {
                _ = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(uid)/\(cfg.hermesLabel)"], config: cfg)
            }
            for _ in 0..<8 {
                if Telemetry.readHermesStatus(config: cfg).running { break }
                try? await Task.sleep(for: .milliseconds(750))
            }
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                self?.snapshot = snap
                self?.busyMessage = nil
            }
        }
    }

    func restartHermes() {
        guard busyMessage == nil else { return }
        lastError = nil
        busyMessage = "Restarting \(snapshot.hermes.agentName)..."
        let cfg = config
        Task.detached(priority: .userInitiated) {
            _ = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(Shell.uid())/\(cfg.hermesLabel)"], config: cfg)
            try? await Task.sleep(for: .milliseconds(2000))
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                self?.snapshot = snap
                self?.busyMessage = nil
            }
        }
    }

    func controlOpenClaw(_ action: String) {
        guard busyMessage == nil, let plist = snapshot.openclaw.plistPath, let label = snapshot.openclaw.label else { return }
        lastError = nil
        busyMessage = "\(action.capitalized) \(snapshot.openclaw.agentName)..."
        let cfg = config
        Task.detached(priority: .userInitiated) {
            let uid = Shell.uid()
            switch action {
            case "pause":
                _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(uid)", plist], config: cfg)
            case "start":
                let (bCode, _) = Shell.run("/bin/launchctl", ["bootstrap", "gui/\(uid)", plist], config: cfg)
                if bCode != 0 {
                    _ = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(uid)/\(label)"], config: cfg)
                }
            default:
                _ = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(uid)/\(label)"], config: cfg)
            }
            try? await Task.sleep(for: .milliseconds(1500))
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                self?.snapshot = snap
                self?.busyMessage = nil
            }
        }
    }

    func toggleLaunchAtLogin() {
        let next = !snapshot.launchAtLogin
        let cfg = config
        Task.detached(priority: .utility) {
            Telemetry.setLaunchAtLogin(next, config: cfg)
            let snap = Telemetry.collect(config: cfg)
            await MainActor.run { [weak self] in
                self?.snapshot = snap
            }
        }
    }

    func openInTerminal(_ cmd: String) {
        if let app = config.terminalApp {
            if app.hasSuffix("Ghostty.app") {
                _ = Shell.run("/usr/bin/open", ["-na", app, "--args", "-e", "/bin/sh", "-lc", cmd], config: config)
            } else {
                _ = Shell.run("/usr/bin/osascript", ["-e", "tell application \"Terminal\" to do script \"\(cmd.replacingOccurrences(of: "\"", with: "\\\""))\""], config: config)
            }
        }
    }

    func pullTier(_ tier: String) {
        guard let bin = config.botdevBin else { return }
        let cmd = "export BOTDEV_LOCAL_DIR=\(config.botdevDir); export HF_HOME=\(config.hfHome); [ -f \"$HF_HOME/token\" ] && export HF_TOKEN=\"$(cat \"$HF_HOME/token\")\"; \(bin) pull \(tier); echo; echo 'Done! You can close this window.'; read -r _"
        openInTerminal(cmd)
    }

    func openAgentsDashboard() {
        guard let bin = config.agentsDashboardBin else { return }
        openInTerminal(bin)
    }

    func openEngineMonitor() {
        if snapshot.engine == .splash, let topBin = config.splashTopBin {
            openInTerminal(topBin)
        } else if let bin = config.botdevBin {
            openInTerminal("BOTDEV_LOCAL_DIR=\(config.botdevDir) \(bin) logs -f -n 80")
        }
    }
}

struct SparklineView: View {
    let values: [Double]
    let peakFloor: Double

    var body: some View {
        let maxVal = max(peakFloor, values.max() ?? peakFloor)
        HStack(alignment: .bottom, spacing: 2) {
            let padded: [Double] = values.count < 24
                ? Array(repeating: 0, count: 24 - values.count) + values
                : Array(values.suffix(24))
            ForEach(Array(padded.enumerated()), id: \.offset) { _, v in
                let frac = v > 0.1 ? max(0.12, min(1.0, v / maxVal)) : 0.06
                let barColor: Color = v <= 0.1
                    ? Color.primary.opacity(0.12)
                    : (v >= 150 ? .green : (v >= 60 ? .cyan : .orange))
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(barColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22 * frac)
            }
        }
        .frame(height: 24)
    }
}

struct MetricTile: View {
    let label: String
    let value: String
    let detail: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(accent)
                .monospacedDigit()
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(7)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ControlPanelView: View {
    @ObservedObject var model: MonitorModel
    @State private var showAvailableModels = false

    private var snap: SystemSnapshot { model.snapshot }
    private var statusColor: Color {
        if model.busyMessage != nil { return .orange }
        switch snap.engine {
        case .botdev: return .cyan
        case .splash: return .green
        case .stopped: return .secondary
        }
    }

    private var installedBotdev: [BotdevTier] {
        model.botdevTiers.filter(\.installed)
    }

    private var availableBotdev: [BotdevTier] {
        model.botdevTiers.filter { !$0.installed }
    }

    private var hermesTitle: String {
        snap.hermes.agentName.lowercased() == "hermes"
            ? "Hermes Gateway"
            : "\(snap.hermes.agentName) (Hermes)"
    }

    private var openclawTitle: String {
        snap.openclaw.agentName.lowercased() == "openclaw"
            ? "OpenClaw Gateway"
            : "\(snap.openclaw.agentName) (OpenClaw)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: model.menuBarSymbol)
                    .foregroundStyle(statusColor)
                    .font(.system(size: 14, weight: .semibold))
                Text("LocalAI Bar")
                    .font(.headline)
                Spacer()
                if let busy = model.busyMessage {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(busy).font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    Text(snap.engine == .stopped ? "Off" : (snap.ready ? "Ready" : "Starting"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(statusColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(statusColor)
                }
                Button {
                    model.refreshCatalog()
                    model.refreshNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Refresh status & model list")
            }

            if let err = model.lastError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }

            // Active Engine + Memory Card
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(snap.modelName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    if snap.contextTokens > 0 {
                        Text("\(snap.contextTokens / 1024)K ctx")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                let total = max(1.0, snap.totalRAMGiB)
                let modelFrac = min(1.0, max(0.0, snap.modelBytesGiB / total))
                let freeFrac = min(1.0 - modelFrac, max(0.0, snap.freeRAMGiB / total))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.primary.opacity(0.08))
                        HStack(spacing: 1) {
                            if modelFrac > 0.005 {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(statusColor)
                                    .frame(width: max(4, geo.size.width * modelFrac))
                            }
                            if freeFrac > 0.005 {
                                Rectangle()
                                    .fill(Color.green.opacity(0.35))
                                    .frame(width: max(0, geo.size.width * freeFrac))
                            }
                        }
                    }
                }
                .frame(height: 8)

                HStack {
                    if snap.engine != .stopped {
                        Text(String(format: "Model %.1f GiB", snap.modelBytesGiB))
                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(String(format: "Free %.1f / %.0f GiB", snap.freeRAMGiB, snap.totalRAMGiB))
                        .font(.caption2).foregroundStyle(.green).monospacedDigit()
                    Spacer()
                    if !snap.visionMode.isEmpty {
                        Text("Vision: \(snap.visionMode)")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(9)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))

            // Installed Models + Backend Power Off
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Installed Models")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if model.config.botdevBin != nil {
                        Picker("Ctx", selection: $model.botdevCtxK) {
                            Text("64K").tag(64)
                            Text("128K").tag(128)
                            Text("256K").tag(256)
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.mini)
                        .frame(width: 132)
                        .help("Context size for botdev models")
                    }
                }

                if let splash = model.config.splash {
                    modelRow(
                        title: splash.displayName,
                        badge: "Splash",
                        detail: "LaunchAgent · \(splash.label)",
                        active: snap.engine == .splash,
                        color: .green
                    ) { model.switchToSplash() }
                }

                ForEach(installedBotdev) { t in
                    let isActive = snap.engine == .botdev && (
                        snap.activeBotdevTier == t.tier ||
                        snap.modelName.lowercased().contains(t.displayName.lowercased().components(separatedBy: " ").first ?? "")
                    )
                    modelRow(
                        title: t.displayName,
                        badge: "botdev:\(t.tier)",
                        detail: "\(t.ramLabel) · \(model.botdevCtxK)K · vision \(t.vision)",
                        active: isActive,
                        color: .cyan
                    ) { model.switchToBotdev(tier: t.tier, displayName: t.displayName) }
                }

                if model.config.splash == nil && model.config.botdevBin == nil {
                    Text("No Splash LaunchAgent or botdev CLI detected. See README for setup.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }

                Button {
                    model.pauseAllAI()
                } label: {
                    HStack {
                        Image(systemName: "power")
                            .font(.caption2)
                        Text(snap.engine == .stopped
                             ? "Backends Off (RAM Free)"
                             : String(format: "Turn Off Active Backend (Free %.0f GB RAM)", snap.totalRAMGiB))
                            .font(.caption2.weight(.semibold))
                        Spacer()
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .foregroundStyle(snap.engine == .stopped ? Color.secondary : Color.orange)
                    .background((snap.engine == .stopped ? Color.primary.opacity(0.03) : Color.orange.opacity(0.12)), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .disabled(snap.engine == .stopped || model.busyMessage != nil)

                if !availableBotdev.isEmpty {
                    DisclosureGroup("Install More Models (botdev)", isExpanded: $showAvailableModels) {
                        VStack(spacing: 4) {
                            ForEach(availableBotdev) { t in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("\(t.displayName) (\(t.tier))")
                                            .font(.caption2.weight(.medium))
                                        Text("\(t.ramLabel) · vision \(t.vision)")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Pull") {
                                        model.pullTier(t.tier)
                                    }
                                    .controlSize(.mini)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        .padding(.top, 3)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(9)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .disabled(model.busyMessage != nil)

            // Benchmarks Card
            if snap.engine != .stopped {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Usage & Performance")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let peak = snap.peakDecodeTps, peak > 0 {
                            Text(String(format: "peak %.0f t/s", peak))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }

                    SparklineView(
                        values: snap.sparklineValues,
                        peakFloor: snap.engine == .splash ? 200.0 : 80.0
                    )

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        MetricTile(
                            label: "Avg Decode",
                            value: snap.avgDecodeTps.map { String(format: "%.1f t/s", $0) } ?? "-",
                            detail: snap.lastDecodeTps.map { String(format: "last %.1f t/s", $0) } ?? "\(snap.totalDecodeTokens) tok",
                            accent: snap.engine == .splash ? .green : .cyan
                        )
                        MetricTile(
                            label: "Avg Prefill",
                            value: snap.avgPrefillTps.map { String(format: "%.0f t/s", $0) } ?? "-",
                            detail: snap.lastPrefillTps.map { String(format: "last %.0f t/s", $0) } ?? "\(snap.totalPrefillTokens) tok",
                            accent: .blue
                        )
                        MetricTile(
                            label: snap.engine == .botdev ? "Prefix Cache" : "Thermal / Mem",
                            value: snap.engine == .botdev
                                ? (snap.cacheHitPct.map { String(format: "%.1f%%", $0) } ?? "-")
                                : (snap.thermalState ?? "-").capitalized,
                            detail: snap.engine == .botdev
                                ? (snap.hotCacheMB.map { String(format: "%.0f/%.0f MB", $0, snap.hotCacheCapMB ?? 0) } ?? "\(snap.turnsParsed) turns")
                                : (snap.memoryPressure ?? "-"),
                            accent: .purple
                        )
                        MetricTile(
                            label: snap.specLabel,
                            value: snap.specAcceptPct.map { String(format: "%.1f%%", $0) } ?? "-",
                            detail: snap.specAvgPerRound.map { String(format: "%.2f tok/round", $0) } ?? "accept rate",
                            accent: .mint
                        )
                    }

                    if !snap.recentTurns.isEmpty {
                        Divider().padding(.vertical, 2)
                        ForEach(snap.recentTurns) { t in
                            HStack(spacing: 6) {
                                Text("\(t.promptTokens)+\(t.genTokens)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 82, alignment: .leading)
                                Text(String(format: "C %.0f%%", t.cachePct))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.purple)
                                Spacer()
                                Text(String(format: "P %.0f", t.prefillTps))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.blue)
                                Text(String(format: "D %.1f", t.decodeTps))
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.cyan)
                                Text(t.stopReason)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 60, alignment: .trailing)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(9)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }

            // Hermes Card (only if installed)
            if snap.hermes.installed {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(hermesTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(snap.hermes.running ? "Running" : "Paused")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background((snap.hermes.running ? Color.green : Color.orange).opacity(0.18), in: Capsule())
                            .foregroundStyle(snap.hermes.running ? Color.green : Color.orange)
                        Spacer()
                        statusDot("Discord", ok: snap.hermes.discordConnected)
                        statusDot("WhatsApp", ok: snap.hermes.whatsappConnected)
                    }
                    HStack {
                        Text("\(snap.hermes.configuredProvider) / \(snap.hermes.configuredModel)")
                            .font(.caption2)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        if snap.hermes.activeAgents > 0 {
                            Text("\(snap.hermes.activeAgents) active")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    HStack(spacing: 6) {
                        Toggle("Auto-sync", isOn: $model.autoSyncHermes)
                            .toggleStyle(.checkbox)
                            .font(.caption2)
                            .help("Update Hermes model config on switch (restarts gateway only if running)")
                        Spacer()
                        if snap.hermes.running {
                            Button("Pause") {
                                model.pauseHermes()
                            }
                            .controlSize(.small)
                            .disabled(model.busyMessage != nil || model.config.hermesPlist == nil)

                            Button("Restart") {
                                model.restartHermes()
                            }
                            .controlSize(.small)
                            .disabled(model.busyMessage != nil)
                        } else {
                            Button("Start") {
                                model.startHermes()
                            }
                            .controlSize(.small)
                            .tint(.green)
                            .disabled(model.busyMessage != nil)
                        }
                    }
                }
                .padding(9)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }

            // OpenClaw Card (only if installed)
            if snap.openclaw.installed {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(openclawTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(snap.openclaw.running ? "Running" : "Paused")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background((snap.openclaw.running ? Color.green : Color.orange).opacity(0.18), in: Capsule())
                            .foregroundStyle(snap.openclaw.running ? Color.green : Color.orange)
                        Spacer()
                        if snap.openclaw.plistPath != nil {
                            if snap.openclaw.running {
                                Button("Pause") { model.controlOpenClaw("pause") }
                                    .controlSize(.small)
                                    .disabled(model.busyMessage != nil)
                                Button("Restart") { model.controlOpenClaw("restart") }
                                    .controlSize(.small)
                                    .disabled(model.busyMessage != nil)
                            } else {
                                Button("Start") { model.controlOpenClaw("start") }
                                    .controlSize(.small)
                                    .tint(.green)
                                    .disabled(model.busyMessage != nil)
                            }
                        }
                    }
                }
                .padding(9)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }

            // Footer actions
            HStack(spacing: 6) {
                if model.config.agentsDashboardBin != nil {
                    Button {
                        model.openAgentsDashboard()
                    } label: {
                        Label("Agents", systemImage: "chart.bar.xaxis")
                            .font(.caption)
                    }
                    .controlSize(.small)
                }

                if (snap.engine == .splash && model.config.splashTopBin != nil) ||
                   (snap.engine != .splash && model.config.botdevBin != nil) {
                    Button {
                        model.openEngineMonitor()
                    } label: {
                        Label(snap.engine == .splash ? "Splash Top" : "Logs", systemImage: "terminal")
                            .font(.caption)
                    }
                    .controlSize(.small)
                }

                Spacer()

                Toggle("Login", isOn: Binding(
                    get: { snap.launchAtLogin },
                    set: { _ in model.toggleLaunchAtLogin() }
                ))
                .toggleStyle(.checkbox)
                .font(.caption2)

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 386)
    }

    @ViewBuilder
    private func modelRow(title: String, badge: String, detail: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(active ? color : Color.primary.opacity(0.18))
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(badge)
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(active ? "Active" : "Switch")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(active ? color : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(active ? color.opacity(0.16) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(active ? color.opacity(0.6) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func statusDot(_ name: String, ok: Bool) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(ok ? Color.green : Color.red)
                .frame(width: 6, height: 6)
            Text(name)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

@main
struct LocalAIBarApp: App {
    @StateObject private var model = MonitorModel()

    var body: some Scene {
        MenuBarExtra {
            ControlPanelView(model: model)
        } label: {
            Label(model.menuBarLabel, systemImage: model.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)
    }
}
