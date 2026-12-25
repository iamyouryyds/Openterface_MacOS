import ORSSerial
import JavaScriptCore
import XCTest
@testable import openterface

final class MCPKeyChordTests: XCTestCase {
    func testSingleKeyIsCaseInsensitive() throws {
        XCTAssertEqual(try MCPKeyChord.parse("<Enter>"), [["<ENTER>"]])
        XCTAssertEqual(try MCPKeyChord.parse("<f5>"), [["<F5>"]])
    }

    func testCombinationHoldsModifiersAroundKey() throws {
        XCTAssertEqual(try MCPKeyChord.parse("<Ctrl+C>"), [["<CTRL>", "c", "</CTRL>"]])
        XCTAssertEqual(try MCPKeyChord.parse("<Win+R>"), [["<CMD>", "r", "</CMD>"]])
        XCTAssertEqual(try MCPKeyChord.parse("<Ctrl+Shift+Escape>"),
                       [["<CTRL>", "<SHIFT>", "<ESC>", "</SHIFT>", "</CTRL>"]])
    }

    func testWhitespaceSeparatesChordsAndIsNotTyped() throws {
        XCTAssertEqual(try MCPKeyChord.parse("<Ctrl+A>  <Delete>"),
                       [["<CTRL>", "a", "</CTRL>"], ["<DEL>"]])
    }

    func testDocumentedKeyNamesMapToEngineNames() throws {
        XCTAssertEqual(try MCPKeyChord.parse("<Return> <Backspace> <PageUp> <PageDown>"),
                       [["<ENTER>"], ["<BACK>"], ["<PGUP>"], ["<PGDN>"]])
    }

    func testAKeyIsRepeatedWhileTheModifierIsHeld() throws {
        XCTAssertEqual(try MCPKeyChord.parse("<Alt+Tab+Tab>"), [["<ALT>", "<TAB>", "<TAB>", "</ALT>"]])
    }

    func testInputTheEngineCannotSendIsRejected() {
        for keys in ["<Foo>", "<Ctrl+Foo>", "<Foo+C>", "<Ctrl+->", "<Win>", "<Ctrl+Alt>", "<Ctrl+>", "<>",
                     "hello", "<Enter> ls", "<Ctrl+C", "", "  "] {
            XCTAssertThrowsError(try MCPKeyChord.parse(keys), keys)
        }
    }
}

final class MCPMouseTargetTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MCPCoordinates.screenshotSize = CGSize(width: 1920, height: 1080)
    }

    func testOmittedCoordinatesUseLastCursorPosition() {
        AIInputRouter.trackedMouseX = 1000
        AIInputRouter.trackedMouseY = 500
        let target = MCPCoordinates.target(from: [:])
        XCTAssertEqual(target?.x, 1000)
        XCTAssertEqual(target?.y, 500)
    }

    func testCoordinatesArePixelsOfTheLastScreenshot() {
        let target = MCPCoordinates.target(from: ["x": 480, "y": 540])
        XCTAssertEqual(target?.x, 1024)
        XCTAssertEqual(target?.y, 2048)
    }

    func testCoordinatesOutsideTheScreenshotAreRejected() async {
        XCTAssertNil(MCPCoordinates.target(from: ["x": 1920, "y": 10]))
        XCTAssertNil(MCPCoordinates.target(from: ["x": -1, "y": 10]))
        XCTAssertNil(MCPCoordinates.target(from: ["x": 10]))
        MCPCoordinates.screenshotSize = .zero
        let result = await MCPClickTool(button: .left).execute(arguments: ["x": 10, "y": 10])
        XCTAssertEqual(result.isError, true)
    }

    func testClickDoesNotWaitForAnAnimation() async {
        AIInputRouter.trackedMouseX = 0
        let start = Date()
        _ = await MCPClickTool(button: .left).execute(arguments: ["x": 960, "y": 540])
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
        XCTAssertEqual(AIInputRouter.trackedMouseX, 2048)
    }

    func testScrollPositionBecomesLastCursorPosition() async {
        AIInputRouter.trackedMouseX = 1000
        AIInputRouter.trackedMouseY = 500
        _ = await MCPScrollTool().execute(arguments: ["amount": 0, "x": 480, "y": 540])
        let target = MCPCoordinates.target(from: [:])
        XCTAssertEqual(target?.x, 1024)
        XCTAssertEqual(target?.y, 2048)
    }
}

final class MCPToolTests: XCTestCase {
    private final class ProbeTool: MCPToolHandler {
        let definition: MCPToolDefinition
        private(set) var ran = false
        private let onRun: ([String: Any]) -> MCPCallToolResult

        init(name: String, onRun: @escaping ([String: Any]) -> MCPCallToolResult = { _ in MCPCallToolResult(content: [], isError: nil) }) {
            definition = MCPToolDefinition(name: name, description: "", inputSchema: MCPInputSchema())
            self.onRun = onRun
        }

        func execute(arguments: [String: Any]) async -> MCPCallToolResult {
            ran = true
            return onRun(arguments)
        }
    }

    private func call(_ name: String, targetInputReady: Bool) async -> (ran: Bool, isError: Bool) {
        let registry = MCPToolRegistry(isTargetInputReady: { targetInputReady })
        let tool = ProbeTool(name: name)
        registry.register(tool)
        let result = await registry.callTool(name: name, arguments: [:])
        return (tool.ran, result.isError ?? false)
    }

    func testInputToolsFailInsteadOfRunningWhileTargetUSBIsDisconnected() async {
        for name in ["move_mouse", "left_click", "right_click", "double_click", "drag", "scroll", "type_text", "press_key",
                     "paste_text", "run_command", "run_actions"] {
            let outcome = await call(name, targetInputReady: false)
            XCTAssertFalse(outcome.ran, name)
            XCTAssertTrue(outcome.isError, name)
        }
    }

    func testInputToolsRunWhileTargetUSBIsConnected() async {
        let outcome = await call("left_click", targetInputReady: true)
        XCTAssertTrue(outcome.ran)
        XCTAssertFalse(outcome.isError)
    }

    func testScreenToolsRunWithoutTargetUSB() async {
        let outcome = await call("capture_screen", targetInputReady: false)
        XCTAssertTrue(outcome.ran)
    }

    /// Runs `actions` against tools that only log their call; `press_key` fails when asked to press "bad".
    private func runActions(_ actions: [[String: Any]]) async -> (log: [String], result: MCPCallToolResult) {
        let registry = MCPToolRegistry(isTargetInputReady: { true })
        var log: [String] = []
        for name in ["left_click", "type_text", "press_key", "firmware_upgrade", "capture_screen"] {
            registry.register(ProbeTool(name: name) { arguments in
                log.append("\(name) \(arguments["text"] ?? arguments["keys"] ?? arguments["x"] ?? "")")
                let failed = arguments["keys"] as? String == "bad"
                return MCPCallToolResult(content: [.text(name)], isError: failed ? true : nil)
            })
        }
        registry.register(MCPRunActionsTool(registry: registry))
        let result = await registry.callTool(name: "run_actions", arguments: ["actions": actions])
        return (log, result)
    }

    func testActionsRunInOrderAndEndWithAScreenshot() async {
        let (log, result) = await runActions([
            ["tool": "left_click", "x": 5, "y": 6], ["tool": "wait", "ms": 1], ["tool": "type_text", "text": "hi"]
        ])
        XCTAssertEqual(log, ["left_click 5", "type_text hi", "capture_screen "])
        XCTAssertNil(result.isError)
    }

    func testActionsStopAtTheFirstFailure() async {
        let (log, result) = await runActions([["tool": "press_key", "keys": "bad"], ["tool": "type_text", "text": "hi"]])
        XCTAssertEqual(log, ["press_key bad"])
        XCTAssertEqual(result.isError, true)
    }

    func testActionsOtherThanInputAreRejectedBeforeAnythingRuns() async {
        let (log, result) = await runActions([["tool": "type_text", "text": "hi"], ["tool": "firmware_upgrade"]])
        XCTAssertEqual(log, [])
        XCTAssertEqual(result.isError, true)
    }

    @MainActor func testTheWindowShowsWhatAToolIsDoing() async {
        let registry = MCPToolRegistry(isTargetInputReady: { true })
        var shown: [String?] = []
        for name in ["left_click", "type_text", "press_key", "capture_screen", "get_device_status"] {
            registry.register(ProbeTool(name: name) { arguments in
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        shown.append(MCPProgress.shared.step?.endedAt == nil ? MCPProgress.shared.step?.text : nil)
                    }
                }
                return MCPCallToolResult(content: [], isError: arguments["keys"] as? String == "bad" ? true : nil)
            })
        }
        registry.register(MCPRunActionsTool(registry: registry))
        let describe = MCPProgress.describe

        _ = await registry.callTool(name: "run_actions", arguments: ["actions": [
            ["tool": "left_click"], ["tool": "type_text", "text": "secret"]
        ]])
        let typing = "2/2 " + describe("type_text", ["text": "secret"])!
        XCTAssertEqual(shown, ["1/2 " + describe("left_click", [:])!, typing, typing])
        XCTAssertFalse(typing.contains("secret"))
        XCTAssertTrue(typing.contains("6"))
        XCTAssertNotNil(MCPProgress.shared.step?.endedAt)
        XCTAssertEqual(MCPProgress.shared.step?.failed, false)

        _ = await registry.callTool(name: "press_key", arguments: ["keys": "bad"])
        XCTAssertEqual(MCPProgress.shared.step?.failed, true)

        // A status query is no step.
        _ = await registry.callTool(name: "get_device_status", arguments: [:])
        XCTAssertEqual(MCPProgress.shared.step?.text, describe("press_key", ["keys": "bad"]))
    }

    func testClipboardTextIsTypedAsASCIIEscapes() {
        XCTAssertEqual(MCPPasteTextTool.escapedLines("a\\b\t'中'\n😀"), [#"a\\b\t'\u4e2d'\r\n\ud83d\ude00"#])
        XCTAssertEqual(MCPPasteTextTool.escapedLines("a\r\nb"), [#"a\r\nb"#])
    }

    func testLongClipboardTextIsSplitBetweenEscapes() {
        let lines = MCPPasteTextTool.escapedLines(String(repeating: "中", count: 100))
        XCTAssertGreaterThan(lines.count, 1)
        XCTAssertTrue(lines.allSatisfy { $0.count <= 240 && $0.count % 6 == 0 })
        XCTAssertEqual(lines.joined(), String(repeating: #"\u4e2d"#, count: 100))
    }

    /// What the page in Edge makes of the typed keys.
    private static func decode(_ keys: String) -> String {
        let values = keys.map { UInt8(Array("abcdefghijklmnopqrstuvwxyz234567").firstIndex(of: $0)! % 16) }
        let bytes = stride(from: 0, to: values.count - 1, by: 2).map { values[$0] << 4 | values[$0 + 1] }
        return String(decoding: try! (Data(bytes) as NSData).decompressed(using: .zlib) as Data, as: UTF8.self)
    }

    /// A Windows target: its windows, their input method, and what `ocr_screen` reads there.
    private final class WindowsTarget {
        enum Window { case app, other, run, noEdge, edge, page, console, failed }
        /// The window in front comes first, as <Alt+Tab> orders them.
        var windows = [Window.app]
        var opensRunDialog = true, hasEdge = true, showsPages = true, startsPowerShell = true, losesKeys = 0
        /// The input method of the Run dialog, and of each new window.
        var chinese = false, startsChinese = false, switches = true
        /// The user clicks into another window after this many texts were typed into the page.
        var clickAfter = Int.max
        /// The user clicks in Openterface while a text that starts like this is typed.
        var userClicksDuring: String?
        var app = "", other = "", line = "", clipboard = "old", keys: [String] = []
        private var expected = 0, page = "Ready", pageKeys = "", waiting = Substring()
        /// How many keys the page takes each time the screen is read, how many it takes at all, and which reads fail.
        var speed = Int.max, stopsAfter = Int.max, unreadable: (Int) -> Bool = { _ in false }
        private(set) var longestQueue = 0
        private var reads = 0

        func read() -> String {
            reads += 1
            takeKeys()
            return unreadable(reads) ? "" : screen
        }

        /// The page takes the keys that wait for it.
        private func takeKeys() {
            let count = min(speed, stopsAfter, waiting.count)
            if stopsAfter != .max { stopsAfter -= count }
            for key in waiting.prefix(count) {
                guard key == "\n" else { pageKeys.append(key); page = "Ready"; continue }
                let message = pageKeys.dropLast(pageKeys.isEmpty ? 0 : losesKeys).components(separatedBy: ",")
                if !pageKeys.isEmpty { losesKeys = max(losesKeys - 1, 0) }
                pageKeys = ""
                page = message.count == 2 && message[1].count == Int(message[0]) ? "Done" : "Failed"
                if page == "Done" { clipboard = MCPToolTests.decode(message[1]) }
            }
            waiting = waiting.dropFirst(count)
        }

        var screen: String {
            let behind = windows.dropFirst().contains(.page) ? "PasteIdle" : ""
            switch windows[0] {
            case .app, .other: return app + behind
            case .run: return "Type the name of a program, folder, document, or Internet\nOpen: \(line.suffix(45))" + behind
            case .noEdge: return "Windows cannot find 'msedge'. Make sure you typed the name correctly"
            case .edge: return "PasteHere \(line)"
            case .page: return showsPages ? "Paste\(page)" + (pageKeys.isEmpty ? "" : " \(pageKeys.count) keys of 9") : "This page is blocked"
            case .console: return "Windows PowerShell\nPasteReady: \(line)"
            case .failed: return "PasteReady:\nPasteFailed:"
            }
        }

        func press(_ chord: String) {
            keys.append(chord)
            switch (chord, windows[0]) {
            case ("<Win+R>", _): if opensRunDialog { windows.insert(.run, at: 0); line = "" }
            case ("<Ctrl+Space>", _): if switches { chinese.toggle() }
            case (let tabs, _) where tabs.hasPrefix("<Alt+Tab"):
                let index = tabs.components(separatedBy: "Tab").count - 1
                if index < windows.count { windows.insert(windows.remove(at: index), at: 0) }
            case ("<Ctrl+A>", .run), ("<Ctrl+A>", .edge), ("<Ctrl+L>", .edge), ("<Esc>", .console): line = ""
            case ("<Enter>", .run) where line.hasPrefix("msedge "): windows[0] = hasEdge ? .edge : .noEdge; line = ""; chinese = startsChinese
            case ("<Enter>", .run):
                guard startsPowerShell, let length = line.components(separatedBy: "-eq ").last?.prefix(while: \.isNumber) else { windows.removeFirst(); return }
                expected = Int(length)!; windows[0] = .console; line = ""; chinese = startsChinese
            case ("<Ctrl+L>", .page): windows[0] = .edge; line = ""
            case ("<Delete> <Enter>", .edge): windows[0] = .page; page = "Ready"; line = ""
            case ("<Esc>", .run), ("<Esc> <Esc>", .noEdge), ("<Ctrl+W>", .edge), ("<Ctrl+W>", .page),
                 ("<Enter> <Enter>", .failed), ("<Enter> <Enter>", .console): windows.removeFirst()
            case ("<Ctrl+V>", .app): app += clipboard
            default: XCTFail("\(chord) in \(windows)")
            }
        }

        func type(_ text: String) {
            if let start = userClicksDuring, text.hasPrefix(start) { AppStatus.lastUserInput = Date(); windows.insert(.other, at: 0) }
            let text = chinese ? text.replacingOccurrences(of: "zhongwen ", with: "中文") : text
            switch windows[0] {
            case .app: app += text
            case .other: other += text
            case .page:
                waiting += text
                longestQueue = max(longestQueue, waiting.count)
                if speed == .max { takeKeys() }
                clickAfter -= 1
                if clickAfter == 0 { windows.insert(.other, at: 0) }
            case .console where text.hasSuffix("\n\n"):
                let received = line + text.filter { $0 != "\n" }.dropLast(losesKeys)
                line = ""
                if received.count == expected { clipboard = received; windows.removeFirst() } else { windows[0] = .failed }
            default: line += text
            }
        }
    }

    private func pasteTool(on target: WindowsTarget) -> (String, Bool) async -> MCPCallToolResult {
        let registry = MCPToolRegistry(isTargetInputReady: { true })
        func add(_ name: String, _ run: @escaping ([String: Any]) -> String) {
            registry.register(ProbeTool(name: name) { MCPCallToolResult(content: [.text(run($0))], isError: nil) })
        }
        add("press_key") { target.press($0["keys"] as! String); return "" }
        add("type_text") { target.type($0["text"] as! String); return "" }
        add("ocr_screen") { _ in target.read() }
        add("capture_screen") { _ in "screenshot" }
        registry.register(MCPPasteTextTool(registry: registry, patience: 1, typeFast: { target.type($0) }))
        return { await registry.callTool(name: "paste_text", arguments: ["text": $0, "keep_open": $1]) }
    }

    @MainActor func testTheWindowShowsHowMuchOfALongTextHasArrived() async {
        let text = (0..<1000).map { _ in String(UnicodeScalar(Int.random(in: 0x4E00...0x9FA5))!) }.joined()
        let result = await pasteTool(on: WindowsTarget())(text, false)
        XCTAssertNil(result.isError)
        XCTAssertGreaterThan(MCPProgress.shared.step?.percent ?? 0, 50)
    }

    func testTextIsPastedWhateverTheInputMethodIs() async {
        for (run, window) in [(false, false), (true, false), (false, true), (true, true)] {
            let target = WindowsTarget()
            (target.chinese, target.startsChinese) = (run, window)
            let result = await pasteTool(on: target)("ab 中\n", false)
            XCTAssertNil(result.isError)
            XCTAssertEqual(target.app, "ab 中\r\n", "Run dialog in Chinese: \(run), Edge in Chinese: \(window)")
            XCTAssertEqual(target.windows, [.app])
        }
    }

    /// A PowerShell window next to a mail that the user is writing.
    private final class Terminal {
        var isInFront = false, opensOnClick = true, chinese = false, switches = true, userClicksDuring: String?
        var mail = "", line = "", ran: [String] = [], keys: [String] = [], tests = 0
        /// What OCR makes of the screen.
        var misread: (String) -> String = { $0 }
        /// How often the screen is read before a command has finished.
        var runs = 0
        private var runsStill = 0

        var screen: String {
            runsStill -= 1
            let running = runsStill >= 0
            let done = (running ? ran.dropLast() : ran[...]).map { "PS C:\\Users\\li> \($0)\nresult\n" }.joined()
            return misread("To: Li Simon\n\(mail)\n" + done + "PS C:\\Users\\li> " + (running ? ran.last! : line))
        }

        func type(_ text: String) {
            if text == "3746 zhongwen " { tests += 1 }
            if text == userClicksDuring { AppStatus.lastUserInput = Date(); isInFront = false }
            // OCR reads 中文 like this on a line of Latin text.
            let text = chinese ? text.replacingOccurrences(of: "zhongwen ", with: "+*") : text
            if isInFront { line += text } else { mail += text }
        }

        func press(_ chord: String) {
            keys.append(chord)
            switch chord {
            case "<Esc>": line = ""
            case "<Enter>": ran.append(line); line = ""; runsStill = runs
            case "<Ctrl+Space>": if switches { chinese.toggle() }
            case "<Ctrl+C>", "<Alt+Tab>": break
            default: XCTFail(chord)
            }
        }
    }

    private func tools(for terminal: Terminal) -> MCPToolRegistry {
        let registry = MCPToolRegistry(isTargetInputReady: { true })
        func add(_ name: String, _ run: @escaping ([String: Any]) -> String) {
            registry.register(ProbeTool(name: name) { MCPCallToolResult(content: [.text(run($0))], isError: nil) })
        }
        add("left_click") { _ in terminal.isInFront = terminal.opensOnClick; return "" }
        add("press_key") { terminal.press($0["keys"] as! String); return "" }
        add("type_text") { terminal.type($0["text"] as! String); return "" }
        add("ocr_screen") { _ in terminal.screen }
        add("capture_screen") { _ in "screenshot" }
        registry.register(MCPRunCommandTool(registry: registry, typeFast: { terminal.type($0) }))
        registry.register(MCPRunActionsTool(registry: registry))
        return registry
    }

    private func run(_ command: String, in terminal: Terminal, with registry: MCPToolRegistry? = nil, x: Int = 10) async -> MCPCallToolResult {
        await (registry ?? tools(for: terminal)).callTool(name: "run_command", arguments: ["command": command, "x": x, "y": 10])
    }

    func testCommandRunsInTheTerminalWhateverHadTheFocus() async {
        for chinese in [false, true] {
            let terminal = Terminal()
            terminal.chinese = chinese
            let result = await run("Get-Date", in: terminal)
            XCTAssertNil(result.isError)
            XCTAssertEqual(terminal.ran, ["Get-Date"], "Input method in Chinese: \(chinese)")
            XCTAssertEqual(terminal.mail, "")
        }
    }

    func testCommandIsNotTypedIntoAnotherWindow() async {
        let terminal = Terminal()
        terminal.opensOnClick = false
        let result = await run("Get-Date", in: terminal)
        XCTAssertEqual(result.isError, true)
        XCTAssertEqual(terminal.mail, "3746 zhongwen ", "only the test text")
        XCTAssertEqual(terminal.keys, [], "<Esc> closes a mail, <Enter> may send something")
    }

    func testCommandIsNotRunWhileTheInputMethodStaysChinese() async {
        let terminal = Terminal()
        (terminal.chinese, terminal.switches) = (true, false)
        let result = await run("Get-Date", in: terminal)
        XCTAssertEqual(result.isError, true)
        XCTAssertEqual(terminal.ran, [])
    }

    func testCommandIsNotSentAfterTheUserClicks() async {
        let terminal = Terminal()
        terminal.userClicksDuring = "Get-Date"
        let result = await run("Get-Date", in: terminal)
        XCTAssertEqual(result.isError, true)
        XCTAssertEqual(terminal.ran, [])
    }

    func testScreenshotWaitsForTheResultOfACommand() async {
        for (runs, finishes) in [(0, true), (3, true), (100, false)] {
            let terminal = Terminal(), started = Date()
            terminal.runs = runs
            let result = await run("Get-ChildItem C:\\Windows\\Temp -Recurse", in: terminal)
            let text = result.content.map { if case .text(let text) = $0 { return text } else { return "" } }.joined()
            XCTAssertEqual(text.contains("still running"), !finishes, text)
            XCTAssertEqual(terminal.ran.count, 1)
            XCTAssertLessThan(Date().timeIntervalSince(started), 9)
        }
    }

    func testOnlyTheFirstCommandInAWindowNeedsTheTestText() async {
        let terminal = Terminal(), registry = tools(for: terminal)
        // The same command twice, a short one, and one that is longer than what is checked at the prompt.
        let commands = ["Get-Date", "Get-Date", "dir", "Get-ItemProperty HKLM:\\SOFTWARE\\Microsoft\\Office"]
        for command in commands {
            let result = await run(command, in: terminal, with: registry)
            XCTAssertNil(result.isError, command)
            _ = await registry.callTool(name: "capture_screen", arguments: [:])
            // An answer to what the command asked
            _ = await registry.callTool(name: "press_key", arguments: ["keys": "<Ctrl+C>"])
            _ = await registry.callTool(name: "type_text", arguments: ["text": ""])
        }
        let batch = await registry.callTool(name: "run_actions", arguments: ["actions": [
            ["tool": "run_command", "command": "cls", "x": 10, "y": 10], ["tool": "wait", "ms": 1], ["tool": "run_command", "command": "dir", "x": 10, "y": 10]
        ]])
        XCTAssertNil(batch.isError)
        XCTAssertEqual(terminal.ran, commands + ["cls", "dir"])
        XCTAssertEqual(terminal.tests, 1)
    }

    func testWindowIsTestedAgainAfterAnythingElse() async {
        let terminal = Terminal(), registry = tools(for: terminal)
        let events: [(String, () async -> Void)] = [
            ("a command in another window", { _ = await self.run("dir", in: terminal, with: registry, x: 500) }),
            ("another tool", { _ = await registry.callTool(name: "left_click", arguments: [:]) }),
            ("a switch between windows", { _ = await registry.callTool(name: "press_key", arguments: ["keys": "<Alt+Tab>"]) }),
            ("another tool in a batch", { _ = await registry.callTool(name: "run_actions", arguments: ["actions": [["tool": "left_click"]]]) }),
            ("a click of the user", { AppStatus.lastUserInput = Date() })
        ]
        for (event, happens) in events {
            _ = await run("dir", in: terminal, with: registry)
            await happens()
            let before = terminal.tests
            _ = await run("dir", in: terminal, with: registry)
            XCTAssertEqual(terminal.tests, before + 1, event)
        }
    }

    func testOnlyTheStartOfACommandGoesAstrayWhenAnotherWindowCoversTheTerminal() async {
        let terminal = Terminal(), registry = tools(for: terminal)
        _ = await run("Get-ItemProperty HKLM:\\SOFTWARE", in: terminal, with: registry)
        let keys = terminal.keys
        (terminal.opensOnClick, terminal.isInFront) = (false, false)
        let result = await run("Get-ItemProperty HKLM:\\SOFTWARE\\Microsoft", in: terminal, with: registry)
        XCTAssertEqual(result.isError, true)
        XCTAssertEqual(terminal.mail, "Get-ItemProperty HKL3746", "the last command starts the same and is still on the screen")
        XCTAssertEqual(terminal.keys, keys)

        terminal.opensOnClick = true
        _ = await run("dir", in: terminal, with: registry)
        XCTAssertEqual(terminal.tests, 2, "tested again after a failure")
        XCTAssertEqual(terminal.ran.last, "dir")
    }

    func testMisreadCharactersDoNotStopACommand() async {
        let terminal = Terminal(), registry = tools(for: terminal)
        terminal.misread = { $0.replacingOccurrences(of: "$e", with: "Se").replacingOccurrences(of: "li", with: "1i").replacingOccurrences(of: "ls", with: "Is").replacingOccurrences(of: ">", with: "≥") }
        for command in ["Get-Date", "$env:PATH -split ';'", "ls"] {
            let result = await run(command, in: terminal, with: registry)
            XCTAssertNil(result.isError, command)
        }
        XCTAssertEqual(terminal.tests, 1)
    }

    func testCommandThatCannotBeReadIsStillRun() async {
        let terminal = Terminal(), registry = tools(for: terminal)
        // PowerShell shows a red > while a quote is open.
        terminal.misread = { $0.replacingOccurrences(of: "$x='(/OfFXtN`L_} ,m{", with: "§*'(").replacingOccurrences(of: "> Get", with: "i Get") }
        let commands = ["dir", "$x='(/OfFXtN`L_} ,m{'", "dir", "Get-Date -Format \"yyyy/MM/dd\"", "Get-Date"]
        for command in commands {
            let result = await run(command, in: terminal, with: registry)
            XCTAssertNil(result.isError, command)
        }
        XCTAssertEqual(terminal.ran, commands)
        XCTAssertEqual(terminal.tests, 2, "at first and after the one that OCR cannot read")
    }

    func testWhatIsLeftFromAnInterruptedTestProvesNothing() async {
        let terminal = Terminal(), registry = tools(for: terminal)
        (terminal.line, terminal.opensOnClick) = ("3746 zhongwen ", false)
        let astray = await run("dir", in: terminal, with: registry)
        XCTAssertEqual(astray.isError, true)
        XCTAssertEqual(terminal.keys, [], "<Esc> would close the mail")
        terminal.opensOnClick = true
        let result = await run("dir", in: terminal, with: registry)
        XCTAssertNil(result.isError)
        XCTAssertEqual(terminal.ran, ["dir"])
    }

    func testOnlyOneLineOfASCIICanBeRun() async {
        for command in ["", "echo 中", "dir\ndir"] {
            let terminal = Terminal()
            let result = await run(command, in: terminal)
            XCTAssertEqual(result.isError, true)
            XCTAssertFalse(terminal.isInFront)
        }
    }

    /// The lines of a terminal are close to each other, and the same text is often in several of them.
    @available(macOS 12.3, *)
    func testEachLineOnTheScreenIsReadOnceAndInOrder() async throws {
        let lines = ["Name Status", "Outlook Running", "Outlook Running", "Teams Stopped", "Outlook Running"]
        let context = try XCTUnwrap(CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (row, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: 60, y: 900 - row * 19), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 16, weight: .regular), .foregroundColor: NSColor.white])
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = try XCTUnwrap(context.makeImage())
        let text: String = await withCheckedContinuation { continuation in
            OCRManager.shared.performOCR(on: image) { continuation.resume(returning: { if case .success(let text) = $0 { return text } else { return "" } }($0)) }
        }
        XCTAssertEqual(text.components(separatedBy: "\n"), lines)
    }

    /// Runs the script of the page in Edge. `copies` tells whether the browser lets it write to the clipboard.
    private func typeIntoPage(_ message: String, copies: Bool) throws -> (title: String, clipboard: String) {
        let context = try XCTUnwrap(JSContext())
        let script = MCPPasteTextTool.page.components(separatedBy: "<script>")[1].replacingOccurrences(of: "</script>", with: "")
        context.setObject(script, forKeyedSubscript: "script" as NSString)
        context.exceptionHandler = { _, error in XCTFail("\(error!)") }
        let inflate: @convention(block) ([UInt8]) -> String? = { (try? (Data($0) as NSData).decompressed(using: .zlib)).map { String(decoding: $0 as Data, as: UTF8.self) } }
        context.setObject(inflate, forKeyedSubscript: "inflate" as NSString)
        context.evaluateScript("""
            var m = {}, tick, clipboard = 'old', copies = \(copies), setInterval = f => tick = f;
            class DecompressionStream {}
            class Blob { constructor([bytes]) { this.bytes = bytes } stream() { return { pipeThrough: () => this.bytes } } }
            class Response { constructor(bytes) { this.bytes = bytes } async text() { return inflate(Array.from(this.bytes)) } }
            var document = { hasFocus: () => true, scripts: [{ text: script }], execCommand() {
                if (copies) document.oncopy?.({ clipboardData: { setData: (type, text) => clipboard = text }, preventDefault() {} })
            } };
            """)
        context.evaluateScript(script)
        for key in message.map({ $0 == "\n" ? "Enter" : String($0) }) { context.objectForKeyedSubscript("onkeydown").call(withArguments: [["key": key]]) }
        context.evaluateScript("tick()")
        return (context.evaluateScript("m.innerText").toString(), context.evaluateScript("clipboard").toString())
    }

    func testPageReportsOnlyWhatIsOnTheClipboard() throws {
        let ready = try typeIntoPage("", copies: true)
        XCTAssertEqual(ready.title, "PasteReady", "the page thinks that its own keys were lost")
        XCTAssertFalse(MCPPasteTextTool.page.contains("%"), "%16 is one character in an address")
        let half = try typeIntoPage("\n12,ab", copies: true)
        XCTAssertEqual(half.title, "PasteReady 5 keys of 12")
        let message = MCPPasteTextTool.message("中 a\n😀")
        let copied = try typeIntoPage(message, copies: true)
        XCTAssertEqual(copied.title, "PasteDone")
        XCTAssertEqual(copied.clipboard, "中 a\r\n😀")
        for (message, copies) in [(message, false), (String(message.dropLast(2)) + "\n", true)] {
            let failed = try typeIntoPage(message, copies: copies)
            XCTAssertEqual(failed.title, "PasteFailed")
            XCTAssertEqual(failed.clipboard, "old")
        }
    }

    func testEdgeStaysOpenUntilTheLastText() async {
        let target = WindowsTarget()
        let paste = pasteTool(on: target)
        _ = await paste("一", true)
        XCTAssertEqual(target.windows, [.app, .page])
        target.windows.insert(.other, at: 1) // used in between
        _ = await paste("二", true)
        _ = await paste("三", false)
        XCTAssertEqual(target.app, "一二三")
        XCTAssertEqual(target.windows, [.app, .other])
        XCTAssertEqual(target.keys.filter { $0 == "<Win+R>" }.count, 1)

        _ = await paste("四", true)
        _ = await paste("", false)
        XCTAssertEqual(target.windows, [.app, .other], "an empty text closes the window")
        _ = await paste("五", true)
        target.windows.removeAll { $0 == .page } // the user closed it
        _ = await paste("六", false)
        XCTAssertEqual(target.app, "一二三四五六")
    }

    /// It typed on into the other window, for example a chat, and pressed <Enter> there.
    func testTypingStopsWhenTheUserClicksIntoAnotherWindow() async {
        let text = String((0..<400).map { Character(UnicodeScalar(0x4E00 + $0 * 23)!) })
        for clickAfter in 1...3 {
            let target = WindowsTarget()
            target.clickAfter = clickAfter
            let paste = pasteTool(on: target)
            let result = await paste(text, false)
            XCTAssertEqual(result.isError, true)
            XCTAssertEqual(target.other, "", "after \(clickAfter)")
            XCTAssertEqual(target.app, "")
            XCTAssertEqual(target.keys.filter { $0 == "<Win+R>" }.count, 1, "PowerShell would take the wrong window too")

            target.windows.removeAll { $0 == .other }
            target.windows = [.app] + target.windows.filter { $0 != .app }
            _ = await paste("再来", false)
            XCTAssertEqual(target.app, "再来", "the page still held the first part of the last text")
        }
    }

    /// The target handles keys more slowly than they are sent. This was reported as a click of the user.
    func testTextNeedsFewKeysAndNoShift() {
        let text = String(repeating: "目标机处理按键比发送慢，敲完后还积压着一些。The target is slow.\n", count: 20)
        let message = MCPPasteTextTool.message(text)
        XCTAssertLessThan(message.count, text.count * 2)
        XCTAssertTrue(message.allSatisfy { $0.isLowercase || $0.isNumber || ",\n".contains($0) }, "each change of Shift takes one more report")
    }

    func testLongTextWaitsForASlowTarget() async {
        let target = WindowsTarget()
        target.speed = 100
        // OCR misses the page now and then.
        target.unreadable = { $0 % 5 == 0 }
        let text = String((0..<900).map { Character(UnicodeScalar(0x4E00 + $0 * 23)!) })
        let result = await pasteTool(on: target)(text, false)
        XCTAssertNil(result.isError)
        XCTAssertEqual(target.app, text)
        XCTAssertLessThanOrEqual(target.longestQueue, 1000, "keys that still wait would go to a window that the user clicks into")
    }

    func testReasonOfAFailureIsReported() async {
        func message(_ prepare: (WindowsTarget) -> Void) async -> String {
            let target = WindowsTarget()
            prepare(target)
            let result = await pasteTool(on: target)(String((0..<600).map { Character(UnicodeScalar(0x4E00 + $0 * 23)!) }), false)
            XCTAssertEqual(result.isError, true)
            XCTAssertEqual(target.app, "")
            return result.content.map { if case .text(let text) = $0 { return text } else { return "" } }.joined()
        }
        let stuck = await message { $0.speed = 100; $0.stopsAfter = 600 }
        XCTAssertTrue(stuck.contains("the target stopped"), stuck)
        let covered = await message { $0.clickAfter = 2 }
        XCTAssertTrue(covered.contains("another window"), covered)
        let clicked = await message { $0.userClicksDuring = "\n" }
        XCTAssertTrue(clicked.contains("the user clicked"), clicked)
        for other in [stuck, covered] { XCTAssertFalse(other.contains("the user clicked"), other) }
    }

    func testNothingMoreIsSentAfterTheUserClicks() async {
        for start in ["zhongwen", "msedge", "data:text/html", "\n"] {
            let target = WindowsTarget()
            target.userClicksDuring = start
            let result = await pasteTool(on: target)("中", false)
            XCTAssertEqual(result.isError, true, start)
            XCTAssertFalse(target.keys.contains("<Delete> <Enter>") && start != "\n", "sent in the other window")
            XCTAssertEqual(target.windows.first, .other, "the user's window was closed or left")
            XCTAssertEqual(target.app, "")
        }
    }

    func testOnlyClicksAndKeysCountAsUserInput() {
        AppStatus.lastUserInput = .distantPast
        MouseManager.shared.enqueueAbsoluteMouseEvent(x: 1, y: 1)
        XCTAssertEqual(AppStatus.lastUserInput, .distantPast, "moving the mouse does not change the window in front")
        MouseManager.shared.enqueueAbsoluteMouseEvent(x: 1, y: 1, mouseEvent: 1)
        MouseManager.shared.enqueueAbsoluteMouseEvent(x: 1, y: 1)
        XCTAssertGreaterThan(AppStatus.lastUserInput, .distantPast)
    }

    func testLostKeysAreTypedAgain() async {
        let target = WindowsTarget()
        target.losesKeys = 1
        _ = await pasteTool(on: target)("中", false)
        XCTAssertEqual(target.app, "中")
    }

    func testPowerShellIsUsedWhenEdgeIsNot() async {
        for blockEdge: (WindowsTarget) -> Void in [{ $0.hasEdge = false }, { $0.showsPages = false }] {
            let target = WindowsTarget()
            target.startsChinese = true
            blockEdge(target)
            let result = await pasteTool(on: target)("中a", false)
            XCTAssertNil(result.isError)
            XCTAssertEqual(target.app, #"\u4e2da"#)
        }
    }

    func testNothingIsTypedIntoTheUsersWindowWithoutTheRunDialog() async {
        let target = WindowsTarget()
        target.opensRunDialog = false
        let result = await pasteTool(on: target)("中", false)
        XCTAssertEqual(result.isError, true)
        XCTAssertEqual(target.app, "")
        XCTAssertEqual(target.keys, ["<Win+R>"])
    }

    func testNothingIsPastedWhenAStepFails() async {
        let failures: [(WindowsTarget) -> Void] = [
            { $0.hasEdge = false; $0.startsPowerShell = false }, { $0.hasEdge = false; $0.losesKeys = 1 }, { $0.chinese = true; $0.switches = false }
        ]
        for fail in failures {
            let target = WindowsTarget()
            fail(target)
            let result = await pasteTool(on: target)("中", false)
            XCTAssertEqual(result.isError, true)
            XCTAssertEqual(target.app, "")
            XCTAssertEqual(target.windows, [.app], "a window was left open")
        }
    }

    func testReceiverFitsIntoTheRunDialog() {
        XCTAssertLessThan(MCPPasteTextTool.receiver(length: 100_000).count, 260)
    }

    func testTextTheKeyboardCannotTypeIsRejected() {
        XCTAssertNil(MCPTypeTextTool.untypable(in: "ls -l | grep \"a\"\n\t~"))
        XCTAssertEqual(MCPTypeTextTool.untypable(in: "echo 你好"), "你")
    }

    func testScreenshotIsJPEGAtFullFrameResolution() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let frame = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: 640, height: 360))

        let data = try XCTUnwrap(MCPCaptureScreenTool.jpeg(from: frame))

        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(decoded.pixelsWide, 640)
        XCTAssertEqual(decoded.pixelsHigh, 360)
    }
}

final class MCPStdioBridgeTests: XCTestCase {
    private struct Sent: Equatable {
        let method: String
        let sessionId: String?
    }

    private var sent: [Sent] = []

    private let toolCall = #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"capture_screen"}}"#

    /// A bridge whose app side answers `initialize` with session s1, s2, … and other requests with `reply`.
    private func makeBridge(reply: @escaping (_ sessionId: String?) throws -> (status: Int, body: String)) -> MCPStdioBridge {
        MCPStdioBridge { [unowned self] body, sessionId in
            let method = try XCTUnwrap(self.json(body)["method"] as? String)
            self.sent.append(Sent(method: method, sessionId: sessionId))
            if method == "initialize" {
                let count = self.sent.filter { $0.method == "initialize" }.count
                return (200, "s\(count)", Data("{}".utf8))
            }
            let (status, text) = try reply(sessionId)
            return (status, nil, Data(text.utf8))
        }
    }

    private func json(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
    }

    private func errorText(_ data: Data?) throws -> String {
        let response = try json(data)
        XCTAssertEqual(response["id"] as? Int, 7)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["isError"] as? Bool, true)
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        return try XCTUnwrap(content.first?["text"] as? String)
    }

    func testInitializeAndToolListWorkWhileAppIsNotRunning() throws {
        let bridge = MCPStdioBridge { _, _ in throw URLError(.cannotConnectToHost) }

        let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#
        let initialized = try json(bridge.response(to: Data(initialize.utf8)))
        XCTAssertNotNil((initialized["result"] as? [String: Any])?["serverInfo"])
        XCTAssertNil(initialized["_sessionId"])

        let list = try json(bridge.response(to: Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#.utf8)))
        let tools = try XCTUnwrap((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertTrue(tools.contains { $0["name"] as? String == "capture_screen" })
    }

    func testNotificationGetsNoResponse() {
        let bridge = MCPStdioBridge { _, _ in throw URLError(.cannotConnectToHost) }
        XCTAssertNil(bridge.response(to: Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)))
    }

    func testToolCallsShareOneAppSession() throws {
        let bridge = makeBridge { _ in (200, #"{"id":7,"result":{"ok":true}}"#) }

        _ = bridge.response(to: Data(toolCall.utf8))
        let response = try json(bridge.response(to: Data(toolCall.utf8)))

        XCTAssertEqual((response["result"] as? [String: Any])?["ok"] as? Bool, true)
        XCTAssertEqual(sent, [Sent(method: "initialize", sessionId: nil),
                              Sent(method: "tools/call", sessionId: "s1"),
                              Sent(method: "tools/call", sessionId: "s1")])
    }

    func testExpiredSessionIsRenewedAndCallRetried() throws {
        let bridge = makeBridge { sessionId in
            sessionId == "s1" ? (404, "{}") : (200, #"{"id":7,"result":{"ok":true}}"#)
        }

        let response = try json(bridge.response(to: Data(toolCall.utf8)))

        XCTAssertEqual((response["result"] as? [String: Any])?["ok"] as? Bool, true)
        XCTAssertEqual(sent.last, Sent(method: "tools/call", sessionId: "s2"))
    }

    func testToolCallWhileAppIsNotRunningTellsUserToOpenIt() throws {
        let bridge = MCPStdioBridge { _, _ in throw URLError(.cannotConnectToHost) }
        XCTAssertTrue(try errorText(bridge.response(to: Data(toolCall.utf8))).contains("Openterface"))
    }

    func testRejectedRequestReportsStatus() throws {
        let bridge = makeBridge { _ in (401, #"{"error":"Unauthorized"}"#) }
        XCTAssertTrue(try errorText(bridge.response(to: Data(toolCall.utf8))).contains("401"))
    }
}

final class KeyReleaseTests: XCTestCase {
    private final class RecordingSerialPort: SerialPortManagerProtocol {
        var reports: [[UInt8]] = []
        /// Like a real target: a Caps Lock press toggles it, and the chip reports it only when asked.
        var targetCapsLock = false
        func sendAsyncCommand(command: [UInt8], force: Bool) {
            if command[3] == 0x02, command[7...12].contains(0x39) { targetCapsLock.toggle() }
            reports.append(command)
        }

        var isDeviceReady = true
        var baudrate = 0
        var serialPort: ORSSerialPort?
        var lastSerialDate: Date?
        func tryOpenSerialPort(priorityBaudrate: Int?) {}
        func tryOpenSerialPortForCH32V208() {}
        func tryOpenSerialPortForCH32V208Sync(timeout: TimeInterval) -> Bool { false }
        func closeSerialPort() {}
        func openSerialPort(baudrate: Int) {}
        func pauseConnectionAttempts() {}
        func resumeConnectionAttempts() {}
        func getChipParameterCfg() {}
        func resetHidChip() {}
        func resetHidChipToFactory(completion: @escaping (Bool) -> Void) {}
        func getHidInfo() {
            let isOn = targetCapsLock
            DispatchQueue.main.async { SerialPortStatus.shared.isCapLockOn = isOn }
        }
        func setSdToHost(force: Bool, completion: @escaping (Bool) -> Void) {}
        func setSdToTarget(force: Bool, completion: @escaping (Bool) -> Void) {}
        func querySdDirection(force: Bool, completion: @escaping (SDCardDirection?) -> Void) {}
        func querySdDirectionSync(timeout: TimeInterval, force: Bool) -> SDCardDirection? { nil }
        func setDTR(_ enabled: Bool) {}
        func lowerDTR() {}
        func raiseDTR() {}
        func setRTS(_ enabled: Bool) -> Bool { false }
        func lowerRTS() -> Bool { false }
        func raiseRTS() -> Bool { false }
    }

    private final class MouseInTarget: ParallelManagerProtocol {
        let isParallelModeEnabled = true
        let isMouseInTarget = true
        func enterParallelMode() {}
        func exitParallelMode() {}
        func toggleParallelMode() {}
        func shouldPreventTermination() -> Bool { false }
    }

    private var port: RecordingSerialPort!
    private var previousPort: SerialPortManagerProtocol!
    private var previousParallelManager: ParallelManagerProtocol!

    override func setUp() {
        super.setUp()
        let container = DependencyContainer.shared
        previousPort = container.resolve(SerialPortManagerProtocol.self)
        previousParallelManager = container.resolve(ParallelManagerProtocol.self)
        port = RecordingSerialPort()
        container.register(SerialPortManagerProtocol.self, instance: port as SerialPortManagerProtocol)
        container.register(ParallelManagerProtocol.self, instance: MouseInTarget() as ParallelManagerProtocol)
    }

    override func tearDown() {
        SerialPortStatus.shared.isCapLockOn = false
        DependencyContainer.shared.register(SerialPortManagerProtocol.self, instance: previousPort)
        DependencyContainer.shared.register(ParallelManagerProtocol.self, instance: previousParallelManager)
        super.tearDown()
    }

    /// Bytes 5...12 of each report: modifiers, reserved, six held keys.
    private var reports: [[UInt8]] { port.reports.map { Array($0[5...12]) } }
    private let nothingHeld: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]

    private func event(_ type: NSEvent.EventType, keyCode: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode)!
    }

    func testKeyUpReleasesTheKeyOnTheTarget() {
        HostManager.shared.handleKeyboardEvent(keyCode: 53, modifierFlags: .control, isKeyDown: true)
        HostManager.shared.handleKeyboardEvent(keyCode: 53, modifierFlags: .control, isKeyDown: false)
        XCTAssertEqual(reports, [[1, 0, 0x29, 0, 0, 0, 0, 0], nothingHeld])
    }

    /// Faster than 8 ms per report made a Windows target lose characters.
    func testTextIsTypedAtTheFastestReliableRate() async {
        let start = Date()
        _ = await MCPTypeTextTool().execute(arguments: ["text": String(repeating: "ab", count: 20)])
        let perCharacter = Date().timeIntervalSince(start) / 40
        XCTAssertGreaterThanOrEqual(perCharacter, 0.020)
        XCTAssertLessThan(perCharacter, 0.035)
        XCTAssertEqual(reports.last, nothingHeld)
    }

    /// The rest of the text would go to the window that the user has just clicked into.
    func testAITypingStopsAtOnceWhenTheUserClicks() async {
        for fast in [false, true] {
            port.reports = []
            Task { try? await Task.sleep(nanoseconds: 300_000_000); AppStatus.lastUserInput = Date() }
            let result = await MCPTypeTextTool.type(String(repeating: "ab", count: 100), fast: fast)
            XCTAssertEqual(result.isError, true)
            let typed = reports.filter { $0 != nothingHeld }.count
            XCTAssertTrue((5...50).contains(typed), "\(typed) of 200 characters")
            XCTAssertEqual(reports.last, nothingHeld)
        }
        let next = await MCPTypeTextTool.type("ab")
        XCTAssertNil(next.isError, "only what the user does meanwhile counts")
    }

    func testFastTypingLosesNoCharacters() async {
        /// The keys the target sees going down, with Shift.
        var presses: [[UInt8]] { zip([nothingHeld] + reports, reports).flatMap { before, after in after[2...].filter { $0 != 0 && !before[2...].contains($0) }.map { [after[0], $0] } } }
        let text = #"aaAAbB1!!1;:'"  Hello,,World..测试[{]}\|-_=+/?`~<>"#
        let typed = MCPPasteTextTool.escapedLines(text).joined(separator: "\n") + "\n\n"
        _ = await MCPTypeTextTool.type(typed)
        let slowly = presses
        port.reports = []
        _ = await MCPTypeTextTool.type(typed, fast: true)
        XCTAssertEqual(presses, slowly)
        XCTAssertEqual(reports.last, nothingHeld)
        // Windows lost capitals when Shift went down in the report that released the last key.
        for (before, after) in zip(reports, reports.dropFirst()) where before[2] != 0 && after[2] != 0 {
            XCTAssertEqual(before[0], after[0])
        }

        port.reports = []
        let start = Date()
        let message = MCPPasteTextTool.message(text)
        _ = await MCPTypeTextTool.type(message, fast: true)
        XCTAssertLessThan(Date().timeIntervalSince(start) / Double(message.count), 0.008, "a report can press six keys")
        XCTAssertEqual(presses.count, message.count)
    }

    // MARK: Mouse

    /// Buttons, x, y and wheel of each mouse report.
    private var mouseReports: [[Int]] {
        port.reports.filter { $0[3] == 0x04 }.map { [Int($0[6]), Int($0[7]) | Int($0[8]) << 8, Int($0[9]) | Int($0[10]) << 8, Int(Int8(bitPattern: $0[11]))] }
    }

    private func withMouseRate(_ hz: Int, _ body: () -> Void) {
        let previous = UserSettings.shared.mouseEventThrottleHz
        UserSettings.shared.mouseEventThrottleHz = hz
        body()
        UserSettings.shared.mouseEventThrottleHz = previous
    }

    /// A Mac reports the mouse about 120 times a second, twice as often as the default rate sends it.
    /// Sends events the way the user's keyboard and mouse do and returns the keyboard reports and mouse buttons that arrive.
    @MainActor private func arriving(_ userInput: () -> Void) -> (keys: [[UInt8]], buttons: [Int]) {
        port.reports = []
        // The app keeps clearing this while no KVM is connected, and then ignores the keys.
        AppStatus.isControlChipsetReady = true
        userInput()
        RunLoop.main.run(until: Date() + 0.15)
        return (port.reports.filter { $0[3] == 0x02 }.map { Array($0[5...12]) }, mouseReports.map { $0[0] })
    }

    @MainActor private func withUserInput(_ test: (_ key: (NSEvent.EventType, UInt16, NSEvent.ModifierFlags) -> Void, _ button: (UInt8) -> Void) -> Void) {
        let previous = AppStatus.isControlChipsetReady
        defer { AppStatus.isControlChipsetReady = previous; AppStatus.isObserving = false }
        test({ NSApp.sendEvent(self.event($0, keyCode: $1, flags: $2)) }, { MouseManager.shared.enqueueAbsoluteMouseEvent(x: 5, y: 5, mouseEvent: $0) })
    }

    @MainActor func testInObserveModeTheUserDoesNotReachTheTarget() {
        withUserInput { key, button in
            func everything() {
                key(.keyDown, 0, []); key(.keyUp, 0, [])
                key(.flagsChanged, 56, NSEvent.ModifierFlags(rawValue: 0x20102)); key(.flagsChanged, 56, [])
                button(1); button(0)
            }
            let mode = ObserveMode()
            let control = arriving(everything)
            XCTAssertEqual(control.keys.count, 4)
            XCTAssertEqual(control.buttons, [1, 0])

            mode.toggle()
            AppStatus.lastUserInput = .distantPast
            let observe = arriving(everything)
            XCTAssertEqual(observe.keys, [])
            XCTAssertEqual(observe.buttons, [])
            XCTAssertEqual(AppStatus.lastUserInput, .distantPast, "the AI would stop typing")
            let ai = arriving { HostManager.shared.handleAbsoluteMouseAction(x: 5, y: 5, mouseEvent: 1) }
            XCTAssertEqual(ai.buttons, [1], "the AI still reaches the target")

            mode.toggle()
            XCTAssertEqual(arriving(everything).keys, control.keys, "control comes back")
        }
    }

    @MainActor func testWhatIsHeldWhenObserveModeBeginsIsReleased() {
        withUserInput { key, button in
            let mode = ObserveMode()
            _ = arriving { key(.flagsChanged, 56, NSEvent.ModifierFlags(rawValue: 0x20102)); key(.keyDown, 0, .shift); button(1) }
            mode.toggle()
            let released = arriving { button(1); button(0); key(.keyUp, 0, .shift); key(.flagsChanged, 56, []) }
            XCTAssertEqual(released.keys.last, nothingHeld)
            XCTAssertEqual(released.buttons, [0])
            mode.toggle()
        }
    }

    @MainActor func testObserveModeBeginsAndEndsWithTheAI() {
        let mode = ObserveMode(patience: 0.2)
        func wait() { RunLoop.main.run(until: Date() + 0.4) }
        func call(_ tool: String) { mode.aiCallStarted(tool); mode.aiCallEnded() }
        defer { AppStatus.isObserving = false }

        call("capture_screen")
        XCTAssertFalse(mode.isOn, "looking does not collide with the user")
        wait()
        call("left_click")
        XCTAssertTrue(mode.isOn)
        wait()
        XCTAssertFalse(mode.isOn, "control comes back when the AI is done")

        call("left_click")
        AppStatus.lastUserInput = .distantPast
        mode.toggle()
        XCTAssertGreaterThan(AppStatus.lastUserInput, .distantPast, "text that the AI is typing stops")
        call("left_click")
        XCTAssertFalse(mode.isOn, "the user stepped in")
        wait()
        call("left_click")
        XCTAssertTrue(mode.isOn, "the next task of the AI")
        wait()

        mode.toggle()
        call("left_click")
        wait()
        XCTAssertTrue(mode.isOn, "the user chose it")
        mode.toggle()
    }

    @MainActor func testParallelModeIgnoresObserveMode() {
        AppStatus.isObserving = true
        AppStatus.showParallelOverlay = true
        defer { AppStatus.isObserving = false; AppStatus.showParallelOverlay = false }
        XCTAssertFalse(AppStatus.ignoresUserInput)
        AppStatus.showParallelOverlay = false
        XCTAssertTrue(AppStatus.ignoresUserInput)
    }

    func testMouseDoesNotLagBehindTheHand() {
        withMouseRate(60) {
            for x in 1...120 {
                MouseManager.shared.enqueueAbsoluteMouseEvent(x: x * 30, y: 100)
                Thread.sleep(forTimeInterval: 1.0 / 120)
            }
            Thread.sleep(forTimeInterval: 0.04)
            XCTAssertEqual(mouseReports.last?[1], 3600, "still catching up after the hand stopped")
        }
    }

    func testFastMovesKeepEveryButtonChangeInItsPlace() {
        withMouseRate(60) {
            let send = MouseManager.shared.enqueueAbsoluteMouseEvent
            for click in 1...6 {
                for x in 1...5 { send(click * 100 + x, 0, 0, 0) }
                send(click * 100 + 10, 1, 1, 0)
                for x in 11...15 { send(click * 100 + x, 1, 1, 0) }
                send(click * 100 + 20, 2, 0, 0)
            }
            send(999, 3, 0, 0)
            Thread.sleep(forTimeInterval: 1)
        }
        let changes = zip([[0, 0, 0, 0]] + mouseReports, mouseReports).filter { $0[0] != $1[0] }.map { [$1[0], $1[1]] }
        XCTAssertEqual(changes, (1...6).flatMap { [[1, $0 * 100 + 10], [0, $0 * 100 + 20]] })
        XCTAssertEqual(mouseReports.last?[1], 999)
    }

    func testFastScrollingKeepsItsDistance() {
        withMouseRate(60) {
            for _ in 1...30 { MouseManager.shared.enqueueAbsoluteMouseEvent(x: 5, y: 5, mouseEvent: 0, wheelMovement: 25) }
            Thread.sleep(forTimeInterval: 0.6)
        }
        XCTAssertEqual(mouseReports.map { $0[3] }.reduce(0, +), 300)
    }

    func testParallelModeKeyUpReleasesTheKeyOnTheTarget() {
        let view = BlockingView(frame: .zero)
        view.keyDown(with: event(.keyDown, keyCode: 123))
        view.keyUp(with: event(.keyUp, keyCode: 123))
        XCTAssertEqual(reports, [[0, 0, 0x50, 0, 0, 0, 0, 0], nothingHeld])
    }

    func testParallelModeModifierReleasesOnTheTarget() {
        let view = BlockingView(frame: .zero)
        view.flagsChanged(with: event(.flagsChanged, keyCode: 56, flags: .shift))
        view.flagsChanged(with: event(.flagsChanged, keyCode: 56))
        XCTAssertEqual(reports.count, 2)
        XCTAssertEqual(reports.last, nothingHeld)
    }

    /// Mac Caps Lock state after each event, and what the target must show then.
    private func assertTargetCapsLock(after flags: [NSEvent.ModifierFlags], is expected: [Bool], line: UInt = #line) {
        let manager = KeyboardManager(monitorEvents: false, pollCapsLock: false)
        manager.isCapsLockOn = false
        let states = flags.map { flag -> Bool in
            manager.handleCapsLockKey(flag)
            RunLoop.main.run(until: Date() + 0.4)
            return port.targetCapsLock
        }
        XCTAssertEqual(states, expected, line: line)
        XCTAssertEqual(SerialPortStatus.shared.isCapLockOn, expected.last, line: line)
        if !reports.isEmpty { XCTAssertEqual(reports.last, nothingHeld, line: line) }
    }

    func testTargetCapsLockFollowsTheMac() {
        assertTargetCapsLock(after: [.capsLock, [], .capsLock, []], is: [true, false, true, false])
    }

    func testOtherModifiersDoNotToggleTheTargetCapsLock() {
        assertTargetCapsLock(after: [.capsLock, [.capsLock, .shift], .capsLock], is: [true, true, true])
    }

    func testTargetCapsLockIsNotPressedWhenItAlreadyMatches() {
        port.targetCapsLock = true
        assertTargetCapsLock(after: [.capsLock], is: [true])
        XCTAssertEqual(reports, [])
    }

    func testTextKeepsItsCaseWhenTheTargetCapsLockIsOn() async {
        await MainActor.run { SerialPortStatus.shared.isCapLockOn = true }
        port.targetCapsLock = true
        _ = await MCPTypeTextTool().execute(arguments: ["text": "aB1!"])
        let pressed = reports.filter { $0[2] != 0 }
        XCTAssertEqual(pressed.map { $0[2] }, [0x04, 0x05, 0x1E, 0x1E])
        XCTAssertEqual(pressed.map { $0[0] != 0 }, [true, false, false, true], "Shift")
    }

    func testOnScreenKeyboardShowsTheTargetCapsLock() {
        let manager = KeyboardManager(monitorEvents: false, pollCapsLock: false)
        manager.isCapsLockOn = false
        SerialPortStatus.shared.isCapLockOn = true
        XCTAssertTrue(manager.shouldShowUppercase)
    }
}

final class MCPClientInstallerTests: XCTestCase {
    private var home: URL!
    private var installer: MCPClientInstaller!
    private let app = "/Applications/openterface.app/Contents/MacOS/openterface"

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let skill = home.appendingPathComponent("bundle/openterface-kvm")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try "new skill".write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        installer = MCPClientInstaller(home: home, executable: app, skill: skill)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private func write(_ text: String, to path: String) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? {
        try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)
    }

    private func json(_ path: String) throws -> NSDictionary {
        let data = try Data(contentsOf: home.appendingPathComponent(path))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    func testInstallAddsTheServerAndSkillAndKeepsTheRestOfTheConfig() throws {
        try write(#"{"theme": "dark", "mcpServers": {"other": {"command": "/x"}}}"#, to: ".claude.json")
        try write("", to: ".claude/keep")
        let config = home.appendingPathComponent(".claude.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config)

        let result = installer.install()

        XCTAssertEqual(result.done, ["Claude Code"])
        XCTAssertEqual(result.failed, [])
        XCTAssertEqual(try json(".claude.json"), [
            "theme": "dark",
            "mcpServers": ["other": ["command": "/x"], "Openterface_KVM": ["type": "stdio", "command": app, "args": ["--mcp-stdio"]]]
        ])
        XCTAssertEqual(read(".claude/skills/openterface-kvm/SKILL.md"), "new skill")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: config)[.posixPermissions] as? Int, 0o600)
        XCTAssertTrue(installer.isInstalled)
    }

    func testClientsThatAreNotOnThisMacAreSkipped() throws {
        try write("", to: ".gemini/settings")
        let result = installer.install()
        XCTAssertEqual(result.done, [])
        XCTAssertEqual(result.skipped.count, MCPClientInstaller.clients.count)
        XCTAssertNil(read(".claude.json"))
        XCTAssertFalse(installer.isInstalled)
    }

    func testCodexConfigGetsOneTableAndKeepsTheOthers() throws {
        try write("model = \"m\"\n\n[mcp_servers.Openterface_KVM]\ncommand = \"/old\"\n\n[mcp_servers.Openterface_KVM.env]\nA = \"1\"\n\n[tui]\nx = 1\n",
                  to: ".codex/config.toml")
        XCTAssertEqual(installer.install().done, ["Codex"])
        XCTAssertEqual(read(".codex/config.toml"),
                       "model = \"m\"\n\n[tui]\nx = 1\n\n[mcp_servers.Openterface_KVM]\ncommand = \"\(app)\"\nargs = [\"--mcp-stdio\"]\n")
    }

    func testNestedServerTableIsCreatedInAnEmptyConfig() throws {
        try write("", to: ".zcode/cli/config.json")
        XCTAssertEqual(installer.install().done, ["ZCode(GLM)"])
        let servers = (try json(".zcode/cli/config.json")["mcp"] as? NSDictionary)?["servers"] as? NSDictionary
        XCTAssertEqual((servers?["Openterface_KVM"] as? NSDictionary)?["command"] as? String, app)
    }

    func testUnreadableConfigIsReportedAndLeftAlone() throws {
        try write("{ // comment\n}", to: ".claude.json")
        try write("", to: ".claude/keep")
        try write("", to: ".codex/config.toml")
        let result = installer.install()
        XCTAssertEqual(result.done, ["Codex"])
        XCTAssertEqual(result.failed.count, 1)
        XCTAssertEqual(read(".claude.json"), "{ // comment\n}")
    }

    func testUninstallRemovesOnlyOpenterface() throws {
        try write(#"{"mcpServers": {"other": {"command": "/x"}}}"#, to: ".claude.json")
        try write("mine", to: ".claude/skills/other/SKILL.md")
        try write("model = \"m\"\n", to: ".codex/config.toml")
        _ = installer.install()

        XCTAssertEqual(installer.uninstall().done, ["Claude Code", "Codex"])

        XCTAssertEqual(try json(".claude.json"), ["mcpServers": ["other": ["command": "/x"]]])
        XCTAssertEqual(read(".codex/config.toml"), "model = \"m\"\n")
        XCTAssertEqual(read(".claude/skills/other/SKILL.md"), "mine")
        XCTAssertNil(read(".claude/skills/openterface-kvm/SKILL.md"))
        XCTAssertFalse(installer.isInstalled)
    }

    func testRefreshUpdatesInstalledSkillsOnly() throws {
        try write("old skill", to: ".claude/skills/openterface-kvm/SKILL.md")
        try write("", to: ".codex/config.toml")
        installer.refreshSkills()
        XCTAssertEqual(read(".claude/skills/openterface-kvm/SKILL.md"), "new skill")
        XCTAssertNil(read(".codex/skills/openterface-kvm/SKILL.md"))
    }
}
