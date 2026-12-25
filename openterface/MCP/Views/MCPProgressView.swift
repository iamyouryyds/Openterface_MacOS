import SwiftUI

/// What an MCP tool is doing, so that whoever watches the window sees that work goes on.
@MainActor final class MCPProgress: ObservableObject {
    static let shared = MCPProgress()

    struct Step {
        let text: String
        let startedAt = Date()
        var percent: Int?
        var endedAt: Date?
        var failed = false
    }

    @Published private(set) var step: Step?

    /// Tools without a description, such as status queries, leave the previous step on the screen.
    func start(_ tool: String, _ arguments: [String: Any], position: String = "") {
        guard let text = Self.describe(tool, arguments) else { return }
        step = Step(text: position + text)
    }

    func update(percent: Int) {
        step?.percent = min(max(percent, 0), 100)
    }

    func end(failed: Bool) {
        guard step?.endedAt == nil else { return }
        step?.endedAt = Date()
        step?.failed = failed
    }

    /// Typed text may be a password that the target does not show, so only its length is given.
    static func describe(_ tool: String, _ arguments: [String: Any]) -> String? {
        let length = (arguments["text"] as? String ?? "").count
        switch tool {
        case "move_mouse": return String(localized: "Moving the mouse")
        case "left_click": return String(localized: "Clicking")
        case "right_click": return String(localized: "Right-clicking")
        case "double_click": return String(localized: "Double-clicking")
        case "drag": return String(localized: "Dragging")
        case "scroll": return String(localized: "Scrolling")
        case "press_key": return String(localized: "Pressing \(short(arguments["keys"]))")
        case "type_text": return String(localized: "Typing \(length) characters")
        case "paste_text": return String(localized: "Pasting \(length) characters")
        case "run_command": return String(localized: "Running \(short(arguments["command"]))")
        case "capture_screen": return String(localized: "Looking at the screen")
        case "ocr_screen": return String(localized: "Reading the screen")
        case "wait": return String(localized: "Waiting for the target")
        default: return nil
        }
    }

    private static func short(_ value: Any?) -> String {
        let text = (value as? String ?? "").replacingOccurrences(of: "\n", with: " ")
        return text.count > 50 ? text.prefix(50) + "…" : text
    }
}

/// The step in one line at the top of the picture. It stays for a minute after the step, so that the time between
/// two steps, in which the AI thinks, can be seen too.
struct MCPProgressView: View {
    @ObservedObject private var progress = MCPProgress.shared

    var body: some View {
        if let step = progress.step {
            let since = step.endedAt ?? step.startedAt
            TimelineView(.periodic(from: since, by: 1)) { context in
                let seconds = max(0, Int(context.date.timeIntervalSince(since)))
                if step.endedAt == nil || seconds < 60 {
                    HStack(spacing: 6) {
                        Image(systemName: step.endedAt == nil ? "arrow.triangle.2.circlepath" : step.failed ? "xmark" : "checkmark")
                            .foregroundColor(step.failed ? .orange : .green)
                        Text(verbatim: step.text).lineLimit(1)
                        if let percent = step.percent, step.endedAt == nil { Text(verbatim: "\(percent)%") }
                        Text(step.endedAt == nil ? "\(seconds) s" : "\(seconds) s ago").foregroundColor(.white.opacity(0.7))
                    }
                    .font(.callout.monospacedDigit())
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
        }
    }
}
