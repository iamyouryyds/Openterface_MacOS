import XCTest
@testable import openterface

final class MainWindowSizeTests: XCTestCase {
    private var delegate: AppDelegate!
    private var window: NSWindow!
    private var frame: NSRect!
    private var displayID: CGDirectDisplayID!

    override func setUpWithError() throws {
        delegate = try XCTUnwrap(NSApp.windows.lazy.compactMap { $0.delegate as? AppDelegate }.first)
        AppStatus.activeVideoRect = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        // Far from any video ratio, because only a window with another ratio gets resized.
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 200), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        frame = window.frame
        displayID = try XCTUnwrap(window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
        delegate.windowDisplayID = displayID
    }

    override func tearDown() {
        delegate.windowDisplayID = displayID
        AppStatus.activeVideoRect = .zero
        window.close()
    }

    private func sendScreenChange() {
        delegate.windowDidChangeScreen(Notification(name: NSWindow.didChangeScreenNotification, object: window))
    }

    /// Entering full screen for real would take over the display, so only the delegate is told.
    private func enterFullScreen() {
        delegate.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification, object: window))
    }

    private func exitFullScreen() {
        delegate.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification, object: window))
        delegate.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: window))
    }

    /// macOS reports a screen change for this although the display stays the same.
    func testSwitchingSpacesKeepsTheWindowSize() {
        sendScreenChange()
        XCTAssertEqual(window.frame, frame)
    }

    func testMovingToAnotherDisplayFitsTheWindow() {
        delegate.windowDisplayID = 0
        sendScreenChange()
        XCTAssertNotEqual(window.frame, frame)
        XCTAssertEqual(delegate.windowDisplayID, displayID)
    }

    /// The video must fill the screen's width, or its height if it is narrower than the screen, from any earlier size.
    func testFullScreenSizeDoesNotDependOnTheCurrentSize() {
        let screen = NSSize(width: 1470, height: 923)
        let titleBar = window.frame.height - window.contentLayoutRect.height
        enterFullScreen()
        defer { exitFullScreen() }
        for size in [NSSize(width: 852, height: 532), NSSize(width: 1323, height: 797), NSSize(width: 1470, height: 827 + titleBar)] {
            window.setFrame(NSRect(origin: .zero, size: size), display: false)
            AppStatus.activeVideoRect.size = CGSize(width: 1920, height: 1080)
            XCTAssertEqual(delegate.windowWillResize(window, to: screen).width, 1470, "from \(size)")
            AppStatus.activeVideoRect.size = CGSize(width: 1024, height: 768)
            XCTAssertEqual(delegate.windowWillResize(window, to: screen).height, 923, "from \(size)")
        }
    }

    func testFullScreenWindowStaysAtTheBottomOfTheScreen() throws {
        let bottom = try XCTUnwrap(window.screen).frame.minY
        enterFullScreen()
        delegate.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
        XCTAssertEqual(window.frame, NSRect(x: frame.minX, y: bottom, width: frame.width, height: frame.height))
        exitFullScreen()
        window.setFrame(frame, display: false)
        delegate.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
        XCTAssertEqual(window.frame, frame)
    }

    func testFullScreenWindowIsResizedOnlyAfterFullScreen() {
        enterFullScreen()
        delegate.windowDisplayID = 0
        sendScreenChange()
        XCTAssertEqual(window.frame, frame)
        delegate.updateWindowSize(window: window)
        XCTAssertEqual(window.frame, frame)
        exitFullScreen()
        XCTAssertNotEqual(window.frame, frame, "the update that came in full screen was lost")
    }

    /// After full screen macOS lays the window out again with a height that leaves out the title bar and toolbar.
    func testLayoutAfterFullScreenKeepsTheWindowSize() {
        let titleBar = window.frame.height - window.contentLayoutRect.height
        let size = NSSize(width: 960, height: 540 + titleBar)
        window.setFrame(NSRect(origin: .zero, size: size), display: false)
        XCTAssertEqual(delegate.windowWillResize(window, to: NSSize(width: 960, height: 540)), size)
    }
}
