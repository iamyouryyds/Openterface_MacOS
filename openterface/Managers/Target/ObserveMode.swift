import AppKit

/// Observe mode keeps the user's own keyboard and mouse away from the target, so that nobody disturbs the AI by accident.
/// It starts by itself when the AI acts on the target, and ends a while after the AI's last call.
@MainActor final class ObserveMode: ObservableObject {
    static let shared = ObserveMode()

    @Published private(set) var isOn = false
    private var startedByItself = false
    private var aiIsWorking = false
    /// The user took control while the AI worked: its next call must not take the keyboard away again.
    private var userSteppedIn = false
    private var idleTimer: Timer?
    private let patience: TimeInterval

    init(patience: TimeInterval = 60) {
        self.patience = patience
    }

    func toggle() {
        userSteppedIn = isOn && aiIsWorking
        startedByItself = false
        // Text that the AI is typing stops.
        if userSteppedIn { AppStatus.lastUserInput = Date() }
        set(!isOn)
    }

    func aiCallStarted(_ tool: String) {
        idleTimer?.invalidate()
        aiIsWorking = true
        guard MCPToolRegistry.inputTools.contains(tool), !isOn, !userSteppedIn else { return }
        startedByItself = true
        set(true)
    }

    func aiCallEnded() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: patience, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.aiIsDone() }
        }
    }

    private func aiIsDone() {
        aiIsWorking = false
        userSteppedIn = false
        if startedByItself { set(false) }
        startedByItself = false
    }

    private func set(_ isOn: Bool) {
        self.isOn = isOn
        AppStatus.isObserving = isOn
        if AppStatus.ignoresUserInput {
            // The target's cursor no longer follows the mouse, so the Mac's own must be visible.
            MouseManager.shared.releaseMouseFromHID()
            if AppStatus.isCursorHidden { NSCursor.unhide() }
            AppStatus.isCursorHidden = false
            AppStatus.isFouceWindow = false
        } else if !isOn {
            if AppStatus.isMouseInView, !AppStatus.isCursorHidden,
               UserSettings.shared.MouseControl == .absolute, UserSettings.shared.isAbsoluteModeMouseHide {
                NSCursor.hide()
                AppStatus.isCursorHidden = true
            }
            KeyboardManager.shared.syncTargetCapsLock()
        }
    }
}
