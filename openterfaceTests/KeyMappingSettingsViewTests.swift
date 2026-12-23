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

    func testSidebarRowsAreClickableBesideTheirText() throws {
        let host = NSHostingView(rootView: SettingsScreen())
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        // SwiftUI ignores clicks in a window that is not on screen.
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(segmentedControls(in: host).isEmpty, "the key mapping page, which opens first, has the layout picker")

        // The empty right end of the second row, Macros.
        let point = host.convert(NSPoint(x: 200, y: 128), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        host.layoutSubtreeIfNeeded()

        XCTAssertTrue(segmentedControls(in: host).isEmpty, "the click did not open the Macros page")
    }

    func testSettingsAreStillThereAfterARestart() {
        let settings = UserSettings.shared
        let previous = (settings.isAbsoluteModeMouseHide, settings.doNotShowHidResolutionAlert, settings.customAspectRatio)
        defer { (settings.isAbsoluteModeMouseHide, settings.doNotShowHidResolutionAlert, settings.customAspectRatio) = previous }

        for isOn in [true, false] {
            settings.isAbsoluteModeMouseHide = isOn
            settings.doNotShowHidResolutionAlert = isOn
            settings.customAspectRatio = isOn ? .ratio4_3 : .ratio16_9
            let restarted = UserSettings()
            XCTAssertEqual(restarted.isAbsoluteModeMouseHide, isOn)
            XCTAssertEqual(restarted.doNotShowHidResolutionAlert, isOn)
            XCTAssertEqual(restarted.customAspectRatio, settings.customAspectRatio)
        }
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
