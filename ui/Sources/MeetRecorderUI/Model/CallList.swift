import Foundation

/// The two tabs of the popover.
public enum PopoverTab: CaseIterable, Sendable {
    case now
    case recordings
}

/// "Check for updates…" in the popover footer.
public enum UpdateCheck: Equatable, Sendable {
    /// A local build: it has no updater.
    case unavailable
    /// A check is already running.
    case checking
    case ready
}

/// The last finished call, kept on the Now tab. Only this one opens its recap on its own.
public struct LastCall: Codable, Equatable, Sendable {
    public var id: CallID
    public var isOpen: Bool

    public init(id: CallID, isOpen: Bool = true) {
        self.id = id
        self.isOpen = isOpen
    }

    public enum Event: Sendable {
        case callFinished(CallID)
        case recordingStarted
        case launched(ended: Date, now: Date)
        /// `isSettled`: see `RecapModel.isSettled`.
        case popoverOpened(ended: Date, isSettled: Bool, now: Date)
    }

    /// The rule of automatic minimizing. Nil: no call on the Now tab, they are all rows of Recordings.
    public static func next(_ current: LastCall?, on event: Event, calendar: Calendar = .current) -> LastCall? {
        if case .callFinished(let id) = event { return LastCall(id: id) }
        guard var last = current else { return nil }
        switch event {
        case .callFinished, .recordingStarted:
            last.isOpen = false
        case .launched(let ended, let now):
            return calendar.isDate(ended, inSameDayAs: now) ? last : nil
        case .popoverOpened(let ended, let isSettled, let now):
            last.isOpen = last.isOpen && !isSettled
            if !last.isOpen, !calendar.isDate(ended, inSameDayAs: now) { return nil }
        }
        return last
    }
}

/// How the notes run of a call stands, as its row shows it.
public enum NotesRunStatus: Equatable, Sendable {
    case none, running, done, failed
}

/// What a minimized row must still say, one at a time, the most pressing first.
public enum CallAttention: Equatable, Sendable {
    case movingVideo(Double)
    case videoNotMoved
    case videoNotRestored
    case notesRunning
    case notesFailed
    case notesReady
    case interrupted
    case questionNotSent

    /// `seen`: the recap was opened after the recording, or the notes, ended.
    public static func of(
        video: VideoState, saveFailed: Bool, notes: NotesRunStatus, interrupted: Bool, seen: Bool, unsentQuestion: Bool
    ) -> CallAttention? {
        switch video {
        case .moving(let progress): return .movingVideo(progress)
        case .moveFailed: return .videoNotMoved
        case .restoreFailed: return .videoNotRestored
        case .saved where saveFailed: return .videoNotMoved
        case .saved, .notSaved: break
        }
        if notes == .running { return .notesRunning }
        if !seen {
            if notes == .failed { return .notesFailed }
            if notes == .done { return .notesReady }
            if interrupted { return .interrupted }
        }
        return unsentQuestion ? .questionNotSent : nil
    }

    /// It waits for the user: the Recordings tab gets a dot.
    public var needsLook: Bool {
        switch self {
        case .movingVideo, .notesRunning, .questionNotSent: false
        case .videoNotMoved, .videoNotRestored, .notesFailed, .notesReady, .interrupted: true
        }
    }
}
