import Foundation

/// Lifecycle states for a screen-capture session triggered by hotkey, menu bar, or editor button.
public enum CaptureSessionState: Equatable, Sendable {
    case idle
    case countingDown
    case capturingScreens(generation: UInt64)
    case overlayActive
}

/// Decision returned by `CaptureSessionStateMachine` when a snip trigger arrives.
public enum CaptureTriggerAction: Equatable, Sendable {
    case startCountdown
    case startCapture(generation: UInt64)
    case cancelCountdown
    case cancelOverlay
    case ignore
}

/// Pure, deterministic state machine managing capture lifecycles, hotkey toggle-cancel,
/// duplicate-trigger debouncing, and generation guarding against stale/timed-out captures.
public struct CaptureSessionStateMachine: Sendable {
    public private(set) var state: CaptureSessionState = .idle
    private var nextGeneration: UInt64 = 0

    public init() {}

    /// Handles a user snip trigger (global hotkey, menu bar item, or New Snip button).
    public mutating func handleTrigger(delaySeconds: Int) -> CaptureTriggerAction {
        switch state {
        case .overlayActive:
            return .cancelOverlay
        case .countingDown:
            return .cancelCountdown
        case .capturingScreens:
            return .ignore
        case .idle:
            if delaySeconds > 0 {
                state = .countingDown
                return .startCountdown
            } else {
                nextGeneration &+= 1
                let generation = nextGeneration
                state = .capturingScreens(generation: generation)
                return .startCapture(generation: generation)
            }
        }
    }

    /// Transitions from `.countingDown` to `.capturingScreens` when the delay timer fires.
    /// Returns the new capture generation, or `nil` if the countdown was already cancelled.
    public mutating func beginCaptureAfterCountdown() -> UInt64? {
        guard state == .countingDown else { return nil }
        nextGeneration &+= 1
        let generation = nextGeneration
        state = .capturingScreens(generation: generation)
        return generation
    }

    /// Cancels an active countdown, returning `true` if a countdown was active.
    @discardableResult
    public mutating func cancelCountdown() -> Bool {
        guard state == .countingDown else { return false }
        state = .idle
        return true
    }

    /// Completes an in-flight screen capture for `generation`.
    /// Returns `false` and ignores stale completions whose generation no longer matches.
    @discardableResult
    public mutating func finishCapture(generation: UInt64, succeeded: Bool) -> Bool {
        guard case .capturingScreens(let activeGen) = state, activeGen == generation else {
            return false
        }
        state = succeeded ? .overlayActive : .idle
        return true
    }

    /// Resets the state machine back to `.idle` when the capture overlay finishes or is cancelled.
    public mutating func finishOverlay() {
        state = .idle
    }
}
