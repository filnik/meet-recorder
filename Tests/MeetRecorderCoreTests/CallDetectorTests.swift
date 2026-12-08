import Foundation
import Testing
@testable import MeetRecorderCore

/// The "in call" state machine, fed snapshots every 2 seconds of a fake clock.
struct CallDetectorTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let meet = CallWindow(id: 7, title: "Meet - Weekly sync", bundle: "com.google.Chrome", matches: true)
    let otherTab = CallWindow(id: 7, title: "Inbox - Gmail", bundle: "com.google.Chrome", matches: false)

    func inCall(_ windows: [CallWindow]? = nil, input: Bool = true) -> CallSnapshot {
        CallSnapshot(windows: windows ?? [meet], chromeInput: input)
    }

    /// Feeds `snapshot` from `from` to `to` seconds every 2 s; returns the events with their time.
    func run(_ detector: inout CallDetector, _ snapshot: CallSnapshot, from: Double, to: Double) -> [(Double, CallDetector.Event)] {
        var events: [(Double, CallDetector.Event)] = []
        for t in stride(from: from, through: to, by: 2) {
            events += detector.observe(snapshot, at: t0.addingTimeInterval(t)).map { (t, $0) }
        }
        return events
    }

    @Test func `starts after five seconds in call and not before`() {
        var detector = CallDetector()
        let events = run(&detector, inCall(), from: 0, to: 10)
        #expect(events.count == 1)
        #expect(events.first?.0 == 6)
        #expect(events.first?.1 == .start(meet))
        #expect(detector.recordedWindow == 7)
    }

    @Test func `needs both a Meet window of Chrome and Chrome holding the input`() {
        var detector = CallDetector()
        let safari = CallWindow(id: 9, title: "Meet - Weekly sync", bundle: "com.apple.Safari", matches: true)
        #expect(run(&detector, inCall(input: false), from: 0, to: 30).isEmpty)
        #expect(run(&detector, inCall([safari]), from: 32, to: 60).isEmpty)
        #expect(run(&detector, inCall([otherTab]), from: 62, to: 90).isEmpty)
        #expect(detector.phase == .idle)
    }

    @Test func `stops after twenty seconds out of call and not before`() {
        var detector = CallDetector()
        _ = run(&detector, inCall(), from: 0, to: 6)
        let left = CallSnapshot(windows: [meet], chromeInput: false)
        let events = run(&detector, left, from: 8, to: 40)
        #expect(events.count == 1)
        #expect(events.first?.0 == 28)
        #expect(events.first?.1 == .stop(.callEnded))
        #expect(detector.phase == .idle)
    }

    @Test func `a short drop out of the call does not stop the recording`() {
        var detector = CallDetector()
        _ = run(&detector, inCall(), from: 0, to: 6)
        let drop = run(&detector, CallSnapshot(windows: [meet], chromeInput: false), from: 8, to: 20)
        let back = run(&detector, inCall(), from: 22, to: 60)
        #expect(drop.isEmpty && back.isEmpty)
        #expect(detector.isRecording)
    }

    @Test func `keeps recording on another tab while Chrome holds the input and marks Meet hidden and visible`() {
        var detector = CallDetector()
        _ = run(&detector, inCall(), from: 0, to: 6)
        let away = run(&detector, inCall([otherTab]), from: 8, to: 60)
        let back = run(&detector, inCall(), from: 62, to: 64)
        #expect(away.map(\.1) == [.meetHidden])
        #expect(back.map(\.1) == [.meetVisible])
        #expect(detector.isRecording)
    }

    @Test func `stops twenty seconds after the recorded window closes and the input is released`() {
        var detector = CallDetector()
        _ = run(&detector, inCall(), from: 0, to: 6)
        let events = run(&detector, CallSnapshot(windows: [], chromeInput: false), from: 8, to: 40)
        #expect(events.map(\.1) == [.meetHidden, .stop(.callEnded)])
    }

    @Test func `a manual stop does not restart during the call and arms again after it ended`() {
        var detector = CallDetector()
        _ = run(&detector, inCall(), from: 0, to: 6)
        #expect(detector.stopManually() == [.stop(.manual)])
        #expect(run(&detector, inCall(), from: 8, to: 60).isEmpty)
        #expect(run(&detector, CallSnapshot(windows: [], chromeInput: false), from: 62, to: 90).isEmpty)
        let next = run(&detector, inCall(), from: 92, to: 100)
        #expect(next.map(\.1) == [.start(meet)])
    }

    @Test func `stop and discard reports discarded and nothing happens when idle`() {
        var detector = CallDetector()
        #expect(detector.stopManually(discard: true).isEmpty)
        _ = run(&detector, inCall(), from: 0, to: 6)
        #expect(detector.stopManually(discard: true) == [.stop(.discarded)])
    }

    @Test func `a stream failure restarts after five seconds and three in a row wait for the call to end`() {
        var detector = CallDetector()
        var t = 0.0
        for attempt in 1...3 {
            let started = run(&detector, inCall(), from: t, to: t + 6)
            #expect(started.map(\.1) == [.start(meet)], "attempt \(attempt)")
            detector.recordingFailed(retry: true)
            t += 8
        }
        #expect(detector.suppressed)
        #expect(run(&detector, inCall(), from: t, to: t + 40).isEmpty)
    }

    @Test func `a permission or disk failure waits for the call to end`() {
        var detector = CallDetector()
        _ = run(&detector, inCall(), from: 0, to: 6)
        detector.recordingFailed(retry: false)
        #expect(run(&detector, inCall(), from: 8, to: 60).isEmpty)
    }

    @Test func `picks the Chrome window on screen and then the largest`() {
        let small = CallWindow(id: 1, title: "Meet - a", bundle: "com.google.Chrome", matches: true, onScreen: true, area: 10)
        let large = CallWindow(id: 2, title: "Meet - a", bundle: "com.google.Chrome", matches: true, onScreen: true, area: 50)
        let hidden = CallWindow(id: 3, title: "Meet - a", bundle: "com.google.Chrome", matches: true, onScreen: false, area: 90)
        #expect(CallDetector.pick([small, hidden, large])?.id == 2)
    }
}
