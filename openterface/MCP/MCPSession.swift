import Foundation

// MARK: - MCP Session

final class MCPSession {
    let id: String
    let createdAt: Date
    private(set) var lastActivityAt: Date
    private(set) var isInitialized = false
    private(set) var clientInfo: MCPImplementation?
    private(set) var negotiatedProtocolVersion: String?

    private let supportedVersions = ["2025-03-26", "2024-11-05"]
    private let idleTimeout: TimeInterval = 300

    init() {
        self.id = UUID().uuidString
        self.createdAt = Date()
        self.lastActivityAt = Date()
    }

    func touch() {
        lastActivityAt = Date()
    }

    var isExpired: Bool {
        Date().timeIntervalSince(lastActivityAt) > idleTimeout
    }

    func handleInitialize(params: MCPInitializeParams) -> MCPInitializeResult {
        let version = supportedVersions.contains(params.protocolVersion)
            ? params.protocolVersion
            : supportedVersions[0]

        negotiatedProtocolVersion = version
        clientInfo = params.clientInfo
        isInitialized = true
        touch()

        return MCPInitializeResult(
            protocolVersion: version,
            capabilities: MCPServerCapabilities(
                tools: MCPToolsCapability(listChanged: false),
                resources: nil,
                prompts: nil,
                logging: nil
            ),
            serverInfo: MCPImplementation(name: "openterface", version: "1.0.0"),
            instructions: """
            Openterface MCP Server provides remote control of a target computer via KVM hardware.
            Mouse coordinates are pixels in the last screenshot. Use capture_screen before clicking.
            Calls run immediately without confirmation: check the result with capture_screen after each important step.
            Before typing, check in a screenshot that the right window has the focus and that its input method is in
            English mode: Chinese users mostly leave it in Chinese mode. Run commands on Windows with run_command, which
            takes care of both.
            Call firmware_upgrade, firmware_flash_local and edid_set only when the user explicitly asks for it.
            """
        )
    }

    func handleInitializedNotification() {
        touch()
    }
}