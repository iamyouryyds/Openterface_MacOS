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

        return await Self.type(text)
    }

    static func type(_ text: String, fast: Bool = false) async -> MCPCallToolResult {
        await waitUntilTyped()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                AIInputRouter.sendText(text, fast: fast)
                continuation.resume()
            }
        }
        await waitUntilTyped()

        return MCPCallToolResult(content: [.text("Typed \(text.count) characters")], isError: nil)
    }
}

// MARK: - Paste Text Tool

/// The KVM has no clipboard channel and its keyboard has no key for Chinese, so the text is typed as ASCII and
/// decoded on the target: by a page in Edge, which every Windows has and which needs no rights, else by PowerShell,
/// which companies often block. Every step first checks on the screen that the last one worked: without the Run
/// dialog the command would be typed into the user's window.
final class MCPPasteTextTool: MCPToolHandler {
    private unowned let registry: MCPToolRegistry
    private let typeFast: (String) async -> Void
    private static let runDialog = ["typethenameofaprogram", "打开相应的程序"]
    /// What the page in Edge shows while its window is in front. Behind another window it shows PasteIdle.
    private static let pageInFront = ["pasteready", "pastedone", "pastefailed"]
    private static let programNotFound = ["windowscannotfind", "找不到文件"]
    private var edgeIsOpen = false
    /// How long a slow computer may take to start a program.
    private let patience: TimeInterval
    private var lastScreen = ""

    let definition = MCPToolDefinition(
        name: "paste_text",
        description: """
        Paste any text, including Chinese, at the cursor of a logged-in Windows target and return a screenshot. Click into \
        the destination's text first. The call does the rest: it types the encoded text into an Edge window, or into \
        PowerShell when Edge does not work, copies it there, and presses <Ctrl+V> in the destination. It switches the \
        input method to English itself, replaces the target's clipboard, and stops with an error when a step does not \
        show on the screen. Opening Edge takes most of the time: when more texts follow, set keep_open in every call but \
        the last. Use type_text for ASCII text.
        """,
        inputSchema: MCPInputSchema(
            properties: [
                "text": AnyCodable(["type": "string", "description": "The text to paste. An empty text only closes the window that keep_open left"]),
                "keep_open": AnyCodable(["type": "boolean", "description": "Leave the Edge window open for the next call. Default false"])
            ],
            required: ["text"]
        )
    )

    init(registry: MCPToolRegistry, patience: TimeInterval = 30, typeFast: @escaping (String) async -> Void = { _ = await MCPTypeTextTool.type($0, fast: true) }) {
        self.registry = registry
        self.patience = patience
        self.typeFast = typeFast
    }

    /// Compares the length, so that a lost key cannot paste a wrong text or what was on the clipboard before.
    static func receiver(length: Int) -> String {
        #"powershell -noprofile -c "$t='';while($l=Read-Host PasteReady){$t+=$l};if($t.length -eq \#(length)){Set-Clipboard ([regex]::Unescape($t))}else{Read-Host PasteFailed}""#
    }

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

    /// A page that collects the keys of `message`, checks their number, and copies the decoded text. It has no text
    /// field, so no input method gets in the way. Its large title tells whether the window is in front, and says
    /// PasteDone only from the copy itself: without it <Ctrl+V> would paste what the user copied before.
    static let page = """
        data:text/html,<h1 id=m></h1><script>r='Ready';t='';\
        setInterval(()=>m.innerText='Paste'+(document.hasFocus()?r:'Idle'),99);\
        document.oncopy=e=>{e.clipboardData.setData('text/plain',s);e.preventDefault();r='Done'};\
        onkeydown=e=>{k=e.key;if(k=='Enter'){[n,b]=t.split(',');t='';r='Failed';if(b.length==n){\
        s=new TextDecoder('utf-16le').decode(Uint8Array.from(atob(b),c=>c.charCodeAt()));\
        document.execCommand('copy')}}else if(!k[1]){r='Ready';t+=k}}</script>
        """

    static func message(_ text: String) -> String {
        let windowsLines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        let encoded = windowsLines.data(using: .utf16LittleEndian)!.base64EncodedString()
        return "\(encoded.count),\(encoded)\n"
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
    }

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let text = arguments["text"] as? String else {
            return MCPCallToolResult(content: [.text("Invalid arguments: text (string) required")], isError: true)
        }
        if text.isEmpty {
            if await switchToEdge() { await leaveEdge(open: false) }
            return await result("The window is closed.", isError: nil)
        }

        do {
            if try await !copyFromEdge(text, keepOpen: arguments["keep_open"] as? Bool ?? false) {
                try await copyFromPowerShell(text)
            }
        } catch {
            return await result("Nothing pasted: \(error.localizedDescription).", isError: true)
        }

        await press("<Ctrl+V>")
        try? await Task.sleep(nanoseconds: 500_000_000)
        return await result("Pressed <Ctrl+V> with the \(text.count) characters on the clipboard. Check in the screenshot that they arrived.", isError: nil)
    }

    private func openRunDialog() async throws {
        await press("<Win+R>")
        guard await screenShows(Self.runDialog) else {
            throw Failure(errorDescription: "the Run dialog did not open. This works on a logged-in Windows in English or Simplified Chinese")
        }
        guard await switchToEnglish(clearingWith: "<Ctrl+A>") else {
            await press("<Esc>")
            throw Failure(errorDescription: "the input method did not switch to English with <Ctrl+Space>")
        }
    }

    /// Returns false when Edge cannot be used, with its window closed again.
    private func copyFromEdge(_ text: String, keepOpen: Bool) async throws -> Bool {
        if await !switchToEdge() {
            guard try await openEdge() else { return false }
        }
        for typeMessage in [typeFast, type] {
            await typeMessage(Self.message(text))
            if await screenShows(["pastedone", "pastefailed"], within: 5), lastScreen.contains("pastedone") {
                await leaveEdge(open: keepOpen)
                return true
            }
        }
        await leaveEdge(open: false)
        return false
    }

    /// Finds the window that an earlier call left open, without typing anything into the others.
    private func switchToEdge() async -> Bool {
        guard edgeIsOpen else { return false }
        for tabs in ["Tab", "Tab+Tab", "Tab+Tab+Tab"] {
            await press("<Alt+\(tabs)>")
            if await screenShows(Self.pageInFront, within: 1) { return true }
            await press("<Alt+Tab>")
        }
        edgeIsOpen = false
        return false
    }

    private func openEdge() async throws -> Bool {
        try await openRunDialog()
        // InPrivate keeps the text out of the browser's history.
        await type("msedge --inprivate --new-window data:,PasteHere")
        guard await screenShows(["pastehere"]) else {
            await press("<Esc>")
            return false
        }
        await press("<Enter>")
        guard await screenShows(["pastehere"] + Self.programNotFound, without: Self.runDialog, within: patience) else { return false }
        guard lastScreen.contains("pastehere") else {
            // Closes the message and the Run dialog that comes back after it.
            await press("<Esc> <Esc>")
            return false
        }

        await press("<Ctrl+L>")
        if await switchToEnglish(clearingWith: "<Ctrl+A>") {
            await type(Self.page)
            // Delete removes what the address bar may have completed.
            await press("<Delete> <Enter>")
            edgeIsOpen = await screenShows(["pasteready"], within: patience)
        }
        if !edgeIsOpen { await press("<Ctrl+W>") }
        return edgeIsOpen
    }

    /// Goes back to the window from where Edge was opened or switched to.
    private func leaveEdge(open: Bool) async {
        await press(open ? "<Alt+Tab>" : "<Ctrl+W>")
        edgeIsOpen = open
    }

    private func copyFromPowerShell(_ text: String) async throws {
        try await openRunDialog()
        let lines = Self.escapedLines(text)
        await type(Self.receiver(length: lines.joined().count))
        guard await screenShows(["pastefailed"]) else {
            await press("<Esc>")
            throw Failure(errorDescription: "the command did not arrive in the Run dialog")
        }

        await press("<Enter>")
        guard await screenShows(["pasteready"], within: patience) else {
            throw Failure(errorDescription: "neither Edge nor PowerShell could be used")
        }
        guard await switchToEnglish(clearingWith: "<Esc>") else {
            await press("<Enter> <Enter>")
            throw Failure(errorDescription: "the input method did not switch to English with <Ctrl+Space>")
        }
        // The empty line ends the receiver's loop.
        await typeFast(lines.joined(separator: "\n") + "\n\n")
        guard await windowCloses() else {
            await press("<Enter> <Enter>")
            throw Failure(errorDescription: "some keys were lost on the way. Try again")
        }
    }

    private func type(_ text: String) async {
        _ = await registry.handler(for: "type_text")?.execute(arguments: ["text": text])
    }

    private func press(_ keys: String) async {
        _ = await registry.handler(for: "press_key")?.execute(arguments: ["keys": keys])
    }

    /// The text on the screen in lower case and without spaces, which OCR does not place reliably.
    private func readScreen() async -> String {
        // Let the target draw what was sent, and the video show it.
        try? await Task.sleep(nanoseconds: 300_000_000)
        let content = await registry.handler(for: "ocr_screen")?.execute(arguments: [:]).content ?? []
        lastScreen = content.map { if case .text(let text) = $0 { return text } else { return "" } }.joined().lowercased().filter { !$0.isWhitespace }
        return lastScreen
    }

    private func screenShows(_ words: [String], without others: [String] = [], within seconds: TimeInterval = 5) async -> Bool {
        let deadline = Date() + seconds
        repeat {
            let screen = await readScreen()
            if words.contains(where: screen.contains), !others.contains(where: screen.contains) { return true }
        } while Date() < deadline
        return false
    }

    /// A Chinese input method turns this pinyin into 中文. In English mode it stays as it was typed.
    private func switchToEnglish(clearingWith clear: String) async -> Bool {
        for _ in 1...2 {
            let before = lastScreen.components(separatedBy: "中文").count
            await type("zhongwen ")
            let deadline = Date() + 5
            while !(await readScreen()).contains("zhongwen"), lastScreen.components(separatedBy: "中文").count <= before, Date() < deadline {}
            await press(clear)
            if lastScreen.contains("zhongwen") { return true }
            await press("<Ctrl+Space>")
        }
        return false
    }

    private func windowCloses() async -> Bool {
        let deadline = Date() + 5
        while Date() < deadline {
            let screen = await readScreen()
            if screen.contains("pastefailed") { return false }
            if !screen.contains("pasteready") { return true }
        }
        return false
    }

    private func result(_ message: String, isError: Bool?) async -> MCPCallToolResult {
        let screenshot = await registry.handler(for: "capture_screen")?.execute(arguments: [:]).content ?? []
        return MCPCallToolResult(content: [.text(message)] + screenshot, isError: isError)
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
        var parts = chord.dropFirst().dropLast().split(separator: "+", omittingEmptySubsequences: false).map { $0.uppercased() }
        // <Alt+Tab+Tab> presses Tab twice while Alt is held.
        let key = parts.removeLast(), repeats = parts.reversed().prefix { $0 == key }.count
        let held = try parts.dropLast(repeats).map { part in
            guard let modifier = modifiers[part] else {
                throw ParseError(errorDescription: "Unknown modifier '\(part)' in \(chord). Use Ctrl, Shift, Alt, Win or Cmd.")
            }
            return modifier
        }
        return held.map { "<\($0)>" } + Array(repeating: try token(for: key, in: chord), count: repeats + 1) + held.reversed().map { "</\($0)>" }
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