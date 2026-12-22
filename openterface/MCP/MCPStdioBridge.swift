import Foundation

// MARK: - MCP stdio Bridge

/// `openterface --mcp-stdio`: lets clients that only launch stdio servers use the MCP server of the running app.
/// The tool list is answered here, so a client can start before the app; tool calls are forwarded over HTTP.
final class MCPStdioBridge {
    typealias Send = (_ body: Data, _ sessionId: String?) throws -> (status: Int, sessionId: String?, body: Data)

    private let send: Send
    private var appSessionId: String?

    init(send: @escaping Send) {
        self.send = send
    }

    static func run() -> Never {
        let bridge = MCPStdioBridge(send: sendToApp)
        while let line = readLine() {
            guard let response = bridge.response(to: Data(line.utf8)) else { continue }
            FileHandle.standardOutput.write(response + Data("\n".utf8))
        }
        exit(0)
    }

    func response(to line: Data) -> Data? {
        let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        guard message?["method"] as? String == "tools/call", let id = message?["id"] else {
            return localResponse(to: line)
        }

        let failure: String
        do {
            let reply = try forward(line)
            if reply.status == 200 { return reply.body }
            failure = "Openterface refused the call (HTTP \(reply.status)): \(String(decoding: reply.body, as: UTF8.self))"
        } catch {
            failure = "Cannot reach Openterface.app (\(error.localizedDescription)). "
                + "Ask the user to open it and check that Settings > MCP Server is running."
        }
        return try? JSONSerialization.data(withJSONObject: [
            "jsonrpc": MCPJSONRPC.version, "id": id,
            "result": ["isError": true, "content": [["type": "text", "text": failure]]]
        ])
    }

    private func localResponse(to line: Data) -> Data? {
        let server = MCPServer.shared
        guard let data = server.handleMessage(data: line, sessionId: server.createSession()),
              var response = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        response.removeValue(forKey: "_sessionId")
        return try? JSONSerialization.data(withJSONObject: response)
    }

    private func forward(_ line: Data) throws -> (status: Int, sessionId: String?, body: Data) {
        if appSessionId == nil { try openAppSession() }
        let reply = try send(line, appSessionId)
        guard reply.status == 404 else { return reply }
        // The app was restarted or the session idled out; the call was not executed.
        try openAppSession()
        return try send(line, appSessionId)
    }

    private func openAppSession() throws {
        let initialize = #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"openterface-stdio","version":"1.0"}}}"#
        appSessionId = try send(Data(initialize.utf8), nil).sessionId
    }

    private static func sendToApp(body: Data, sessionId: String?) throws -> (status: Int, sessionId: String?, body: Data) {
        let settings = UserSettings.shared
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(settings.mcpServerPort)/mcp")!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(settings.mcpAuthToken)", forHTTPHeaderField: "Authorization")
        request.setValue(sessionId, forHTTPHeaderField: "Mcp-Session-Id")

        var result: Result<(status: Int, sessionId: String?, body: Data), Error> = .failure(URLError(.badServerResponse))
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let response = response as? HTTPURLResponse {
                result = .success((response.statusCode, response.value(forHTTPHeaderField: "Mcp-Session-Id"), data ?? Data()))
            } else if let error {
                result = .failure(error)
            }
            done.signal()
        }.resume()
        done.wait()
        return try result.get()
    }
}
