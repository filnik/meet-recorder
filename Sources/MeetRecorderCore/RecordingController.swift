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
    /// "Registra anche lo schermo che presento".
    public private(set) var recordsDisplay = false
    /// The call found in `.ask` mode while it lasts and nobody pressed "Registra".
    public private(set) var question: CallQuestion?
    /// "Avvio della registrazione".
    public var recordingStart: RecordingStart {
        get { detector.mode }
        set { detector.mode = newValue }
    }

    private let root: URL
    private let log: EventLog
    private let probe: SystemProbe
    private var detector = CallDetector()
    private var recorder: Recorder?
    private var folder: CallFolder?
    private var meta: CallMeta?
    private var hiddenSince: Date?
    private var hidden: [(start: Date, end: Date)] = []
    private var loop: Task<Void, Never>?
    private var meters: Task<Void, Never>?
    private var lastSweep: Date?
    private var screenErrorLogged = false
    /// Between the start request and the recorder being up; a stop arriving then waits for it.
    private var starting = false
    private var stopDuringStart: (reason: String, discard: Bool)?

    /// Between the start request and the recorder being up: Quit then still has a recording to close.
    public var isStarting: Bool { starting }

    public init(root: URL = Settings.meetRoot, log: EventLog = .shared) {
        self.root = root
        self.log = log
        probe = SystemProbe(log: log)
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
                notice = "Serve il permesso Registrazione schermo: Impostazioni > Privacy e sicurezza, poi riapri l'app."
            } else if mic != .authorized {
                notice = "Microfono non consentito: la traccia mic resterà vuota."
            }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .seconds(Settings.pollSeconds))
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
        let snapshot: CallSnapshot
        do {
            snapshot = try await probe.snapshot(pattern: titlePattern)
            screenErrorLogged = false
        } catch {
            if !screenErrorLogged {
                screenErrorLogged = true
                log.emit("error", ["where": "SCShareableContent"].merging(error.logInfo) { a, _ in a })
                notice = "Non posso vedere le finestre: manca il permesso Registrazione schermo per Meet Recorder."
            }
            return
        }
        guard status != .saving else { return }
        let events = detector.observe(snapshot, at: Date())
        log.emitIfChanged("in_call", [
            "in_call": snapshot.inCall, "chrome_window": !snapshot.meetWindows.isEmpty, "chrome_input": snapshot.chromeInput,
            "chrome_output": snapshot.chromeOutput, "keep_alive": detector.keepAlive(snapshot), "recording": detector.isRecording,
            "suppressed": detector.suppressed, "asking": detector.isAsking,
        ])
        for event in events { await handle(event) }
        if recorder == nil, status != .saving {
            if case .pending = detector.phase { status = .waiting } else { status = .idle }
        }
    }

    private func handle(_ event: CallDetector.Event) async {
        switch event {
        case .start(let window): await startRecording(window)
        case .ask(let window):
            question = CallQuestion(id: UUID().uuidString, title: MeetTitle(window.title))
            log.emit("ask")
        case .askWithdrawn:
            question = nil
            log.emit("ask_withdrawn")
        case .stop(let reason):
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
                root: root, start: start, title: MeetTitle(window.title), days: Double(Settings.quarantineDays()))
        } catch {
            log.emit("error", ["where": "create call folder"].merging(error.logInfo) { a, _ in a })
            notice = "Non riesco a creare la cartella in \(root.path)."
            detector.recordingFailed(retry: false)
            return
        }
        let (folder, meta) = created
        let recorder = Recorder(window: scWindow, folder: folder, log: log)
        recorder.onFailure = { [weak self] error in
            Task { @MainActor in await self?.recorderFailed(error) }
        }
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
            detector.recordingFailed(retry: failure.retry)
            notice = "Registrazione non partita: \(failure.description)."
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
        // From here a stop goes straight to finish, also while the display stream below is starting.
        starting = false
        currentFolder = folder.url
        notice = nil
        status = .recording(since: start)
        meters = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let recorder = self.recorder else { return }
                self.levels = recorder.liveLevels
            }
        }
        if recordsDisplay { await recorder.setDisplayCapture(true) }
    }

    private func recorderFailed(_ error: RecorderError) async {
        guard recorder != nil else { return }
        detector.recordingFailed(retry: error.retry)
        await finish(reason: "error: \(error.description)", discard: false)
    }

    /// "Registra" on the question, also after "Non registrare": the recording starts as in automatic mode.
    public func recordAskedCall() async {
        let events = detector.accept(at: Date())
        guard !events.isEmpty else { return }
        question = nil
        log.emit("ask_answered", ["record": true])
        for event in events { await handle(event) }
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
    }

    public func setRecordsDisplay(_ on: Bool) async {
        recordsDisplay = on
        await recorder?.setDisplayCapture(on)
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

    private func finish(reason: String, discard: Bool) async {
        guard let recorder, let folder, var meta else { return }
        self.recorder = nil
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
        meta.notVisible = hidden.compactMap { interval in
            let from = max(0, interval.start.timeIntervalSince(start)).rounded(1)
            let to = min(result.durationS, interval.end.timeIntervalSince(start)).rounded(1)
            return to > from ? CallMeta.Interval(startS: from, endS: to) : nil
        }
        if let failure = result.failure {
            meta.interruptedAtS = result.durationS.rounded(1)
            lastFailure = (failure, start.addingTimeInterval(result.durationS))
            notice = "Registrazione interrotta alle \(CallFolder.clock(start.addingTimeInterval(result.durationS))): \(failure.description)."
        }
        do { try folder.write(meta) } catch { log.emit("error", ["where": "meta.json"].merging(error.logInfo) { a, _ in a }) }
        await Self.writeOutputs(recorder: recorder, folder: folder, result: result, log: log)
        log.emit("call_saved", ["folder": folder.url.lastPathComponent, "reason": reason])
        reset(lastFolder: folder.url)
    }

    private func reset(lastFolder: URL?) {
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

/// A call found in `.ask` mode. `id` tells one call's question from the next one's.
public struct CallQuestion: Equatable, Sendable {
    public let id: String
    public let title: MeetTitle
    public var declined: Bool

    public init(id: String, title: MeetTitle, declined: Bool = false) {
        self.id = id
        self.title = title
        self.declined = declined
    }
}
