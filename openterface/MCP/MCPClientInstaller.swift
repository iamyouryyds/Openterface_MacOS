import Foundation

/// Connects the AI clients on this Mac to Openterface: an MCP server entry in each client's config and the
/// openterface-kvm skill. The app sandbox lets it write only the files listed here, see openterface.entitlements.
struct MCPClientInstaller {
    struct Client {
        let name: String
        /// The client is on this Mac when one of these exists. All paths are relative to the home folder.
        let presence: [String]
        let config: String
        /// Keys leading to the server table of a JSON config; nil for Codex, which uses TOML.
        var serverKeys: [String]? = ["mcpServers"]
        var extra: [String: Any] = [:]
        let skills: String?
    }

    struct Result {
        var done: [String] = []
        var skipped: [String] = []
        var failed: [String] = []
    }

    struct UnreadableConfig: LocalizedError {
        let path: String
        var errorDescription: String? { String(localized: "\(path) is not valid JSON, so it was not changed") }
    }

    static let serverName = "Openterface_KVM"
    static let skillName = "openterface-kvm"

    private static let claudeDesktop = "Library/Application Support/Claude"
    private static let kimiDesktop = "Library/Application Support/kimi-desktop/daimon-share/daimon"

    static let clients = [
        Client(name: "Claude Code", presence: [".claude"], config: ".claude.json", extra: ["type": "stdio"], skills: ".claude/skills"),
        Client(name: "Claude Desktop", presence: [claudeDesktop], config: claudeDesktop + "/claude_desktop_config.json", skills: nil),
        Client(name: "Codex", presence: [".codex"], config: ".codex/config.toml", serverKeys: nil, skills: ".codex/skills"),
        Client(name: "Copilot", presence: [".copilot"], config: ".copilot/mcp-config.json",
               extra: ["type": "local", "tools": ["*"]], skills: ".copilot/skills"),
        Client(name: "ZCode(GLM)", presence: [".zcode"], config: ".zcode/cli/config.json", serverKeys: ["mcp", "servers"],
               extra: ["type": "stdio"], skills: ".zcode/skills"),
        // .gemini alone may belong to the Gemini CLI, and .cursor to Cursor, whose config file Grok Build shares.
        Client(name: "Antigravity", presence: [".gemini/config", ".gemini/antigravity", ".gemini/antigravity-ide"],
               config: ".gemini/config/mcp_config.json", skills: ".gemini/config/skills"),
        Client(name: "Grok Build", presence: [".grok"], config: ".cursor/mcp.json", skills: ".grok/skills"),
        Client(name: "Kimi Code", presence: [".kimi-code"], config: ".kimi-code/mcp.json", skills: ".kimi-code/skills"),
        Client(name: "Kimi Desktop", presence: [kimiDesktop], config: kimiDesktop + "/runtime/kimi-code/home/mcp.json",
               skills: kimiDesktop + "/skills")
    ]

    /// The user's home folder; NSHomeDirectory() is the app's container in the sandbox.
    var home = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
    var executable = Bundle.main.executablePath ?? ""
    var skill = Bundle.main.url(forResource: skillName, withExtension: nil, subdirectory: "MCPClients")

    /// Whether every client on this Mac is connected.
    var isInstalled: Bool {
        let present = Self.clients.filter(isPresent)
        return !present.isEmpty && present.allSatisfy { client in
            (try? hasServer(client)) == true && installedSkill(client).map { FileManager.default.fileExists(atPath: $0.path) } != false
        }
    }

    func install() -> Result {
        change { client in
            try setServer(client, installed: true)
            if let target = installedSkill(client) { try copySkill(to: target) }
            return true
        }
    }

    func uninstall() -> Result {
        change { client in
            let hadServer = try hasServer(client)
            if hadServer { try setServer(client, installed: false) }
            guard let target = installedSkill(client), FileManager.default.fileExists(atPath: target.path) else { return hadServer }
            try FileManager.default.removeItem(at: target)
            return true
        }
    }

    /// Brings skills that an earlier version installed up to date.
    func refreshSkills() {
        guard let skill else { return }
        for target in Self.clients.compactMap(installedSkill)
        where FileManager.default.fileExists(atPath: target.path) && !FileManager.default.contentsEqual(atPath: skill.path, andPath: target.path) {
            try? copySkill(to: target)
        }
    }

    // MARK: - Clients

    private func change(_ apply: (Client) throws -> Bool) -> Result {
        var result = Result()
        for client in Self.clients {
            guard isPresent(client) else {
                result.skipped.append(client.name)
                continue
            }
            do {
                if try apply(client) { result.done.append(client.name) }
            } catch {
                result.failed.append("\(client.name): \(error.localizedDescription)")
            }
        }
        return result
    }

    private func isPresent(_ client: Client) -> Bool {
        client.presence.contains { FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path) }
    }

    private func installedSkill(_ client: Client) -> URL? {
        client.skills.map { home.appendingPathComponent($0).appendingPathComponent(Self.skillName) }
    }

    private func copySkill(to target: URL) throws {
        guard let skill else { throw CocoaError(.fileNoSuchFile) }
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: skill, to: target)
    }

    // MARK: - Configs

    private func hasServer(_ client: Client) throws -> Bool {
        guard let keys = client.serverKeys else {
            let toml = try text(of: client)
            return Self.removingServer(fromTOML: toml) != toml
        }
        return keys.reduce(try jsonObject(of: client)) { $0[$1] as? [String: Any] ?? [:] }[Self.serverName] != nil
    }

    private func setServer(_ client: Client, installed: Bool) throws {
        let url = home.appendingPathComponent(client.config)
        let data: Data
        if let keys = client.serverKeys {
            let entry = client.extra.merging(["command": executable, "args": ["--mcp-stdio"]]) { $1 }
            let root = Self.setting(installed ? entry : nil, at: keys + [Self.serverName], in: try jsonObject(of: client))
            data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } else {
            var toml = Self.removingServer(fromTOML: try text(of: client))
            if installed {
                toml += (toml.isEmpty ? "" : "\n") + "[mcp_servers.\(Self.serverName)]\ncommand = \"\(executable)\"\nargs = [\"--mcp-stdio\"]\n"
            }
            data = Data(toml.utf8)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func text(of client: Client) throws -> String {
        let url = home.appendingPathComponent(client.config)
        return FileManager.default.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : ""
    }

    /// An empty or missing config is an empty object. Anything else that is not one may hold the user's settings, so it is an error.
    private func jsonObject(of client: Client) throws -> [String: Any] {
        let text = try text(of: client)
        if text.allSatisfy(\.isWhitespace) { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw UnreadableConfig(path: "~/" + client.config)
        }
        return object
    }

    private static func setting(_ value: Any?, at keys: [String], in object: [String: Any]) -> [String: Any] {
        var object = object
        object[keys[0]] = keys.count == 1 ? value
            : setting(value, at: Array(keys.dropFirst()), in: object[keys[0]] as? [String: Any] ?? [:])
        return object
    }

    /// Drops the server's table and its subtables.
    private static func removingServer(fromTOML toml: String) -> String {
        let table = "[mcp_servers.\(serverName)"
        var dropping = false
        var removed = false
        let kept = toml.components(separatedBy: "\n").filter { line in
            if line.hasPrefix("[") {
                dropping = line.hasPrefix(table + "]") || line.hasPrefix(table + ".")
                removed = removed || dropping
            }
            return !dropping
        }
        guard removed else { return toml }
        let text = kept.joined(separator: "\n").trimmingCharacters(in: .newlines)
        return text.isEmpty ? "" : text + "\n"
    }
}
