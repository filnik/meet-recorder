import Foundation

/// A window as the detector sees it. `matches`: the title matches the Meet pattern.
public struct CallWindow: Sendable, Equatable {
    public var id: UInt32
    public var title: String
    public var bundle: String
    public var matches: Bool
    public var onScreen: Bool
    public var area: Double

    public init(id: UInt32, title: String, bundle: String, matches: Bool, onScreen: Bool = true, area: Double = 1) {
        self.id = id
        self.title = title
        self.bundle = bundle
        self.matches = matches
        self.onScreen = onScreen
        self.area = area
    }

    public var isChrome: Bool { bundle.hasPrefix(Settings.chromeBundlePrefix) }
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

    public var meetWindows: [CallWindow] { windows.filter { $0.matches && $0.isChrome } }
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
        /// The recorded window stopped showing Meet (another tab, closed): no frames until `meetVisible`.
        case meetHidden
        case meetVisible
    }

    public enum Phase: Sendable, Equatable {
        case idle
        /// In call, waiting for `startAfter` seconds.
        case pending(since: Date)
        /// In call in `.ask` mode, waiting for `accept`; `declined` after "Non registrare", still acceptable.
        case asking(window: CallWindow, declined: Bool)
        case recording(window: UInt32, since: Date)
    }

    public let startAfter: TimeInterval
    public let stopAfter: TimeInterval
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

    public init(
        mode: RecordingStart = .ask, startAfter: TimeInterval = Settings.startAfterSeconds,
        stopAfter: TimeInterval = Settings.stopAfterSeconds
    ) {
        self.mode = mode
        self.startAfter = startAfter
        self.stopAfter = stopAfter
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
            guard now.timeIntervalSince(since) >= startAfter, let window = Self.pick(snapshot.meetWindows) else {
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
            if let same = candidates.first(where: { $0.id == window.id && $0.title == window.title }) {
                phase = .asking(window: same, declined: declined)
                return []
            }
            // Another window, or the same one on another meeting: the answer given (or not) was for the old call.
            let next = Self.pick(candidates) ?? window
            phase = .asking(window: next, declined: false)
            outSince = nil
            return [.askWithdrawn, .ask(next)]

        case .recording(let id, _):
            var events: [Event] = []
            let visible = snapshot.windows.contains { $0.id == id && $0.matches }
            if visible != meetVisible {
                meetVisible = visible
                events.append(visible ? .meetVisible : .meetHidden)
            }
            if inCall || keepAlive(snapshot) {
                outSince = nil
            } else if outSince == nil {
                outSince = now
            }
            if let since = outSince, now.timeIntervalSince(since) >= stopAfter {
                events.append(.stop(.callEnded))
                finish(failed: false)
            }
            return events
        }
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
        meetVisible = true
        outSince = nil
        return [.start(window)]
    }

    private mutating func finish(failed: Bool) {
        phase = .idle
        outSince = nil
        meetVisible = true
        failuresInRow = failed ? failuresInRow + 1 : 0
        if !failed { consented = false }
    }

    /// Chrome first, then on screen, then the largest.
    static func pick(_ windows: [CallWindow]) -> CallWindow? {
        windows.max { a, b in
            (a.isChrome ? 1 : 0, a.onScreen ? 1 : 0, a.area) < (b.isChrome ? 1 : 0, b.onScreen ? 1 : 0, b.area)
        }
    }
}
