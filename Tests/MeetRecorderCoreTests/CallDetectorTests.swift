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

    @Test func `asks after eight seconds out of call and closes ten seconds after the question with no answer`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let left = CallSnapshot(windows: [meet], chromeInput: false)
        let events = run(&detector, left, from: 8, to: 40)
        #expect(events.map(\.0) == [16, 26])
        #expect(events.map(\.1) == [.askEnd, .stop(.callEnded)])
        #expect(detector.phase == .idle)
        #expect(detector.endAskedAt == nil)
    }

    @Test func `a short drop out of the call asks nothing and a longer one is withdrawn when the call comes back`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let drop = run(&detector, CallSnapshot(windows: [meet], chromeInput: false), from: 8, to: 14)
        let back = run(&detector, inCall(), from: 16, to: 30)
        #expect(drop.isEmpty && back.isEmpty)
        let longer = run(&detector, CallSnapshot(windows: [meet], chromeInput: false), from: 32, to: 42)
        let again = run(&detector, inCall(), from: 44, to: 60)
        #expect(longer.map(\.1) == [.askEnd])
        #expect(again.map(\.1) == [.endWithdrawn])
        #expect(detector.isRecording)
    }

    @Test func `the time left on the end question follows the auto close setting`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        #expect(detector.endRemaining(at: t0.addingTimeInterval(6)) == nil)
        _ = run(&detector, CallSnapshot(windows: [meet], chromeInput: false), from: 8, to: 16)
        #expect(detector.endRemaining(at: t0.addingTimeInterval(19)) == 7)
        #expect(detector.endClosesAt == t0.addingTimeInterval(26))
        detector.autoClose = false
        #expect(detector.endRemaining(at: t0.addingTimeInterval(19)) == Settings.endCapSeconds - 3)
        #expect(detector.endClosesAt == nil)
    }

    @Test func `Chiudi ora ends at once as a call that ended and Ferma still stops during the question`() {
        var detector = CallDetector(mode: .automatic)
        #expect(detector.closeAfterEnd().isEmpty)
        _ = run(&detector, inCall(), from: 0, to: 6)
        #expect(detector.closeAfterEnd().isEmpty)
        _ = run(&detector, CallSnapshot(windows: [meet], chromeInput: false), from: 8, to: 16)
        #expect(detector.closeAfterEnd() == [.stop(.callEnded)])
        #expect(detector.phase == .idle && !detector.suppressed)

        var stopped = CallDetector(mode: .automatic)
        _ = run(&stopped, inCall(), from: 0, to: 6)
        _ = run(&stopped, CallSnapshot(windows: [meet], chromeInput: false), from: 8, to: 16)
        #expect(stopped.stopManually() == [.stop(.manual)])
        #expect(stopped.endAskedAt == nil)
    }

    @Test func `Continua keeps recording and asks again only for a new end or after the cap with no call`() {
        var detector = CallDetector(mode: .automatic, endCapAfter: 60)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let out = CallSnapshot(windows: [meet], chromeInput: false)
        #expect(run(&detector, out, from: 8, to: 16).map(\.1) == [.askEnd])
        detector.continueAfterEnd(at: t0.addingTimeInterval(17))
        #expect(run(&detector, out, from: 18, to: 76).isEmpty)
        #expect(detector.isRecording)
        #expect(run(&detector, out, from: 78, to: 78).map(\.1) == [.askEnd])

        detector.continueAfterEnd(at: t0.addingTimeInterval(79))
        #expect(run(&detector, inCall(), from: 80, to: 90).isEmpty)
        let ended = run(&detector, out, from: 92, to: 120)
        #expect(ended.map(\.1) == [.askEnd, .stop(.callEnded)])
        #expect(ended.map(\.0) == [100, 110])
    }

    @Test func `with auto close off the question waits and the cap stops a recording with no call and no answer`() {
        var detector = CallDetector(mode: .automatic, endCapAfter: 120)
        detector.autoClose = false
        _ = run(&detector, inCall(), from: 0, to: 6)
        let events = run(&detector, CallSnapshot(windows: [], chromeInput: false), from: 8, to: 200)
        #expect(events.map(\.1) == [.meetHidden, .askEnd, .stop(.callEnded)])
        #expect(events.map(\.0) == [8, 16, 136])
    }

    @Test func `a capture stopped at the end of the call is no interruption and a write failure or a full disk still is`() {
        let gone = RecorderError.streamStopped("SCStreamErrorDomain -3815: no displays or windows to capture")
        #expect(RecordingController.interruption(gone, captureEnded: true) == nil)
        #expect(RecordingController.interruption(gone, captureEnded: false) == gone)
        #expect(RecordingController.interruption(.diskFull, captureEnded: true) == .diskFull)
        #expect(RecordingController.interruption(.writerFailed("x"), captureEnded: true) == .writerFailed("x"))
        #expect(RecordingController.interruption(nil, captureEnded: false) == nil)
    }

    @Test func `a window that closes after the call was seen over is a normal end and one that closes in call is not`() {
        var seenOver = CallDetector(mode: .automatic)
        _ = run(&seenOver, inCall(), from: 0, to: 6)
        _ = run(&seenOver, CallSnapshot(windows: [meet], chromeInput: false), from: 8, to: 8)
        let ended = seenOver.captureLost(inCallNow: true)
        #expect(ended)
        #expect(seenOver.phase == .idle && seenOver.failuresInRow == 0)

        var noCallNow = CallDetector(mode: .automatic)
        _ = run(&noCallNow, inCall(), from: 0, to: 6)
        let gone = noCallNow.captureLost(inCallNow: false)
        #expect(gone)
        #expect(noCallNow.phase == .idle)

        var moved = CallDetector(mode: .automatic)
        _ = run(&moved, inCall(), from: 0, to: 6)
        let interrupted = !moved.captureLost(inCallNow: true)
        #expect(interrupted)
        #expect(moved.isRecording)
        moved.recordingFailed(retry: true)
        #expect(moved.failuresInRow == 1)
        var idle = CallDetector(mode: .automatic)
        let idleEnded = idle.captureLost(inCallNow: false)
        #expect(!idleEnded)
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

    @Test func `asks and closes after the recorded window closes and the input is released`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall(), from: 0, to: 6)
        let events = run(&detector, CallSnapshot(windows: [], chromeInput: false), from: 8, to: 40)
        #expect(events.map(\.1) == [.meetHidden, .askEnd, .stop(.callEnded)])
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
        #expect(events.first?.0 == 2)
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
        #expect(ended.map(\.1) == [.meetHidden, .askEnd, .stop(.callEnded)])
        #expect(run(&detector, inCall(), from: 42, to: 50).map(\.1) == [.ask(meet)])
    }

    /// Feeds `snapshot` every half second, like a re-check between two readings.
    func runFast(_ detector: inout CallDetector, _ snapshot: CallSnapshot, from: Double, to: Double) -> [(Double, CallDetector.Event)] {
        var events: [(Double, CallDetector.Event)] = []
        for t in stride(from: from, through: to, by: 0.5) {
            events += detector.observe(snapshot, at: t0.addingTimeInterval(t)).map { (t, $0) }
        }
        return events
    }

    @Test func `in ask mode the question comes after one second and not before`() {
        var detector = CallDetector(mode: .ask)
        let events = runFast(&detector, inCall(), from: 0, to: 10)
        #expect(events.map(\.1) == [.ask(meet)])
        #expect(events.first?.0 == 1)
    }

    @Test func `automatic mode still waits five seconds and a retry after Registra too`() {
        var detector = CallDetector(mode: .automatic)
        #expect(runFast(&detector, inCall(), from: 0, to: 10).first?.0 == 5)
        var asking = CallDetector(mode: .ask)
        _ = runFast(&asking, inCall(), from: 0, to: 1)
        _ = asking.accept(at: t0.addingTimeInterval(2))
        asking.recordingFailed(retry: true)
        let retry = runFast(&asking, inCall(), from: 3, to: 12)
        #expect(retry.map(\.1) == [.start(meet)])
        #expect(retry.first?.0 == 8)
    }

    @Test func `the time left on a pending call follows the mode`() {
        var detector = CallDetector(mode: .ask)
        #expect(detector.pendingRemaining(at: t0) == nil)
        _ = detector.observe(inCall(), at: t0)
        #expect(detector.pendingRemaining(at: t0.addingTimeInterval(0.25)) == 0.75)
        #expect(detector.pendingRemaining(at: t0.addingTimeInterval(3)) == 0)
        var automatic = CallDetector(mode: .automatic)
        _ = automatic.observe(inCall(), at: t0)
        #expect(automatic.pendingRemaining(at: t0.addingTimeInterval(1)) == 4)
        _ = automatic.observe(inCall(), at: t0.addingTimeInterval(5))
        #expect(automatic.pendingRemaining(at: t0.addingTimeInterval(5)) == nil)
    }

    @Test func `automatic mode starts on its own and never asks`() {
        var detector = CallDetector(mode: .automatic)
        #expect(run(&detector, inCall(), from: 0, to: 10).map(\.1) == [.start(meet)])
        #expect(!detector.isAsking)
    }

    // MARK: The meeting's window among others

    let home = CallWindow(id: 40, title: "Google Meet", bundle: "com.google.Chrome", matches: true, area: 1728 * 992)
    let call = CallWindow(
        id: 41, title: "Meet - Design review/Quarterly goals", bundle: "com.google.Chrome", matches: true,
        area: 1728 * 992)
    /// The window of `call` after its Meet tab was moved to `moved`.
    let left = CallWindow(
        id: 41, title: "Team handbook", bundle: "com.google.Chrome", matches: false, area: 1728 * 992)
    let moved = CallWindow(
        id: 42, title: "Meet - Design review/Quarterly goals 🔊", bundle: "com.google.Chrome", matches: true,
        area: 1728 * 992)

    @Test func `a meeting is recorded rather than the Meet home page open in another window`() {
        #expect(CallDetector.pick([home, call]) == call)
        #expect(CallDetector.pick([call, home]) == call)
        var hidden = call
        hidden.onScreen = false
        #expect(CallDetector.pick([home, hidden]) == hidden)
        var detector = CallDetector(mode: .ask)
        #expect(run(&detector, inCall([home, call]), from: 0, to: 4).map(\.1) == [.ask(call)])
    }

    @Test func `the question moves from the Meet home page to the meeting when it opens in another window`() {
        var detector = CallDetector(mode: .ask)
        #expect(run(&detector, inCall([home]), from: 0, to: 4).map(\.1) == [.ask(home)])
        #expect(run(&detector, inCall([home, call]), from: 6, to: 10).map(\.1) == [.askWithdrawn, .ask(call)])
        #expect(detector.accept(at: t0.addingTimeInterval(12)) == [.start(call)])
    }

    @Test func `the recording follows the meeting when its tab is moved into another window`() {
        var detector = CallDetector(mode: .automatic)
        #expect(run(&detector, inCall([home, call]), from: 0, to: 6).map(\.1) == [.start(call)])
        #expect(run(&detector, inCall([home, left, moved]), from: 8, to: 20).map(\.1) == [.moved(moved)])
        #expect(detector.recordedWindow == 42)
        #expect(detector.meetVisible)
        let ended = run(&detector, CallSnapshot(windows: [home, left], chromeInput: false), from: 22, to: 32)
        #expect(ended.map(\.1) == [.meetHidden, .askEnd])
    }

    @Test func `a recording started on the Meet home page goes to the meeting`() {
        var detector = CallDetector(mode: .automatic)
        #expect(run(&detector, inCall([home]), from: 0, to: 6).map(\.1) == [.start(home)])
        #expect(run(&detector, inCall([home, call]), from: 8, to: 12).map(\.1) == [.moved(call)])
    }

    @Test func `the recording follows neither another meeting nor picture in picture`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall([call]), from: 0, to: 6)
        let other = CallWindow(id: 21, title: "Meet - Budget check", bundle: "com.google.Chrome", matches: true, area: 1728 * 992)
        let picture = CallWindow(id: 22, title: moved.title, bundle: "com.google.Chrome", matches: true, area: 300 * 523)
        #expect(run(&detector, inCall([left, other, picture]), from: 8, to: 12).map(\.1) == [.meetHidden])
        #expect(run(&detector, inCall([left, moved, other]), from: 14, to: 16).map(\.1) == [.moved(moved), .meetVisible])
    }

    @Test func `the recording follows its meeting when the window it leaves shows another one`() {
        var detector = CallDetector(mode: .automatic)
        _ = run(&detector, inCall([call]), from: 0, to: 6)
        var other = call
        other.title = "Meet - Budget check"
        // Chrome lets go of the microphone for a moment while the tab moves.
        #expect(run(&detector, CallSnapshot(windows: [other, moved], chromeInput: false), from: 8, to: 8).isEmpty)
        #expect(run(&detector, inCall([other, moved]), from: 10, to: 14).map(\.1) == [.moved(moved)])
        // Back alone in the first window: the meeting is recorded there again.
        #expect(run(&detector, inCall([call]), from: 16, to: 18).map(\.1) == [.moved(call)])
    }

    @Test func `a meeting whose title changes from its code to its name is the same one`() {
        var detector = CallDetector(mode: .automatic)
        let code = CallWindow(id: 41, title: "Meet - abc-defg-hij", bundle: "com.google.Chrome", matches: true, area: 1728 * 992)
        let other = CallWindow(id: 21, title: "Meet - Budget check", bundle: "com.google.Chrome", matches: true, area: 1728 * 992)
        #expect(run(&detector, inCall([code]), from: 0, to: 6).map(\.1) == [.start(code)])
        #expect(run(&detector, inCall([call, other]), from: 8, to: 12).isEmpty)
        // The name is now what the recording follows.
        #expect(run(&detector, inCall([other, moved]), from: 14, to: 16).map(\.1) == [.moved(moved)])
    }

    @Test func `a recording started on the Meet home page adopts the meeting its own window opens`() {
        var detector = CallDetector(mode: .automatic)
        var page = call
        page.title = "Google Meet"
        page.area = 1728 * 992
        #expect(run(&detector, inCall([page]), from: 0, to: 6).map(\.1) == [.start(page)])
        let larger = CallWindow(id: 21, title: "Meet - Budget check", bundle: "com.google.Chrome", matches: true, area: 3000 * 1500)
        #expect(run(&detector, inCall([call, larger]), from: 8, to: 12).isEmpty)
    }
}
