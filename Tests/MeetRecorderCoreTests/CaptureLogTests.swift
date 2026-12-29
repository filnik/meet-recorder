import Foundation
import Testing
@testable import MeetRecorderCore

/// What `replayd` writes in the system log, in the wording of macOS 27.3 with made-up numbers.
struct CaptureLogTests {
    let chrome: pid_t = 500
    let app: pid_t = 600
    let meet: UInt32 = 7
    let start = Date(timeIntervalSinceReferenceDate: 0)

    static let display = "-[SLContentFilter initWithDisplay:shareAll:includedWindows:]: self = %@, displayID = 0x00000004, "
        + "shareAll = YES\nincludedWindows = <private>"

    func window(_ hex: String) -> String {
        "-[SLContentFilter initWithDesktopIndependentWindow:]: self = %@, windowID = \(hex)"
    }

    /// The lines of a stream that starts: its filter `0xa…`, itself `0xb…` and the process it is for.
    func opens(_ filter: String, _ n: Int, pid: pid_t, thread: Int = 1) -> String {
        let initStream = "-[SLContentStream initWithFilter:properties:queue:handler:error:]: self = 0xb\(n), "
        return [
            filter.replacingOccurrences(of: "%@", with: "0xa\(n)"), initStream + "properties = <private>",
            initStream + "stream = 0xc\(n), filter = 0xa\(n), property = 0xd1, queue = 0xd2, handler = 0xd3",
            " [INFO] -[SCCaptureSession hasScreenCaptureBackgroundMode:]:1332 clientProcessPID=\(pid) hasScreenCapture=0",
            "-[SLContentStream start:]: self = 0xb\(n)",
        ].map { line($0, thread: thread) }.joined()
    }

    func stops(_ n: Int) -> String { line("-[SLContentStream stop:]: self = 0xb\(n)", thread: 9) }
    func closes(_ n: Int) -> String { line("-[SLContentFilter dealloc]: self = 0xa\(n)", thread: 9) }
    /// A filter without a stream: a screenshot, or the new content of a stream that is already running.
    func filter(_ text: String, _ n: Int) -> String {
        line(text.replacingOccurrences(of: "%@", with: "0xa\(n)"), thread: 3)
    }

    func line(_ message: String, thread: Int) -> String {
        JSON.line(["eventType": "logEvent", "eventMessage": message, "threadID": thread]) + "\n"
    }

    /// Reads `pieces`, 10 ms apart.
    func log(_ pieces: String...) -> CaptureLog {
        var log = CaptureLog()
        for (index, piece) in pieces.enumerated() {
            log.read(Data(piece.utf8), at: start.addingTimeInterval(Double(index) / 100))
        }
        return log
    }

    func capture(_ log: CaptureLog, of pid: pid_t? = nil, after seconds: Double = 1) -> Capture {
        log.capture(of: pid ?? chrome, meet: meet, at: start.addingTimeInterval(seconds))
    }

    @Test func `a window captured by Chrome is its target and ends when the stream stops`() {
        let sharing = log(opens(window("0x4d2"), 1, pid: chrome))
        #expect(capture(sharing) == Capture(live: [.window(1234)]))
        #expect(capture(sharing).target == .window(1234))
        let over = log(opens(window("0x4d2"), 1, pid: chrome), stops(1), closes(1))
        #expect(capture(over) == Capture(why: .stopped))
    }

    @Test func `a screen share restarted at once keeps the display`() {
        let restarted = log(
            opens(Self.display, 1, pid: chrome), stops(1), closes(1), opens(Self.display, 2, pid: chrome, thread: 2))
        #expect(capture(restarted).target == .display(4))
    }

    @Test func `the app's own streams are never Chrome's target`() {
        let own = log(opens(window("0x7"), 1, pid: app))
        #expect(capture(own) == Capture())
        #expect(capture(own, of: app).target == .window(7))
        // Chrome's window, the app's stream on it, and the app's Meet stream moved to another window.
        let both = log(
            opens(window("0x4d2"), 1, pid: chrome), opens(window("0x4d2"), 2, pid: app), filter(window("0x7"), 3))
        #expect(capture(both, after: 60).target == .window(1234))
    }

    @Test func `the owner is taken from the thread of its own stream`() {
        let first = opens(window("0x4d2"), 1, pid: chrome, thread: 1).split(separator: "\n").map { $0 + "\n" }
        let second = opens(window("0x4d3"), 2, pid: app, thread: 2).split(separator: "\n").map { $0 + "\n" }
        let mixed = log(zip(first, second).map { String($0 + $1) }.joined())
        #expect(capture(mixed).target == .window(1234) && capture(mixed, of: app).target == .window(1235))
    }

    @Test func `a filter closed during a share leaves no target and the new one is only noted`() {
        let changed = log(opens(window("0x4d2"), 1, pid: chrome), filter(window("0x4d3"), 2), closes(1))
        #expect(capture(changed) == Capture(why: .filterClosed))
        #expect(capture(changed, after: 3) == Capture(why: .filterClosed, next: .window(1235)))
    }

    @Test func `a later filter without an owner that stays open leaves no target`() {
        let doubt = log(opens(window("0x4d2"), 1, pid: chrome), filter(window("0x4d3"), 2))
        #expect(capture(doubt).target == .window(1234))
        #expect(capture(doubt, after: 3) == Capture(live: [.window(1234)], why: .unattributed, next: .window(1235)))
        let older = log(filter(window("0x4d3"), 2), opens(window("0x4d2"), 1, pid: chrome))
        #expect(capture(older, after: 3).target == .window(1234))
    }

    @Test func `two windows captured together leave no target`() {
        let two = log(opens(window("0x4d2"), 1, pid: chrome), opens(window("0x4d3"), 2, pid: chrome))
        #expect(capture(two) == Capture(live: [.window(1234), .window(1235)], why: .several))
        // The one that is left may be another site's, until it is captured again on its own.
        let over = opens(window("0x4d2"), 1, pid: chrome) + opens(window("0x4d3"), 2, pid: chrome) + stops(1) + closes(1)
        #expect(capture(log(over)) == Capture(live: [.window(1235)], why: .several))
        #expect(capture(log(over, stops(2), closes(2), opens(window("0x4d3"), 3, pid: chrome))).target == .window(1235))
    }

    @Test func `filters read together keep the order they were written in`() {
        let sharing = opens(window("0x4d2"), 1, pid: chrome)
        #expect(capture(log(sharing + filter(window("0x4d3"), 2)), after: 3)
            == Capture(live: [.window(1234)], why: .unattributed, next: .window(1235)))
        #expect(capture(log(filter(window("0x4d3"), 2) + sharing), after: 3).target == .window(1234))
    }

    @Test func `the process goes to the last of two streams of its thread and only within two seconds`() {
        // Filter, properties, stream, process, start.
        let first = opens(window("0x4d2"), 1, pid: chrome).split(separator: "\n").map { $0 + "\n" }
        let second = opens(window("0x4d3"), 2, pid: chrome).split(separator: "\n").map { $0 + "\n" }
        #expect(capture(log((first[0..<3] + second[0..<4]).joined()), after: 3) == Capture(live: [.window(1235)]))
        for (seconds, live) in [(1.9, [PresentedSource.window(1234)]), (2.1, [])] {
            var log = log(first[0..<3].joined())
            log.read(Data(String(first[3]).utf8), at: start.addingTimeInterval(seconds))
            #expect(capture(log, after: seconds).live == live)
        }
    }

    /// Chrome captures what is shared, stops and captures it again within some 150 ms, and shows the bar meanwhile.
    @Test func `a share that starts as Chrome does is proven whenever its bar is read`() {
        let bar = CallWindow(
            id: 90, title: "meet.google.com is sharing a window.", bundle: "com.google.Chrome", matches: true, role: .sharingBar)
        for (filter, shown) in [(window("0x4d2"), PresentedSource.window(1234)), (Self.display, .display(4))] {
            let lines = (opens(filter, 1, pid: chrome) + stops(1) + closes(1) + opens(filter, 2, pid: chrome, thread: 2))
                .split(separator: "\n").map { $0 + "\n" }
            for reading in 0...lines.count {
                var log = CaptureLog()
                var presenting = Presenting()
                var source: PresentedSource?
                for (index, line) in (lines + [""]).enumerated() {
                    if index == reading { _ = presenting.observe(CallSnapshot(windows: [bar], chromeInput: true)) }
                    log.read(Data(line.utf8), at: start.addingTimeInterval(Double(index) / 100))
                    source = presenting.source(capture(log), meet: meet)
                    #expect(source == nil || source == shown)
                }
                #expect(source == shown, "bar read before line \(reading)")
            }
        }
    }

    /// The display is a guess while the log is silent, and the proof takes its place whenever the bar is read.
    @Test func `a screen share leaves the guess for the display the log names`() {
        let bar = CallWindow(
            id: 90, title: "meet.google.com is sharing your screen.", bundle: "com.google.Chrome", matches: true, role: .sharingBar)
        let lines = (opens(Self.display, 1, pid: chrome) + stops(1) + closes(1) + opens(Self.display, 2, pid: chrome, thread: 2))
            .split(separator: "\n").map { $0 + "\n" }
        for reading in 0...lines.count {
            var log = CaptureLog()
            var presenting = Presenting()
            var sources: [PresentedSource?] = []
            for (index, line) in (lines + [""]).enumerated() {
                if index == reading {
                    _ = presenting.observe(CallSnapshot(windows: [bar], chromeInput: true))
                    presenting.guess = 1
                }
                log.read(Data(line.utf8), at: start.addingTimeInterval(Double(index) / 100))
                sources.append(presenting.source(capture(log), meet: meet))
            }
            #expect(sources.last == .display(4), "bar read before line \(reading)")
            let proven = sources.firstIndex(of: .display(4)) ?? sources.endIndex
            #expect(!sources[proven...].contains(.display(1)), "bar read before line \(reading)")
        }
    }

    @Test func `a screenshot by another app changes nothing`() {
        let shot = log(opens(window("0x4d2"), 1, pid: chrome), filter(Self.display, 2), closes(2))
        #expect(capture(shot, after: 60) == Capture(live: [.window(1234)]))
    }

    @Test func `a hidden window id and a part of a display and unknown messages leave no target`() {
        #expect(capture(log(opens(window("<private>"), 1, pid: chrome))) == Capture(live: [nil], why: .unreadable))
        let part = Self.display.replacingOccurrences(of: "shareAll = YES", with: "shareAll = NO")
        #expect(capture(log(opens(part, 1, pid: chrome))) == Capture(live: [nil], why: .unreadable))
        #expect(capture(log(line("-[SLContentFilter setWindow:]: self = 0xa1, windowID = 0x4d2", thread: 1))) == Capture())
    }

    @Test func `lost lines leave no target until the next capture`() {
        let notice = "=== Messages dropped during live streaming (use `log show` to see what they were)\n"
        for lost in [notice, #"{"eventType":"lossEvent"}"# + "\n"] {
            let sharing = opens(window("0x4d2"), 1, pid: chrome)
            #expect(capture(log(sharing, lost)) == Capture(why: .lostLines))
            #expect(capture(log(sharing, lost, opens(window("0x4d3"), 2, pid: chrome))).target == .window(1235))
        }
    }

    @Test func `a line split between two reads is read once`() {
        let text = "Filtering the log data using \"…\"\n" + opens(window("0x4d2"), 1, pid: chrome)
        for cut in stride(from: 0, through: text.utf8.count, by: 7) {
            var log = CaptureLog()
            log.read(Data(text.utf8.prefix(cut)), at: start)
            log.read(Data(text.utf8.dropFirst(cut)), at: start)
            #expect(capture(log) == Capture(live: [.window(1234)]))
        }
    }

    // MARK: The child process

    /// A child that writes its process ID in `file`, one line for each start, and then runs `command`.
    private func reader(_ file: URL, _ command: String) -> CaptureLogReader {
        CaptureLogReader(
            log: EventLog(directory: file.deletingLastPathComponent()),
            command: ["/bin/sh", "-c", "echo $$ >> '\(file.path)'; \(command)"])
    }

    private func children(_ file: URL) -> [pid_t] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { pid_t($0) }
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(25)) }
    }

    @Test func `the child ends when the reader is turned off and at quit and none starts after`() async throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let file = dir.appendingPathComponent("children")
        let reader = reader(file, "exec sleep 60")
        reader.setOn(true)
        try await wait { children(file).count == 1 }
        reader.setOn(false)
        try await wait { children(file).allSatisfy { kill($0, 0) != 0 } }
        #expect(children(file).count == 1 && children(file).allSatisfy { kill($0, 0) != 0 })
        reader.setOn(true)
        try await wait { children(file).count == 2 }
        reader.close()
        reader.setOn(true)
        try await wait { children(file).allSatisfy { kill($0, 0) != 0 } }
        #expect(children(file).count == 2 && children(file).allSatisfy { kill($0, 0) != 0 })
    }

    @Test func `a child that ends on its own is started again once and what it said is forgotten`() async throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let file = dir.appendingPathComponent("children")
        let lines = dir.appendingPathComponent("lines")
        try Data(opens(window("0x4d2"), 1, pid: chrome).utf8).write(to: lines)
        let reader = reader(file, "cat '\(lines.path)'; sleep 0.3")
        let seen = Seen()
        reader.onChange = { [weak reader, chrome] in
            if let reader { seen.add(reader.capture(of: chrome, meet: nil)) }
        }
        reader.setOn(true)
        try await wait { seen.all.count == 4 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(children(file).count == 2)
        #expect(seen.all == [
            Capture(live: [.window(1234)]), Capture(why: .lostLines), Capture(live: [.window(1234)]), Capture(why: .lostLines),
        ])
    }

    @Test func `what an earlier child said is gone as soon as the reader is turned off or on`() async throws {
        let dir = try temporaryDirectory()
        defer { cleanup(dir) }
        let file = dir.appendingPathComponent("children")
        let lines = dir.appendingPathComponent("lines")
        try Data(opens(window("0x4d2"), 1, pid: chrome).utf8).write(to: lines)
        // The first child never stops writing, the second one is silent.
        let reader = reader(
            file, "[ $(wc -l < '\(file.path)') -gt 1 ] && exec sleep 60; while cat '\(lines.path)'; do sleep 0.01; done")
        reader.setOn(true)
        try await wait { reader.capture(of: chrome, meet: nil).target == .window(1234) }
        #expect(reader.capture(of: chrome, meet: nil).target == .window(1234))
        reader.setOn(false)
        #expect(reader.capture(of: chrome, meet: nil) == Capture())
        reader.setOn(true)
        for _ in 0..<40 {
            #expect(reader.capture(of: chrome, meet: nil) == Capture())
            try await Task.sleep(for: .milliseconds(5))
        }
        try await wait { children(file).count == 2 }
        #expect(children(file).count == 2)
        reader.close()
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var captures: [Capture] = []
        var all: [Capture] { lock.withLock { captures } }
        func add(_ capture: Capture) { lock.withLock { captures.append(capture) } }
    }
}
