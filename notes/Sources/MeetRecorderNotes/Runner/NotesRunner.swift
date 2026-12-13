import CryptoKit
import Foundation
import Observation

public enum NotesRunMode: Sendable, Equatable {
    /// prepare.py, then the minute, then the quote check.
    case full
    /// "Riprova la minuta": the transcript is there, only phases 2 and 3 run again.
    case minuteOnly
}

public struct NotesProgress: Sendable, Equatable {
    public var phase: NotesPhase
    public var startedAt: Date

    public init(phase: NotesPhase, startedAt: Date) {
        self.phase = phase
        self.startedAt = startedAt
    }
}

/// What the "Note pronte" notification says.
public struct NotesSummary: Sendable, Equatable {
    public var title: String
    public var decisions: Int
    public var actions: Int
    public var proposals: Int

    public init(title: String, decisions: Int, actions: Int, proposals: Int) {
        self.title = title
        self.decisions = decisions
        self.actions = actions
        self.proposals = proposals
    }

    public init(_ notes: NotesDocument, fallbackTitle: String) {
        self.init(
            title: notes.call.title ?? fallbackTitle, decisions: notes.decisions.count, actions: notes.actions.count,
            proposals: notes.proposalCount)
    }

    public var notificationTitle: String { "Note pronte · \(title)" }

    public var notificationBody: String {
        [
            NotesFormat.count(decisions, "decisione", "decisioni"), NotesFormat.count(actions, "azione", "azioni"),
            NotesFormat.count(proposals, "proposta", "proposte"),
        ].joined(separator: " · ")
    }
}

public enum NotesRunState: Sendable, Equatable {
    case idle
    case running(NotesProgress)
    case done(NotesSummary)
    case failed(NotesFailure)
}

/// Runs the three phases of docs/contracts.md for one call folder and publishes the state the UI binds to.
@MainActor @Observable
public final class NotesRunner {
    public private(set) var state: NotesRunState = .idle
    public private(set) var request: NotesRequest?
    /// Known from the `init` event on; "Continua in Claude" resumes it.
    public private(set) var sessionId: String?

    public let callFolder: URL
    @ObservationIgnored public let paths: NotesPaths
    @ObservationIgnored private let baseEnvironment: [String: String]
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var child: ChildProcess?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var log: RunLog?
    @ObservationIgnored private var started = Date()

    public init(
        callFolder: URL, paths: NotesPaths = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.callFolder = callFolder
        self.paths = paths
        self.baseEnvironment = environment
        self.now = now
        request = CallFolderReader.decode(NotesRequest.self, callFolder.appendingPathComponent(CallFile.request))
        sessionId = NotesRunRecord.read(callFolder.appendingPathComponent(CallFile.run)).map(\.sessionId)
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// For previews and renders: a runner that only shows `state`.
    public init(previewState: NotesRunState, callFolder: URL, request: NotesRequest?) {
        self.callFolder = callFolder
        paths = .standard
        baseEnvironment = [:]
        now = { Date() }
        self.request = request
        state = previewState
    }

    /// After a relaunch: a runner showing how the last run of this call ended, read back from `notes-run.json` and
    /// `notes.json`. nil when the call never had a run.
    public static func restored(callFolder: URL, paths: NotesPaths = .standard) -> NotesRunner? {
        guard let state = restoredState(callFolder) else { return nil }
        let runner = NotesRunner(callFolder: callFolder, paths: paths)
        runner.state = state
        return runner
    }

    static func restoredState(_ folder: URL) -> NotesRunState? {
        let record = NotesRunRecord.read(folder.appendingPathComponent(CallFile.run))
        let document = (try? Data(contentsOf: folder.appendingPathComponent(CallFile.notes)))
            .flatMap { try? NotesDocument.decode($0) }
        if let document, record == nil || record?.state == .done {
            return .done(NotesSummary(document, fallbackTitle: folder.lastPathComponent))
        }
        guard let record else { return nil }
        let ready = FileManager.default.fileExists(atPath: folder.appendingPathComponent(CallFile.transcriptSrt).path)
        let error = record.error ?? ""
        let kind: NotesFailure.Kind
        switch record.state {
        case .done, .partial: kind = error.hasPrefix("Le note non sono state copiate") ? .notPlaced : .minuteFailed
        case .running: kind = .interrupted
        case .failed:
            if error.hasPrefix("Limite di Claude") {
                kind = .usageLimit(resetsAt: restoredReset(error, ended: record.ended))
            } else if error.hasPrefix("Claude Code non trovato") {
                kind = .claudeNotFound
            } else if error.hasPrefix("La trascrizione non") {
                kind = .transcriptionFailed("")
            } else if error.hasPrefix("Cartella del progetto") {
                kind = .projectFolderMissing(record.projectRoot)
            } else {
                kind = .interrupted
            }
        }
        let logURL = folder.appendingPathComponent(CallFile.log)
        return .failed(NotesFailure(kind: kind, phase: ready ? .write : .transcribe, transcriptReady: ready, logURL: logURL))
    }

    /// The reset time back from the saved message: "…, riprova alle 14:30" (the day the run ended) or
    /// "…, riprova lun 8 dic alle 09:00" (the first such date after it).
    static func restoredReset(_ error: String, ended: Date?, calendar: Calendar = .current) -> Date? {
        guard let ended, let range = error.range(of: ", riprova ") else { return nil }
        let text = error[range.upperBound...]
        if text.hasPrefix("alle ") {
            let time = NotesFormat.formatter("HH:mm", calendar).date(from: String(text.dropFirst("alle ".count)))
            guard let time else { return nil }
            let parts = calendar.dateComponents([.hour, .minute], from: time)
            return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: ended)
        }
        // The weekday is dropped: with the year missing it may not agree with the date.
        let words = text.split(separator: " ", maxSplits: 1)
        guard words.count == 2 else { return nil }
        let formatter = NotesFormat.formatter("d MMM 'alle' HH:mm", calendar)
        formatter.defaultDate = ended
        guard let date = formatter.date(from: String(words[1])) else { return nil }
        return date < ended ? calendar.date(byAdding: .year, value: 1, to: date) : date
    }

    public var logURL: URL { callFolder.appendingPathComponent(CallFile.log) }

    public var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    public func start(_ mode: NotesRunMode = .full) {
        Task { await run(mode) }
    }

    /// Returns when the run is over; `state` says how it ended. Cancelling the task is the same as `cancel()`.
    public func run(_ mode: NotesRunMode = .full) async {
        guard !isRunning else { return }
        await withTaskCancellationHandler {
            await perform(mode)
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    /// "Interrompi": kills the process tree; the run ends as interrupted.
    public func cancel() {
        guard isRunning else { return }
        cancelled = true
        child?.terminateTree()
    }

    /// "Riprova" / "Rifai le note" / "Riprova la minuta", each from where it makes sense.
    public func retry() {
        guard case .failed(let failure) = state else { return start(.full) }
        switch failure.kind {
        case .minuteFailed, .notPlaced, .usageLimit: start(failure.transcriptReady ? .minuteOnly : .full)
        default: start(.full)
        }
    }

    // MARK: - Phases

    private func perform(_ mode: NotesRunMode) async {
        cancelled = false
        started = now()
        let log = RunLog(url: logURL)
        self.log = log
        defer {
            log.close()
            self.log = nil
        }
        log.write("=== \(NotesJSON.iso(started)) · \(mode == .full ? "note" : "solo minuta") · \(callFolder.path)")
        request = CallFolderReader.decode(NotesRequest.self, callFolder.appendingPathComponent(CallFile.request))
        guard let request else {
            log.write("! \(CallFile.request) mancante o non valido")
            return fail(.transcriptionFailed("Manca \(CallFile.request)"), phase: .transcribe, transcriptReady: false)
        }
        let environment = RunCommand.environment(
            base: baseEnvironment, home: FileManager.default.homeDirectoryForCurrentUser.path,
            accountConfigDir: request.accountConfigDir, callFolder: callFolder.path)
        sessionId = nil
        writeRecord(.running, error: nil)

        if mode == .full {
            guard await transcribe(environment: environment) else { return }
        }
        guard let data = await writeMinute(request: request, environment: environment) else { return }
        await verify(data, request: request, environment: environment)
    }

    /// Phase 1: prepare.py, with its progress lines.
    private func transcribe(environment: [String: String]) async -> Bool {
        var tracker = PhaseTracker(.transcribe)
        state = .running(NotesProgress(phase: .transcribe, startedAt: started))
        var reportedError: String?
        let outcome = await runProcess(
            "/usr/bin/env", [paths.python, paths.prepareScript, callFolder.path], directory: callFolder.path,
            environment: environment
        ) { line in
            guard let progress = PrepareLine.parse(line) else { return }
            if let error = progress.error { reportedError = error }
            if tracker.advance(to: PhaseMapper.phase(forPrepare: progress)) {
                state = .running(NotesProgress(phase: tracker.current, startedAt: started))
            }
        }
        if cancelled {
            fail(.interrupted, phase: tracker.current, transcriptReady: false)
            return false
        }
        guard outcome.status == 0 else {
            let reason = reportedError ?? outcome.stderr.split(separator: "\n").last.map(String.init) ?? ""
            fail(.transcriptionFailed(reason), phase: tracker.current, transcriptReady: false)
            return false
        }
        return true
    }

    /// Phase 2: `claude -p "/call-notes <folder>"`. Returns the structured output of the last result.
    private func writeMinute(request: NotesRequest, environment: [String: String]) async -> Data? {
        var tracker = PhaseTracker(.write)
        state = .running(NotesProgress(phase: .write, startedAt: started))
        let fileManager = FileManager.default
        guard fileManager.isExecutableFile(atPath: paths.claude) else {
            log?.write("! \(paths.claude) non trovato")
            fail(.claudeNotFound, phase: .write, transcriptReady: true)
            return nil
        }
        guard let config = SkillRunConfig.load(paths.runConfig, local: paths.localRunConfig)?
                .addingDraftsRule(callFolder: callFolder.path),
            let schema = fileManager.contents(atPath: paths.schema).map({ String(decoding: $0, as: UTF8.self) })
        else {
            let files = [paths.runConfig, paths.localRunConfig, paths.schema].compactMap { $0 }.joined(separator: ", ")
            log?.write("! \(files): uno mancante o non valido")
            fail(.minuteFailed, phase: .write, transcriptReady: true)
            return nil
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: request.projectRoot, isDirectory: &isDirectory), isDirectory.boolValue else {
            log?.write("! cartella del progetto mancante: \(request.projectRoot)")
            fail(.projectFolderMissing(request.projectRoot), phase: .write, transcriptReady: true)
            return nil
        }
        // Drafts of an earlier run must not be placed by this one (prepare.py empties it too, but "minuta" skips it).
        Self.emptyDrafts(callFolder)
        var summary = StreamSummary()
        let outcome = await runProcess(
            paths.claude,
            RunCommand.claudeArguments(callFolder: callFolder.path, schema: schema, config: config),
            directory: request.projectRoot, environment: environment
        ) { line in
            for event in ClaudeStream.parse(line: line) {
                let known = summary.sessionId != nil
                summary.add(event)
                if !known, let id = summary.sessionId {
                    sessionId = id
                    writeRecord(.running, error: nil)
                }
                if case .toolUse(let tool) = event, tracker.advance(to: PhaseMapper.phase(for: tool)) {
                    state = .running(NotesProgress(phase: tracker.current, startedAt: started))
                }
            }
        }
        if let id = summary.sessionId { sessionId = id }
        if let kind = ErrorClassifier.classify(
            cancelled: cancelled, binaryFound: outcome.launched, exitStatus: outcome.status, summary: summary,
            stderr: outcome.stderr)
        {
            fail(kind, phase: tracker.current, transcriptReady: true)
            return nil
        }
        return summary.structuredOutput
    }

    /// Phase 3: the app's own quote check, then notes.json and notes-run.json.
    private func verify(_ data: Data, request: NotesRequest, environment: [String: String]) async {
        state = .running(NotesProgress(phase: .verify, startedAt: started))
        guard let notes = try? NotesDocument.decode(data),
            var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            log?.write("! structured_output non conforme a notes.schema.json")
            return fail(.minuteFailed, phase: .verify, transcriptReady: true)
        }
        if notes.status == .partial {
            log?.write("! la skill ha risposto status partial: \(notes.coverage.note ?? "")")
            return fail(.minuteFailed, phase: .verify, transcriptReady: true)
        }
        let files = ResolvedFiles(notes.files, projectRoot: request.projectRoot)
        guard FileManager.default.fileExists(atPath: files.minute) else {
            log?.write("! minuta mancante: \(files.minute)")
            return fail(.minuteFailed, phase: .verify, transcriptReady: true)
        }
        if let problem = Self.placementProblem(callFolder: callFolder, minute: files.minute) {
            log?.write("! \(problem)")
            return fail(.notPlaced, phase: .verify, transcriptReady: true)
        }
        var output = ""
        let outcome = await runProcess(
            "/usr/bin/env", [paths.python] + RunCommand.verifyArguments(script: paths.verifyScript, files: files),
            directory: request.projectRoot, environment: environment
        ) { output += $0 + "\n" }
        if cancelled { return fail(.interrupted, phase: .verify, transcriptReady: true) }
        let checked = [0, 1].contains(outcome.status) ? VerifyOutput.parse(output) : nil
        if checked == nil { log?.write("! verify_quotes.py senza esito, resta il conteggio della skill") }
        let verify = checked ?? notes.verify
        object["verify"] = ["passed": verify.passed, "failed": verify.failed]
        do {
            try NotesJSON.write(object, to: callFolder.appendingPathComponent(CallFile.notes))
        } catch {
            log?.write("! notes.json non scritto: \(error)")
            return fail(.minuteFailed, phase: .verify, transcriptReady: true)
        }
        writeRecord(.done, error: nil, ended: now())
        log?.write("ok · verifica \(verify.passed) passate, \(verify.failed) fallite")
        state = .done(NotesSummary(notes, fallbackTitle: callFolder.lastPathComponent))
    }

    // MARK: - Helpers

    /// Empties `notes-draft/` and keeps the folder.
    static func emptyDrafts(_ folder: URL) {
        let fileManager = FileManager.default
        let drafts = folder.appendingPathComponent("notes-draft", isDirectory: true)
        if (try? drafts.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
            try? fileManager.removeItem(at: drafts)
        }
        try? fileManager.createDirectory(at: drafts, withIntermediateDirectories: true)
        for entry in (try? fileManager.contentsOfDirectory(atPath: drafts.path)) ?? [] {
            try? fileManager.removeItem(at: drafts.appendingPathComponent(entry))
        }
    }

    /// Why `minute` cannot be taken as placed: it must be the minute planned by prepare.py, and notes-placed.json (which
    /// only place_notes.py writes) must hold the digest of the file as it is now. nil when all of that holds.
    static func placementProblem(callFolder: URL, minute: String) -> String? {
        func real(_ path: String) -> String {
            realpath(path, nil).map { pointer -> String in
                defer { free(pointer) }
                return String(cString: pointer)
            } ?? path
        }
        let prepared = CallFolderReader.object(callFolder.appendingPathComponent(CallFile.prepared))
        guard let planned = (prepared?["outputs"] as? [String: Any])?["minute"] as? String else {
            return "\(CallFile.prepared) senza il percorso previsto della minuta"
        }
        guard real(planned) == real(minute) else {
            return "la minuta \(minute) non è quella prevista: \(planned)"
        }
        let placed = CallFolderReader.object(callFolder.appendingPathComponent("notes-placed.json")) as? [String: String]
        guard let recorded = placed?.first(where: { real($0.key) == real(minute) })?.value else {
            return "la minuta \(minute) non risulta copiata da place_notes.py"
        }
        guard let data = FileManager.default.contents(atPath: minute),
            SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == recorded
        else { return "la minuta \(minute) è diversa da quella copiata da place_notes.py" }
        return nil
    }

    private func fail(_ kind: NotesFailure.Kind, phase: NotesPhase, transcriptReady: Bool) {
        let failure = NotesFailure(kind: kind, phase: phase, transcriptReady: transcriptReady, logURL: logURL)
        let message = failure.message(accountName: request?.accountName ?? "claude", now: now())
        log?.write("! \(message)")
        writeRecord(kind == .minuteFailed || kind == .notPlaced ? .partial : .failed, error: message, ended: now())
        state = .failed(failure)
    }

    private func writeRecord(_ recordState: NotesRunRecord.State, error: String?, ended: Date? = nil) {
        guard let request else { return }
        let record = NotesRunRecord(
            sessionId: sessionId ?? "", projectRoot: request.projectRoot, accountConfigDir: request.accountConfigDir,
            started: started, ended: ended, state: recordState, error: error, log: logURL.path)
        do { try record.write(to: callFolder.appendingPathComponent(CallFile.run)) } catch {
            log?.write("! notes-run.json non scritto: \(error)")
        }
    }

    private struct Outcome {
        var status: Int32
        var stderr: String
        var launched: Bool
    }

    private func runProcess(
        _ executable: String, _ arguments: [String], directory: String?, environment: [String: String],
        onLine: (String) -> Void
    ) async -> Outcome {
        let shown = arguments.map { $0.count > 160 ? "<\($0.count) caratteri>" : $0 }
        log?.write("$ \(([executable] + shown).joined(separator: " "))")
        let process: ChildProcess
        do {
            process = try ChildProcess.launch(
                executable: executable, arguments: arguments, environment: environment, directory: directory)
        } catch {
            log?.write("! \(error)")
            return Outcome(status: 127, stderr: "\(error)", launched: false)
        }
        child = process
        if cancelled { process.terminateTree() }
        let log = self.log
        let errors = Task { @MainActor in
            var tail: [String] = []
            for await line in process.stderr {
                log?.write("stderr: \(line)")
                tail.append(line)
                if tail.count > 40 { tail.removeFirst() }
            }
            return tail.joined(separator: "\n")
        }
        for await line in process.stdout {
            log?.write(line)
            onLine(line)
        }
        let status = await process.exitStatus()
        let stderr = await errors.value
        child = nil
        log?.write("exit \(status)")
        return Outcome(status: status, stderr: stderr, launched: true)
    }
}

/// The raw log behind "Mostra log": every line of every process, appended run after run.
@MainActor
final class RunLog {
    let url: URL
    private var handle: FileHandle?

    init(url: URL) {
        self.url = url
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    func write(_ line: String) {
        try? handle?.write(contentsOf: Data((line + "\n").utf8))
    }

    func close() {
        try? handle?.close()
        handle = nil
    }
}
