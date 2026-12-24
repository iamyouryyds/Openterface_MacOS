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

    func testWindowStartsAtTwoThirdsOfTheDesktop() throws {
        let desktop = try XCTUnwrap(window.screen).visibleFrame
        delegate.updateWindowSize(window: window)
        XCTAssertEqual(window.frame.width, desktop.width * 0.68, accuracy: 2)
    }

    /// macOS shortens a title that does not fit, and spreads it over the toolbar buttons while the mouse is on it.
    func testNoTitleCoversTheToolbar() throws {
        func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let window = try XCTUnwrap(NSApp.windows.first { $0.delegate is AppDelegate })
        let parallelManager = DependencyContainer.shared.resolve(ParallelManagerProtocol.self)
        func assertNoTitle(_ when: String) throws {
            let titles = views(in: try XCTUnwrap(window.contentView?.superview)).compactMap { $0 as? NSTextField }.filter { $0.stringValue == window.title && !$0.isHiddenOrHasHiddenAncestor }
            XCTAssertTrue(titles.isEmpty, when)
            XCTAssertEqual(window.toolbar?.isVisible, true, when)
            guard window.frame.width > 900 else { return } // buttons that do not fit are behind the » button
            let items = views(in: try XCTUnwrap(window.contentView?.superview)).filter { String(describing: type(of: $0)).contains("ToolbarItemViewer") }
            let rightEnd = try XCTUnwrap(items.map { $0.convert($0.bounds, to: nil).maxX }.max())
            XCTAssertEqual(rightEnd, window.frame.width, accuracy: 10, "the buttons left the right side \(when)")
        }
        try assertNoTitle("after launch")
        let before = window.frame
        for width in [700, 1300] as [CGFloat] {
            window.setFrame(NSRect(x: 60, y: 80, width: width, height: width * 9 / 16 + 52), display: true); RunLoop.main.run(until: Date() + 0.4)
            try assertNoTitle("\(width) wide")
        }
        window.setFrame(before, display: true)
        parallelManager.enterParallelMode(); RunLoop.main.run(until: Date() + 1)
        parallelManager.exitParallelMode(); RunLoop.main.run(until: Date() + 1.2)
        try assertNoTitle("after parallel mode")
        XCTAssertTrue(window.title.hasPrefix("Openterface KVM"), "the Dock and the Window menu show it")
    }

    func testParallelModeLeavesFullScreenAndGoesBack() throws {
        let window = try XCTUnwrap(NSApp.windows.first { $0.delegate is AppDelegate })
        let parallelManager = DependencyContainer.shared.resolve(ParallelManagerProtocol.self)
        func pause() { RunLoop.main.run(until: Date() + 1) }
        /// macOS ignores a change of full screen while it still animates the last one.
        func finish(_ name: Notification.Name, after change: () -> Void) {
            let finished = expectation(forNotification: name, object: window)
            change()
            wait(for: [finished], timeout: 5)
            pause()
        }
        var menuUpdates: [Bool] = []
        let observer = NotificationCenter.default.addObserver(forName: .parallelModeChanged, object: nil, queue: nil) { _ in menuUpdates.append(parallelManager.isParallelModeEnabled) }
        defer { NotificationCenter.default.removeObserver(observer) }
        window.makeKeyAndOrderFront(nil)
        delegate.updateWindowSize(window: window); pause()
        let before = window.frame
        finish(NSWindow.didEnterFullScreenNotification) { window.toggleFullScreen(nil) }
        let fullScreen = window.frame

        finish(NSWindow.didExitFullScreenNotification) { parallelManager.enterParallelMode() }
        XCTAssertEqual(window.frame.width, 160)
        XCTAssertEqual(window.frame.maxY, try XCTUnwrap(window.screen).visibleFrame.maxY)
        finish(NSWindow.didEnterFullScreenNotification) { NotificationCenter.default.post(name: .escapePressed, object: nil) }
        XCTAssertEqual(window.frame, fullScreen)
        XCTAssertEqual(menuUpdates, [true, false], "the menu shows whether parallel mode is on")

        finish(NSWindow.didExitFullScreenNotification) { window.toggleFullScreen(nil) }
        XCTAssertEqual(window.frame, before)
        parallelManager.enterParallelMode(); pause()
        XCTAssertEqual(window.frame.width, 160)
        parallelManager.exitParallelMode(); pause()
        XCTAssertFalse(window.styleMask.contains(.fullScreen), "it was not in full screen this time")
        XCTAssertEqual(window.frame, before)
    }

    /// In full screen macOS reports the mouse as entering again whenever the menu bar or the toolbar appears.
    func testCursorIsBackAfterTheMouseLeavesTheVideo() throws {
        func find(_ view: NSView) -> PlayerView? { view as? PlayerView ?? view.subviews.lazy.compactMap(find).first }
        let player = try XCTUnwrap(NSApp.windows.lazy.compactMap { $0.contentView.flatMap(find) }.first)
        let event = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                         context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        let previous = (UserSettings.shared.MouseControl, UserSettings.shared.isAbsoluteModeMouseHide, AppStatus.isMouseInView, AppStatus.isCursorHidden)
        let cursor: AnyClass = try XCTUnwrap(object_getClass(NSCursor.self))
        func countCalls() throws {
            for (call, counted) in [(#selector(NSCursor.hide as () -> Void), #selector(NSCursor.countedHide)), (#selector(NSCursor.unhide as () -> Void), #selector(NSCursor.countedUnhide))] {
                method_exchangeImplementations(try XCTUnwrap(class_getInstanceMethod(cursor, call)), try XCTUnwrap(class_getInstanceMethod(cursor, counted)))
            }
        }
        try countCalls()
        defer {
            try? countCalls()
            (UserSettings.shared.MouseControl, UserSettings.shared.isAbsoluteModeMouseHide, AppStatus.isMouseInView, AppStatus.isCursorHidden) = previous
        }
        (UserSettings.shared.MouseControl, UserSettings.shared.isAbsoluteModeMouseHide, AppStatus.isCursorHidden) = (.absolute, true, false)
        NSCursor.hidden = 0
        for _ in 1...2 {
            for _ in 1...3 { player.mouseEntered(with: event) }
            XCTAssertEqual(NSCursor.hidden, 1)
            player.mouseExited(with: event)
            XCTAssertEqual(NSCursor.hidden, 0, "NSCursor counts, so the cursor would stay hidden")
        }
    }

    func testMenuBarShowsOnlyTheIcon() throws {
        let statusBar = StatusBarManager()
        statusBar.setupStatusBar()
        defer { statusBar.removeStatusBar() }
        RunLoop.main.run(until: Date() + 2)
        let button = try XCTUnwrap(statusBar.statusBarItem.button)
        XCTAssertEqual(button.title, "", "a changing number moved the other icons")
        XCTAssertNotNil(button.image)
    }

    /// A restart shows a logo on black, which the app enlarged like a small video mode. It stayed that way afterwards,
    /// in a window as well as in full screen.
    func testPictureIsWholeAgainAfterTheTargetRestarts() throws {
        let videoManager = try XCTUnwrap(DependencyContainer.shared.resolve(VideoManagerProtocol.self) as? VideoManager)
        let player = DependencyContainer.shared.resolve(PlayerViewModel.self)
        let previous = (AppStatus.videoDimensions, AppStatus.activeVideoRect, UserSettings.shared.customAspectRatio)
        defer { (AppStatus.videoDimensions, AppStatus.activeVideoRect, UserSettings.shared.customAspectRatio) = previous; player.resetZoom() }
        AppStatus.videoDimensions = CGSize(width: 1920, height: 1080)
        player.resetZoom()

        /// The zoom after a frame with these bright areas on black.
        func zoom(after areas: CGRect...) throws -> CGFloat {
            let context = try XCTUnwrap(CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(.black); context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
            context.setFillColor(.white); context.fill(areas)
            let area = try XCTUnwrap(videoManager.detectActiveRect(from: try XCTUnwrap(context.makeImage())))
            NotificationCenter.default.post(name: Notification.Name("checkActiveResolution"), object: nil, userInfo: [
                "width": 1920, "height": 1080, "activeX": Int(area.minX), "activeY": Int(area.minY), "activeWidth": Int(area.width), "activeHeight": Int(area.height)
            ])
            RunLoop.main.run(until: Date() + 0.2)
            return player.zoomLevel
        }
        let full = CGRect(x: 0, y: 0, width: 1920, height: 1080), bios = CGRect(x: 240, y: 0, width: 1440, height: 1080)
        let logo = CGRect(x: 760, y: 560, width: 400, height: 220), spinner = CGRect(x: 930, y: 200, width: 60, height: 60)

        XCTAssertEqual(try zoom(after: full), 1)
        XCTAssertEqual(try zoom(after: logo, spinner), 1, "a logo is no video mode")
        XCTAssertEqual(AppStatus.activeVideoRect, full, "the window's shape comes from it")
        XCTAssertEqual(try zoom(after: bios), 1920 / 1440, accuracy: 0.01)
        XCTAssertEqual(try zoom(after: logo, spinner), 1920 / 1440, accuracy: 0.01, "the last video mode stays")
        XCTAssertEqual(try zoom(after: full), 1, "the lock screen fills the picture again")
        XCTAssertEqual(try zoom(after: CGRect(x: 448, y: 156, width: 1024, height: 768)), 1920 / 1024, accuracy: 0.01)
        XCTAssertEqual(try zoom(after: full), 1)
    }

    func testAutomaticZoomLeavesTheZoomFromTheMenuAlone() throws {
        let player = DependencyContainer.shared.resolve(PlayerViewModel.self)
        let previous = (AppStatus.videoDimensions, AppStatus.activeVideoRect)
        defer { (AppStatus.videoDimensions, AppStatus.activeVideoRect) = previous; player.resetZoom() }
        AppStatus.videoDimensions = CGSize(width: 1920, height: 1080)
        player.zoomIn(); RunLoop.main.run(until: Date() + 0.2)
        let chosen = player.zoomLevel
        XCTAssertGreaterThan(chosen, 1)
        NotificationCenter.default.post(name: Notification.Name("checkActiveResolution"), object: nil, userInfo: [
            "width": 1920, "height": 1080, "activeX": 0, "activeY": 0, "activeWidth": 1920, "activeHeight": 1080
        ])
        RunLoop.main.run(until: Date() + 0.2)
        XCTAssertEqual(player.zoomLevel, chosen)
    }

    func testDoubleClickFillsTheDesktopAndThenGoesBack() throws {
        let desktop = try XCTUnwrap(window.screen).visibleFrame
        for width in [500, 852, 1100] as [CGFloat] {
            delegate.updateWindowSize(window: window)
            window.setFrame(NSRect(x: desktop.minX + 60, y: 80, width: width, height: width * 9 / 16 + frame.height - 200), display: false)
            let before = window.frame
            XCTAssertFalse(delegate.windowShouldZoom(window, toFrame: desktop))
            XCTAssertTrue(abs(window.frame.width - desktop.width) < 2 || abs(window.frame.height - desktop.height) < 2, "\(before) became \(window.frame) on \(desktop)")
            XCTAssertTrue(desktop.insetBy(dx: -1, dy: -1).contains(window.frame))
            _ = delegate.windowShouldZoom(window, toFrame: desktop)
            XCTAssertEqual(window.frame, before)
        }
    }

    func testDraggedWindowFollowsTheMouse() {
        let titleBar = window.frame.height - window.contentLayoutRect.height
        let start = NSSize(width: 960, height: 540 + titleBar)
        func size(draggedBy dx: CGFloat, _ dy: CGFloat) -> NSSize {
            window.setFrame(NSRect(origin: NSPoint(x: 60, y: 60), size: start), display: false)
            delegate.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification, object: window))
            defer { delegate.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window)) }
            XCTAssertEqual(window.contentAspectRatio, .zero, "AppKit's own lock leaves the toolbar out")
            return delegate.windowWillResize(window, to: NSSize(width: start.width + dx, height: start.height + dy))
        }
        XCTAssertEqual(size(draggedBy: 0, 0), start)
        XCTAssertEqual(size(draggedBy: 200, 60).width, 1160)
        XCTAssertEqual(size(draggedBy: 200, 0).width, 1160)
        XCTAssertEqual(size(draggedBy: -100, -20).width, 860)
        XCTAssertEqual(size(draggedBy: 10, 90).height, start.height + 90)
        XCTAssertEqual(size(draggedBy: 10, 90).width, 1120)
        XCTAssertNotEqual(window.contentAspectRatio, .zero)
    }

    func testDraggedWindowStaysOnTheDesktop() throws {
        let desktop = try XCTUnwrap(window.screen ?? NSScreen.main).visibleFrame
        let titleBar = window.frame.height - window.contentLayoutRect.height
        let start = NSRect(x: desktop.minX + 60, y: desktop.minY + 60, width: 800, height: 450 + titleBar)
        /// Drags the window's edge or corner at `grip` (0 to 1 from the bottom left) with the mouse.
        func drag(_ grip: NSPoint, by distance: NSSize) -> NSRect {
            window.setFrame(start, display: true)
            let from = NSPoint(x: start.minX + 2 + grip.x * (start.width - 4), y: start.minY + 2 + grip.y * (start.height - 4))
            func post(_ type: NSEvent.EventType, _ part: CGFloat) {
                let point = NSPoint(x: from.x + distance.width * part - start.minX, y: from.y + distance.height * part - start.minY)
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!, atStart: false)
            }
            post(.leftMouseDown, 0)
            for step in 1...20 { post(.leftMouseDragged, CGFloat(step) / 20) }
            post(.leftMouseUp, 1)
            let end = Date() + 0.6
            while Date() < end {
                if let event = NSApp.nextEvent(matching: .any, until: Date() + 0.02, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            }
            return window.frame
        }
        window.delegate = delegate
        defer { window.delegate = nil }
        for x in [0, 0.5, 1] as [CGFloat] {
            for y in [0, 0.5, 1] as [CGFloat] where x != 0.5 || y != 0.5 {
                // A Dock at the side gets narrower while it makes room for the icon of the app under test.
                let before = try XCTUnwrap(window.screen).visibleFrame
                let frame = drag(NSPoint(x: x, y: y), by: NSSize(width: (x - 0.5) * 1600, height: (y - 0.5) * 1600))
                let desktop = before.union(try XCTUnwrap(window.screen).visibleFrame)
                XCTAssertGreaterThan(frame.width, start.width, "dragging \(x), \(y) did nothing")
                XCTAssertTrue(desktop.insetBy(dx: -1, dy: -1).contains(frame), "dragging \(x), \(y) left the desktop: \(frame)")
            }
        }
    }

    /// The target often changes its picture's shape, for example from the BIOS to Windows.
    func testMaximizedWindowStaysMaximizedWhenThePictureChangesShape() throws {
        let desktop = try XCTUnwrap(window.screen).visibleFrame
        delegate.updateWindowSize(window: window)
        _ = delegate.windowShouldZoom(window, toFrame: desktop)
        AppStatus.activeVideoRect.size = CGSize(width: 1024, height: 768)
        delegate.updateWindowSize(window: window)
        XCTAssertEqual(window.frame.height, desktop.height, accuracy: 2)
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

private extension NSCursor {
    static var hidden = 0
    @objc class func countedHide() { hidden += 1 }
    @objc class func countedUnhide() { hidden = max(hidden - 1, 0) }
}
