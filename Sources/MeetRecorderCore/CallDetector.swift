import Foundation

/// A window as the detector sees it. `matches`: the title matches the Meet pattern.
public struct CallWindow: Sendable, Equatable {
    public enum Role: Sendable, Equatable {
        case page
        /// Chrome's "meet.google.com is sharing your screen", up for as long as the share is.
        case sharingBar
        /// Chrome's "Choose what to share with meet.google.com".
        case sharingDialog
    }

    public var id: UInt32
    public var title: String
    public var bundle: String
    public var matches: Bool
    public var onScreen: Bool
    public var area: Double
    public var role: Role

    public init(
        id: UInt32, title: String, bundle: String, matches: Bool, onScreen: Bool = true,
        area: Double = Settings.smallWindowArea, role: Role = .page
    ) {
        self.id = id
        self.title = title
        self.bundle = bundle
        self.matches = matches
        self.onScreen = onScreen
        self.area = area
        self.role = role
    }

    public var isChrome: Bool { bundle.hasPrefix(Settings.chromeBundlePrefix) }

    /// Shows a meeting, not Meet's home page.
    public var isMeeting: Bool {
        let title = MeetTitle(title)
        return matches && role == .page && (title.code != nil || title.name?.hasPrefix(Presenting.host) == false)
    }

    /// Too small to be a browser window: Meet's picture-in-picture.
    public var isSmall: Bool { area < Settings.smallWindowArea }
}

/// One look at the system: the candidate windows and whether a Chrome process holds audio input and output.
public struct CallSnapshot: Sendable, Equatable {
    public var windows: [CallWindow]
    public var chromeInput: Bool
    public var chromeOutput: Bool

    public init(windows: [CallWindow], chromeInput: Bool, chromeOutput: Bool = false) {
        self.windows = windows
        self.chromeInput = chromeInput
        self.chromeOutput = chromeOutput
    }

    public var meetWindows: [CallWindow] { windows.filter { $0.matches && $0.isChrome && $0.role == .page } }
    public var inCall: Bool { !meetWindows.isEmpty && chromeInput }
}

/// Decides when a call starts and ends, from snapshots and the time they were taken. Pure: no clock, no I/O.
/// In `.ask` mode a call found is a question (`ask`) and nothing is recorded until `accept`.
public struct CallDetector: Sendable {
    public enum StopReason: String, Sendable, Equatable {
        case callEnded = "call ended"
        case manual
        case discarded
    }

    public enum Event: Sendable, Equatable {
        case start(CallWindow)
        /// In call in `.ask` mode: the user decides whether to record.
        case ask(CallWindow)
        /// The call asked about ended without a "Registra".
        case askWithdrawn
        case stop(StopReason)
        /// Out of call while recording: "La call sembra finita", the recording goes on until an answer or the timeout.
        case askEnd
        /// The call came back before an answer to `askEnd`.
        case endWithdrawn
        /// The recorded window stopped showing Meet (another tab, closed): no frames until `meetVisible`.
        case meetHidden
        case meetVisible
        /// The recorded window no longer shows the meeting and this one does: its tab was moved into another window.
        case moved(CallWindow)
    }

    public enum Phase: Sendable, Equatable {
        case idle
        /// In call, waiting for `askAfter` (to ask) or `startAfter` (to record) seconds.
        case pending(since: Date)
        /// In call in `.ask` mode, waiting for `accept`; `declined` after "Non registrare", still acceptable.
        case asking(window: CallWindow, declined: Bool)
        case recording(window: UInt32, since: Date)
    }

    public let startAfter: TimeInterval
    /// The question costs nothing, so it comes sooner than a recording that starts on its own.
    public let askAfter: TimeInterval
    /// Out of call for this long before a question asked about is withdrawn, or a suppression ends.
    public let stopAfter: TimeInterval
    /// Out of call for this long while recording before "La call sembra finita" is asked.
    public let endAskAfter: TimeInterval
    /// With `autoClose`, the end question closes the recording after this long without an answer.
    public let endCloseAfter: TimeInterval
    /// Without `autoClose`, or after "Continua a registrare", the longest a recording goes on with no call and no answer.
    public let endCapAfter: TimeInterval
    /// "Chiudi da sola dopo 10 secondi" in Settings.
    public var autoClose = true
    /// When "La call sembra finita" was asked, while it waits for an answer.
    public private(set) var endAskedAt: Date?
    /// "Continua a registrare" was the answer: no new question until the call comes back, or `endCapAfter`.
    private var endContinued = false
    /// Read when the in-call delay is over, so a change applies from the next call.
    public var mode: RecordingStart
    public private(set) var phase: Phase = .idle
    public private(set) var meetVisible = true
    public private(set) var failuresInRow = 0
    /// After a manual stop or too many failures, no new recording until the call has been over for `stopAfter`.
    public private(set) var suppressed = false
    private var outSince: Date?
    /// "Registra" was given for this call: a retry after a failure does not ask again.
    private var consented = false
    /// The meeting being recorded, nil while its window has shown only Meet's home page.
    private var meeting: MeetingKey?

    public init(
        mode: RecordingStart = .ask, startAfter: TimeInterval = Settings.startAfterSeconds,
        askAfter: TimeInterval = Settings.askAfterSeconds, stopAfter: TimeInterval = Settings.stopAfterSeconds,
        endAskAfter: TimeInterval = Settings.endAskAfterSeconds, endCloseAfter: TimeInterval = Settings.endCloseAfterSeconds,
        endCapAfter: TimeInterval = Settings.endCapSeconds
    ) {
        self.mode = mode
        self.startAfter = startAfter
        self.askAfter = askAfter
        self.stopAfter = stopAfter
        self.endAskAfter = endAskAfter
        self.endCloseAfter = endCloseAfter
        self.endCapAfter = endCapAfter
    }

    /// Seconds until the end question closes the recording on its own (0 when due), nil when no question is up.
    public func endRemaining(at now: Date) -> TimeInterval? {
        guard let asked = endAskedAt else { return nil }
        return max(0, (autoClose ? endCloseAfter : endCapAfter) - now.timeIntervalSince(asked))
    }

    /// When the end question closes the recording, for its countdown; nil without one, or with `autoClose` off.
    public var endClosesAt: Date? {
        autoClose ? endAskedAt?.addingTimeInterval(endCloseAfter) : nil
    }

    private var inCallDelay: TimeInterval { mode == .ask && !consented ? askAfter : startAfter }

    /// Seconds until a pending call is due for a decision (0 when due), nil when nothing is pending.
    public func pendingRemaining(at now: Date) -> TimeInterval? {
        guard case .pending(let since) = phase else { return nil }
        return max(0, inCallDelay - now.timeIntervalSince(since))
    }

    public var isAsking: Bool {
        if case .asking = phase { return true }
        return false
    }

    public var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    public var recordedWindow: UInt32? {
        if case .recording(let window, _) = phase { return window }
        return nil
    }

    /// Keep recording while the recorded window exists and Chrome holds the input, even when its title no longer
    /// matches (the user switched tab): the spike's `keep_alive`.
    public func keepAlive(_ snapshot: CallSnapshot) -> Bool {
        guard let id = recordedWindow else { return false }
        return snapshot.chromeInput && snapshot.windows.contains { $0.id == id }
    }

    public mutating func observe(_ snapshot: CallSnapshot, at now: Date) -> [Event] {
        let inCall = snapshot.inCall
        switch phase {
        case .idle, .pending:
            if suppressed {
                if inCall {
                    outSince = nil
                } else if outSince == nil {
                    outSince = now
                } else if let since = outSince, now.timeIntervalSince(since) >= stopAfter {
                    suppressed = false
                    failuresInRow = 0
                    outSince = nil
                    consented = false
                }
                phase = .idle
                return []
            }
            guard inCall else {
                phase = .idle
                consented = false
                return []
            }
            let since: Date
            if case .pending(let start) = phase { since = start } else { since = now }
            guard now.timeIntervalSince(since) >= inCallDelay, let window = Self.pick(snapshot.meetWindows) else {
                phase = .pending(since: since)
                return []
            }
            if mode == .ask && !consented {
                phase = .asking(window: window, declined: false)
                outSince = nil
                return [.ask(window)]
            }
            return begin(window, at: now)

        case .asking(let window, let declined):
            // Like `keepAlive`: switching tab during the question does not withdraw it.
            let alive = inCall || snapshot.chromeInput && snapshot.windows.contains { $0.id == window.id }
            if alive {
                outSince = nil
            } else if outSince == nil {
                outSince = now
            }
            if let since = outSince, now.timeIntervalSince(since) >= stopAfter {
                phase = .idle
                outSince = nil
                consented = false
                return [.askWithdrawn]
            }
            let candidates = snapshot.meetWindows
            guard !candidates.isEmpty else { return [] }
            if let same = candidates.first(where: { $0.id == window.id && $0.title == window.title }),
                same.isMeeting || Self.meeting(in: snapshot) == nil {
                phase = .asking(window: same, declined: declined)
                return []
            }
            // Another window, or the same one on another meeting: the answer given (or not) was for the old call.
            let next = Self.pick(candidates) ?? window
            phase = .asking(window: next, declined: false)
            outSince = nil
            return [.askWithdrawn, .ask(next)]

        case .recording(let id, let start):
            var events: [Event] = []
            let shown = snapshot.windows.first { $0.id == id && $0.isMeeting }
            let key = shown.flatMap { MeetingKey(MeetTitle($0.title)) }
            // With another title the window may still show the recorded meeting, by name instead of by code, unless another
            // window has that meeting.
            let changed = shown == nil || meeting != nil && key != meeting
            if let next = changed ? Self.meeting(in: snapshot, like: meeting) : nil {
                if inCall {
                    meeting = MeetingKey(MeetTitle(next.title))
                    phase = .recording(window: next.id, since: start)
                    events.append(.moved(next))
                }
            } else if shown != nil {
                meeting = key
            }
            let recorded = recordedWindow
            let visible = snapshot.windows.contains { $0.id == recorded && $0.matches }
            if visible != meetVisible {
                meetVisible = visible
                events.append(visible ? .meetVisible : .meetHidden)
            }
            if inCall || keepAlive(snapshot) {
                outSince = nil
                endContinued = false
                if endAskedAt != nil {
                    endAskedAt = nil
                    events.append(.endWithdrawn)
                }
                return events
            }
            let since = outSince ?? now
            outSince = since
            if let asked = endAskedAt {
                if now.timeIntervalSince(asked) >= (autoClose ? endCloseAfter : endCapAfter) {
                    events.append(.stop(.callEnded))
                    finish(failed: false)
                }
            } else if now.timeIntervalSince(since) >= (endContinued ? endCapAfter : endAskAfter) {
                endAskedAt = now
                endContinued = false
                events.append(.askEnd)
            }
            return events
        }
    }

    /// "Chiudi ora" on the end question: the recording ends like a call that ended.
    public mutating func closeAfterEnd() -> [Event] {
        guard isRecording, endAskedAt != nil else { return [] }
        finish(failed: false)
        return [.stop(.callEnded)]
    }

    /// "Continua a registrare": the question goes away and comes back only when the call returns and ends again, or
    /// after `endCapAfter` more with no call.
    public mutating func continueAfterEnd(at now: Date) {
        guard isRecording, endAskedAt != nil else { return }
        endAskedAt = nil
        endContinued = true
        outSince = now
    }

    /// The capture of the recorded window died (the window closed, or the stream stopped). With the call already seen
    /// over (out of call, the end question up or answered) or no call in a fresh look (`inCallNow`), that is how the
    /// call ended: true, and the recording is over. Otherwise false: the caller reports an interruption.
    public mutating func captureLost(inCallNow: Bool) -> Bool {
        guard isRecording, outSince != nil || endAskedAt != nil || !inCallNow else { return false }
        finish(failed: false)
        return true
    }

    /// "Registra" on the question, also after "Non registrare": the recording starts as in `.automatic` mode.
    public mutating func accept(at now: Date) -> [Event] {
        guard case .asking(let window, _) = phase else { return [] }
        consented = true
        return begin(window, at: now)
    }

    /// "Non registrare": nothing is recorded, and the question stays open for a late `accept` until the call ends.
    public mutating func decline() {
        guard case .asking(let window, _) = phase else { return }
        phase = .asking(window: window, declined: true)
    }

    /// The menu's Stop ("Ferma") or "Ferma e scarta". The call goes on without a new recording.
    public mutating func stopManually(discard: Bool = false) -> [Event] {
        guard isRecording else { return [] }
        finish(failed: false)
        suppressed = true
        return [.stop(discard ? .discarded : .manual)]
    }

    /// The recorder stopped on its own. `retry`: an error a new recording may get past (the stream stopped), as
    /// opposed to one that will repeat (permission denied, disk full). Retries start a new folder after `startAfter`.
    public mutating func recordingFailed(retry: Bool) {
        guard isRecording else { return }
        finish(failed: true)
        if !retry || failuresInRow >= Settings.maxFailuresInRow { suppressed = true }
    }

    /// Meet visible is assumed: a window that no longer shows Meet sends `meetHidden` at the next snapshot.
    private mutating func begin(_ window: CallWindow, at now: Date) -> [Event] {
        phase = .recording(window: window.id, since: now)
        meeting = window.isMeeting ? MeetingKey(MeetTitle(window.title)) : nil
        meetVisible = true
        outSince = nil
        endAskedAt = nil
        endContinued = false
        return [.start(window)]
    }

    private mutating func finish(failed: Bool) {
        phase = .idle
        outSince = nil
        endAskedAt = nil
        endContinued = false
        meetVisible = true
        failuresInRow = failed ? failuresInRow + 1 : 0
        if !failed { consented = false }
    }

    /// Chrome first, then a meeting before Meet's home page and picture-in-picture, then on screen, then the largest.
    static func pick(_ windows: [CallWindow]) -> CallWindow? {
        func rank(_ window: CallWindow) -> (Int, Int, Int, Int, Double) {
            (window.isChrome ? 1 : 0, window.isMeeting ? 1 : 0, window.isSmall ? 0 : 1, window.onScreen ? 1 : 0, window.area)
        }
        return windows.max { rank($0) < rank($1) }
    }

    /// The browser window that shows the meeting `key` (any meeting without one); picture-in-picture does not count.
    static func meeting(in snapshot: CallSnapshot, like key: MeetingKey? = nil) -> CallWindow? {
        pick(snapshot.meetWindows.filter { window in
            guard window.isMeeting, !window.isSmall else { return false }
            return key == nil || MeetingKey(MeetTitle(window.title)) == key
        })
    }
}
