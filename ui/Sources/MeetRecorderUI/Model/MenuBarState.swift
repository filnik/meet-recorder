import Foundation

/// What the menu bar item reflects.
public struct MenuBarState: Equatable, Sendable {
    public enum Activity: Equatable, Sendable {
        case idle
        /// A call found, waiting for "Registra" or "Non registrare".
        case asking
        case recording(elapsed: TimeInterval)
        /// Saving the last files after the stop (a few seconds).
        case saving
    }

    public var activity: Activity
    /// Calls waiting for a decision.
    public var pending: Int

    public init(activity: Activity, pending: Int = 0) {
        self.activity = activity
        self.pending = pending
    }

    /// The drawable label: which mark, the running time, the badge, and the VoiceOver text.
    public var label: MenuBarLabel {
        let badge = pending > 0 ? pending : nil
        let pendingText = pending == 0 ? "" : ", \(pending) call da decidere"
        switch activity {
        case .idle:
            return MenuBarLabel(mark: .idle, time: nil, badge: badge, accessibilityLabel: "Meet Recorder, in attesa di Meet" + pendingText)
        case .asking:
            return MenuBarLabel(mark: .asking, time: nil, badge: badge, accessibilityLabel: "Meet Recorder, call rilevata, registrare?" + pendingText)
        case .recording(let elapsed):
            let time = Fmt.elapsed(elapsed)
            return MenuBarLabel(mark: .recording, time: time, badge: badge, accessibilityLabel: "Meet Recorder, registrazione \(time)" + pendingText)
        case .saving:
            return MenuBarLabel(mark: .saving, time: nil, badge: badge, accessibilityLabel: "Meet Recorder, salvo gli ultimi file" + pendingText)
        }
    }
}

public struct MenuBarLabel: Equatable, Sendable {
    public enum Mark: Equatable, Sendable {
        /// A minus in a circle.
        case idle
        /// A plus in a circle outline: a call waits for the answer.
        case asking
        /// A plus cut out of a filled disc.
        case recording
        /// A spinning arc around a small minus.
        case saving
    }

    public var mark: Mark
    public var time: String?
    public var badge: Int?
    public var accessibilityLabel: String
}
