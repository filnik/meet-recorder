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
    /// The mode of the call in progress, else the default one.
    public var mode: RecordingModeChoice

    public init(activity: Activity, mode: RecordingModeChoice = .normal) {
        self.activity = activity
        self.mode = mode
    }

    /// The drawable label: which mark, the running time, and the VoiceOver text (the same in both modes).
    public var label: MenuBarLabel {
        let normal = mode == .normal
        switch activity {
        case .idle:
            return MenuBarLabel(mark: normal ? .ring : .minus, accessibilityLabel: L10n.text("meet_recorder_waiting_for_meet"))
        case .asking:
            return MenuBarLabel(
                mark: normal ? .askRing : .minus, pulses: normal, accessibilityLabel: L10n.text("meet_recorder_call_detected_record"))
        case .recording(let elapsed):
            let time = Fmt.elapsed(elapsed)
            return MenuBarLabel(
                mark: normal ? .recordDot : .plus, time: normal ? time : nil, accessibilityLabel: L10n.format("meet_recorder_recording", time))
        case .saving:
            return MenuBarLabel(mark: normal ? .spinner : .plus, accessibilityLabel: L10n.text("meet_recorder_saving_final_files"))
        }
    }
}

public struct MenuBarLabel: Equatable, Sendable {
    public enum Mark: Equatable, Sendable {
        /// Normale, idle: a ring in the menu bar's colour.
        case ring
        /// Normale, a call waits for the answer: a red ring with a halo that pulses.
        case askRing
        /// Normale, recording: the ring with a red dot.
        case recordDot
        /// Normale, saving: an arc on a faint ring.
        case spinner
        /// Discreta, idle or asking: a minus in a circle.
        case minus
        /// Discreta, recording or saving: a plus in a circle.
        case plus
    }

    public var mark: Mark
    public var time: String?
    /// The halo of `askRing` pulses (the status item animates it).
    public var pulses: Bool
    public var accessibilityLabel: String

    public init(mark: Mark, time: String? = nil, pulses: Bool = false, accessibilityLabel: String) {
        self.mark = mark
        self.time = time
        self.pulses = pulses
        self.accessibilityLabel = accessibilityLabel
    }
}
