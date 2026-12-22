import Combine
import SwiftUI
import XCTest
@testable import openterface

final class KeyMappingSettingsViewTests: XCTestCase {
    private func segmentedControls(in view: NSView) -> [NSSegmentedControl] {
        if let control = view as? NSSegmentedControl { return [control] }
        return view.subviews.flatMap(segmentedControls)
    }

    func testLayoutPickerKeepsItsWidthWhenTheViewUpdates() throws {
        let host = NSHostingView(rootView: ScrollView { KeyMappingSettingsView().padding() }.frame(width: 680, height: 700))
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let picker = try XCTUnwrap(segmentedControls(in: host).first)

        var widths = [picker.frame.width]
        for _ in 0..<6 {
            KeyboardManager.shared.objectWillChange.send()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
            widths.append(picker.frame.width)
        }

        XCTAssertEqual(Set(widths).count, 1, "\(widths)")
    }

    /// Every publish redraws all views that observe KeyboardManager, and Caps Lock is polled twice a second.
    func testCapsLockPollingPublishesOnlyChanges() {
        var updates = 0
        let subscription = KeyboardManager.shared.objectWillChange.sink { updates += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(1.3))
        subscription.cancel()
        XCTAssertEqual(updates, 0)
    }
}
