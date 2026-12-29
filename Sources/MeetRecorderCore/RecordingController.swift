@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import Observation

/// Ties detection, capture and the call folder together, and is what the UI binds to.
@MainActor
@Observable
public final class RecordingController {
    public enum Status: Equatable, Sendable {
        case idle
        /// In call, the recording starts in a few seconds.
        case waiting
        case recording(since: Date)
        /// Closing the file and writing levels, frames, voice activity and the WAV.
        case saving
    }

    public private(set) var status: Status = .idle
    /// "Registrazione interrotta alle HH:MM", a missing permission: shown until the next recording starts.
    public private(set) var notice: String?
    /// Why the last recording stopped on its own (permission denied, stream stopped, disk full), with when.
    public private(set) var lastFailure: (error: RecorderError, at: Date)?
    /// For the "Tu" and "Chiamata" meters, every 100 ms while recording.
    public private(set) var levels = LiveLevels.silent
    public private(set) var currentFolder: URL?
    public private(set) var lastFolder: URL?
    /// "Registra anche lo schermo o la finestra che presento": the video shows what the user presents.
    public private(set) var recordsDisplay = true
    /// The call found in `.ask` mode while it lasts and nobody pressed "Registra".
    public private(set) var question: CallQuestion?
    /// "La call sembra finita" while recording out of call, until an answer, the timeout or the call coming back.
    public private(set) var endQuestion: EndQuestion?
    /// "Avvio della registrazione".
    public var recordingStart: RecordingStart {
        get { detector.mode }
        set { detector.mode = newValue }
    }
    /// "Modalità" in Settings: the mode of a call whose meeting is not remembered.
    public var defaultMode: RecordingMode = .normal
    /// The mode of the recording in progress, or of the last one; a question carries its own until "Registra".
    public private(set) var mode: RecordingMode = .normal
    /// "Ricorda per questa riunione".
    public let memory: MeetingMemory
    /// "Chiudi da sola dopo 10 secondi": with it off the end question waits for an answer, up to `endCapSeconds`.
    public var autoClose: Bool {
        get { detector.autoClose }
        set {
            detector.autoClose = newValue
            if var endQuestion {
                endQuestion.closesAt = detector.endClosesAt
                self.endQuestion = endQuestion
            }
        }
    }

    private let root: URL
    private let log: EventLog
    private let probe: SystemProbe
    private var detector = CallDetector()
    private var presenting = Presenting()
    private var presented: PresentedSource?
    /// The Meet window with its process, whose captures are looked up in the system log.
    private var meetWindow: (id: CGWindowID, pid: pid_t)?
    private let captureLog: CaptureLogReader
    /// In call or while recording, with `recordsDisplay` on; Quit then has a child process to stop.
    public private(set) var readsCaptureLog = false
    private var recorder: Recorder?
    private var folder: CallFolder?
    private var meta: CallMeta?
    private var hiddenSince: Date?
    private var hidden: [(start: Date, end: Date)] = []
    private var loop: Task<Void, Never>?
    private var meters: Task<Void, Never>?
    private var lastSweep: Date?
    private var lastSnapshot: CallSnapshot?
    /// Readings of the system in a row that failed.
    private var failedReadings = 0
    private var screenErrorLogged = false
    /// Between the start request and the recorder being up; a stop arriving then waits for it.
    private var starting = false
    private var stopDuringStart: (reason: String, discard: Bool)?
    /// The question's mode at "Registra", for the start it causes.
    private var acceptedChoice: ModeChoice?
    private var modeSource: ModeSource = .default
    /// Each mode of the recording in progress with when it began, for `meta.json`.
    private var modeTimeline: [(mode: RecordingMode, at: Date)] = []
    /// The meeting being recorded, for "Ricorda per questa riunione".
    private var currentTitle: MeetTitle?

    /// Between the start request and the recorder being up: Quit then still has a recording to close.
    public var isStarting: Bool { starting }

    public init(root: URL = Settings.meetRoot, log: EventLog = .shared, memory: MeetingMemory = MeetingMemory()) {
        self.root = root
        self.log = log
        self.memory = memory
        probe = SystemProbe(log: log)
        captureLog = CaptureLogReader(log: log)
        captureLog.onChange = { [weak self] in
            Task { @MainActor in self?.updatePresented() }
        }
    }

    public var titlePattern: String {
        UserDefaults.standard.string(forKey: Settings.titlePatternKey) ?? Settings.defaultTitlePattern
    }

    // MARK: Launch

    /// `requestPermissions: false` when the app asks for them itself (the first-launch window).
    public func launch(requestPermissions: Bool = true) {
        guard loop == nil else { return }
        Task {
            var mic = AVCaptureDevice.authorizationStatus(for: .audio)
            if requestPermissions, mic == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                mic = AVCaptureDevice.authorizationStatus(for: .audio)
            }
            let screen = CGPreflightScreenCaptureAccess()
            log.emit("launch", [
                "pid": Int(getpid()), "bundle": Bundle.main.bundlePath,
                "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
                "screen_preflight": screen, "mic_tcc": Self.name(mic), "title_pattern": titlePattern,
                "macos": ProcessInfo.processInfo.operatingSystemVersionString,
            ])
            if !screen {
                if requestPermissions { _ = CGRequestScreenCaptureAccess() }
                notice = L10n.text("screen_permission_needed")
            } else if mic != .authorized {
                notice = L10n.text("microphone_permission_needed")
            }
        }
        loop = Task { [weak self] in
            var lastProbe = Date.distantPast
            while !Task.isCancelled {
                guard let self else { return }
                if Date().timeIntervalSince(lastProbe) >= Settings.pollSeconds - 0.01 {
                    lastProbe = Date()
                    await self.tick()
                } else {
                    await self.recheck()
                }
                let untilProbe = max(0, lastProbe.addingTimeInterval(Settings.pollSeconds).timeIntervalSinceNow)
                // The system is read every `pollSeconds`; a call waiting for its question is re-decided on the last
                // reading as soon as its delay is over.
                let due = self.recheckDelay()
                try? await Task.sleep(for: .seconds(max(0.05, min(untilProbe, due ?? untilProbe))))
            }
        }
    }

    static func name(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "notDetermined"
        case .restricted: "restricted"
        case .denied: "denied"
        case .authorized: "authorized"
        @unknown default: "unknown"
        }
    }

    // MARK: Polling

    func tick() async {
        let now = Date()
        if lastSweep.map({ now.timeIntervalSince($0) >= Settings.retentionSweepSeconds }) ?? true {
            lastSweep = now
            sweep(now: now)
        }
        guard status != .saving else { return }
        let snapshot: CallSnapshot?
        do {
            snapshot = try await probe.snapshot(pattern: titlePattern)
            screenErrorLogged = false
        } catch {
            snapshot = nil
            if !screenErrorLogged {
                screenErrorLogged = true
                log.emit("error", ["where": "SCShareableContent"].merging(error.logInfo) { a, _ in a })
                notice = L10n.text("screen_permission_missing")
            }
        }
        guard status != .saving else { return }
        if let snapshot {
            failedReadings = 0
            lastSnapshot = snapshot
            await process(snapshot)
        } else {
            failedReadings += 1
        }
        followPresenting(snapshot)
    }

    /// `snapshot`: nil when the system could not be read, which counts as a reading without the bar.
    private func followPresenting(_ snapshot: CallSnapshot?) {
        let meet = [detector.recordedWindow, CallDetector.pick(snapshot?.meetWindows ?? [])?.id]
            .compactMap { $0.flatMap { probe.windows[$0] } }.first
        if let meet, let app = meet.owningApplication { meetWindow = (meet.windowID, app.processID) }
        let changed = presenting.observe(snapshot)
        if presenting.share == .screen, presenting.guess == nil {
            presenting.guess = Presenting.display(among: probe.displays, meet: meet?.frame)
        }
        updateCaptureLog()
        updatePresented(always: changed)
    }

    /// The system log is read from the start of the call, so that it is already on when a share starts, to the end of the
    /// call or of the recording, whichever is later. `inCall`: in the last reading that did not fail.
    nonisolated static func readsLog(recordsDisplay: Bool, recording: Bool, inCall: Bool, failedReadings: Int) -> Bool {
        recordsDisplay && (recording || inCall && failedReadings < Settings.presentingMissedReadings)
    }

    private func updateCaptureLog() {
        let on = Self.readsLog(
            recordsDisplay: recordsDisplay, recording: recorder != nil, inCall: lastSnapshot?.inCall == true,
            failedReadings: failedReadings)
        guard on != readsCaptureLog else { return }
        readsCaptureLog = on
        captureLog.setOn(on)
        presenting.logSwitched()
    }

    /// At each reading of the system, and as soon as the system log says that a capture started or ended. `always`: also
    /// when the source stays the same.
    private func updatePresented(always: Bool = false) {
        guard let meetWindow else { return }
        let capture = captureLog.capture(of: meetWindow.pid, meet: meetWindow.id)
        log.emitIfChanged("captured", [
            "kind": capture.target?.kind ?? "none", "id": capture.target?.id ?? NSNull(), "live": capture.live.count,
            "why": capture.why?.rawValue ?? NSNull(), "next": capture.next.map { [$0.kind: $0.id] } ?? NSNull(),
        ])
        let source = presenting.source(capture, meet: meetWindow.id)
        guard always || source != presented else { return }
        presented = source
        var line: [String: Any] = [
            "share": presenting.share?.rawValue ?? NSNull(), "display": NSNull(), "window": NSNull(),
            "displays": probe.displays.count, "recorded": recordsDisplay,
        ]
        if let source { line[source.kind] = source.id }
        log.emit("presenting", line)
        recorder?.setPresented(sourceToRecord)
    }

    private var sourceToRecord: PresentedSource? { recordsDisplay ? presented : nil }

    /// Only a question is decided again between two readings: a recording starts on a fresh one, and the end question
    /// closes the recording when its countdown is over, not up to a reading later.
    func recheckDelay() -> TimeInterval? {
        let now = Date()
        let asking = detector.mode == .ask ? detector.pendingRemaining(at: now) : nil
        return [asking, detector.endRemaining(at: now)].compactMap { $0 }.filter { $0 > 0 }.min()
    }

    func recheck() async {
        guard let snapshot = lastSnapshot else { return }
        let asking = status == .waiting && detector.mode == .ask && detector.pendingRemaining(at: Date()) != nil
        let ending = detector.endRemaining(at: Date()) == 0
        guard asking || ending else { return }
        await process(snapshot)
    }

    private func process(_ snapshot: CallSnapshot) async {
        let events = detector.observe(snapshot, at: Date())
        log.emitIfChanged("in_call", [
            "in_call": snapshot.inCall, "chrome_window": !snapshot.meetWindows.isEmpty, "chrome_input": snapshot.chromeInput,
            "chrome_output": snapshot.chromeOutput, "keep_alive": detector.keepAlive(snapshot), "recording": detector.isRecording,
            "suppressed": detector.suppressed, "asking": detector.isAsking, "end_asked": detector.endAskedAt != nil,
        ])
        for event in events { await handle(event) }
        if recorder == nil, status != .saving {
            if case .pending = detector.phase { status = .waiting } else { status = .idle }
        }
    }

    func handle(_ event: CallDetector.Event) async {
        switch event {
        case .start(let window):
            // A retry after a failure keeps the mode of the call; otherwise the question's, or the resolved one.
            let title = MeetTitle(window.title)
            let choice = acceptedChoice
                ?? (detector.failuresInRow > 0 ? ModeChoice(mode, modeSource) : nil)
                ?? ModeChoice.resolve(title: title, defaultMode: defaultMode, memory: memory)
            acceptedChoice = nil
            mode = choice.mode
            modeSource = choice.source
            await startRecording(window)
        case .ask(let window):
            let title = MeetTitle(window.title)
            question = CallQuestion(
                id: UUID().uuidString, title: title,
                preset: ModeChoice.resolve(title: title, defaultMode: defaultMode, memory: memory))
            log.emit("ask")
        case .askWithdrawn:
            question = nil
            log.emit("ask_withdrawn")
        case .askEnd:
            endQuestion = EndQuestion(id: UUID().uuidString, closesAt: detector.endClosesAt)
            log.emit("end_ask", ["auto_close": detector.autoClose])
        case .endWithdrawn:
            endQuestion = nil
            log.emit("end_withdrawn")
        case .stop(let reason):
            if endQuestion != nil {
                endQuestion = nil
                if reason == .callEnded { log.emit("end_timeout", ["auto_close": detector.autoClose]) }
            }
            if starting {
                stopDuringStart = (reason.rawValue, reason == .discarded)
            } else {
                await finish(reason: reason.rawValue, discard: reason == .discarded)
            }
        case .meetHidden:
            hiddenSince = Date()
            recorder?.setMeetVisible(false)
            log.emit("meet_hidden")
        case .meetVisible:
            if let since = hiddenSince { hidden.append((since, Date())) }
            hiddenSince = nil
            recorder?.setMeetVisible(true)
            log.emit("meet_visible")
        case .moved(let window):
            if let moved = probe.windows[window.id] { recorder?.follow(moved) }
        }
    }

    // MARK: Recording

    private func startRecording(_ window: CallWindow) async {
        guard let scWindow = probe.windows[window.id] else {
            detector.recordingFailed(retry: true)
            return
        }
        let start = Date()
        let created: (CallFolder, CallMeta)
        do {
            created = try CallFolder.create(
                root: root, start: start, title: MeetTitle(window.title), days: Double(Settings.quarantineDays()),
                mode: mode)
        } catch {
            log.emit("error", ["where": "create call folder"].merging(error.logInfo) { a, _ in a })
            notice = L10n.format("cannot_create_recording_folder", root.path)
            detector.recordingFailed(retry: false)
            return
        }
        let (folder, meta) = created
        let recorder = Recorder(window: scWindow, folder: folder, log: log)
        recorder.onFailure = { [weak self] error in
            Task { @MainActor in await self?.recorderFailed(error) }
        }
        recorder.onPresentedRefused = { [weak self] in
            Task { @MainActor in self?.presentedRefused() }
        }
        // Known before the wait, so the list of finished calls leaves it out.
        currentFolder = folder.url
        starting = true
        stopDuringStart = nil
        defer { starting = false }
        do {
            try await recorder.start()
        } catch {
            stopDuringStart = nil
            let failure = error as? RecorderError ?? RecorderError.from(error)
            log.emit("start_failed", ["folder": folder.url.lastPathComponent, "error": failure.description, "retry": failure.retry])
            try? folder.discard(root: root)
            currentFolder = nil
            detector.recordingFailed(retry: failure.retry)
            notice = L10n.format("recording_did_not_start", failure.displayDescription)
            lastFailure = (failure, Date())
            return
        }
        self.recorder = recorder
        self.folder = folder
        self.meta = meta
        hidden = []
        hiddenSince = nil
        if let stop = stopDuringStart {
            stopDuringStart = nil
            starting = false
            await finish(reason: stop.reason, discard: stop.discard)
            return
        }
        // A failure reported during the start found no recorder to stop.
        if let failure = recorder.currentFailure {
            starting = false
            detector.recordingFailed(retry: failure.retry)
            await finish(reason: "error: \(failure.description)", discard: false)
            return
        }
        starting = false
        notice = nil
        callStarted(title: MeetTitle(window.title), at: start)
        log.emit("mode_chosen", ["mode": mode.rawValue, "source": modeSource.rawValue, "folder": folder.url.lastPathComponent])
        status = .recording(since: start)
        meters = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let recorder = self.recorder else { return }
                self.levels = recorder.liveLevels
            }
        }
        // The meeting's tab was moved while the recorder was starting.
        if let id = detector.recordedWindow, id != window.id, let moved = probe.windows[id] { recorder.follow(moved) }
        recorder.setPresented(sourceToRecord)
    }

    private func presentedRefused() {
        presenting.refuse()
        updatePresented()
    }

    private func recorderFailed(_ error: RecorderError) async {
        guard recorder != nil else { return }
        if case .streamStopped = error {
            // The Meet window closed after the call (or the stream stopped then): that is the end, not an interruption.
            let inCallNow = (try? await probe.snapshot(pattern: titlePattern))?.inCall ?? true
            guard recorder != nil else { return }
            if detector.captureLost(inCallNow: inCallNow) {
                log.emit("capture_ended", ["error": error.description, "in_call_now": inCallNow])
                endQuestion = nil
                await finish(reason: CallDetector.StopReason.callEnded.rawValue, discard: false, captureEnded: true)
                return
            }
        }
        detector.recordingFailed(retry: error.retry)
        await finish(reason: "error: \(error.description)", discard: false)
    }

    /// "Chiudi ora" on the end question: the recording ends at once, as a call that ended.
    public func closeEndedCall() async {
        guard endQuestion != nil else { return }
        endQuestion = nil
        log.emit("end_answered", ["close": true])
        for event in detector.closeAfterEnd() { await handle(event) }
    }

    /// "Continua a registrare": the recording goes on; the question comes back only for a new end of the call.
    public func keepRecordingAfterEnd() {
        guard endQuestion != nil else { return }
        endQuestion = nil
        detector.continueAfterEnd(at: Date())
        log.emit("end_answered", ["close": false])
    }

    /// "Registra" on the question, also after "Non registrare": the recording starts as in automatic mode, in the
    /// question's mode.
    public func recordAskedCall() async {
        let choice = question?.choice
        let events = detector.accept(at: Date())
        guard !events.isEmpty else { return }
        acceptedChoice = choice
        question = nil
        log.emit("ask_answered", ["record": true])
        for event in events { await handle(event) }
    }

    /// The eye on the question: the mode the recording will start in.
    public func setQuestionMode(_ mode: RecordingMode) {
        guard var question, question.mode != mode else { return }
        question.mode = mode
        self.question = question
    }

    /// The popover's "Discreta" switch or ⌃⌥⌘H (`via`): the recording goes on in `new`. While the meeting is remembered
    /// with the mode it leaves, the remembered mode follows.
    public func setMode(_ new: RecordingMode, via: String) {
        let old = mode
        guard new != old else { return }
        mode = new
        guard let title = currentTitle else { return }
        let now = Date()
        modeTimeline.append((new, now))
        let since = modeTimeline.first?.at ?? now
        log.emit("mode_switched", [
            "from": old.rawValue, "to": new.rawValue, "via": via, "t_s": JSON.number(now.timeIntervalSince(since), 1),
        ])
        if memory.follow(title, from: old, to: new, now: now), let key = MeetingKey(title) {
            log.emit("remember_set", ["mode": new.rawValue, "key": key.isCode ? "code" : "name", "via": "follow"])
        }
    }

    /// "Ricorda per questa riunione" for the call being recorded: nil when it cannot be remembered (no name, no code).
    /// `checked`: remembered with the mode in use.
    public var rememberState: (checked: Bool, key: MeetingKey)? {
        guard let title = currentTitle, let key = MeetingKey(title) else { return nil }
        return (memory.lookup(title)?.mode == mode, key)
    }

    /// Ticks or clears "Ricorda per questa riunione": remembers the mode in use, or forgets the meeting.
    public func setRemembered(_ on: Bool) {
        guard let title = currentTitle, let key = MeetingKey(title) else { return }
        let kind = key.isCode ? "code" : "name"
        if on {
            memory.remember(title, mode: mode)
            log.emit("remember_set", ["mode": mode.rawValue, "key": kind, "via": "popover"])
        } else {
            memory.forget(title)
            log.emit("remember_forgotten", ["key": kind, "via": "popover"])
        }
    }

    /// The recording of `title` is up: its modes are counted from here.
    func callStarted(title: MeetTitle, at start: Date) {
        currentTitle = title
        modeTimeline = [(mode, start)]
    }

    /// "Non registrare": nothing is captured; the question stays for a late "Registra" until the call ends.
    public func declineAskedCall() {
        guard detector.isAsking, var question, !question.declined else { return }
        detector.decline()
        question.declined = true
        self.question = question
        log.emit("ask_answered", ["record": false])
    }

    /// The menu's "Ferma", or "Ferma e scarta" with `discard`.
    public func stop(discard: Bool = false) async {
        for event in detector.stopManually(discard: discard) { await handle(event) }
    }

    /// Stops a recording in progress properly, for Quit.
    public func shutdown() async {
        loop?.cancel()
        let deadline = Date().addingTimeInterval(Settings.shutdownStartWaitSeconds)
        while (starting && Date() < deadline) || (status == .saving && recorder == nil) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if recorder != nil {
            _ = detector.stopManually()
            await finish(reason: "quit", discard: false)
        }
        captureLog.close()
    }

    public func setRecordsDisplay(_ on: Bool) {
        guard on != recordsDisplay else { return }
        recordsDisplay = on
        updateCaptureLog()
        updatePresented(always: true)
    }

    /// Adds a marker with an optional note to the call being recorded.
    public func addMarker(note: String?) throws {
        guard let folder, let meta, let recorder else { return }
        let marker = try folder.addMarker(note: note, at: Date(), start: recorder.videoStartDate ?? meta.start)
        log.emit("marker", ["t_s": JSON.number(marker.tS, 1), "has_note": marker.note != nil])
    }

    /// The note of the pill's last marker.
    public func noteLastMarker(_ note: String?) throws {
        guard let folder else { return }
        try folder.noteLastMarker(note)
    }

    /// "Salva…" from the recap: moves `call.mp4` out of the call folder.
    public func saveVideo(of folderURL: URL, to destination: URL) throws {
        try CallFolder(url: folderURL).saveVideo(to: destination)
        log.emit("video_saved", ["folder": folderURL.lastPathComponent, "to": destination.path])
    }

    /// `captureEnded`: the capture stopped because the call was over, so a stopped stream is no interruption.
    private func finish(reason: String, discard: Bool, captureEnded: Bool = false) async {
        guard let recorder, let folder, var meta else { return }
        self.recorder = nil
        updateCaptureLog()
        endQuestion = nil
        meters?.cancel()
        meters = nil
        levels = .silent
        status = .saving
        let result = await recorder.stop(reason: reason)
        if discard {
            try? folder.discard(root: root)
            log.emit("discarded", ["folder": folder.url.lastPathComponent])
            reset(lastFolder: nil)
            return
        }
        let end = Date()
        if let since = hiddenSince { hidden.append((since, end)) }
        let start = result.videoStart ?? meta.start
        meta.start = start
        meta.end = end
        meta.durationS = result.durationS
        meta.modes = CallMeta.spans(modeTimeline, start: start)
        meta.presented = result.presented
        meta.notVisible = hidden.compactMap { interval in
            let from = max(0, interval.start.timeIntervalSince(start)).rounded(1)
            let to = min(result.durationS, interval.end.timeIntervalSince(start)).rounded(1)
            return to > from ? CallMeta.Interval(startS: from, endS: to) : nil
        }
        if let failure = Self.interruption(result.failure, captureEnded: captureEnded) {
            meta.interruptedAtS = result.durationS.rounded(1)
            lastFailure = (failure, start.addingTimeInterval(result.durationS))
            notice = L10n.format("recording_interrupted", CallFolder.clock(start.addingTimeInterval(result.durationS)), failure.displayDescription)
        }
        do { try folder.write(meta) } catch { log.emit("error", ["where": "meta.json"].merging(error.logInfo) { a, _ in a }) }
        await Self.writeOutputs(recorder: recorder, folder: folder, result: result, log: log)
        log.emit("call_saved", ["folder": folder.url.lastPathComponent, "reason": reason])
        reset(lastFolder: folder.url)
    }

    /// The failure that makes a saved call "interrotta": none when the capture stopped because the call was over, but a
    /// write failure or a full disk still is one.
    nonisolated static func interruption(_ failure: RecorderError?, captureEnded: Bool) -> RecorderError? {
        guard let failure, !(captureEnded && failure.isStreamStopped) else { return nil }
        return failure
    }

    private func reset(lastFolder: URL?) {
        currentTitle = nil
        modeTimeline = []
        folder = nil
        meta = nil
        hidden = []
        hiddenSince = nil
        currentFolder = nil
        if let lastFolder { self.lastFolder = lastFolder }
        status = .idle
    }

    /// Off the main actor: levels, sheets and manifest, voice activity, then the WAV for whisper.
    nonisolated private static func writeOutputs(recorder: Recorder, folder: CallFolder, result: RecordingResult, log: EventLog) async {
        let began = Date()
        do { try JSON.write(result.levels, to: folder.levels) } catch { log.emit("error", ["where": "levels.json"].merging(error.logInfo) { a, _ in a }) }
        do {
            let manifest = try recorder.finishKeyframes(
                durationS: result.durationS, sourceResolution: "\(result.size.width)x\(result.size.height)", hasAudio: result.hasAudio)
            log.emit("frames", ["count": manifest.frameCount, "sheets": manifest.sheets.count, "truncated": manifest.truncated])
        } catch {
            log.emit("error", ["where": "frames"].merging(error.logInfo) { a, _ in a })
        }
        let activity = VoiceActivity.analyze(call: result.levels.callDB, mic: result.levels.micDB, interval: result.levels.intervalS)
        do { try JSON.write(VoiceActivityFile(activity), to: folder.voiceActivity) } catch {
            log.emit("error", ["where": "voice-activity.json"].merging(error.logInfo) { a, _ in a })
        }
        log.emit("voice_activity", [
            "reliable": activity.reliable, "bleed_gain_db": activity.bleedGainDB.map { JSON.number($0, 1) } ?? NSNull(),
            "bleed_frames": activity.bleedFrames, "call_floor_dbfs": JSON.number(activity.callFloorDB, 1),
            "mic_floor_dbfs": JSON.number(activity.micFloorDB, 1), "segments": activity.segments.count,
            "me_s": JSON.number(Double(activity.me.filter { $0 }.count) * activity.interval, 1),
            "others_s": JSON.number(Double(activity.others.filter { $0 }.count) * activity.interval, 1),
        ])
        guard result.bytes > 0 else { return }
        do {
            let seconds = try await WhisperAudio.export(
                video: folder.video, to: folder.whisperAudio, gate: activity.reliable ? activity.me : nil, gateInterval: activity.interval)
            log.emit("whisper_wav", [
                "seconds": JSON.number(seconds, 1), "mic_gated": activity.reliable,
                "elapsed_s": JSON.number(Date().timeIntervalSince(began), 1),
            ])
        } catch {
            log.emit("error", ["where": "audio-16k.wav", "desc": "\(error)"])
        }
    }

    // MARK: Retention

    private func sweep(now: Date) {
        let report = Retention(root: root, logDirectory: Settings.logDirectory, days: Double(Settings.quarantineDays())).sweep(now: now, active: folder?.url)
        if !report.deleted.isEmpty || !report.keptForSavedVideo.isEmpty {
            log.emit("retention", ["deleted": report.deleted, "kept_for_saved_video": report.keptForSavedVideo])
        }
    }
}

/// "La call sembra finita": asked while recording out of call. `closesAt`: when the recording closes on its own,
/// nil with "Chiudi da sola" off.
public struct EndQuestion: Equatable, Sendable {
    public let id: String
    public var closesAt: Date?

    public init(id: String, closesAt: Date?) {
        self.id = id
        self.closesAt = closesAt
    }
}

/// A call found in `.ask` mode. `id` tells one call's question from the next one's.
public struct CallQuestion: Equatable, Sendable {
    public let id: String
    public let title: MeetTitle
    public var declined: Bool
    /// The mode the question opened with: the remembered one, else the default.
    public let preset: ModeChoice
    /// The mode "Registra" starts in; the eye changes it.
    public var mode: RecordingMode

    public init(id: String, title: MeetTitle, declined: Bool = false, preset: ModeChoice = ModeChoice(.normal, .default)) {
        self.id = id
        self.title = title
        self.declined = declined
        self.preset = preset
        mode = preset.mode
    }

    public var choice: ModeChoice { mode == preset.mode ? preset : ModeChoice(mode, .toggled) }
}
