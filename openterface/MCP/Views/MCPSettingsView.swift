import SwiftUI

// MARK: - MCP Settings View

struct MCPSettingsView: View {
    @ObservedObject private var settings = UserSettings.shared
    @State private var isServerRunning = false
    @State private var showToken = false
    @State private var copiedConfig = false
    @State private var isConnectorInstalled = false
    @State private var connectorMessage = ""
    private let installer = MCPClientInstaller()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("MCP Server")
                .font(.headline)

            Text("Expose Openterface KVM controls as MCP tools for AI clients (Claude Desktop, Cursor, etc.)")
                .font(.caption)
                .foregroundColor(.secondary)

            Divider()

            Toggle("Enable MCP Server", isOn: $settings.mcpServerEnabled)
                .onChange(of: settings.mcpServerEnabled) { enabled in
                    if enabled {
                        MCPServer.shared.start(
                            port: settings.mcpServerPort,
                            authToken: settings.mcpAuthToken,
                            bindLocalhostOnly: settings.mcpBindLocalhostOnly
                        )
                    } else {
                        MCPServer.shared.stop()
                    }
                    isServerRunning = MCPServer.shared.isRunning
                }

            HStack {
                Text("Port:")
                TextField("Port", value: $settings.mcpServerPort, format: .number)
                    .frame(width: 80)
                    .textFieldStyle(.roundedBorder)
                    .disabled(settings.mcpServerEnabled)
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(isServerRunning ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(isServerRunning ? "Running" : "Stopped")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Toggle("Bind to localhost only", isOn: $settings.mcpBindLocalhostOnly)
                .disabled(settings.mcpServerEnabled)
                .help("When enabled, only local connections are accepted. Disable to allow LAN access.")

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Authentication Token")
                    .font(.subheadline)
                    .fontWeight(.medium)

                HStack {
                    if showToken {
                        Text(settings.mcpAuthToken)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    } else {
                        Text(String(repeating: "•", count: 36))
                            .font(.system(.caption, design: .monospaced))
                    }
                    Spacer()
                    Button(showToken ? "Hide" : "Show") {
                        showToken.toggle()
                    }
                    .buttonStyle(.borderless)
                    Button("Regenerate") {
                        settings.regenerateMCPAuthToken()
                    }
                    .buttonStyle(.borderless)
                    .disabled(settings.mcpServerEnabled)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Client Configuration")
                    .font(.subheadline)
                    .fontWeight(.medium)

                Button(isConnectorInstalled ? "Uninstall AI (MCP) Connector" : "Install AI (MCP) Connector", action: toggleConnector)
                    .buttonStyle(.borderedProminent)

                if !connectorMessage.isEmpty {
                    Text(connectorMessage)
                        .font(.caption)
                        .textSelection(.enabled)
                }

                Text("Adds Openterface to the AI clients on this Mac, such as Claude Code, Codex and Claude Desktop. Then start a new session there and type /openterface-kvm (in Codex: $openterface-kvm). For other MCP clients, use this config:")
                    .font(.caption)
                    .foregroundColor(.secondary)

                let config = clientConfigJSON
                ScrollView {
                    Text(config)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 120)
                .background(Color(nsColor: .textBackgroundColor))
                .cornerRadius(6)

                Button(copiedConfig ? "Copied!" : "Copy Config") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(config, forType: .string)
                    copiedConfig = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        copiedConfig = false
                    }
                }
                .buttonStyle(.bordered)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Available Tools (\(tools.count))")
                    .font(.subheadline)
                    .fontWeight(.medium)

                Text("Exposed to MCP clients when the server is enabled. * = required argument.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(tools, id: \.name) { tool in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tool.name)
                                .font(.system(.caption, design: .monospaced))
                                .fontWeight(.semibold)
                            if let description = tool.description {
                                Text(description)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Text(argsSummary(tool))
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
                .cornerRadius(6)
            }

            if isServerRunning {
                HStack {
                    Text("Active sessions: \(MCPServer.shared.activeSessionCount)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                }
            }
        }
        .padding()
        .onAppear {
            isConnectorInstalled = installer.isInstalled
            isServerRunning = MCPServer.shared.isRunning
            MCPServer.shared.onStatusChanged = { running in
                DispatchQueue.main.async {
                    isServerRunning = running
                }
            }
        }
    }

    private func toggleConnector() {
        let wasInstalled = isConnectorInstalled
        let result = wasInstalled ? installer.uninstall() : installer.install()
        let done = result.done.joined(separator: ", ")
        var lines = [wasInstalled ? String(localized: "Uninstalled: \(done)") : String(localized: "Installed: \(done)")]
        if !wasInstalled, !result.skipped.isEmpty {
            lines.append(String(localized: "Skipped, not on this Mac: \(result.skipped.joined(separator: ", "))"))
        }
        if !result.failed.isEmpty {
            lines.append(String(localized: "Failed: \(result.failed.joined(separator: "; "))"))
        }
        connectorMessage = lines.joined(separator: "\n")
        isConnectorInstalled = installer.isInstalled
    }

    private var tools: [MCPToolDefinition] {
        MCPServer.shared.toolRegistry.listTools()
    }

    private func argsSummary(_ tool: MCPToolDefinition) -> String {
        let props = tool.inputSchema.properties?.keys.sorted() ?? []
        guard !props.isEmpty else { return "args: none" }
        let required = Set(tool.inputSchema.required ?? [])
        return "args: " + props.map { required.contains($0) ? "\($0)*" : $0 }.joined(separator: ", ")
    }

    private var clientConfigJSON: String {
        """
        {
          "mcpServers": {
            "Openterface_KVM": {
              "command": "\(Bundle.main.executablePath ?? "")",
              "args": ["--mcp-stdio"]
            }
          }
        }
        """
    }
}