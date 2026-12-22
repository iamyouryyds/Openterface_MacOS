import Foundation
import AppKit

// MARK: - Capture Screen Tool

final class MCPCaptureScreenTool: MCPToolHandler {
    let definition = MCPToolDefinition(
        name: "capture_screen",
        description: "Capture a screenshot of the target computer's current display via the KVM video feed. Mouse tools take pixel coordinates in the returned image.",
        inputSchema: MCPInputSchema()
    )

    static func jpeg(from frame: NSImage) -> Data? {
        guard let image = frame.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    func execute(arguments: [String: Any]) async -> MCPCallToolResult {
        guard CameraManager.shared.canTakePicture else {
            return MCPCallToolResult(
                content: [.text("Screen capture unavailable: camera not ready or no video signal")],
                isError: true
            )
        }

        guard let frame = await MainActor.run(body: { CameraManager.shared.captureCurrentFrame() }),
              let imageData = Self.jpeg(from: frame) else {
            return MCPCallToolResult(content: [.text("Screen capture failed: no video frame")], isError: true)
        }

        MCPCoordinates.screenshotSize = frame.size
        return MCPCallToolResult(
            content: [
                .image(data: imageData.base64EncodedString(), mimeType: "image/jpeg"),
                .text("Screenshot captured (\(Int(frame.size.width))x\(Int(frame.size.height)))")
            ],
            isError: nil
        )
    }
}