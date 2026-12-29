import CoreGraphics
import Foundation
import os

/// What a process captures with ScreenCaptureKit, from `CaptureLog`.
struct Capture: Sendable, Equatable {
    enum Doubt: String, Sendable {
        case stopped
        case filterClosed = "filter_closed"
        case lostLines = "lost_lines"
        case several
        case unattributed
        case unreadable
    }

    /// The filters it has open, oldest first; nil for one whose window or display cannot be read.
    var live: [PresentedSource?] = []
    /// Why there is no `target`; nil also when the process never captured anything.
    var why: Doubt?
    /// A later filter that nobody owns: maybe what the share was moved to.
    var next: PresentedSource?

    /// The one window or display it captures, when there is no doubt about it.
    var target: PresentedSource? { why == nil ? live.first ?? nil : nil }

    /// Something is captured and it cannot be told what, or whether Meet asked for it.
    var isUnclear: Bool { [.several, .unattributed, .unreadable].contains(why) }
}

/// The open captures of every app, from the lines macOS's `replayd` writes in the system log. The text is not
/// documented: a line that is not recognised says nothing, so a new wording leaves no target. Pure: no clock, no I/O.
struct CaptureLog: Sendable, Equatable {
    private struct Filter: Equatable {
        var target: PresentedSource?
        var thread: UInt64
        var at: Date
        /// Its place among all the filters: lines read together have the same time.
        var order: Int
        var stream: String?
        var pid: pid_t?
        /// Its process has captured something else at the same time: the one that is left may be of another site.
        var overlapped = false
    }

    /// By address, the only name the log gives them.
    private var filters: [String: Filter] = [:]
    private var opened = 0
    private var ended: [pid_t: Capture.Doubt] = [:]
    /// The start of a line whose end has not been read yet.
    private var pending = Data()

    /// `meet`: the recorded window. The app's own stream, when it moves to it (`Recorder.follow`), has no owner in the
    /// log either.
    func capture(of pid: pid_t, meet: CGWindowID?, at now: Date) -> Capture {
        let live = filters.values.filter { $0.pid == pid }.sorted { $0.order < $1.order }
        let known = [meet.map(PresentedSource.window), live.last?.target].compactMap(\.self)
        let stray = filters.values.filter { filter in
            filter.pid == nil && filter.order > (live.last?.order ?? 0) && !known.contains { $0 == filter.target }
                && now.timeIntervalSince(filter.at) > Settings.captureOwnerSeconds
        }.max { $0.order < $1.order }
        let why: Capture.Doubt? = switch live.count {
        case 0: ended[pid]
        case 1: live[0].overlapped ? .several : stray != nil ? .unattributed : live[0].target == nil ? .unreadable : nil
        default: .several
        }
        return Capture(live: live.map(\.target), why: why, next: stray?.target)
    }

    /// The output of `log stream --style ndjson`, in pieces of any size.
    mutating func read(_ data: Data, at now: Date) {
        var lines = (pending + data).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        let rest = Data(lines.removeLast())
        for line in lines where !line.isEmpty {
            // Anything else is a notice, like the one for messages that were dropped.
            guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                event["eventType"] as? String == "logEvent"
            else {
                reset()
                continue
            }
            guard let message = event["eventMessage"] as? String, let thread = event["threadID"] as? NSNumber else { continue }
            observe(message, thread: thread.uint64Value, at: now)
        }
        pending = rest
    }

    /// Some lines were not read: nothing that was open is known any more.
    mutating func reset() {
        for case let pid? in filters.values.map(\.pid) { ended[pid] = .lostLines }
        filters = [:]
        pending = Data()
    }

    /// A stream writes its filter, itself and then the process it is for, on one thread within some 50 ms.
    mutating func observe(_ message: String, thread: UInt64, at now: Date) {
        if message.hasPrefix("-[SLContentFilter init"), let address = Self.value("self = ", message) {
            var target: PresentedSource?
            if message.hasPrefix("-[SLContentFilter initWithDesktopIndependentWindow:]") {
                target = Self.number("windowID = ", message).map(PresentedSource.window)
            } else if message.contains("shareAll = YES") {
                target = Self.number("displayID = ", message).map(PresentedSource.display)
            }
            opened += 1
            filters[address] = Filter(target: target, thread: thread, at: now, order: opened)
        } else if message.hasPrefix("-[SLContentStream initWithFilter"), let filter = Self.value(" filter = ", message) {
            filters[filter]?.stream = Self.value("self = ", message)
        } else if let range = message.range(of: "clientProcessPID=") {
            let last = filters.filter {
                $0.value.thread == thread && $0.value.stream != nil && $0.value.pid == nil
                    && now.timeIntervalSince($0.value.at) <= Settings.captureOwnerSeconds
            }.max { $0.value.order < $1.value.order }
            guard let last, let pid = pid_t(message[range.upperBound...].prefix { $0.isNumber }) else { return }
            filters[last.key]?.pid = pid
            let live = filters.filter { $0.value.pid == pid }.keys
            if live.count > 1 { for address in live { filters[address]?.overlapped = true } }
        } else if message.hasPrefix("-[SLContentStream stop:]"), let stream = Self.value("self = ", message) {
            for (address, filter) in filters where filter.stream == stream { close(address, .stopped) }
        } else if message.hasPrefix("-[SLContentFilter dealloc]"), let address = Self.value("self = ", message) {
            close(address, .filterClosed)
        }
    }

    private mutating func close(_ address: String, _ why: Capture.Doubt) {
        if let pid = filters.removeValue(forKey: address)?.pid { ended[pid] = why }
    }

    /// The hexadecimal value after `key`, as written.
    private static func value(_ key: String, _ message: String) -> String? {
        guard let range = message.range(of: key), message[range.upperBound...].hasPrefix("0x") else { return nil }
        return "0x" + message[range.upperBound...].dropFirst(2).prefix { $0.isHexDigit }
    }

    private static func number(_ key: String, _ message: String) -> UInt32? {
        value(key, message).flatMap { UInt32($0.dropFirst(2), radix: 16) }
    }
}

/// Keeps a `CaptureLog` up to date with `log stream`, a child process that lives only while the reader is on. It needs
/// an administrator account and no permission.
final class CaptureLogReader: @unchecked Sendable {
    static let command = [
        "/usr/bin/log", "stream", "--timeout", Settings.captureLogTimeout, "--style", "ndjson", "--predicate",
        #"processImagePath == "/usr/libexec/replayd" AND ((subsystem == "com.apple.SkyLight" AND eventMessage CONTAINS "SLContent") OR eventMessage CONTAINS "clientProcessPID=")"#,
    ]

    /// Called on a background queue when a capture starts or ends.
    var onChange: (@Sendable () -> Void)?

    private let command: [String]
    private let log: EventLog
    private let queue = DispatchQueue(label: "dev.neednerd.meetrecorder.capture-log", qos: .userInitiated)
    /// What the child of `run` has said; each turning on or off is a new run, so an older child is never heard again. The
    /// lock is held just to copy it: the main actor waits for no launch and no parsing.
    private let heard = OSAllocatedUnfairLock(initialState: (run: 0, log: CaptureLog()))

    // Everything below is touched only on `queue`.
    private var child: Process?
    private var run = 0
    private var restarted = false
    private var closed = false

    init(log: EventLog, command: [String] = CaptureLogReader.command) {
        self.log = log
        self.command = command
    }

    func capture(of pid: pid_t, meet: CGWindowID?) -> Capture {
        heard.withLock { $0.log.capture(of: pid, meet: meet, at: Date()) }
    }

    func setOn(_ on: Bool) {
        let run = heard.withLock { heard in
            heard = (heard.run + 1, CaptureLog())
            return heard.run
        }
        queue.async {
            self.run = run
            if on { self.start() } else { self.stop() }
        }
    }

    /// For Quit: the child has been told to end when this returns, and no other one starts.
    func close() {
        queue.sync {
            closed = true
            stop()
        }
    }

    private func start() {
        guard child == nil, !closed else { return }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: command[0])
        child.arguments = Array(command.dropFirst())
        child.standardInput = FileHandle.nullDevice
        // Both in one pipe: a notice of lost lines counts wherever it is written. If the app dies the pipe closes, and
        // the child ends at its next line.
        let pipe = Pipe()
        child.standardOutput = pipe
        child.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.queue.async { [weak self] in self?.read(data, from: child) }
        }
        child.terminationHandler = { [weak self] child in
            self?.queue.async { [weak self] in self?.ended(child) }
        }
        do {
            try child.run()
            self.child = child
            log.emit("capture_log", ["on": true])
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            log.emit("capture_log", ["on": false].merging(error.logInfo) { a, _ in a })
        }
    }

    private func stop() {
        restarted = false
        guard let child else { return }
        self.child = nil
        child.terminate()
        log.emit("capture_log", ["on": false])
    }

    private func read(_ data: Data, from child: Process) {
        guard child === self.child else { return }
        var log = heard.withLock { $0.log }
        let before = log
        log.read(data, at: Date())
        if log != before { hear(log) }
    }

    /// The child ended on its own: it is started again once, and after that nothing is known until the next call.
    private func ended(_ child: Process) {
        guard child === self.child else { return }
        self.child = nil
        var log = heard.withLock { $0.log }
        log.reset()
        self.log.emit("capture_log", ["on": false, "status": Int(child.terminationStatus), "restart": !restarted])
        hear(log)
        guard !restarted else { return }
        restarted = true
        start()
    }

    private func hear(_ log: CaptureLog) {
        let current = heard.withLock { [run] heard in
            if heard.run == run { heard.log = log }
            return heard.run == run
        }
        if current { onChange?() }
    }
}
