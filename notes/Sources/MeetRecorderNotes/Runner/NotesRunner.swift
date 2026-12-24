import CryptoKit
import Darwin
import Foundation
import Observation

public enum NotesRunMode: Sendable, Equatable {
    /// prepare.py, then the minute, then the quote check.
    case full
    /// "Riprova la minuta": the transcript is there, only phases 2 and 3 run again.
    case minuteOnly
    /// "Riprova" after a placement or a minute failure: the drafts of the last model run are checked and placed when
    /// they pass, with no new model run; otherwise this is `minuteOnly`.
    case resume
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

    public var notificationTitle: String { L10n.format("notes_ready", title) }

    public var notificationBody: String {
        [
            L10n.format("decision_count", decisions), L10n.format("action_count", actions),
            L10n.format("proposal_count", proposals),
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
    public private(set) var resolvedCodex: String?

    public let callFolder: URL
    @ObservationIgnored public private(set) var paths: NotesPaths
    @ObservationIgnored private let usesInstalledPaths: Bool
    @ObservationIgnored private let baseEnvironment: [String: String]
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var child: ChildProcess?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var log: RunLog?
    @ObservationIgnored private var started = Date()
    @ObservationIgnored private var localPhase: NotesPhase?
    @ObservationIgnored var findTools: (String, [String: String], NotesEngine) async -> NotesExecutables = {
        await NotesExecutables.find(home: $0, environment: $1, engine: $2)
    }

    public init(
        callFolder: URL, paths: NotesPaths? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.callFolder = callFolder
        self.paths = paths ?? .standard
        usesInstalledPaths = paths == nil
        resolvedCodex = paths?.codex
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
        usesInstalledPaths = false
        baseEnvironment = [:]
        now = { Date() }
        self.request = request
        state = previewState
    }

    /// After a relaunch: a runner showing how the last run of this call ended, read back from `notes-run.json` and
    /// `notes.json`. nil when the call never had a run.
    public static func restored(callFolder: URL, paths: NotesPaths? = nil) -> NotesRunner? {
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
        return .failed(restoredFailure(record, in: folder))
    }

    static func restoredFailure(_ record: NotesRunRecord, in folder: URL) -> NotesFailure {
        let ready = FileManager.default.fileExists(atPath: folder.appendingPathComponent(CallFile.transcriptSrt).path)
        let error = record.error ?? ""
        let kind: NotesFailure.Kind
        switch record.state {
        case .done, .partial:
            if record.failureCode == "preparation_required" {
                kind = .placementFailed(PlaceOutput.preparationRequired)
            } else if error.hasPrefix(NotesFailure.Kind.placementFailedMessage) || error.hasPrefix(NotesFailure.Kind.oldPlacementMessage) {
                kind = .placementFailed("")
            } else if error.hasPrefix(NotesFailure.Kind.quotesFailedMessage) {
                kind = .quotesFailed(0)
            } else {
                kind = .minuteFailed
            }
        case .running: kind = .interrupted
        case .failed:
            if record.failureCode == "codex_binary" {
                kind = .codexNotFound
            } else if record.failureCode == "codex_login" {
                kind = .codexLogin
            } else if record.failureCode == "codex_isolation" {
                kind = .codexIsolation
            } else if record.failureCode == "usage_limit" {
                kind = .usageLimit(resetsAt: record.resetsAt)
            } else if error.hasPrefix("Limite di Claude") {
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
        let phase: NotesPhase =
            switch kind {
            case .placementFailed: .place
            case .quotesFailed: .verify
            case .interrupted: record.localPhase ?? (ready ? .write : .transcribe)
            default: ready ? .write : .transcribe
            }
        return NotesFailure(kind: kind, phase: phase, transcriptReady: ready, logURL: logURL, engine: record.engine)
    }

    /// The reset time back from the saved message: "…, riprova alle 14:30" (the day the run ended) or
    /// "…, riprova lun 8 dic alle 09:00" (the first such date after it).
    static func restoredReset(_ error: String, ended: Date?, calendar: Calendar = .current) -> Date? {
        guard let ended, let range = error.range(of: ", riprova ") else { return nil }
        let text = error[range.upperBound...]
        if text.hasPrefix("alle ") {
            let time = NotesFormat.formatter("HH:mm", calendar, locale: NotesFormat.italian).date(from: String(text.dropFirst("alle ".count)))
            guard let time else { return nil }
            let parts = calendar.dateComponents([.hour, .minute], from: time)
            return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: ended)
        }
        // The weekday is dropped: with the year missing it may not agree with the date.
        let words = text.split(separator: " ", maxSplits: 1)
        guard words.count == 2 else { return nil }
        let formatter = NotesFormat.formatter("d MMM 'alle' HH:mm", calendar, locale: NotesFormat.italian)
        formatter.defaultDate = ended
        guard let date = formatter.date(from: String(words[1])) else { return nil }
        return date < ended ? calendar.date(byAdding: .year, value: 1, to: date) : date
    }

    public var logURL: URL { callFolder.appendingPathComponent(CallFile.log) }
    private var claudeCheckpoint: URL { callFolder.appendingPathComponent(".claude-answer.json") }

    private struct ClaudeAnswer: Codable {
        let answer: Data
        let sessionId: String?
    }

    public var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    var canOfferManualCommand: Bool {
        guard !isRunning, let request else { return false }
        return request.engine == .claude || CodexCommands.canRunManually(request: request, callFolder: callFolder.path)
    }

    public func start(_ mode: NotesRunMode = .full) {
        Task { await run(mode) }
    }

    /// Returns when the run is over; `state` says how it ended. Cancelling the task is the same as `cancel()`.
    public func run(_ mode: NotesRunMode = .full) async {
        guard !isRunning else { return }
        let fd = open(callFolder.resolvingSymlinksInPath().path, O_RDONLY | O_CLOEXEC | O_DIRECTORY)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let kind: NotesFailure.Kind = errno == EWOULDBLOCK ? .alreadyWriting(mode) : .minuteFailed
            sessionId = nil
            state = .failed(NotesFailure(kind: kind, phase: .write, transcriptReady: mode != .full,
                                         logURL: logURL, engine: request?.engine ?? .claude))
            return
        }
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

    /// "Riprova" / "Rifai le note" / "Riprova la minuta", each from where it makes sense: after a placement or a minute
    /// failure the drafts already written are placed when they pass the check, so the model runs again only when needed.
    public func retry() {
        guard case .failed(let failure) = state else { return start(.full) }
        switch failure.kind {
        case .alreadyWriting(let mode): start(mode)
        case .placementFailed(PlaceOutput.preparationRequired): start(.full)
        case .minuteFailed, .placementFailed: start(failure.transcriptReady ? .resume : .full)
        case .interrupted where failure.transcriptReady && [.verify, .place].contains(failure.phase): start(.resume)
        case .quotesFailed, .usageLimit, .codexLogin, .codexNotFound, .codexIsolation:
            start(failure.transcriptReady ? .minuteOnly : .full)
        default: start(.full)
        }
    }

    // MARK: - Phases

    private func perform(_ mode: NotesRunMode) async {
        cancelled = false
        let savedRun = mode == .resume ? NotesRunRecord.read(callFolder.appendingPathComponent(CallFile.run)) : nil
        localPhase = savedRun?.localPhase
        let lastSessionId = savedRun.map(\.sessionId).flatMap { $0.isEmpty ? nil : $0 } ?? sessionId
        sessionId = nil
        started = now()
        let log = RunLog(url: logURL)
        self.log = log
        defer {
            log.close()
            self.log = nil
        }
        request = CallFolderReader.decode(NotesRequest.self, callFolder.appendingPathComponent(CallFile.request))
        guard let request else {
            log.write("! \(CallFile.request) mancante o non valido")
            return fail(.transcriptionFailed("Manca \(CallFile.request)"), phase: .transcribe, transcriptReady: false)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var environment = RunCommand.environment(
            base: baseEnvironment, home: home,
            accountConfigDir: request.accountConfigDir, callFolder: callFolder.path)
        if usesInstalledPaths {
            let initialPhase = localPhase ?? (mode == .full ? .transcribe : .write)
            state = .running(NotesProgress(phase: initialPhase, startedAt: started))
            let installed = NotesPaths.installed(accountConfigDir: request.accountConfigDir)
            // Older accounts may share the default installation for the helper scripts.
            paths = request.engine == .codex ? .resources(skill: NotesPaths.codexSkill())
                : FileManager.default.fileExists(atPath: installed.prepareScript) ? installed : .standard
            // The release's placement helper enforces its preparation contract even with an older installed skill.
            if let bundled = Bundle.main.url(forResource: "place_notes", withExtension: "py",
                                             subdirectory: "call-notes/scripts") {
                paths.placeScript = bundled.path
            }
            let tools = await findTools(home, baseEnvironment, request.engine)
            paths.claude = tools.claude ?? paths.claude
            resolvedCodex = tools.codex
            paths.codex = tools.codex ?? paths.codex
            paths.python = tools.python ?? paths.python
            if let whisper = tools.whisper, environment["CALL_NOTES_WHISPER"] == nil {
                environment["CALL_NOTES_WHISPER"] = whisper
            }
            if let python = tools.python {
                environment["PATH"] = (python as NSString).deletingLastPathComponent + ":" + (environment["PATH"] ?? "")
            }
            if cancelled {
                if localPhase != nil { sessionId = lastSessionId }
                return fail(.interrupted, phase: initialPhase, transcriptReady: mode != .full)
            }
        }
        // Read the answer for `resume`. Older Claude runs saved it in the log.
        let previous: (answer: Data, sessionId: String?)?
        if mode != .resume {
            previous = nil
        } else if request.engine == .codex {
            previous = CodexDrafts(call: callFolder).previous(schema: paths.schema, id: savedRun?.sessionId)
        } else if let saved = CallFolderReader.decode(ClaudeAnswer.self, claudeCheckpoint), saved.sessionId == lastSessionId {
            previous = (saved.answer, saved.sessionId)
        } else {
            previous = Self.lastAnswer(log: logURL, claude: paths.claude)
        }
        let name = switch mode {
        case .full: "note"
        case .minuteOnly: "solo minuta"
        case .resume: "riprendo dalle bozze"
        }
        log.write("=== \(NotesJSON.iso(started)) · \(name) · \(callFolder.path)")
        sessionId = previous?.sessionId
        writeRecord(.running, error: nil)

        if mode == .full {
            guard await transcribe(environment: environment) else { return }
        }
        if let previous, DraftFiles(callFolder: callFolder).ready {
            log.write("bozze dell'ultima esecuzione: le controllo e le metto nel progetto")
            if await check(previous.answer, request: request, environment: environment, rewrite: true) { return }
            log.write("le bozze non bastano: riscrivo la minuta")
        }
        sessionId = nil
        if previous != nil || localPhase != nil {
            localPhase = nil
            writeRecord(.running, error: nil)
        }
        guard let data = await writeMinute(request: request, environment: environment) else { return }
        await check(data, request: request, environment: environment)
    }

    /// The structured output and session of a Claude run made before answers were saved outside the log.
    static func lastAnswer(log: URL, claude: String) -> (answer: Data, sessionId: String?)? {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let start = lines.lastIndex(where: {
            $0.hasPrefix("$ \(claude) ") || ($0.hasPrefix("$ ") && $0.contains("/claude -p "))
        }) else { return nil }
        var summary = StreamSummary()
        for line in lines[(start + 1)...] {
            if line.hasPrefix("=== ") || line.hasPrefix("$ ") { break }
            for event in ClaudeStream.parse(line: String(line)) { summary.add(event) }
        }
        guard summary.finalResult?.isError == false, let answer = summary.structuredOutput else { return nil }
        return (answer, summary.sessionId)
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
        if request.engine == .codex { return await writeCodex(request: request) }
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
        try? fileManager.removeItem(at: claudeCheckpoint)
        var summary = StreamSummary()
        let outcome = await runProcess(
            paths.claude,
            RunCommand.claudeArguments(callFolder: callFolder.path, schema: schema, config: config),
            directory: request.projectRoot, environment: environment, privateOutput: "\(paths.claude) -p <output riservato>"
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
        guard let answer = summary.structuredOutput else { return nil }
        do {
            try JSONEncoder().encode(ClaudeAnswer(answer: answer, sessionId: sessionId))
                .write(to: claudeCheckpoint, options: .atomic)
        } catch {
            log?.write("! Esito di Claude non salvato per la ripresa")
        }
        return answer
    }

    private func writeCodex(request: NotesRequest) async -> Data? {
        let files = FileManager.default
        let binary = CodexCommands.real(paths.codex)
        guard files.isExecutableFile(atPath: binary) else {
            fail(.codexNotFound, phase: .write, transcriptReady: true)
            return nil
        }

        let call = CodexCommands.real(callFolder.path)
        let project = CodexCommands.real(request.projectRoot)
        let skill = CodexCommands.real((paths.schema as NSString).deletingLastPathComponent)
        let account = CodexCommands.account(request.accountConfigDir)
        let store = CodexCredentialStore.resolved(request.codexCredentialStore, account: account)
        var directory: ObjCBool = false
        guard files.fileExists(atPath: project, isDirectory: &directory), directory.boolValue else {
            fail(.projectFolderMissing(project), phase: .write, transcriptReady: true)
            return nil
        }
        guard CodexCommands.canIsolate(project: project, call: call, skill: skill, account: account),
              await CodexCommands.supportsCLI(binary) else {
            fail(.codexIsolation, phase: .write, transcriptReady: true)
            return nil
        }
        guard files.fileExists(atPath: account) else {
            fail(.codexLogin, phase: .write, transcriptReady: true)
            return nil
        }

        let work = files.temporaryDirectory.appendingPathComponent("meet-recorder-\(UUID().uuidString)")
        let drafts = CodexDrafts(call: callFolder)
        do {
            try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            fail(.codexIsolation, phase: .write, transcriptReady: true)
            return nil
        }
        defer { try? files.removeItem(at: work) }
        var python: String?
        if paths.python == "/usr/bin/python3" {
            let found = try? await NotesExecutables.runProbe("/usr/bin/xcrun", ["--find", "python3"],
                ["HOME": NSHomeDirectory(), "PATH": CodexCommands.systemPath])
            python = found?.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if paths.python.hasPrefix("/") {
            python = paths.python
        }
        python = python.map(CodexCommands.real)
        let prompt: String
        do {
            try drafts.prepare()
            prompt = try CodexCommands.prompt(call: call, project: project, skill: skill, python: python)
        } catch {
            log?.write("! Configurazione della fase Codex o cartella delle bozze non valida")
            fail(.minuteFailed, phase: .write, transcriptReady: true)
            return nil
        }

        let cwd = CodexCommands.real(work.path)
        let args = CodexCommands.arguments(cwd: cwd, call: call, project: project, skill: skill,
            account: account, result: drafts.result.path, prompt: prompt, store: store,
            model: request.codexModel, effort: request.codexEffort, binary: binary, python: python)
        var stream = CodexStream()
        var tracker = PhaseTracker(.write)
        let verifier = skill + "/scripts/verify_quotes.py"
        let outcome = await runProcess(binary, args, directory: cwd,
            environment: CodexCommands.environment(account: account, home: cwd), privateOutput: "codex exec"
        ) { line in
            let phase = stream.add(line, verifier: verifier)
            if sessionId == nil, let id = stream.id {
                sessionId = id
                writeRecord(.running, error: nil)
            }
            if tracker.advance(to: phase) {
                state = .running(NotesProgress(phase: tracker.current, startedAt: started))
            }
            if stream.forbiddenTool { child?.terminateTree() }
        }
        if let usage = stream.usage {
            log?.write("Codex · input \(usage.inputTokens) · cache \(usage.cachedInputTokens) · output \(usage.outputTokens) · ragionamento \(usage.reasoningOutputTokens ?? 0)")
        }
        if stream.inconsistent { sessionId = nil }
        if let kind = stream.failure(cancelled: cancelled, missing: outcome.missing, status: outcome.status,
                                     stderr: outcome.stderr) {
            fail(kind, phase: tracker.current, transcriptReady: true)
            return nil
        }
        guard let id = stream.id, let answer = try? drafts.accept(schema: paths.schema, id: id) else {
            log?.write("! Output strutturato o bozze Codex mancanti o non validi")
            fail(.minuteFailed, phase: tracker.current, transcriptReady: true)
            return nil
        }
        return answer
    }

    /// Phase 3, "Controllo", done by the app: its own quote check on the drafts, then place_notes.py, then notes.json and
    /// notes-run.json. The model's `status` is only logged: the drafts, the check and the placement decide. With
    /// `rewrite`, drafts that cannot be used end nothing and it returns false, so the caller writes the minute again;
    /// otherwise it returns true once the run has ended either way.
    @discardableResult
    private func check(_ data: Data, request: NotesRequest, environment: [String: String], rewrite: Bool = false) async -> Bool {
        state = .running(NotesProgress(phase: .verify, startedAt: started))
        guard let notes = try? NotesDocument.decode(data),
            var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            log?.write("! structured_output non conforme a notes.schema.json")
            if rewrite { return false }
            fail(.minuteFailed, phase: .write, transcriptReady: true)
            return true
        }
        if notes.status == .partial { log?.write("la skill ha risposto status partial") }
        let drafts = DraftFiles(callFolder: callFolder)
        guard drafts.ready else {
            log?.write("! bozze della minuta o della provenienza mancanti in notes-draft/")
            if rewrite { return false }
            fail(.minuteFailed, phase: .write, transcriptReady: true)
            return true
        }
        localPhase = .verify
        writeRecord(.running, error: nil)
        var output = ""
        let transcript = callFolder.appendingPathComponent(CallFile.transcriptSrt).path
        let outcome = await runProcess(
            "/usr/bin/env",
            [paths.python] + RunCommand.verifyArguments(script: paths.verifyScript, drafts: drafts, transcript: transcript),
            directory: request.projectRoot, environment: environment, privateOutput: "verify_quotes.py"
        ) { output += $0 + "\n" }
        if cancelled {
            fail(.interrupted, phase: .verify, transcriptReady: true)
            return true
        }
        let checked = [0, 1].contains(outcome.status) ? VerifyOutput.parse(output) : nil
        guard outcome.status == 0, let verify = checked, verify.failed == 0 else {
            let failed = checked?.failed ?? 0
            if failed > 0 { log?.write("! \(failed) citazioni delle bozze non tornano con la trascrizione") }
            if rewrite { return false }
            fail(.quotesFailed(failed), phase: .verify, transcriptReady: true)
            return true
        }

        state = .running(NotesProgress(phase: .place, startedAt: started))
        localPhase = .place
        writeRecord(.running, error: nil)
        var placementEnvironment = environment
        placementEnvironment["MEET_RECORDER_REQUIRE_PREPARED_OUTPUTS"] = "1"
        var placedOutput = ""
        let placed = await runProcess(
            "/usr/bin/env", [paths.python, paths.placeScript, callFolder.path], directory: request.projectRoot,
            environment: placementEnvironment
        ) { placedOutput += $0 + "\n" }
        if cancelled {
            fail(.interrupted, phase: .place, transcriptReady: true)
            return true
        }
        guard placed.status == 0, let files = PlaceOutput.files(placedOutput), let minute = files["minute"] as? String else {
            fail(.placementFailed(PlaceOutput.reason(placed.stderr)), phase: .place, transcriptReady: true)
            return true
        }
        if let problem = Self.placementProblem(callFolder: callFolder, minute: minute) {
            log?.write("! \(problem)")
            fail(.placementFailed(""), phase: .place, transcriptReady: true)
            return true
        }
        object["status"] = "ok"
        object["files"] = files
        object["verify"] = ["passed": verify.passed, "failed": verify.failed]
        do {
            try NotesJSON.write(object, to: callFolder.appendingPathComponent(CallFile.notes))
        } catch {
            log?.write("! notes.json non scritto: \(error)")
            fail(.placementFailed(""), phase: .place, transcriptReady: true)
            return true
        }
        writeRecord(.done, error: nil, ended: now())
        if request.engine == .claude { try? FileManager.default.removeItem(at: claudeCheckpoint) }
        log?.write("ok · verifica \(verify.passed) passate, \(verify.failed) fallite · nel progetto: \(minute)")
        state = .done(NotesSummary(notes, fallbackTitle: callFolder.lastPathComponent))
        return true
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
        let failure = NotesFailure(kind: kind, phase: phase, transcriptReady: transcriptReady, logURL: logURL, engine: request?.engine ?? .claude)
        let account = request?.accountName ?? "claude"
        // Older runs recover the failure kind from this persisted Italian message.
        let (message, detail) = L10n.$bundle.withValue(L10n.resources(for: "it")) {
            (failure.message(accountName: account, now: now()), failure.detail(accountName: account))
        }
        log?.write("! \(message)" + (detail.map { " · \($0)" } ?? ""))
        let partial: Bool
        switch kind {
        case .minuteFailed, .quotesFailed, .placementFailed: partial = true
        default: partial = false
        }
        var reset: Date?
        let code: String?
        switch kind {
        case .codexNotFound: code = "codex_binary"
        case .codexLogin: code = "codex_login"
        case .codexIsolation: code = "codex_isolation"
        case .placementFailed(PlaceOutput.preparationRequired): code = "preparation_required"
        case .usageLimit(let date): code = "usage_limit"; reset = date
        default: code = nil
        }
        writeRecord(partial ? .partial : .failed, error: message, ended: now(), failureCode: code, resetsAt: reset)
        state = .failed(failure)
    }

    private func writeRecord(_ recordState: NotesRunRecord.State, error: String?, ended: Date? = nil,
                             failureCode: String? = nil, resetsAt: Date? = nil) {
        guard let request else { return }
        let record = NotesRunRecord(
            sessionId: sessionId ?? "", projectRoot: request.projectRoot, accountConfigDir: request.accountConfigDir,
            started: started, ended: ended, state: recordState, error: error, log: logURL.path, engine: request.engine,
            codexCredentialStore: request.codexCredentialStore, failureCode: failureCode, resetsAt: resetsAt,
            localPhase: recordState == .done ? nil : localPhase)
        do { try record.write(to: callFolder.appendingPathComponent(CallFile.run)) } catch {
            log?.write("! notes-run.json non scritto: \(error)")
        }
    }

    private struct Outcome {
        var status: Int32
        var stderr: String
        var launched: Bool
        var missing = false
    }

    private func runProcess(
        _ executable: String, _ arguments: [String], directory: String?, environment: [String: String],
        privateOutput: String? = nil, onLine: (String) -> Void
    ) async -> Outcome {
        let shown = arguments.map { $0.count > 160 ? "<\($0.count) caratteri>" : $0 }
        log?.write("$ " + (privateOutput ?? ([executable] + shown).joined(separator: " ")))
        let process: ChildProcess
        do {
            process = try ChildProcess.launch(
                executable: executable, arguments: arguments, environment: environment, directory: directory)
        } catch {
            log?.write(privateOutput.map { "! Avvio di \($0) non riuscito" } ?? "! \(error)")
            let missing = (error as? ChildProcessError) == .notFound(executable)
            return Outcome(status: 127, stderr: "\(error)", launched: false, missing: missing)
        }
        child = process
        if cancelled { process.terminateTree() }
        let log = self.log
        let errors = Task { @MainActor in
            var tail: [String] = []
            for await line in process.stderr {
                if privateOutput == nil { log?.write("stderr: \(line)") }
                tail.append(line)
                if tail.count > 40 { tail.removeFirst() }
            }
            return tail.joined(separator: "\n")
        }
        for await line in process.stdout {
            if privateOutput == nil { log?.write(line) }
            onLine(line)
        }
        let status = await process.exitStatus()
        let stderr = await errors.value
        child = nil
        log?.write("exit \(status)")
        return Outcome(status: status, stderr: stderr, launched: true)
    }
}

/// The log behind "Mostra log", appended run after run.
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
