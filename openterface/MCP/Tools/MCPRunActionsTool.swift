import Foundation

// MARK: - Run Actions Tool

/// Runs several input tools in one call, so a client needs one model turn instead of one per action.
final class MCPRunActionsTool: MCPToolHandler {
    private unowned let registry: MCPToolRegistry
    private static let actionTools = MCPToolRegistry.inputTools.subtracting(["run_actions"])

    let definition = MCPToolDefinition(
        name: "run_actions",
        description: """
        Run several input tools in order and return a screenshot taken after the last one. Much faster than separate \
        calls: use it whenever the next steps do not depend on seeing the screen in between. Stops at the first action \
        that fails. The screenshot comes 500 ms after the last action, which is enough for menus, clicks and switching \
        windows: add a wait only after starting a program (about 2000 ms) or loading a page. Example: [{"tool": "press_key", "keys": "<Win+R>"}, \
        {"tool": "wait", "ms": 800}, {"tool": "type_text", "text": "notepad"}, {"tool": "press_key", "keys": "<Enter>"}]
        """,
        inputSchema: MCPInputSchema(
            properties: [
                "actions": AnyCodable([
                    "type": "array",
                    "items": [
                        "type": "object",
                        "description": "An input tool and that tool's own arguments, or wait with ms (up to 10000)",
                        "properties": ["tool": ["type": "string", "enum": actionTools.sorted() + ["wait"]]],
                        "required": ["tool"]
                    ] as [String: Any]
                ] as [String: Any])
            ],
            required: ["actions"]
        )
    )

    init(registry: MCPToolRegistry) {
        self.registry = registry
    }

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let actions = arguments["actions"] as? [[String: Any]], !actions.isEmpty else {
            return MCPCallToolResult(content: [.text("Invalid arguments: actions (non-empty array of objects) required")], isError: true)
        }
        let names = actions.map { $0["tool"] as? String ?? "" }
        if let unknown = names.first(where: { $0 != "wait" && !Self.actionTools.contains($0) }) {
            return MCPCallToolResult(content: [.text("Nothing executed: '\(unknown)' is not an input tool")], isError: true)
        }

        var log: [MCPContent] = []
        for (index, (name, action)) in zip(names, actions).enumerated() {
            await MCPProgress.shared.start(name, action, position: "\(index + 1)/\(actions.count) ")
            if name == "wait" {
                let ms = min(max(MCPCoordinates.intArg(action["ms"]) ?? 500, 0), 10_000)
                try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                continue
            }
            if MCPToolRegistry.mayChangeWindow(name, action) { registry.testedTerminal = nil }
            guard let result = await registry.handler(for: name)?.execute(arguments: action) else { continue }
            if result.isError == true {
                return MCPCallToolResult(content: log + result.content + [.text("Stopped at \(name): the actions after it were not executed")], isError: true)
            }
            // The screenshot taken after the last action is enough.
            log += result.content.filter { if case .image = $0 { return false } else { return true } }
        }

        // Let the target draw the outcome of the last action.
        try? await Task.sleep(nanoseconds: 500_000_000)
        let screenshot = await registry.handler(for: "capture_screen")?.execute(arguments: [:])
        return MCPCallToolResult(content: log + (screenshot?.content ?? []), isError: screenshot?.isError)
    }
}
