import Foundation

// MARK: - Tool Handler Protocol

protocol MCPToolHandler {
    var definition: MCPToolDefinition { get }
    func execute(arguments: [String: Any]) async -> MCPCallToolResult
}

// MARK: - Tool Registry

final class MCPToolRegistry {
    private var handlers: [String: MCPToolHandler] = [:]
    private let lock = NSLock()
    private let isTargetInputReady: () async -> Bool
    static let inputTools: Set<String> = [
        "move_mouse", "left_click", "right_click", "double_click", "drag", "scroll", "type_text", "press_key",
        "paste_text", "run_command", "run_actions"
    ]

    /// The title bar of the terminal that `run_command` used last. Whatever else is sent to the target may change the
    /// window there or its input method, so it is forgotten then.
    var testedTerminal: CGPoint?

    init(isTargetInputReady: @escaping () async -> Bool = MCPToolRegistry.queryTargetInput) {
        self.isTargetInputReady = isTargetInputReady
    }

    func register(_ handler: MCPToolHandler) {
        lock.lock()
        defer { lock.unlock() }
        handlers[handler.definition.name] = handler
    }

    func unregister(name: String) {
        lock.lock()
        defer { lock.unlock() }
        handlers.removeValue(forKey: name)
    }

    func listTools() -> [MCPToolDefinition] {
        lock.lock()
        defer { lock.unlock() }
        return handlers.values.map(\.definition).sorted { $0.name < $1.name }
    }

    func handler(for name: String) -> MCPToolHandler? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[name]
    }

    func callTool(name: String, arguments: [String: Any]) async -> MCPCallToolResult {
        guard let handler = handler(for: name) else {
            return MCPCallToolResult(
                content: [.text("Unknown tool: \(name)")],
                isError: true
            )
        }
        if Self.inputTools.contains(name), await !isTargetInputReady() {
            return MCPCallToolResult(
                content: [.text("Not executed: the target computer does not see the KVM's USB keyboard and mouse. "
                    + "Ask the user to check the black Target USB-C cable between the KVM and the target.")],
                isError: true
            )
        }
        if Self.inputTools.subtracting(["run_command", "run_actions"]).contains(name) { testedTerminal = nil }
        return await handler.execute(arguments: arguments)
    }

    /// The KVM chip reports the target's USB state only when asked, so ask before relying on it.
    @MainActor static func queryTargetInput() async -> Bool {
        guard AppStatus.activeConnectionProtocol == .kvm else { return true }
        SerialPortManager.shared.getHidInfo()
        try? await Task.sleep(nanoseconds: 150_000_000)
        return SerialPortStatus.shared.isKeyboardConnected == true
    }
}