import Foundation

// MARK: - Type Text Tool

final class MCPTypeTextTool: MCPToolHandler {
    let definition = MCPToolDefinition(
        name: "type_text",
        description: "Type text on the target computer as if typed on a physical keyboard. Supports printable ASCII characters.",
        inputSchema: MCPInputSchema(
            properties: [
                "text": AnyCodable(["type": "string", "description": "The text to type on the target computer"])
            ],
            required: ["text"]
        )
    )

    /// The first character that has no key on the emulated US keyboard.
    static func untypable(in text: String) -> Character? {
        text.first { !$0.isASCII }
    }

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let text = arguments["text"] as? String, !text.isEmpty else {
            return MCPCallToolResult(content: [.text("Invalid arguments: text (non-empty string) required")], isError: true)
        }

        if let character = Self.untypable(in: text) {
            return MCPCallToolResult(content: [.text("Nothing typed: '\(character)' is not on the keyboard, only ASCII can be typed")], isError: true)
        }

        await waitUntilTyped()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                AIInputRouter.sendText(text)
                continuation.resume()
            }
        }
        await waitUntilTyped()

        return MCPCallToolResult(content: [.text("Typed \(text.count) characters")], isError: nil)
    }
}

// MARK: - Set Clipboard Text Tool

/// The KVM has no clipboard channel and its keyboard has no key for Chinese, so the text is typed as ASCII
/// into a PowerShell command on the target, which puts it on the clipboard there.
final class MCPSetClipboardTextTool: MCPToolHandler {
    private static let receiver = #"powershell -noprofile -c "$t='';while($l=Read-Host){$t+=$l};Set-Clipboard ([regex]::Unescape($t))""#

    let definition = MCPToolDefinition(
        name: "set_clipboard_text",
        description: """
        Put any text, including Chinese, on the clipboard of a logged-in Windows target. Start the receiver there first: \
        press <Win+R>, check that the input method is in English mode, type `\(receiver)`, press <Enter>, and check that \
        the new window is in English mode too. This tool types the text into that window as ASCII escapes, after which \
        the window closes. Then focus the destination and press <Ctrl+V>. Use type_text for ASCII text.
        """,
        inputSchema: MCPInputSchema(
            properties: ["text": AnyCodable(["type": "string", "description": "The text to put on the target's clipboard"])],
            required: ["text"]
        )
    )

    /// `text` in .NET regex escapes, in lines short enough for a console that never end inside an escape.
    static func escapedLines(_ text: String) -> [String] {
        var lines = [""]
        for unit in text.replacingOccurrences(of: "\r\n", with: "\n").utf16 {
            let token: String
            switch unit {
            case 0x5C: token = #"\\"#
            case 0x0A: token = #"\r\n"#
            case 0x20...0x7E: token = String(UnicodeScalar(UInt8(unit)))
            case 0x09: token = #"\t"#
            default: token = String(format: #"\u%04x"#, unit)
            }
            if lines[lines.count - 1].count + token.count > 240 { lines.append("") }
            lines[lines.count - 1] += token
        }
        return lines
    }

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let text = arguments["text"] as? String, !text.isEmpty else {
            return MCPCallToolResult(content: [.text("Invalid arguments: text (non-empty string) required")], isError: true)
        }
        // The empty line ends the receiver's loop.
        return await MCPTypeTextTool().execute(arguments: ["text": Self.escapedLines(text).joined(separator: "\n") + "\n\n"])
    }
}

// MARK: - Key Chords

/// Turns `<Ctrl+C> <Enter>` into token lists for MacroExecutionEngine, which does not know `+`,
/// types separators as spaces and silently skips keys it does not support.
enum MCPKeyChord {
    struct ParseError: LocalizedError {
        let errorDescription: String?
    }

    private static let modifiers = [
        "CTRL": "CTRL", "CONTROL": "CTRL", "SHIFT": "SHIFT", "ALT": "ALT", "OPT": "ALT", "OPTION": "ALT",
        "CMD": "CMD", "COMMAND": "CMD", "WIN": "CMD", "SUPER": "CMD", "META": "CMD"
    ]
    private static let aliases = [
        "ESCAPE": "ESC", "RETURN": "ENTER", "BACKSPACE": "BACK", "DELETE": "DEL", "PAGEUP": "PGUP", "PAGEDOWN": "PGDN"
    ]
    private static let namedKeys: Set<String> = [
        "ESC", "BACK", "ENTER", "TAB", "SPACE", "LEFT", "RIGHT", "UP", "DOWN", "HOME", "END", "DEL", "PGUP", "PGDN",
        "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12"
    ]

    static func parse(_ keys: String) throws -> [[String]] {
        let chords = keys.replacingOccurrences(of: "><", with: "> <").split(whereSeparator: \.isWhitespace)
        guard !chords.isEmpty else { throw ParseError(errorDescription: "No keys given") }
        return try chords.map(tokens)
    }

    private static func tokens(for chord: Substring) throws -> [String] {
        guard chord.hasPrefix("<"), chord.hasSuffix(">") else {
            throw ParseError(errorDescription: "'\(chord)' is not a key like <Enter> or <Ctrl+C>. Use type_text for text.")
        }
        let parts = chord.dropFirst().dropLast().split(separator: "+", omittingEmptySubsequences: false).map { $0.uppercased() }
        let held = try parts.dropLast().map { part in
            guard let modifier = modifiers[part] else {
                throw ParseError(errorDescription: "Unknown modifier '\(part)' in \(chord). Use Ctrl, Shift, Alt, Win or Cmd.")
            }
            return modifier
        }
        return held.map { "<\($0)>" } + [try token(for: parts[parts.count - 1], in: chord)] + held.reversed().map { "</\($0)>" }
    }

    private static func token(for name: String, in chord: Substring) throws -> String {
        let key = aliases[name] ?? name
        if namedKeys.contains(key) { return "<\(key)>" }
        if key.count == 1, let character = key.first, character.isASCII, character.isLetter || character.isNumber {
            return key.lowercased()
        }
        throw ParseError(errorDescription: "Unsupported key '\(name)' in \(chord). Supported: A-Z, 0-9, "
            + namedKeys.sorted().joined(separator: ", ")
            + ". A modifier cannot be pressed alone; <Ctrl+Esc> opens the Windows Start menu.")
    }
}

/// KeyboardManager types in the background and drops text sent while it is still typing.
private func waitUntilTyped() async {
    while await MainActor.run(body: { KeyboardManager.shared.isPastingText }) {
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
}

// MARK: - Press Key Tool

final class MCPPressKeyTool: MCPToolHandler {
    let definition = MCPToolDefinition(
        name: "press_key",
        description: "Press a key or key combination on the target computer. Use token format like <Enter>, <Ctrl+C>, <Alt+F4>, <Win+R>. Multiple keys separated by spaces.",
        inputSchema: MCPInputSchema(
            properties: [
                "keys": AnyCodable(["type": "string", "description": "Key tokens, e.g. '<Enter>', '<Ctrl+C>', '<Alt+Tab>', '<Cmd+Shift+4>'"])
            ],
            required: ["keys"]
        )
    )

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let keys = arguments["keys"] as? String else {
            return MCPCallToolResult(content: [.text("Invalid arguments: keys (non-empty string) required")], isError: true)
        }

        let chords: [[String]]
        do {
            chords = try MCPKeyChord.parse(keys)
        } catch {
            return MCPCallToolResult(content: [.text(error.localizedDescription)], isError: true)
        }

        for tokens in chords {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    MacroExecutionEngine.run(tokens: tokens, intervalMs: 80)
                    continuation.resume()
                }
            }
            await waitUntilTyped()
        }

        return MCPCallToolResult(content: [.text("Pressed keys: \(keys)")], isError: nil)
    }
}