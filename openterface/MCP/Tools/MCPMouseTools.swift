import Foundation
import AppKit

// MARK: - Coordinate Helpers

enum MCPCoordinates {
    /// Size of the last screenshot sent to a client. Tool coordinates are pixels in it, which models
    /// locate more accurately than fractions of the screen.
    static var screenshotSize = CGSize.zero

    static let outsideScreenshot = MCPCallToolResult(
        content: [.text("Not executed: coordinates must be pixels inside the last screenshot. Call capture_screen first.")],
        isError: true
    )

    /// Converts a screenshot pixel to the 0-4096 range of the absolute mouse.
    static func point(_ x: Any?, _ y: Any?) -> (x: Int, y: Int)? {
        guard let x = doubleArg(x), let y = doubleArg(y),
              CGRect(origin: .zero, size: screenshotSize).contains(CGPoint(x: x, y: y)) else { return nil }
        return (Int((x / screenshotSize.width * 4096).rounded()), Int((y / screenshotSize.height * 4096).rounded()))
    }

    /// The requested position, or the last one sent to the target when x/y are omitted.
    static func target(from arguments: [String: Any]) -> (x: Int, y: Int)? {
        if doubleArg(arguments["x"]) == nil, doubleArg(arguments["y"]) == nil {
            return (AIInputRouter.trackedMouseX, AIInputRouter.trackedMouseY)
        }
        return point(arguments["x"], arguments["y"])
    }

    static func doubleArg(_ value: Any?) -> Double? {
        if let v = value as? Double { return v }
        if let v = value as? Int { return Double(v) }
        if let v = value as? String { return Double(v) }
        return nil
    }

    static func intArg(_ value: Any?) -> Int? {
        if let v = value as? Int { return v }
        if let v = value as? Double { return Int(v) }
        if let v = value as? String { return Int(v) }
        return nil
    }
}

// MARK: - Move Mouse Tool

final class MCPMoveMouseTool: MCPToolHandler {
    let definition = MCPToolDefinition(
        name: "move_mouse",
        description: "Move the mouse cursor on the target computer. Coordinates are pixels in the last screenshot.",
        inputSchema: MCPInputSchema(
            properties: [
                "x": AnyCodable(["type": "number", "description": "X in pixels of the last screenshot, from its left edge"]),
                "y": AnyCodable(["type": "number", "description": "Y in pixels of the last screenshot, from its top edge"])
            ],
            required: ["x", "y"]
        )
    )

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let target = MCPCoordinates.point(arguments["x"], arguments["y"]) else { return MCPCoordinates.outsideScreenshot }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                AIInputRouter.sendMouseMove(absX: target.x, absY: target.y)
                continuation.resume()
            }
        }

        return MCPCallToolResult(content: [.text("Mouse moved")], isError: nil)
    }
}

// MARK: - Click Tool

enum MCPMouseButton {
    case left, right
}

final class MCPClickTool: MCPToolHandler {
    private let button: MCPMouseButton

    var definition: MCPToolDefinition {
        let name = button == .left ? "left_click" : "right_click"
        let desc = button == .left ? "Left-click" : "Right-click"
        return MCPToolDefinition(
            name: name,
            description: "\(desc) on the target computer at the specified position. If x/y omitted, clicks at current cursor position.",
            inputSchema: MCPInputSchema(
                properties: [
                    "x": AnyCodable(["type": "number", "description": "X in pixels of the last screenshot. Optional."]),
                    "y": AnyCodable(["type": "number", "description": "Y in pixels of the last screenshot. Optional."])
                ]
            )
        )
    }

    init(button: MCPMouseButton) {
        self.button = button
    }

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        let buttonByte: UInt8 = button == .left ? 0x01 : 0x02
        let name = button == .left ? "left_click" : "right_click"
        guard let target = MCPCoordinates.target(from: arguments) else { return MCPCoordinates.outsideScreenshot }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                AIInputRouter.animatedClick(button: buttonByte, absX: target.x, absY: target.y, duration: 0)
                continuation.resume()
            }
        }

        return MCPCallToolResult(content: [.text("\(name) executed")], isError: nil)
    }
}

// MARK: - Double Click Tool

final class MCPDoubleClickTool: MCPToolHandler {
    let definition = MCPToolDefinition(
        name: "double_click",
        description: "Double-click on the target computer at the specified position.",
        inputSchema: MCPInputSchema(
            properties: [
                "x": AnyCodable(["type": "number", "description": "X in pixels of the last screenshot. Optional."]),
                "y": AnyCodable(["type": "number", "description": "Y in pixels of the last screenshot. Optional."])
            ]
        )
    )

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let target = MCPCoordinates.target(from: arguments) else { return MCPCoordinates.outsideScreenshot }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                AIInputRouter.animatedClick(button: 0x01, absX: target.x, absY: target.y, isDoubleClick: true, duration: 0)
                continuation.resume()
            }
        }

        return MCPCallToolResult(content: [.text("double_click executed")], isError: nil)
    }
}

// MARK: - Drag Tool

final class MCPDragTool: MCPToolHandler {
    let definition = MCPToolDefinition(
        name: "drag",
        description: "Drag from one position to another on the target computer (left button held). Coordinates are pixels in the last screenshot.",
        inputSchema: MCPInputSchema(
            properties: [
                "start_x": AnyCodable(["type": "number", "description": "Start X in pixels"]),
                "start_y": AnyCodable(["type": "number", "description": "Start Y in pixels"]),
                "end_x": AnyCodable(["type": "number", "description": "End X in pixels"]),
                "end_y": AnyCodable(["type": "number", "description": "End Y in pixels"])
            ],
            required: ["start_x", "start_y", "end_x", "end_y"]
        )
    )

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let start = MCPCoordinates.point(arguments["start_x"], arguments["start_y"]),
              let end = MCPCoordinates.point(arguments["end_x"], arguments["end_y"]) else { return MCPCoordinates.outsideScreenshot }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                AIInputRouter.animatedDrag(button: 0x01, startAbsX: start.x, startAbsY: start.y, endAbsX: end.x, endAbsY: end.y, duration: 0.3)
                continuation.resume()
            }
        }

        return MCPCallToolResult(content: [.text("drag executed")], isError: nil)
    }
}

// MARK: - Scroll Tool

final class MCPScrollTool: MCPToolHandler {
    let definition = MCPToolDefinition(
        name: "scroll",
        description: "Scroll the mouse wheel on the target computer. Positive amount scrolls up, negative scrolls down.",
        inputSchema: MCPInputSchema(
            properties: [
                "amount": AnyCodable(["type": "integer", "description": "Scroll amount (positive = up, negative = down)"]),
                "x": AnyCodable(["type": "number", "description": "X to scroll at, in pixels of the last screenshot. Optional."]),
                "y": AnyCodable(["type": "number", "description": "Y to scroll at, in pixels of the last screenshot. Optional."])
            ],
            required: ["amount"]
        )
    )

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard let amount = MCPCoordinates.intArg(arguments["amount"]) else {
            return MCPCallToolResult(content: [.text("Invalid arguments: amount (integer) required")], isError: true)
        }

        guard let target = MCPCoordinates.target(from: arguments) else { return MCPCoordinates.outsideScreenshot }

        let clampedAmount = max(-127, min(127, amount))

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                AIInputRouter.sendMouseMove(absX: target.x, absY: target.y)
                HostManager.shared.handleAbsoluteMouseAction(x: target.x, y: target.y, mouseEvent: 0x00, wheelMovement: clampedAmount)
                continuation.resume()
            }
        }

        return MCPCallToolResult(content: [.text("Scrolled \(clampedAmount > 0 ? "up" : "down") by \(abs(clampedAmount))")], isError: nil)
    }
}