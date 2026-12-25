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

        if await MainActor.run(body: { KeyboardManager.shared.pasteResult == .cancelled }) {
            return MCPCallToolResult(content: [.text("Stopped before the end of the text, because the user clicked, typed or stopped it. Call capture_screen and ask the user before you go on.")], isError: true)
        }
        return MCPCallToolResult(content: [.text("Typed \(text.count) characters")], isError: nil)
    }
}

// MARK: - Checked Input

/// Types and presses keys in small steps, and looks at the target's screen in between.
class MCPCheckedTool {
    fileprivate unowned let registry: MCPToolRegistry
    fileprivate var lastLines: [String] = []
    fileprivate var lastScreen: String { lastLines.joined() }
    fileprivate var startedAt = Date()

    /// Six keys at a time. Consoles and web pages keep up with it, other text fields may not.
    fileprivate let typeFast: (String) async -> Void

    init(registry: MCPToolRegistry, typeFast: @escaping (String) async -> Void = { _ = await MCPTypeTextTool.type($0, fast: true) }) {
        self.registry = registry
        self.typeFast = typeFast
    }

    fileprivate struct Failure: LocalizedError {
        let errorDescription: String?
    }
    fileprivate static let interrupted = Failure(errorDescription: "the user clicked or typed in Openterface. Look at the screen before you try again")

    fileprivate func type(_ text: String) async throws {
        try stopIfUserTookOver()
        _ = await registry.handler(for: "type_text")?.execute(arguments: ["text": text])
    }

    /// The next keys could go to a window that the user has just clicked into.
    fileprivate func stopIfUserTookOver() throws {
        if AppStatus.lastUserInput > startedAt { throw Self.interrupted }
    }

    fileprivate func press(_ keys: String) async throws {
        try stopIfUserTookOver()
        _ = await registry.handler(for: "press_key")?.execute(arguments: ["keys": keys])
    }

    /// The text on the screen in lower case and without spaces, which OCR does not place reliably. It also reads > as › or ≥.
    fileprivate func readScreen() async -> String {
        // Let the target draw what was sent, and the video show it.
        try? await Task.sleep(nanoseconds: 300_000_000)
        let content = await registry.handler(for: "ocr_screen")?.execute(arguments: [:]).content ?? []
        lastLines = content.map { if case .text(let text) = $0 { return text } else { return "" } }.joined().lowercased()
            .replacingOccurrences(of: "[›≥＞]", with: ">", options: .regularExpression).components(separatedBy: "\n").map { $0.filter { !$0.isWhitespace } }
        return lastScreen
    }

    fileprivate func screenShows(_ words: [String], without others: [String] = [], within seconds: TimeInterval = 5) async -> Bool {
        await waitForScreen(within: seconds) { screen in
            words.contains(where: screen.contains) && !others.contains(where: screen.contains)
        }
    }

    fileprivate func waitForScreen(within seconds: TimeInterval = 5, _ isRight: (String) -> Bool) async -> Bool {
        let deadline = Date() + seconds
        repeat {
            if isRight(await readScreen()) { return true }
        } while Date() < deadline
        return false
    }

    fileprivate func result(_ message: String, isError: Bool?) async -> MCPCallToolResult {
        let screenshot = await registry.handler(for: "capture_screen")?.execute(arguments: [:]).content ?? []
        return MCPCallToolResult(content: [.text(message)] + screenshot, isError: isError)
    }
}

// MARK: - Run Command Tool

/// Typed blindly, a command ends up in the window that has the focus, or a Chinese input method composes it.
final class MCPRunCommandTool: MCPCheckedTool, MCPToolHandler {
    let definition = MCPToolDefinition(
        name: "run_command",
        description: """
        Run a command in a PowerShell or Command Prompt window that is visible on the Windows target, and return a \
        screenshot. Always use it for commands instead of type_text: it clicks the window's title bar to give it the \
        focus, types a test text, switches a Chinese input method to English, and types the command and <Enter> only \
        after the test text showed up at the prompt. For more commands in the same window pass the same x and y: the \
        test is then skipped as long as no click or window switch came in between.
        """,
        inputSchema: MCPInputSchema(
            properties: [
                "command": AnyCodable(["type": "string", "description": "One line of ASCII text"]),
                "x": AnyCodable(["type": "number", "description": "X of an empty spot on the window's title bar, or of its active tab, in pixels of the last screenshot"]),
                "y": AnyCodable(["type": "number", "description": "Y of that spot"])
            ],
            required: ["command", "x", "y"]
        )
    )

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let command = arguments["command"] as? String, !command.isEmpty, command.allSatisfy({ $0.isASCII && !$0.isNewline }),
              let x = MCPCoordinates.doubleArg(arguments["x"]), let y = MCPCoordinates.doubleArg(arguments["y"]) else {
            return MCPCallToolResult(content: [.text("Nothing typed: command (one line of ASCII text), x and y are required")], isError: true)
        }
        let terminal = CGPoint(x: x, y: y)
        let isTested = registry.testedTerminal == terminal && AppStatus.lastUserInput <= startedAt
        registry.testedTerminal = nil
        startedAt = Date()
        if let click = await registry.handler(for: "left_click")?.execute(arguments: ["x": x, "y": y]), click.isError == true { return click }
        do {
            var rest = Substring(command)
            if isTested, try await typeStart(of: command) { rest = command.dropFirst(Self.startLength) } else { try await testInput() }
            try stopIfUserTookOver()
            await typeFast(String(rest))
            try await press("<Enter>")
            registry.testedTerminal = terminal
            // A client needs longer for another look at the screen. PowerShell draws a long line slowly.
            let isBack = await waitForScreen(within: 5 + Double(command.count) * 0.006) { _ in promptIsBack(after: command) }
            return await result(isBack ? "Ran the command: the prompt is back." : "The command is still running. Call capture_screen later. Do not run it again.", isError: nil)
        } catch {
            return await result("Command not run: \(error.localizedDescription).", isError: true)
        }
    }

    private static func notAtPrompt(_ text: String) -> Failure {
        Failure(errorDescription: "\(text) did not show up at a prompt that ends with >. Look where it went and remove it there, <Esc> clears a prompt. Then bring the window to the front, or wait for the last command to finish")
    }

    /// Returns when the keys arrive at a prompt and the input method is in English mode.
    private func testInput() async throws {
        for _ in 1...2 {
            // Digits arrive in any input mode and prove where the keys go. A Chinese input method turns the pinyin
            // into 中文, which OCR misreads on a line of Latin text, so only the pinyin itself is looked for.
            _ = await readScreen()
            let before = marksAtPrompt
            try await type("3746 zhongwen ")
            // Without this proof the window in front may be a mail, which <Esc> closes.
            guard await waitForScreen({ _ in marksAtPrompt > before }) else { throw Self.notAtPrompt("the test text '3746 zhongwen'") }
            let isEnglish = await screenShows(["3746zhongwen"], within: 1)
            try await press("<Esc>")
            if isEnglish { return }
            try await press("<Ctrl+Space>")
        }
        throw Failure(errorDescription: "the input method did not switch to English with <Ctrl+Space>")
    }

    private static let startLength = 20

    /// In a tested window the start of the command takes the place of the test text. Returns whether it showed up at a
    /// prompt. The last command may start the same, so there has to be one more than before.
    private func typeStart(of command: String) async throws -> Bool {
        let start = String(command.prefix(Self.startLength))
        _ = await readScreen()
        let before = commandsAtPrompt(with: start)
        try await type(start)
        if await waitForScreen(within: 2, { _ in commandsAtPrompt(with: start) > before }) { return true }
        // OCR cannot read every command. Digits behind it prove that it is at the prompt, where <Esc> clears the line.
        let marks = marksAtPrompt
        try await type("3746")
        guard await waitForScreen({ _ in marksAtPrompt > marks }) else { throw Self.notAtPrompt("the start of the command '\(start)'") }
        try await press("<Esc>")
        return false
    }

    /// OCR misreads single characters, mostly l and I.
    private func readable(_ text: String) -> [Character] {
        text.lowercased().filter { !$0.isWhitespace }.map { "i1|".contains($0) ? "l" : $0 }
    }

    private func shows(_ wanted: [Character], at index: Int, in text: [Character]) -> Bool {
        Array(text[index...].prefix(wanted.count)).difference(from: wanted).removals.count * 4 <= wanted.count
    }

    /// Where the prompts with this text end on the screen.
    private func prompts(with text: String) -> [Int] {
        let wanted = readable(text), screen = readable(lastScreen)
        return screen.indices.filter { screen[$0] == ">" && shows(wanted, at: $0 + 1, in: screen) }
    }

    /// PowerShell turns the > red while a command is incomplete, and OCR then takes it for a letter. So the path in front
    /// of it, like C:\Windows, counts as well.
    private func commandsAtPrompt(with start: String) -> Int {
        let wanted = readable(start)
        return prompts(with: start).count + lastLines.filter { line in
            guard let path = line.range(of: #"[a-z]:\\"#, options: .regularExpression) else { return false }
            let rest = readable(String(line[path.upperBound...]))
            return rest.indices.contains { shows(wanted, at: $0, in: rest) }
        }.count
    }

    /// How often the digits of the test text stand at a prompt.
    private var marksAtPrompt: Int {
        lastLines.filter { $0.range(of: #">3746|[a-z]:\\.*3746"#, options: .regularExpression) != nil }
            .map { $0.components(separatedBy: "3746").count - 1 }.reduce(0, +)
    }

    /// Whether a prompt like C:\> follows the last such command. Its output may have moved the command off the screen, and
    /// OCR drops some characters of a long one.
    private func promptIsBack(after command: String) -> Bool {
        let screen = readable(lastScreen), end = prompts(with: String(command.prefix(20))).last.map { $0 + readable(command).count * 3 / 4 }
        return String(screen.dropFirst(end ?? 0)).range(of: #"[a-z]:[^>]{1,200}>"#, options: .regularExpression) != nil
    }
}

// MARK: - Paste Text Tool

/// The KVM has no clipboard channel and its keyboard has no key for Chinese, so the text is typed as ASCII and
/// decoded on the target: by a page in Edge, which every Windows has and which needs no rights, else by PowerShell,
/// which companies often block. Every step first checks on the screen that the last one worked: without the Run
/// dialog the command would be typed into the user's window.
final class MCPPasteTextTool: MCPCheckedTool, MCPToolHandler {
    private static let runDialog = ["typethenameofaprogram", "打开相应的程序"]
    /// What the page in Edge shows while its window is in front. Behind another window it shows PasteIdle.
    private static let pageInFront = ["pasteready", "pastedone", "pastefailed"]
    private static let programNotFound = ["windowscannotfind", "找不到文件"]
    private var edgeIsOpen = false
    /// How long a slow computer may take to start a program.
    private let patience: TimeInterval

    let definition = MCPToolDefinition(
        name: "paste_text",
        description: """
        Paste any text, including Chinese, at the cursor of a logged-in Windows target and return a screenshot. Click into \
        the destination's text first. The call does the rest: it types the encoded text into an Edge window, or into \
        PowerShell when Edge does not work, copies it there, and presses <Ctrl+V> in the destination. It switches the \
        input method to English itself, replaces the target's clipboard, and stops with an error when a step does not \
        show on the screen or the user clicks or types. Opening Edge takes most of the time: when more texts follow, set keep_open in every call but \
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
        self.patience = patience
        super.init(registry: registry, typeFast: typeFast)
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
    /// field, so no input method gets in the way. Its large title tells whether the window is in front and how many keys
    /// have arrived, and says PasteDone only from the copy itself: without it <Ctrl+V> would paste what the user copied before.
    static let page: String = {
        let script = """
            d=document;r=d.scripts[0].text.length==LEN?'Ready':'Bad';t='';\
            setInterval(()=>m.innerText='Paste'+(d.hasFocus()?r:'Idle')+(t&&' '+t.length+' keys of '+parseInt(t)),99);\
            d.oncopy=e=>{e.clipboardData.setData('text/plain',s);e.preventDefault();r='Done'};\
            onkeydown=async e=>{k=e.key;if(k=='Enter'){[n,b]=t.split(',');t='';try{if(b.length!=n)throw 0;\
            a=b.match(/../g).map(x=>[...x].reduce((v,c)=>v*16+('\(alphabet)'.indexOf(c)&15),0));\
            s=await new Response(new Blob([Uint8Array.from(a)]).stream().pipeThrough(new DecompressionStream('deflate-raw'))).text();\
            r='Failed';d.execCommand('copy')}catch{r='Failed'}}else if(!k[1]){r='Ready';t+=k}}
            """
        // Three digits like the placeholder. Tells whether a key was lost while the page itself was typed.
        return "data:text/html,<h1 id=m></h1><script>\(script.replacingOccurrences(of: "LEN", with: "\(script.count)"))</script>"
    }()
    /// Two keys for each value of four bits, all without Shift. One report can press six keys, but none that is still
    /// down from the last one, so equal values take turns between their two keys.
    private static let alphabet = "abcdefghijklmnopqrstuvwxyz234567"

    /// The first <Enter> clears what an interrupted message may have left on the page.
    static func message(_ text: String) -> String {
        let windowsLines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        guard let bytes = try? (Data(windowsLines.utf8) as NSData).compressed(using: .zlib) as Data else { return "\n\n" }
        let keys = Array(alphabet)
        var encoded = "", uses = Array(repeating: 0, count: 16)
        for value in bytes.flatMap({ [Int($0 >> 4), Int($0 & 15)] }) {
            encoded.append(keys[value + uses[value] % 2 * 16])
            uses[value] += 1
        }
        return "\n\(encoded.count),\(encoded)\n"
    }

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let text = arguments["text"] as? String else {
            return MCPCallToolResult(content: [.text("Invalid arguments: text (string) required")], isError: true)
        }
        startedAt = Date()
        do {
            if text.isEmpty {
                if try await switchToEdge() { try await leaveEdge(open: false) }
                return await result("The window is closed.", isError: nil)
            }
            if try await !copyFromEdge(text, keepOpen: arguments["keep_open"] as? Bool ?? false) {
                try await copyFromPowerShell(text)
            }
            try await press("<Ctrl+V>")
        } catch {
            return await result("Nothing pasted: \(error.localizedDescription).", isError: true)
        }

        try? await Task.sleep(nanoseconds: 500_000_000)
        return await result("Pressed <Ctrl+V> with the \(text.count) characters on the clipboard. Check in the screenshot that they arrived.", isError: nil)
    }

    private func openRunDialog() async throws {
        try await press("<Win+R>")
        guard await screenShows(Self.runDialog) else {
            throw Failure(errorDescription: "the Run dialog did not open. This works on a logged-in Windows in English or Simplified Chinese")
        }
        guard try await switchToEnglish(clearingWith: "<Ctrl+A>") else {
            try await press("<Esc>")
            throw Failure(errorDescription: "the input method did not switch to English with <Ctrl+Space>")
        }
    }

    /// Returns false when Edge cannot be used, with its window closed again.
    private func copyFromEdge(_ text: String, keepOpen: Bool) async throws -> Bool {
        if try await !switchToEdge() {
            guard try await openEdge() else { return false }
        }
        let message = Array(Self.message(text))
        keysToType = message.count
        for typeKeys in [typeFast, type] {
            // The target takes the keys more slowly than they are sent. Lets it catch up in between and before the last
            // <Enter>: after a click into another window, all keys that still wait would be typed and sent there.
            for start in stride(from: 0, to: message.count - 1, by: 800) {
                try stopIfUserTookOver()
                let end = min(start + 800, message.count - 1)
                try await typeKeys(String(message[start..<end]))
                // The first key is the <Enter> that clears the page.
                try await waitForPage { (self.keysOnPage ?? 0) >= max(1, end - 1 - 200) }
            }
            try stopIfUserTookOver()
            try await typeKeys("\n")
            try await waitForPage(patience: 10 + Double(message.count) / 100) {
                self.lastScreen.contains("pastedone") || self.lastScreen.contains("pastefailed")
            }
            if lastScreen.contains("pastedone") {
                try await leaveEdge(open: keepOpen)
                return true
            }
        }
        try await leaveEdge(open: false)
        return false
    }

    private var keysToType = 1

    /// How many keys the page has taken, as its title says.
    private var keysOnPage: Int? {
        guard let title = lastScreen.range(of: "paste(ready|done|failed)[0-9oli]+keys", options: .regularExpression) else { return nil }
        let digits = lastScreen[title].dropLast(4).drop { !"0123456789".contains($0) }
        return Int(String(digits.map { $0 == "o" ? "0" : "li".contains($0) ? "1" : $0 }))
    }

    /// Waits as long as more keys arrive on the page. `patience` is how long their number may stay the same.
    private func waitForPage(patience: TimeInterval = 10, until isRight: () -> Bool) async throws {
        var keys = keysOnPage, changedAt = Date(), seenAt = Date()
        while true {
            _ = await readScreen()
            if let current = keysOnPage { await MCPProgress.shared.update(percent: current * 100 / keysToType) }
            try stopIfUserTookOver()
            if isRight() { return }
            // OCR may miss the page once.
            if Self.pageInFront.contains(where: lastScreen.contains) { seenAt = Date() }
            guard !lastScreen.contains("pasteidle"), Date().timeIntervalSince(seenAt) < 5 else {
                throw Failure(errorDescription: "another window came to the front of the Edge window. Bring the destination to the front, click into its text and try again")
            }
            if let current = keysOnPage, current != keys { (keys, changedAt) = (current, Date()) }
            guard Date().timeIntervalSince(changedAt) < patience else {
                throw Failure(errorDescription: "the target stopped taking keys after \(keys ?? 0). Nobody clicked. Wait until it responds again, then try again")
            }
        }
    }

    /// Finds the window that an earlier call left open, without typing anything into the others.
    private func switchToEdge() async throws -> Bool {
        guard edgeIsOpen else { return false }
        for tabs in ["Tab", "Tab+Tab", "Tab+Tab+Tab"] {
            try await press("<Alt+\(tabs)>")
            if await screenShows(Self.pageInFront, within: 1) { return true }
            try await press("<Alt+Tab>")
        }
        edgeIsOpen = false
        return false
    }

    private func openEdge() async throws -> Bool {
        try await openRunDialog()
        // InPrivate keeps the text out of the browser's history.
        try await type("msedge --inprivate --new-window data:,PasteHere")
        guard await screenShows(["pastehere"]) else {
            try await press("<Esc>")
            return false
        }
        try await press("<Enter>")
        guard await screenShows(["pastehere"] + Self.programNotFound, without: Self.runDialog, within: patience) else { return false }
        guard lastScreen.contains("pastehere") else {
            // Closes the message and the Run dialog that comes back after it.
            try await press("<Esc> <Esc>")
            return false
        }

        try await press("<Ctrl+L>")
        if try await switchToEnglish(clearingWith: "<Ctrl+A>") {
            for (typeKeys, seconds) in [(typeFast, 3), (type, patience)] where !edgeIsOpen {
                try await press("<Ctrl+L>")
                try await typeKeys(Self.page)
                // Delete removes what the address bar may have completed.
                try await press("<Delete> <Enter>")
                edgeIsOpen = await screenShows(["pasteready"], within: seconds)
            }
        }
        if !edgeIsOpen { try await press("<Ctrl+W>") }
        return edgeIsOpen
    }

    /// Goes back to the window from where Edge was opened or switched to.
    private func leaveEdge(open: Bool) async throws {
        try await press(open ? "<Alt+Tab>" : "<Ctrl+W>")
        edgeIsOpen = open
    }

    private func copyFromPowerShell(_ text: String) async throws {
        try await openRunDialog()
        let lines = Self.escapedLines(text)
        try await type(Self.receiver(length: lines.joined().count))
        guard await screenShows(["pastefailed"]) else {
            try await press("<Esc>")
            throw Failure(errorDescription: "the command did not arrive in the Run dialog")
        }

        try await press("<Enter>")
        guard await screenShows(["pasteready"], within: patience) else {
            throw Failure(errorDescription: "neither Edge nor PowerShell could be used")
        }
        guard try await switchToEnglish(clearingWith: "<Esc>") else {
            try await press("<Enter> <Enter>")
            throw Failure(errorDescription: "the input method did not switch to English with <Ctrl+Space>")
        }
        // The empty line ends the receiver's loop.
        try stopIfUserTookOver()
        await typeFast(lines.joined(separator: "\n") + "\n\n")
        guard await windowCloses() else {
            try await press("<Enter> <Enter>")
            throw Failure(errorDescription: "some keys were lost on the way. Try again")
        }
    }

    /// A Chinese input method turns this pinyin into 中文. In English mode it stays as it was typed.
    private func switchToEnglish(clearingWith clear: String) async throws -> Bool {
        for _ in 1...2 {
            let before = lastScreen.components(separatedBy: "中文").count
            try await type("zhongwen ")
            let deadline = Date() + 5
            while !(await readScreen()).contains("zhongwen"), lastScreen.components(separatedBy: "中文").count <= before, Date() < deadline {}
            try await press(clear)
            if lastScreen.contains("zhongwen") { return true }
            try await press("<Ctrl+Space>")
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