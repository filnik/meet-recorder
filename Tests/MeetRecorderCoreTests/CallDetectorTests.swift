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
        var detector = CallDetector(mode: .automatic)
        let events = run(&detector, inCall(), from: 0, to: 10)
        #expect(events.count == 1)
        #expect(events.first?.0 == 6)
        #expect(events.first?.1 == .start(meet))
        #expect(detector.recordedWindow == 7)
    }

    @Test func `needs both a Meet window of Chrome and Chrome holding the input`() {
        var detector = CallDetector(mode: .automatic)
        let safari = CallWindow(id: 9, title: "Meet - Weekly sync", bundle: "com.apple.Safari", matches: true)
        #expect(run(&detector, inCall(input: false), from: 0, to: 30).isEmpty)
        #expect(run(&detector, inCall([safari]), from: 32, to: 60).isEmpty)
        #expect(run(&detector, inCall([otherTab]), from: 62, to: 90).isEmpty)
        #expect(detector.phase == .idle)
    }

    @Test func `stops after twenty seconds out of call and not before`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let left = CallSnapshot(windows: [meet], chromeInput: false)
        let events = run(&detector, left, from: 8, to: 40)
        #expect(events.count == 1)
        #expect(events.first?.0 == 28)
        #expect(events.first?.1 == .stop(.callEnded))
        #expect(detector.phase == .idle)
    }

    @Test func `a short drop out of the call does not stop the recording`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let drop = run(&detector, CallSnapshot(windows: [meet], chromeInput: false), from: 8, to: 20)
        let back = run(&detector, inCall(), from: 22, to: 60)
        #expect(drop.isEmpty && back.isEmpty)
        #expect(detector.isRecording)
    }

    @Test func `keeps recording on another tab while Chrome holds the input and marks Meet hidden and visible`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let away = run(&detector, inCall([otherTab]), from: 8, to: 60)
        let back = run(&detector, inCall(), from: 62, to: 64)
        #expect(away.map(\.1) == [.meetHidden])
        #expect(back.map(\.1) == [.meetVisible])
        #expect(detector.isRecording)
    }

    @Test func `stops twenty seconds after the recorded window closes and the input is released`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let events = run(&detector, CallSnapshot(windows: [], chromeInput: false), from: 8, to: 40)
        #expect(events.map(\.1) == [.meetHidden, .stop(.callEnded)])
    }

    @Test func `a manual stop does not restart during the call and arms again after it ended`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        #expect(detector.stopManually() == [.stop(.manual)])
        #expect(run(&detector, inCall(), from: 8, to: 60).isEmpty)
        #expect(run(&detector, CallSnapshot(windows: [], chromeInput: false), from: 62, to: 90).isEmpty)
        let next = run(&detector, inCall(), from: 92, to: 100)
        #expect(next.map(\.1) == [.start(meet)])
    }

    @Test func `stop and discard reports discarded and nothing happens when idle`() {
        var detector = CallDetector(mode: .automatic)
        #expect(detector.stopManually(discard: true).isEmpty)
        _ = run(&detector, inCall(), from: 0, to: 6)
        #expect(detector.stopManually(discard: true) == [.stop(.discarded)])
    }

    @Test func `a stream failure restarts after five seconds and three in a row wait for the call to end`() {
        var detector = CallDetector(mode: .automatic)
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
        var detector = CallDetector(mode: .automatic)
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

    // "Avvio della registrazione": Chiedi ogni volta

    @Test func `the default mode asks`() {
        #expect(CallDetector().mode == .ask)
    }

    @Test func `in ask mode a call is a question and Registra starts the recording`() {
        var detector = CallDetector(mode: .ask)
        let events = run(&detector, inCall(), from: 0, to: 30)
        #expect(events.map(\.1) == [.ask(meet)])
        #expect(events.first?.0 == 6)
        #expect(!detector.isRecording)
        #expect(detector.accept(at: t0.addingTimeInterval(32)) == [.start(meet)])
        #expect(detector.recordedWindow == 7)
        #expect(run(&detector, inCall(), from: 34, to: 60).isEmpty)
    }

    @Test func `Non registrare records nothing for the whole call and keeps the question open`() {
        var detector = CallDetector(mode: .ask)
        _ = run(&detector, inCall(), from: 0, to: 6)
        detector.decline()
        #expect(detector.phase == .asking(window: meet, declined: true))
        #expect(run(&detector, inCall(), from: 8, to: 120).isEmpty)
        #expect(!detector.isRecording)
        #expect(detector.isAsking)
    }

    @Test func `no answer and the call ending withdraw the question and the next call asks again`() {
        var detector = CallDetector(mode: .ask)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let left = run(&detector, CallSnapshot(windows: [], chromeInput: false), from: 8, to: 40)
        #expect(left.map(\.1) == [.askWithdrawn])
        #expect(left.first?.0 == 28)
        #expect(detector.phase == .idle)
        #expect(detector.accept(at: t0.addingTimeInterval(42)).isEmpty)
        #expect(run(&detector, inCall(), from: 44, to: 50).map(\.1) == [.ask(meet)])
    }

    @Test func `a late Registra after Non registrare still starts the recording`() {
        var detector = CallDetector(mode: .ask)
        _ = run(&detector, inCall(), from: 0, to: 6)
        detector.decline()
        _ = run(&detector, inCall(), from: 8, to: 300)
        #expect(detector.accept(at: t0.addingTimeInterval(302)) == [.start(meet)])
        #expect(detector.isRecording)
    }

    @Test func `a short drop out of the call keeps the question`() {
        var detector = CallDetector(mode: .ask)
        _ = run(&detector, inCall(), from: 0, to: 6)
        #expect(run(&detector, CallSnapshot(windows: [meet], chromeInput: false), from: 8, to: 20).isEmpty)
        #expect(run(&detector, inCall(), from: 22, to: 60).isEmpty)
        #expect(detector.isAsking)
    }

    @Test func `switching tab keeps the question and Registra then records the Meet window as hidden`() {
        var detector = CallDetector(mode: .ask)
        _ = run(&detector, inCall(), from: 0, to: 6)
        #expect(run(&detector, inCall([otherTab]), from: 8, to: 60).isEmpty)
        #expect(detector.accept(at: t0.addingTimeInterval(62)) == [.start(meet)])
        #expect(run(&detector, inCall([otherTab]), from: 64, to: 64).map(\.1) == [.meetHidden])
    }

    @Test func `a new call within the delay of the old one is asked about anew with its own window and title`() {
        var detector = CallDetector(mode: .ask)
        _ = run(&detector, inCall(), from: 0, to: 6)
        detector.decline()
        let next = CallWindow(id: 9, title: "Meet - Retro", bundle: "com.google.Chrome", matches: true)
        let events = run(&detector, inCall([next]), from: 8, to: 8)
        #expect(events.map(\.1) == [.askWithdrawn, .ask(next)])
        #expect(detector.phase == .asking(window: next, declined: false))
        #expect(run(&detector, inCall([next]), from: 10, to: 40).isEmpty)
        #expect(detector.accept(at: t0.addingTimeInterval(42)) == [.start(next)])
    }

    @Test func `the same window on another meeting asks anew and the same title does not`() {
        var detector = CallDetector(mode: .ask)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let larger = CallWindow(id: 7, title: meet.title, bundle: "com.google.Chrome", matches: true, area: 5)
        #expect(run(&detector, inCall([larger]), from: 8, to: 12).isEmpty)
        let retitled = CallWindow(id: 7, title: "Meet - Retro", bundle: "com.google.Chrome", matches: true)
        #expect(run(&detector, inCall([retitled]), from: 14, to: 14).map(\.1) == [.askWithdrawn, .ask(retitled)])
    }

    @Test func `a failure after Registra retries without asking and the next call asks again`() {
        var detector = CallDetector(mode: .ask)
        _ = run(&detector, inCall(), from: 0, to: 6)
        _ = detector.accept(at: t0.addingTimeInterval(7))
        detector.recordingFailed(retry: true)
        #expect(run(&detector, inCall(), from: 8, to: 14).map(\.1) == [.start(meet)])
        let ended = run(&detector, CallSnapshot(windows: [], chromeInput: false), from: 16, to: 40)
        #expect(ended.map(\.1) == [.meetHidden, .stop(.callEnded)])
        #expect(run(&detector, inCall(), from: 42, to: 50).map(\.1) == [.ask(meet)])
    }

    @Test func `automatic mode starts on its own and never asks`() {
        var detector = CallDetector(mode: .automatic)
        #expect(run(&detector, inCall(), from: 0, to: 10).map(\.1) == [.start(meet)])
        #expect(!detector.isAsking)
    }
}
