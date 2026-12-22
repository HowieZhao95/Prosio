import AppKit

/// Borderless, non-activating overlay panel: never becomes key or main, so it can never steal
/// focus from whatever the user is typing into. Shared by the capsule and Ask answer card.
final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    convenience init() {
        self.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .statusBar
        // Dictation runs while another app owns the active full-screen Space.
        collectionBehavior = [
            .canJoinAllApplications, .canJoinAllSpaces, .fullScreenAuxiliary,
            .stationary, .ignoresCycle
        ]
        animationBehavior = .none
    }
}
