import Foundation

/// Tracks a macOS SwiftUI drag-reorder session so a cancelled or out-of-bounds
/// drag (where `DropDelegate.performDrop` never fires) cannot leave
/// `draggedItem` stuck non-nil and keep the dragged row hidden at opacity 0.
struct SettingsReorderDragWatchdog: Equatable, Sendable {
    static let defaultUnpressedGrace: TimeInterval = 0.25

    private(set) var activeSessionID: UUID?
    private(set) var sawMousePressed = false

    @discardableResult
    mutating func beginDrag(
        sessionID: UUID = UUID(),
        mousePressed: Bool
    ) -> UUID {
        activeSessionID = sessionID
        sawMousePressed = mousePressed
        return sessionID
    }

    mutating func clear() {
        activeSessionID = nil
        sawMousePressed = false
    }

    /// Evaluates a tick scheduled on `RunLoop.Mode.default` (which does not run
    /// while AppKit's modal `NSEventTrackingRunLoopMode` drag loop is active).
    /// Returns `true` exactly once when the active drag has ended without
    /// `performDrop` clearing it.
    mutating func shouldFinalizeOnDefaultRunLoopTick(
        sessionID: UUID,
        mousePressed: Bool,
        elapsedSinceStart: TimeInterval,
        unpressedGrace: TimeInterval = defaultUnpressedGrace
    ) -> Bool {
        guard activeSessionID == sessionID else { return false }
        if mousePressed {
            sawMousePressed = true
            return false
        }
        if sawMousePressed || elapsedSinceStart >= unpressedGrace {
            clear()
            return true
        }
        return false
    }
}
