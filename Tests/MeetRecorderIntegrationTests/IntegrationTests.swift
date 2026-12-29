import Foundation
import MeetRecorderCore
import MeetRecorderNotes
import MeetRecorderUI
import Testing
import UserNotifications
@testable import MeetRecorderIntegration

private func temporaryRoot() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("meet-recorder-integration-tests/\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// The log of tests that do not read it: a folder of its own, never the user's log.
private let quietLog = EventLog(
    directory: FileManager.default.temporaryDirectory.appendingPathComponent("meet-recorder-test-logs-\(UUID().uuidString)"))

private func logDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("meet-recorder-test-logs-\(UUID().uuidString)", isDirectory: true)
}

/// The `video_decision` events of a log folder, in order: (action, outcome).
private func decisions(_ directory: URL) throws -> [(action: String, outcome: String, folder: String, hasError: Bool)] {
    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    return try files.flatMap { file -> [(String, String, String, Bool)] in
        try String(contentsOf: file, encoding: .utf8).split(separator: "\n").compactMap { line in
            guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                object["ev"] as? String == "video_decision"
            else { return nil }
            return (object["action"] as? String ?? "", object["outcome"] as? String ?? "", object["folder"] as? String ?? "",
                (object["error"] as? [String: Any])?["desc"] is String)
        }
    }.map { (action: $0.0, outcome: $0.1, folder: $0.2, hasError: $0.3) }
}

/// Waits, at most five seconds, for a retry started by an action (a Task of its own) to end in a state that is not a
/// move or a failure.
@MainActor
private func settled(_ recap: RecapModel) async {
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
        try? await Task.sleep(for: .milliseconds(50))
        switch recap.video {
        case .moving, .moveFailed, .restoreFailed: continue
        default: return
        }
    }
}

/// The made-up `notes.json` of the notes package's tests.
private let notesSample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("notes/Tests/MeetRecorderNotesTests/Fixtures/notes-sample.json")

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "meet-recorder-integration-\(UUID().uuidString)")!
}

/// A finished call: 46 minutes, a 3 MB video, one Meet frame, interrupted at 40 minutes.
private func makeCall(root: URL, start: Date, title: String = "Meet - Orbit Daily") throws -> CallFolder {
    let (folder, created) = try CallFolder.create(root: root, start: start, title: MeetTitle(title))
    var meta = created
    meta.end = start.addingTimeInterval(46 * 60)
    meta.durationS = 46 * 60
    meta.interruptedAtS = 40 * 60
    try folder.write(meta)
    try Data(count: 3_000_000).write(to: folder.video)
    try Data(count: 1_000).write(to: folder.whisperAudio)
    try FileManager.default.createDirectory(at: folder.frames, withIntermediateDirectories: true)
    try Data(count: 10).write(to: folder.url.appendingPathComponent("frames/t_0.jpg"))
    let manifest: [String: Any] = [
        "video": "call.mp4", "duration_s": 46 * 60, "source_resolution": NSNull(), "has_audio": true, "mode": "live",
        "tier": 1, "frame_count": 1, "max_frames": 240, "truncated": false, "sheets": [],
        "frames": [["file": "frames/t_0.jpg", "t_s": 0]],
    ]
    try JSONSerialization.data(withJSONObject: manifest).write(to: folder.framesManifest)
    return folder
}

struct SessionMapperTests {
    let header = CallHeader(title: "Orbit Daily", code: nil)

    @Test func recordingCarriesElapsedLevelsAndTheScreenSwitch() {
        let since = Date(timeIntervalSince1970: 1000)
        let session = SessionMapper.session(
            status: .recording(since: since), header: header, levels: LiveLevels(mic: -40, call: -20),
            recordsDisplay: true, frames: 3, bytes: 42, screenGranted: true, now: since.addingTimeInterval(768))
        #expect(session == .recording(RecordingInfo(
            header: header, elapsed: 768, micDB: -40, callDB: -20, frames: 3, bytes: 42, recordsPresentedScreen: true)))
    }

    @Test func recordingCarriesTheModeAndTheRememberRow() {
        let since = Date(timeIntervalSince1970: 1000)
        let remember = RememberInfo(checked: true, label: "Orbit Daily", isCode: false)
        let session = SessionMapper.session(
            status: .recording(since: since), header: header, levels: .silent, recordsDisplay: false, frames: 0, bytes: 0,
            screenGranted: true, now: since.addingTimeInterval(5), mode: .discreet, remember: remember)
        #expect(session == .recording(RecordingInfo(header: header, elapsed: 5, mode: .discreet, remember: remember)))
    }

    @MainActor @Test func theMenuBarTakesTheModeOfTheRecordingOrOfTheOpenQuestionAndElseTheDefault() {
        let asked = CallQuestion(id: "q", title: MeetTitle("Meet - Orbit Daily"), preset: ModeChoice(.discreet, .remembered))
        var declined = asked
        declined.declined = true
        #expect(AppCoordinator.callMode(status: .recording(since: Date()), question: nil, mode: .discreet) == .discreet)
        #expect(AppCoordinator.callMode(status: .saving, question: nil, mode: .normal) == .normal)
        #expect(AppCoordinator.callMode(status: .idle, question: asked, mode: .normal) == .discreet)
        #expect(AppCoordinator.callMode(status: .waiting, question: declined, mode: .normal) == nil)
        #expect(AppCoordinator.callMode(status: .idle, question: nil, mode: .discreet) == nil)
        #expect(AppCoordinator.prompt(asked).mode == .discreet)
    }

    @Test func idleWithoutScreenRecordingIsTheDeniedCardAndSavingKeepsTheHeader() {
        let denied = SessionMapper.session(
            status: .waiting, header: nil, levels: .silent, recordsDisplay: false, frames: 0, bytes: 0,
            screenGranted: false, now: Date())
        #expect(denied == .permissionDenied)
        let saving = SessionMapper.session(
            status: .saving, header: header, levels: .silent, recordsDisplay: false, frames: 0, bytes: 0,
            screenGranted: true, now: Date())
        #expect(saving == .saving(header))
    }
}

@MainActor
struct CallLibraryTests {
    let project = ProjectOption(name: "helios-product", path: "/p/helios-product", accountConfigDir: "/u/.claude-work")

    @Test func recapReadsSizesFramesPreviewInterruptionAndCommand() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let start = Date().addingTimeInterval(-3600)
        let folder = try makeCall(root: root, start: start)
        let call = try #require(CallLibrary.read(folder.url))
        let recap = CallLibrary.recap(call, projects: [project], selectedProject: nil)
        #expect(recap.header == CallHeader(title: "Orbit Daily", code: nil))
        #expect(recap.videoBytes == 3_000_000)
        #expect(recap.audioBytes == 1_000)
        #expect(recap.frames == 1)
        #expect(recap.preview == .image(folder.url.appendingPathComponent("frames/t_0.jpg")))
        #expect(recap.interruptedAt == call.meta.start.addingTimeInterval(40 * 60))
        #expect(recap.video == .notSaved)
        #expect(recap.selectedProjectPath == project.path)
        let copied = try #require(CallLibrary.manualCommand(project: project, callFolder: folder.url.path))
        #expect(copied == "cd '/p/helios-product' && CLAUDE_CONFIG_DIR='/u/.claude-work' ~/.local/bin/claude '/call-notes \(folder.url.path)'")
        #expect(recap.commandPreview == "cd '/p/helios-product' && ~/.local/bin/claude …")
        let without = CallLibrary.recap(call, projects: [], selectedProject: nil)
        #expect(without.selectedProjectPath == nil)
        let path = Fmt.tildePath(MeetRecorderCore.Settings.projectsFile.path)
        let expected = Bundle.module.preferredLocalizations.first == "it"
            ? "Nessun progetto: aggiungilo in Impostazioni… o in \(path)"
            : "No project. Add one in Settings… or in \(path)"
        #expect(without.commandPreview == expected)
        let englishPath = try #require(Bundle.module.path(forResource: "en", ofType: "lproj"))
        let english = try #require(Bundle(path: englishPath))
        #expect(english.localizedString(forKey: "no_project_add_one_in_settings", value: nil, table: nil)
            == "No project. Add one in Settings… or in %@")
    }

    @Test func unpreparedCodexRecapOffersNoManualCommand() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeCall(root: root, start: .now)
        let project = ProjectOption(name: "orbit-app", path: root.appendingPathComponent("orbit-app").path,
                                    accountConfigDir: root.appendingPathComponent("helios").path,
                                    engine: .codex, codexStore: "file")
        let call = try #require(CallLibrary.read(folder.url))
        let recap = CallLibrary.recap(call, projects: [project], selectedProject: nil)
        #expect(!recap.manualCommandAvailable)
        #expect(CallLibrary.manualCommand(project: project, callFolder: folder.url.path) == nil)
    }

    @Test func anOldFolderInQuarantineWithoutAChoiceReadsAsNotSavedAndIsNotRewritten() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeCall(root: root, start: Date().addingTimeInterval(-3600))
        let before = try Data(contentsOf: folder.meta)
        let call = try #require(CallLibrary.read(folder.url))
        #expect(!call.meta.videoDeclined && call.meta.videoState == .quarantine)
        #expect(CallLibrary.recap(call, projects: [], selectedProject: nil).video == .notSaved)
        #expect(try Data(contentsOf: folder.meta) == before)
    }

    @Test func recentKeepsTheLastSevenDaysNewestFirstAndSkipsTheListedOnes() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let old = try makeCall(root: root, start: now.addingTimeInterval(-8 * 86400), title: "Meet - Old")
        let yesterday = try makeCall(root: root, start: now.addingTimeInterval(-86400), title: "Meet - Yesterday")
        let today = try makeCall(root: root, start: now.addingTimeInterval(-600), title: "Meet - Today")
        let open = try makeCall(root: root, start: now.addingTimeInterval(-300), title: "Meet - Open")
        let recent = CallLibrary.recent(root: root, now: now, excluding: [open.url.path])
        #expect(recent.map(\.folder.path) == [today.url.path, yesterday.url.path])
        #expect(!recent.contains { $0.folder.path == old.url.path })
    }

    @Test func diskFullAndAMissingFolderBecomeTheirOwnFailures() {
        let destination = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/call.mp4")
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        #expect(CallLibrary.moveFailure(full, destination: destination) == .diskFull)
        let other = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        #expect(CallLibrary.moveFailure(other, destination: destination) == .folderGone(destination.deletingLastPathComponent()))
    }
}

@MainActor
struct CoordinatorTests {
    @Test func notSavingKeepsTheVideoInQuarantineForTheDaysSetAndMinimizingLeavesTheVideoAsItWas() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        defaults.set(3, forKey: Settings.quarantineDaysKey)
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
        let first = try makeCall(root: root, start: Date().addingTimeInterval(-7200), title: "Meet - First")
        let second = try makeCall(root: root, start: Date().addingTimeInterval(-3600), title: "Meet - Second")
        coordinator.addRecap(first.url)
        coordinator.addRecap(second.url)
        #expect(coordinator.menu.calls.map(\.id) == [second.url.path, first.url.path])

        coordinator.handle(.dontSaveVideo(first.url.path))
        let meta = try first.readMeta()
        #expect(meta.videoState == .quarantine)
        #expect(meta.deleteAfter == meta.start.addingTimeInterval(3 * 86400))
        #expect(coordinator.recap(first.url.path)?.video == .notSaved)
        #expect(coordinator.recap(first.url.path)?.quarantineUntil == meta.deleteAfter)

        // "Minimizza" only closes the recap: the video stays as it was, not saved until its delete date.
        coordinator.menu.tab = .recordings
        coordinator.handle(.openCall(second.url.path))
        #expect(coordinator.menu.openCall == second.url.path)
        let secondBefore = try second.readMeta()
        coordinator.handle(.minimizeRecap(second.url.path))
        #expect(coordinator.menu.openCall == nil)
        #expect(try second.readMeta() == secondBefore)
        #expect(coordinator.menu.calls.map(\.id) == [second.url.path, first.url.path])
    }

    @Test func notSavingShowsTheChoiceWithTheDeleteDateAndSavingStaysPossible() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(log: quietLog,
            root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        #expect(recap.video == .notSaved)

        coordinator.handle(.dontSaveVideo(call.url.path))
        let meta = try call.readMeta()
        #expect(meta.videoDeclined)
        #expect(recap.video == .notSaved)
        #expect(recap.quarantineUntil == meta.deleteAfter)
        #expect(Fmt.notSaved(until: recap.quarantineUntil).contains(Fmt.shortDate(recap.quarantineUntil)))
        #expect(coordinator.recap(call.url.path) != nil)

        let destination = root.appendingPathComponent("saved/Orbit Daily.mp4")
        await coordinator.move(recap, to: destination)
        #expect(recap.video == .saved(destination))
        #expect(try !call.readMeta().videoDeclined)
    }

    @Test func makingNotesWritesTheRequestOfTheChosenProjectAndStartsTheRun() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let projectsFile = root.appendingPathComponent("projects.json")
        try Settings.setProjects(
            [
                NotesProject(name: "a", path: "/p/a", accountConfigDir: nil),
                NotesProject(name: "b", path: "/p/b", accountConfigDir: "/u/.claude-work"),
            ], file: projectsFile)
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: projectsFile)
        var started: [URL] = []
        coordinator.startRunner = { started.append($0.callFolder) }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let id = call.url.path

        coordinator.handle(.selectProject(id, projectPath: "/p/b"))
        #expect(await coordinator.manualNotesCommand(for: try #require(coordinator.recap(id)))?.contains("CLAUDE_CONFIG_DIR='/u/.claude-work'") == true)
        coordinator.handle(.makeNotes(id, projectPath: "/p/b", questions: ["Data del rilascio?"]))

        let url = call.url.appendingPathComponent(CallFile.request)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(object["project_root"] as? String == "/p/b")
        #expect(object["account_config_dir"] as? String == "/u/.claude-work")
        #expect(object["questions"] as? [String] == ["Data del rilascio?"])
        #expect(object["version"] as? Int == 1)
        #expect(coordinator.recap(id)?.notes == .started)
        #expect(started == [call.url])
        #expect(coordinator.slots.row?(id) != nil)
    }

    @Test func savedCodexProjectRestoresItsAccountModelEffortAndStoreIntoTheRun() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("projects.json")
        let defaults = freshDefaults()
        let account = root.appendingPathComponent("claude-demo")
        let alias = root.appendingPathComponent("helios")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: account)
        let project = root.appendingPathComponent("orbit-app")
        let initial = AppCoordinator(log: quietLog, root: root, defaults: defaults, projectsFile: file)
        initial.settings.projects = [.init(name: "orbit-app", path: project.path, accountConfigDir: alias.path,
                                           engine: .codex, codexModel: "gpt-5.4", codexEffort: "high")]
        initial.settings.codexDirectories = [alias.path]
        initial.settings.codexStores[account.resolvingSymlinksInPath().path] = "file"
        initial.handle(.settingsChanged)

        let restored = AppCoordinator(log: quietLog, root: root, defaults: defaults, projectsFile: file)
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        var request: NotesRequest?
        restored.startRunner = { request = $0.request }
        restored.addRecap(call.url)
        restored.handle(.makeNotes(call.url.path, projectPath: project.path, questions: ["Qual è la prossima tappa?"]))
        let started = try #require(request)
        #expect(started.engine == .codex)
        #expect(started.accountConfigDir == account.resolvingSymlinksInPath().path)
        #expect(started.projectRoot == project.path)
        #expect(started.codexModel == "gpt-5.4")
        #expect(started.codexEffort == "high")
        #expect(started.codexCredentialStore == .file)
        #expect(started.questions == ["Qual è la prossima tappa?"])
    }

    @Test func savingMovesTheVideoAndMarksItSaved() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(log: quietLog,
            root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let destination = root.appendingPathComponent("saved/Orbit Daily.mp4")

        await coordinator.move(recap, to: destination)

        #expect(recap.video == .saved(destination))
        #expect(FileManager.default.fileExists(atPath: destination.path))
        let meta = try call.readMeta()
        #expect(meta.videoState == .saved)
        #expect(meta.video == destination.path)
    }

    @Test func aRelaunchedRowRemembersNotSavingAndWhereTheNotesStopped() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        try call.keepInQuarantine(days: 3, declined: true)
        let record: [String: Any] = [
            "session_id": "s-1", "project_root": "/p/a", "account_config_dir": NSNull(), "started": "2026-12-07T10:32:00+01:00",
            "ended": NSNull(), "state": "failed", "error": "Limite di Claude raggiunto", "log": "/dev/null",
        ]
        try JSONSerialization.data(withJSONObject: record).write(to: call.url.appendingPathComponent(CallFile.run))

        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        #expect(recap.video == .notSaved)
        #expect(recap.notes == .started)
        guard case .failed = coordinator.runners[call.url.path]?.state else { Issue.record("no failed runner"); return }
    }

    @Test func aRunThatFailedOnTheProjectGoesBackToTheProjectChoiceAndMakingNotesWritesANewRequest() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let projectsFile = root.appendingPathComponent("projects.json")
        try Settings.setProjects([NotesProject(name: "a", path: "/p/a", accountConfigDir: nil)], file: projectsFile)
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        let record: [String: Any] = [
            "session_id": "", "project_root": "/p/gone", "account_config_dir": NSNull(), "started": "2026-12-07T10:32:00+01:00",
            "ended": NSNull(), "state": "failed", "error": "Cartella del progetto non trovata", "log": "/dev/null",
        ]
        try JSONSerialization.data(withJSONObject: record).write(to: call.url.appendingPathComponent(CallFile.run))

        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: projectsFile)
        var started = 0
        coordinator.startRunner = { _ in started += 1 }
        coordinator.addRecap(call.url)
        let id = call.url.path
        #expect(coordinator.recap(id)?.notes == .choosing)

        coordinator.recap(id)?.notes = .started
        coordinator.retryNotes(id)
        #expect(coordinator.recap(id)?.notes == .choosing)
        #expect(started == 0)

        coordinator.handle(.makeNotes(id, projectPath: "/p/a", questions: []))
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: call.url.appendingPathComponent(CallFile.request))) as? [String: Any])
        #expect(object["project_root"] as? String == "/p/a")
        #expect(coordinator.recap(id)?.notes == .started)
        #expect(started == 1)
    }

    @Test func projectEngineIgnoresCaseAndSurroundingWhitespaceAndDefaultsToClaude() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("projects.json")
        try Settings.setProjects([
            NotesProject(name: "helios", path: "/p/helios", accountConfigDir: nil, notesEngine: "Codex"),
            NotesProject(name: "orbit-app", path: "/p/orbit-app", accountConfigDir: nil, notesEngine: " codex \n"),
            NotesProject(name: "progetto-esempio", path: "/p/progetto-esempio", accountConfigDir: nil),
        ], file: file)
        let settings = AppCoordinator.settingsModel(freshDefaults(), projectsFile: file)
        #expect(settings.projects.map(\.engine) == [.codex, .codex, .claude])
    }

    @Test func retryRefreshesTheSelectedProjectsCommandAndFallsBackWhenRemoved() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("projects.json")
        try Settings.setProjects([
            NotesProject(name: "helios", path: "/p/helios", accountConfigDir: nil),
            NotesProject(name: "orbit-app", path: "/p/orbit-app", accountConfigDir: nil),
        ], file: file)
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        let id = call.url.path
        try NotesRunRecord(sessionId: "", projectRoot: "/p/orbit-app", accountConfigDir: nil,
                           started: .now, ended: .now, state: .failed, error: "Claude Code non trovato", log: "")
            .write(to: call.url.appendingPathComponent(CallFile.run))
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: file)
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(id))
        coordinator.handle(.selectProject(id, projectPath: "/p/orbit-app"))
        recap.notes = .started
        coordinator.settings.projects[1].engine = .codex
        coordinator.settings.projects[1].accountConfigDir = root.path
        coordinator.handle(.settingsChanged)
        #expect(recap.commandPreview.contains("claude"))
        coordinator.retryNotes(id)
        #expect(recap.notes == .choosing)
        #expect(recap.selectedProjectPath == "/p/orbit-app")
        #expect(recap.commandPreview.hasPrefix("codex "))
        #expect(!recap.manualCommandAvailable)

        recap.notes = .started
        coordinator.settings.projects.removeLast()
        coordinator.handle(.settingsChanged)
        coordinator.retryNotes(id)
        #expect(recap.selectedProjectPath == "/p/helios")
        #expect(recap.commandPreview == "cd '/p/helios' && ~/.local/bin/claude …")
        coordinator.settings.projects.removeAll()
        coordinator.handle(.settingsChanged)
        #expect(recap.selectedProjectPath == nil)
        #expect(!recap.manualCommandAvailable)
    }

    @Test(arguments: [NotesFailure.Kind.codexLogin, .usageLimit(resetsAt: nil)])
    func codexAccountRetriesKeepTheRequest(kind: NotesFailure.Kind) {
        let failure = NotesFailure(kind: kind, phase: .write, transcriptReady: true,
                                   logURL: URL(fileURLWithPath: "/dev/null"), engine: .codex)
        #expect(!AppCoordinator.needsNewRequest(.failed(failure)))
    }

    @Test(arguments: [nil, "codex_binary", "codex_isolation"] as [String?])
    func unavailableEngineReturnsToProjectChoiceFromRowAndWindow(code: String?) throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let projectsFile = root.appendingPathComponent("projects.json")
        let project = NotesProject(name: "helios", path: "/p/helios", accountConfigDir: "/tmp/.claude-demo")
        try Settings.setProjects([project], file: projectsFile)
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        try NotesRunRecord(sessionId: "", projectRoot: project.path, accountConfigDir: nil,
                           started: .now, ended: .now, state: .failed,
                           error: code == nil ? "Claude Code non trovato" : nil, log: "",
                           engine: code == nil ? .claude : .codex, failureCode: code)
            .write(to: call.url.appendingPathComponent(CallFile.run))
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: projectsFile)
        let shell = RecordingShell()
        coordinator.shell = shell
        var started = 0
        coordinator.startRunner = { _ in started += 1 }
        coordinator.addRecap(call.url)
        let id = call.url.path

        #expect(coordinator.recap(id)?.notes == .choosing)
        coordinator.recap(id)?.notes = .started
        let runner = try #require(coordinator.runners[id])
        coordinator.rowActions(id, runner: runner).retry()
        #expect(coordinator.recap(id)?.notes == .choosing)
        #expect(shell.popovers == 0)

        coordinator.handle(.minimizeRecap(id))
        coordinator.openNotes(id)
        let window = try #require(shell.notes.last)
        window.retry()
        #expect(coordinator.recap(id)?.notes == .choosing)
        #expect(shell.popovers == 1)
        #expect(coordinator.menu.visibleTab == .recordings && coordinator.menu.openCall == id)
        #expect(started == 0)

        coordinator.handle(.makeNotes(id, projectPath: project.path, questions: []))
        let data = try Data(contentsOf: call.url.appendingPathComponent(CallFile.request))
        let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(request["account_config_dir"] as? String == project.accountConfigDir)
        #expect(request["notes_engine"] == nil)
        #expect(started == 1)
    }

    @Test func quittingTakesDownTheStartNotification() async {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        coordinator.startNotificationID = "start-/m/call"
        #expect(!coordinator.needsShutdown)
        await coordinator.shutdown()
        #expect(shell.removed == ["start-/m/call"])
        #expect(coordinator.startNotificationID == nil)
    }

    @Test func quittingKeepsWhatWasWrittenSinceTheLastRefresh() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        func launch() -> AppCoordinator {
            AppCoordinator(log: quietLog, root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
        }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        let coordinator = launch()
        coordinator.restoreCalls()
        coordinator.refresh(now: Date())
        coordinator.recap(call.url.path)?.question = "Which racks go first?"
        await coordinator.shutdown()

        let relaunched = launch()
        relaunched.restoreCalls()
        #expect(relaunched.recap(call.url.path)?.question == "Which racks go first?")
    }

    @Test func aCallOlderThanSevenDaysStaysListedAcrossRelaunchesWhileItsQuestionIsNotSent() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        func launch(_ now: Date) -> AppCoordinator {
            let coordinator = AppCoordinator(log: quietLog, root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
            coordinator.restoreCalls(now: now)
            return coordinator
        }
        let start = Date()
        let call = try makeCall(root: root, start: start, title: "Meet - Asked")
        let other = try makeCall(root: root, start: start.addingTimeInterval(60), title: "Meet - Other")
        let first = launch(start.addingTimeInterval(6 * 86400))
        first.recap(call.url.path)?.question = "Which racks go first?"
        first.saveCalls()

        // Twice: the first relaunch must not forget it for the second one.
        for days in [8.0, 9] {
            let later = launch(start.addingTimeInterval(days * 86400))
            #expect(later.menu.calls.map(\.id) == [call.url.path])
            #expect(later.recap(call.url.path)?.question == "Which racks go first?")
            #expect(later.recap(other.url.path) == nil)
        }
        let last = launch(start.addingTimeInterval(9 * 86400))
        last.recap(call.url.path)?.question = ""
        last.saveCalls()
        #expect(launch(start.addingTimeInterval(9 * 86400)).menu.calls.isEmpty)
    }

    @Test func minimizingTheLastCallInOneTabMinimizesItInTheOther() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let older = try makeCall(root: root, start: Date().addingTimeInterval(-7200), title: "Meet - Older")
        let last = try makeCall(root: root, start: Date().addingTimeInterval(-3600), title: "Meet - Last")
        coordinator.callFinished(older.url)
        coordinator.callFinished(last.url)
        coordinator.menu.tab = .recordings
        coordinator.handle(.openCall(older.url.path))
        coordinator.handle(.minimizeRecap(older.url.path))
        #expect(coordinator.menu.openRecording == nil)
        #expect(coordinator.menu.lastCall == LastCall(id: last.url.path, isOpen: true))

        coordinator.handle(.openCall(last.url.path))
        #expect(coordinator.menu.openRecording == last.url.path)
        coordinator.handle(.minimizeRecap(last.url.path))
        #expect(coordinator.menu.openRecording == nil)
        #expect(coordinator.menu.lastCall == LastCall(id: last.url.path, isOpen: false))
    }

    @Test func aRowStaysAfterTheNotesAreDoneAndTheVideoIsDecidedAndGoesWhenItsFolderIsGone() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        try call.keepInQuarantine(days: 3, declined: true)
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("notes/Tests/MeetRecorderNotesTests/Fixtures/notes-sample.json")
        try Data(contentsOf: sample).write(to: call.url.appendingPathComponent(CallFile.notes))

        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        coordinator.addRecap(call.url)
        #expect(coordinator.recap(call.url.path)?.video == .notSaved)

        try FileManager.default.removeItem(at: call.url)
        coordinator.refresh(now: Date())
        #expect(coordinator.recap(call.url.path) == nil)
    }

    @Test func recordingsOpenInPlaceOneAtATimeAndTheirNotesOnlyFromTheirButton() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let withNotes = try makeCall(root: root, start: Date().addingTimeInterval(-7200), title: "Meet - With Notes")
        let without = try makeCall(root: root, start: Date().addingTimeInterval(-3600), title: "Meet - Without")
        try withNotes.keepInQuarantine(days: 3, declined: true)
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("notes/Tests/MeetRecorderNotesTests/Fixtures/notes-sample.json")
        try Data(contentsOf: sample).write(to: withNotes.url.appendingPathComponent(CallFile.notes))
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        coordinator.popoverWillOpen()
        #expect(coordinator.menu.calls.map(\.id) == [without.url.path, withNotes.url.path])
        #expect(coordinator.menu.visibleTab == .now && coordinator.menu.openCall == nil)

        coordinator.menu.tab = .recordings
        coordinator.handle(.openCall(without.url.path))
        #expect(coordinator.menu.openCall == without.url.path)
        coordinator.handle(.openCall(withNotes.url.path))
        #expect(coordinator.menu.openCall == withNotes.url.path)
        #expect(shell.notes.isEmpty && shell.closedPopovers == 0)
        #expect(coordinator.slots.row?(withNotes.url.path) != nil)

        coordinator.popoverWillOpen()
        #expect(coordinator.menu.visibleTab == .now && coordinator.menu.openRecording == nil)
    }

    @Test func onlyTheLastFinishedCallStaysOpenAndARecordingMinimizesIt() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let first = try makeCall(root: root, start: Date().addingTimeInterval(-7200), title: "Meet - First")
        let second = try makeCall(root: root, start: Date().addingTimeInterval(-3600), title: "Meet - Second")
        coordinator.callFinished(first.url)
        #expect(coordinator.menu.openCall == first.url.path)
        coordinator.recap(first.url.path)?.question = "Which racks go first?"
        coordinator.callFinished(second.url)
        #expect(coordinator.menu.openCall == second.url.path)
        #expect(coordinator.recap(first.url.path)?.question == "Which racks go first?")
        #expect(coordinator.recap(first.url.path)?.attention == .interrupted)
        #expect(coordinator.menu.recordingsNeedLook)

        coordinator.statusChanged(from: .waiting, to: .recording(since: Date()))
        #expect(coordinator.menu.lastCall == LastCall(id: second.url.path, isOpen: false))
        // While recording, its row opens in Recordings.
        coordinator.menu.session = .recording(RecordingInfo(header: CallHeader(title: "Third", code: nil), elapsed: 1))
        coordinator.handle(.openCall(second.url.path))
        #expect(coordinator.menu.visibleTab == .recordings && coordinator.menu.openCall == second.url.path)
    }

    @Test func aRelaunchKeepsTheUnsentQuestionAndWhatWasSeenAndOpensOnlyACallOfToday() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        func launch(_ now: Date) -> AppCoordinator {
            let coordinator = AppCoordinator(log: quietLog, root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
            coordinator.restoreCalls(now: now)
            return coordinator
        }
        // Noon, so that "today" does not depend on when the test runs.
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let old = try makeCall(root: root, start: noon.addingTimeInterval(-7200), title: "Meet - Old")
        let call = try makeCall(root: root, start: noon.addingTimeInterval(-3600))
        defaults.set([call.url.path, old.url.path], forKey: AppCoordinator.oldOpenRecapsKey)

        // The first launch after 0.1.2: what was there is not news.
        let updated = launch(noon)
        #expect(updated.menu.openCall == call.url.path && !updated.menu.recordingsNeedLook)
        #expect(defaults.object(forKey: AppCoordinator.oldOpenRecapsKey) == nil)
        updated.recap(call.url.path)?.question = "Which racks go first?"
        updated.saveCalls()

        let sameDay = launch(noon.addingTimeInterval(3600))
        #expect(sameDay.menu.openCall == call.url.path)
        #expect(sameDay.recap(call.url.path)?.question == "Which racks go first?")

        let nextDay = launch(noon.addingTimeInterval(86400))
        #expect(nextDay.menu.lastCall == nil && nextDay.menu.openCall == nil)
        #expect(nextDay.recap(call.url.path)?.attention == .questionNotSent)
        #expect(nextDay.recap(old.url.path)?.attention == nil)
    }

    @Test func notesMadeInATerminalShowUpWhenThePopoverOpens() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-7200))
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        coordinator.restoreCalls()
        #expect(coordinator.recap(call.url.path)?.attention == nil)
        try Data(contentsOf: notesSample).write(to: call.url.appendingPathComponent(CallFile.notes))
        coordinator.popoverWillOpen()
        #expect(coordinator.recap(call.url.path)?.attention == .notesReady)
        #expect(coordinator.recap(call.url.path)?.notes == .started)
    }

    @Test func aRowMinimizedAndReopenedShowsTheNotesDoneAgain() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        try Data(contentsOf: notesSample).write(to: call.url.appendingPathComponent(CallFile.notes))
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        let id = call.url.path
        coordinator.addRecap(call.url)
        #expect(coordinator.recap(id)?.notes == .started)

        coordinator.handle(.minimizeRecap(id))
        coordinator.handle(.openCall(id))
        #expect(coordinator.recap(id)?.notes == .started)
        #expect(coordinator.slots.row?(id) != nil)
    }

    @Test func aRelaunchedRowWithNotesAndNoRunnerShowsThemDoneAndItsButtonsBringTheWindowUpOnTheirTab() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        try Data(contentsOf: notesSample).write(to: call.url.appendingPathComponent(CallFile.notes))
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        let id = call.url.path
        #expect(coordinator.runners[id] == nil)

        // What the launch does for every row still open.
        coordinator.addRecap(call.url)
        let runner = try #require(coordinator.runners[id])
        guard case .done = runner.state else { Issue.record("not done: \(runner.state)"); return }
        #expect(coordinator.recap(id)?.notes == .started)
        #expect(coordinator.slots.row?(id) != nil)
        coordinator.refresh(now: Date())
        #expect(!shell.posted.contains("notes-" + id))
        #expect(shell.notes.isEmpty)

        let actions = coordinator.rowActions(id, runner: runner)
        let openNotes = try #require(actions.openNotes)
        openNotes()
        let window = try #require(shell.notes.last)
        #expect(window.tab == .notes)
        actions.openTranscript()
        #expect(shell.notes.count == 2)
        #expect(shell.notes.last === window)
        #expect(window.tab == .transcript)
        openNotes()
        #expect(window.tab == .notes)
        #expect(shell.closedPopovers == 3)
    }

    @Test func aStopNotificationActsOnlyOnTheRecordingInProgress() {
        let current = URL(fileURLWithPath: "/m/2026-12-09 1000 Orbit Daily")
        #expect(AppCoordinator.isRecording(current.path, current: current))
        #expect(!AppCoordinator.isRecording("/m/2026-12-08 0900 Old", current: current))
        #expect(!AppCoordinator.isRecording(current.path, current: nil))
        #expect(!AppCoordinator.isRecording(nil, current: current))
    }

    @Test func aCallFoundAsksOnThePillAndANotificationAndNonRegistrareLeavesOnlyThePopover() {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        var panels = 0
        coordinator.makePillPanel = { _, _ in
            panels += 1
            return nil
        }
        coordinator.settings.floatingPanel = true
        coordinator.handle(.settingsChanged)
        let question = CallQuestion(id: "q1", title: MeetTitle("Meet - Orbit Daily"))
        let prompt = CallPrompt(id: "q1", header: CallHeader(title: "Orbit Daily", code: nil))

        coordinator.questionChanged(from: nil, to: question)
        #expect(coordinator.pill.prompt == prompt)
        #expect(panels == 1)
        #expect(shell.posted == ["ask-q1"])
        #expect(sessionWhileIdle(AppCoordinator.prompt(question)) == .asking(prompt))

        var declined = question
        declined.declined = true
        coordinator.questionChanged(from: question, to: declined)
        #expect(coordinator.pill.prompt == nil)
        #expect(shell.removed == ["ask-q1"])
        #expect(sessionWhileIdle(AppCoordinator.prompt(declined)) == .asking(CallPrompt(id: "q1", header: prompt.header, declined: true)))

        coordinator.questionChanged(from: declined, to: nil)
        #expect(shell.removed == ["ask-q1"])
        #expect(shell.posted == ["ask-q1"])
        #expect(sessionWhileIdle(nil) == .idle)
    }

    @Test func theCallEndingWithdrawsAnUnansweredQuestionAndTheNextCallAsksAgain() {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        coordinator.makePillPanel = { _, _ in nil }
        let first = CallQuestion(id: "q1", title: MeetTitle("Meet - Orbit Daily"))
        let second = CallQuestion(id: "q2", title: MeetTitle("Meet – abc-defg-hij"))

        coordinator.questionChanged(from: nil, to: first)
        coordinator.questionChanged(from: first, to: nil)
        #expect(coordinator.pill.prompt == nil)
        #expect(shell.removed == ["ask-q1"])
        #expect(coordinator.askNotificationID == nil)

        coordinator.questionChanged(from: nil, to: second)
        #expect(shell.posted == ["ask-q1", "ask-q2"])
        #expect(coordinator.pill.prompt?.header == CallHeader(title: nil, code: "abc-defg-hij"))
    }

    @Test func anAnswerActsOnlyOnTheQuestionOfTheCallInProgress() {
        let current = CallQuestion(id: "q2", title: MeetTitle("Meet - Orbit Daily"))
        #expect(AppCoordinator.isAsked("q2", current: current))
        #expect(!AppCoordinator.isAsked("q1", current: current))
        #expect(!AppCoordinator.isAsked("q2", current: nil))
        #expect(!AppCoordinator.isAsked(nil, current: current))
    }

    @Test func theRecordingStartAsksByDefaultAndTheSettingReachesTheDetector() {
        let defaults = freshDefaults()
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(coordinator.settings.recordingStart == .ask)
        #expect(coordinator.controller.recordingStart == .ask)
        #expect(coordinator.menu.asksBeforeRecording)

        coordinator.settings.recordingStart = .automatic
        coordinator.handle(.settingsChanged)
        #expect(defaults.string(forKey: Settings.recordingStartKey) == "automatic")
        #expect(coordinator.controller.recordingStart == .automatic)
        #expect(!coordinator.menu.asksBeforeRecording)
        let relaunched = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(relaunched.controller.recordingStart == .automatic)
    }

    @Test func theVideoChoiceCanChangeAtAnyTimeAndMetaFollowsEachMove() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        defaults.set(3, forKey: Settings.quarantineDaysKey)
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        var dialogs = 0
        var nextFolder = root.appendingPathComponent("first", isDirectory: true)
        coordinator.pickDestination = { name, _, _ in
            dialogs += 1
            return nextFolder.appendingPathComponent(name)
        }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let name = Fmt.videoFileName(start: recap.start, header: recap.header)
        let fm = FileManager.default

        // Not saved first: the choice is not final.
        coordinator.handle(.dontSaveVideo(call.url.path))
        #expect(recap.video == .notSaved)
        #expect(try call.readMeta().videoDeclined)

        // "Salva…" always opens the dialog.
        try fm.createDirectory(at: nextFolder, withIntermediateDirectories: true)
        await coordinator.save(recap)
        let first = nextFolder.appendingPathComponent(name)
        #expect(dialogs == 1)
        #expect(shell.holds == [true, false])
        #expect(recap.video == .saved(first))
        var meta = try call.readMeta()
        #expect(meta.videoState == .saved && meta.video == first.path && !meta.videoDeclined)
        #expect(fm.fileExists(atPath: first.path) && !fm.fileExists(atPath: call.video.path))

        // Not saved again: the file comes back as call.mp4 and the call returns to quarantine.
        await coordinator.restore(recap)
        meta = try call.readMeta()
        #expect(recap.video == .notSaved)
        #expect(meta.videoState == .quarantine && meta.videoDeclined && meta.video == call.video.path)
        #expect(meta.deleteAfter >= Date().addingTimeInterval(86400 - 5))
        #expect(recap.quarantineUntil == meta.deleteAfter)
        #expect(fm.fileExists(atPath: call.video.path) && !fm.fileExists(atPath: first.path))

        // Saved again, and moved elsewhere; the row stays.
        await coordinator.save(recap)
        #expect(dialogs == 2)
        #expect(recap.video == .saved(first))
        nextFolder = root.appendingPathComponent("second", isDirectory: true)
        await coordinator.save(recap)
        let second = nextFolder.appendingPathComponent(name)
        #expect(dialogs == 3)
        #expect(recap.video == .saved(second))
        meta = try call.readMeta()
        #expect(meta.video == second.path && !meta.videoDeclined)
        #expect(fm.fileExists(atPath: second.path) && !fm.fileExists(atPath: first.path))
        #expect(coordinator.recap(call.url.path) != nil)

        // A cancelled dialog changes nothing.
        coordinator.pickDestination = { _, _, _ in nil }
        await coordinator.save(recap)
        #expect(recap.video == .saved(second))
    }

    @Test func thePopoverIsHeldOnlyWhileTheDialogIsInFrontAndTheFolderIsRememberedOnlyAfterASuccessfulMove() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let memory = SaveFolderMemory(defaults: defaults)
        let fallback = root.appendingPathComponent("fallback", isDirectory: true)
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        let open = root.appendingPathComponent("open", isDirectory: true)
        for folder in [fallback, locked, open] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        var videoWhenReleased: VideoState?
        shell.onHold = { if !$0 { videoWhenReleased = recap.video } }
        var target = locked
        coordinator.pickDestination = { name, _, _ in target.appendingPathComponent(name) }

        await coordinator.save(recap)
        guard case .moveFailed = recap.video else { Issue.record("not failed: \(recap.video)"); return }
        #expect(videoWhenReleased == .notSaved)
        #expect(shell.holds == [true, false])
        #expect(memory.initialFolder(fallback: fallback) == fallback)

        target = open
        await coordinator.save(recap)
        guard case .saved = recap.video else { Issue.record("not saved: \(recap.video)"); return }
        #expect(memory.initialFolder(fallback: fallback).path == open.path)
    }

    @Test func aFailedMoveOfASavedVideoGoesBackToSavedWithTheErrorAndTheFileWhereItWas() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let kept = root.appendingPathComponent("kept/Orbit Daily.mp4")
        await coordinator.move(recap, to: kept)
        #expect(recap.video == .saved(kept))

        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        await coordinator.move(recap, to: locked.appendingPathComponent("Orbit Daily.mp4"))

        #expect(recap.video == .saved(kept))
        #expect(recap.saveError != nil)
        #expect(FileManager.default.fileExists(atPath: kept.path))
        let meta = try call.readMeta()
        #expect(meta.videoState == .saved && meta.video == kept.path)

        // The next move clears the note.
        await coordinator.move(recap, to: root.appendingPathComponent("elsewhere/Orbit Daily.mp4"))
        #expect(recap.saveError == nil)
        #expect(recap.video == .saved(root.appendingPathComponent("elsewhere/Orbit Daily.mp4")))
    }

    @Test func aFailedNonSalvareHasItsOwnStateAndRiprovaRestoresAgain() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let saved = root.appendingPathComponent("kept/Orbit Daily.mp4")
        await coordinator.move(recap, to: saved)
        // The video is gone from where it was saved: the restore cannot work.
        let hidden = root.appendingPathComponent("kept/hidden.mp4")
        try FileManager.default.moveItem(at: saved, to: hidden)

        await coordinator.restore(recap)
        guard case .restoreFailed = recap.video else { Issue.record("not failed: \(recap.video)"); return }
        #expect(try call.readMeta().videoState == .saved)

        try FileManager.default.moveItem(at: hidden, to: saved)
        coordinator.handle(.retryMove(call.url.path))
        await settled(recap)
        #expect(recap.video == .notSaved)
        #expect(FileManager.default.fileExists(atPath: call.video.path))
        let meta = try call.readMeta()
        #expect(meta.videoState == .quarantine && meta.videoDeclined)
    }

    @Test func aRetryAfterAFailedMoveMovesToTheSameDestinationAndNonSalvareForgetsIt() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let locked = root.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let destination = locked.appendingPathComponent("Orbit Daily.mp4")
        await coordinator.move(recap, to: destination)
        guard case .moveFailed = recap.video else { Issue.record("not failed"); return }

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        coordinator.handle(.retryMove(call.url.path))
        await settled(recap)
        #expect(recap.video == .saved(destination))
    }

    @Test func everyVideoDecisionIsLoggedWithItsOutcome() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let logs = logDirectory()
        defer { try? FileManager.default.removeItem(at: logs) }
        let coordinator = AppCoordinator(
            log: EventLog(directory: logs), root: root, defaults: freshDefaults(),
            projectsFile: root.appendingPathComponent("none.json"))
        coordinator.shell = RecordingShell()
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        let other = try makeCall(root: root, start: Date().addingTimeInterval(-900), title: "Meet - Other")
        coordinator.addRecap(call.url)
        coordinator.addRecap(other.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let name = call.url.lastPathComponent

        coordinator.pickDestination = { _, _, _ in nil }
        await coordinator.save(recap)
        coordinator.handle(.dontSaveVideo(call.url.path))
        let destination = root.appendingPathComponent("saved/Orbit Daily.mp4")
        coordinator.pickDestination = { _, _, _ in destination }
        await coordinator.save(recap)
        await coordinator.restore(recap)
        coordinator.handle(.minimizeRecap(other.url.path))

        let events = try decisions(logs)
        #expect(events.map(\.action) == ["cancelled_save_panel", "decline", "save", "restore"])
        #expect(events.allSatisfy { $0.outcome == "ok" && !$0.hasError })
        #expect(events.map(\.folder) == [name, name, name, name])
        #expect(try !other.readMeta().videoDeclined)
    }

    @Test func aDeclineThatCannotBeWrittenIsLoggedAsAnErrorAndTheRowDoesNotSayNotSaved() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let logs = logDirectory()
        defer { try? FileManager.default.removeItem(at: logs) }
        let coordinator = AppCoordinator(
            log: EventLog(directory: logs), root: root, defaults: freshDefaults(),
            projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let good = try Data(contentsOf: call.meta)
        try Data("not json".utf8).write(to: call.meta)

        coordinator.handle(.dontSaveVideo(call.url.path))
        guard case .restoreFailed = recap.video else { Issue.record("not failed: \(recap.video)"); return }
        let events = try decisions(logs)
        #expect(events.map(\.action) == ["decline"] && events.map(\.outcome) == ["error"] && events[0].hasError)

        // "Riprova" writes it once meta.json is readable again.
        try good.write(to: call.meta)
        coordinator.handle(.retryMove(call.url.path))
        await settled(recap)
        #expect(recap.video == .notSaved)
        #expect(try call.readMeta().videoDeclined)
    }

    @Test func cancellingTheSavePanelChangesNeitherVideoDeclinedNorVideoState() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(
            log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        coordinator.shell = RecordingShell()
        coordinator.pickDestination = { _, _, _ in nil }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))

        // Not saved by default, then declined, then saved: the panel is cancelled in each state.
        let unchosen = try call.readMeta()
        await coordinator.save(recap)
        #expect(try call.readMeta() == unchosen && recap.video == .notSaved)

        coordinator.handle(.dontSaveVideo(call.url.path))
        let declined = try call.readMeta()
        #expect(declined.videoDeclined && declined.videoState == .quarantine)
        await coordinator.save(recap)
        #expect(try call.readMeta() == declined && recap.video == .notSaved)

        let destination = root.appendingPathComponent("saved/Orbit Daily.mp4")
        await coordinator.move(recap, to: destination)
        let saved = try call.readMeta()
        #expect(saved.videoState == .saved && !saved.videoDeclined)
        await coordinator.save(recap)
        #expect(try call.readMeta() == saved && recap.video == .saved(destination))
    }

    @Test func aDeclineIsReadBackAsNotSavedByAFreshLibraryAndByARelaunchedCoordinator() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        let coordinator = AppCoordinator(
            log: quietLog, root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        coordinator.handle(.dontSaveVideo(call.url.path))

        // A relaunch: nothing is kept in memory, the folder is read again.
        let reread = try #require(CallLibrary.read(call.url))
        #expect(CallLibrary.videoState(reread.meta) == .notSaved)
        #expect(CallLibrary.recap(reread, projects: [], selectedProject: nil).video == .notSaved)

        let relaunched = AppCoordinator(
            log: quietLog, root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
        relaunched.start()
        #expect(relaunched.recap(call.url.path)?.video == .notSaved)

        // The core on its own, as the coordinator calls it.
        let plain = try makeCall(root: root, start: Date().addingTimeInterval(-300), title: "Meet - Plain")
        try plain.keepInQuarantine(days: 7, declined: true)
        #expect(CallLibrary.videoState(try plain.readMeta()) == .notSaved)
    }

    @Test func theThumbnailOpensThePreviewOfTheVideoWhereItIsAndHoldsThePopoverUntilItCloses() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(
            log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        var shown: [URL] = []
        var close: (() -> Void)?
        coordinator.showPreview = { url, onClose in
            shown.append(url)
            close = onClose
            return true
        }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        #expect(recap.videoAvailable)

        coordinator.handle(.previewVideo(call.url.path))
        #expect(shown == [call.video] && shell.holds == [true])
        coordinator.handle(.previewVideo(call.url.path))
        #expect(shown == [call.video, call.video] && shell.holds == [true])
        close?()
        close?()
        #expect(shell.holds == [true, false])

        // Saved elsewhere: the preview follows the file.
        let destination = root.appendingPathComponent("saved/Orbit Daily.mp4")
        await coordinator.move(recap, to: destination)
        coordinator.handle(.previewVideo(call.url.path))
        #expect(shown.last == destination)
        close?()

        // The file is gone: the thumbnail is not clickable and nothing opens.
        try FileManager.default.removeItem(at: destination)
        coordinator.refresh(now: Date())
        coordinator.handle(.previewVideo(call.url.path))
        #expect(!recap.videoAvailable && shown.count == 3)
        #expect(shell.holds == [true, false, true, false])
    }

    @Test func retentionLeavesASavedVideoAlone() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(log: quietLog, root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        let destination = root.appendingPathComponent("saved/x.mp4")
        await coordinator.move(recap, to: destination)
        let report = Retention(root: root).sweep(now: Date().addingTimeInterval(30 * 86400))
        #expect(report.deleted == [call.url.lastPathComponent])
        #expect(FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func theQuestionPanelAlwaysShowsAndTheSettingGovernsOnlyTheRecordingPill() {
        let defaults = freshDefaults()
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        var panels = 0
        coordinator.makePillPanel = { _, _ in
            panels += 1
            return nil
        }
        let first = CallQuestion(id: "q1", title: MeetTitle("Meet - Orbit Daily"))
        #expect(!coordinator.settings.floatingPanel)

        // Off by default: the question is still on screen, with the notification and the popover.
        coordinator.questionChanged(from: nil, to: first)
        #expect(coordinator.pill.prompt != nil)
        #expect(coordinator.pillShown && !coordinator.menu.pillHidden && panels == 1)
        #expect(shell.posted == ["ask-q1"])

        // The × hides it for this call and "Mostra pannello" brings it back.
        coordinator.handle(.closePill)
        #expect(!coordinator.pillShown && coordinator.menu.pillHidden)
        coordinator.handle(.showPill)
        #expect(coordinator.pillShown && !coordinator.menu.pillHidden)

        // Answered with Registra: the recording pill follows the setting, which is off.
        coordinator.handle(.closePill)
        coordinator.statusChanged(from: .idle, to: .recording(since: Date()))
        coordinator.questionChanged(from: first, to: nil)
        #expect(!coordinator.pillShown && coordinator.menu.pillHidden)
        coordinator.statusChanged(from: .recording(since: Date()), to: .idle)
        #expect(!coordinator.pillShown && !coordinator.menu.pillHidden)

        // The next call is asked about on screen again, and its recording stays without a pill.
        let second = CallQuestion(id: "q2", title: MeetTitle("Meet - Orbit Daily"))
        coordinator.questionChanged(from: nil, to: second)
        #expect(coordinator.pillShown)
        coordinator.statusChanged(from: .idle, to: .recording(since: Date()))
        coordinator.questionChanged(from: second, to: nil)
        #expect(!coordinator.pillShown && coordinator.menu.pillHidden)
        coordinator.handle(.showPill)
        #expect(coordinator.pillShown)
        coordinator.statusChanged(from: .recording(since: Date()), to: .saving)
        coordinator.statusChanged(from: .saving, to: .idle)
        #expect(!coordinator.pillShown && !coordinator.menu.pillHidden)

        // On: the recording shows the pill too, and the setting is kept across a relaunch.
        coordinator.settings.floatingPanel = true
        coordinator.handle(.settingsChanged)
        #expect(defaults.bool(forKey: Settings.floatingPanelKey))
        coordinator.statusChanged(from: .idle, to: .recording(since: Date()))
        #expect(coordinator.pillShown && !coordinator.menu.pillHidden)
        coordinator.statusChanged(from: .recording(since: Date()), to: .idle)
        let relaunched = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(relaunched.settings.floatingPanel)
    }

    @Test func theEndQuestionShowsOnThePanelEvenWithThePillHiddenAndAutoCloseIsASavedSetting() {
        let defaults = freshDefaults()
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        var panels = 0
        coordinator.makePillPanel = { _, _ in
            panels += 1
            return nil
        }
        #expect(coordinator.settings.autoClose && coordinator.controller.autoClose)
        coordinator.statusChanged(from: .idle, to: .recording(since: Date()))
        coordinator.handle(.closePill)
        #expect(!coordinator.pillShown && panels == 0)
        coordinator.pill.endPrompt = EndPrompt(id: "e1", closesAt: Date().addingTimeInterval(10))
        coordinator.updatePill()
        #expect(coordinator.pillShown && panels == 1)
        // An answer to another question does nothing.
        coordinator.handle(.keepRecording("e0"))
        coordinator.handle(.closeEndedCall("e0"))
        #expect(coordinator.controller.status == .idle)
        coordinator.pill.endPrompt = nil
        coordinator.updatePill()
        #expect(!coordinator.pillShown)

        coordinator.settings.autoClose = false
        coordinator.handle(.settingsChanged)
        #expect(!coordinator.controller.autoClose)
        #expect(defaults.object(forKey: Settings.autoCloseKey) as? Bool == false)
        let relaunched = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(!relaunched.settings.autoClose && !relaunched.controller.autoClose)
    }

    @Test func thePresentedScreenIsRecordedByDefaultAndTurningItOffIsKeptAcrossARelaunch() {
        let defaults = freshDefaults()
        // An installation from before this setting: other choices saved, none about the presented screen.
        defaults.set("discreet", forKey: Settings.recordingModeKey)
        defaults.set(false, forKey: Settings.floatingPanelKey)
        func launch() -> AppCoordinator {
            AppCoordinator(log: quietLog,
                root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        }
        let coordinator = launch()
        #expect(coordinator.settings.recordsPresentedScreen && coordinator.controller.recordsDisplay)
        // The popover's switch and its hotkey.
        coordinator.handle(.setRecordsPresentedScreen(false))
        #expect(!coordinator.settings.recordsPresentedScreen && !coordinator.controller.recordsDisplay)
        let relaunched = launch()
        #expect(!relaunched.settings.recordsPresentedScreen && !relaunched.controller.recordsDisplay)
        relaunched.settings.recordsPresentedScreen = true
        relaunched.handle(.settingsChanged)
        #expect(relaunched.controller.recordsDisplay)
        #expect(launch().controller.recordsDisplay)
    }

    @Test func registraWithThePillHiddenConfirmsOnThePanelForThreeSecondsAndThenHides() {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        coordinator.shell = RecordingShell()
        coordinator.makePillPanel = { _, _ in nil }
        let question = CallQuestion(id: "q1", title: MeetTitle("Meet - Orbit Daily"))
        coordinator.questionChanged(from: nil, to: question)
        coordinator.questionChanged(from: question, to: nil)
        coordinator.expectConfirmation()
        let started = Date()
        coordinator.statusChanged(from: .idle, to: .recording(since: started))
        #expect(coordinator.pill.confirmation == .started)
        #expect(coordinator.pill.prompt == nil)

        coordinator.expireConfirmation(now: started.addingTimeInterval(2))
        #expect(coordinator.pill.confirmation == .started)
        coordinator.expireConfirmation(now: started.addingTimeInterval(4))
        #expect(coordinator.pill.confirmation == nil)

        // Not asked: a recording that starts on its own shows nothing.
        coordinator.statusChanged(from: .recording(since: started), to: .saving)
        coordinator.statusChanged(from: .saving, to: .idle)
        coordinator.statusChanged(from: .idle, to: .recording(since: started))
        #expect(coordinator.pill.confirmation == nil)
    }

    @Test func registraWithThePillOnShowsThePillAndNoConfirmation() {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        coordinator.shell = RecordingShell()
        coordinator.makePillPanel = { _, _ in nil }
        coordinator.settings.floatingPanel = true
        coordinator.handle(.settingsChanged)
        coordinator.expectConfirmation()
        coordinator.statusChanged(from: .idle, to: .recording(since: Date()))
        #expect(coordinator.pill.confirmation == nil)
        #expect(coordinator.pillShown)
    }

    @Test func aFailedStartShowsTheNoticeOnThePanelAndItGoesAwayByItself() {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        coordinator.shell = RecordingShell()
        var shown = 0
        coordinator.makePillPanel = { _, _ in
            shown += 1
            return nil
        }
        let now = Date()
        coordinator.showConfirmation(.failed("Registrazione non partita: permesso negato."), now: now)
        #expect(coordinator.pill.confirmation == .failed("Registrazione non partita: permesso negato."))
        #expect(shown == 1 && !coordinator.pillShown)
        coordinator.expireConfirmation(now: now.addingTimeInterval(2.9))
        #expect(coordinator.pill.confirmation != nil)
        coordinator.expireConfirmation(now: now.addingTimeInterval(3))
        #expect(coordinator.pill.confirmation == nil)
        #expect(!coordinator.pillShown)
    }

    @Test func overlappingHoldsKeepThePopoverOpenUntilTheLastOneIsReleased() {
        var holds = HoldCounter()
        holds.hold(true)
        holds.hold(true)
        holds.hold(false)
        #expect(holds.isHeld)
        holds.hold(false)
        #expect(!holds.isHeld)
        holds.hold(false)
        #expect(holds.count == 0)
        holds.hold(true)
        #expect(holds.isHeld)
    }

    @Test func aFinishedCallStartsNotSavedWithItsDeleteDateAndTheDefaultIsLogged() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let logs = logDirectory()
        defer { try? FileManager.default.removeItem(at: logs) }
        let defaults = freshDefaults()
        defaults.set(3, forKey: Settings.quarantineDaysKey)
        let coordinator = AppCoordinator(
            log: EventLog(directory: logs), root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
        coordinator.shell = RecordingShell()
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))

        coordinator.callFinished(call.url)
        let meta = try call.readMeta()
        #expect(meta.videoDeclined && meta.videoState == .quarantine)
        #expect(meta.deleteAfter == meta.start.addingTimeInterval(3 * 86400))
        let recap = try #require(coordinator.recap(call.url.path))
        #expect(recap.video == .notSaved && recap.quarantineUntil == meta.deleteAfter)
        let events = try decisions(logs)
        #expect(events.map(\.action) == ["default_not_saved"] && events.map(\.outcome) == ["ok"])
        #expect(events.map(\.folder) == [call.url.lastPathComponent])

        // Saving stays possible until the delete date, and minimizing the row decides nothing more.
        let destination = root.appendingPathComponent("saved/Orbit Daily.mp4")
        await coordinator.move(recap, to: destination)
        #expect(try recap.video == .saved(destination) && !call.readMeta().videoDeclined)
        coordinator.handle(.minimizeRecap(call.url.path))
        #expect(try decisions(logs).map(\.action) == ["default_not_saved", "save"])
    }

    @Test func discretaShowsNoConfirmationAndNoPillAndThePopoverOffersNoPanel() {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        coordinator.shell = RecordingShell()
        var panels = 0
        coordinator.makePillPanel = { _, _ in
            panels += 1
            return nil
        }
        coordinator.settings.floatingPanel = true
        coordinator.handle(.settingsChanged)
        coordinator.controller.setMode(.discreet, via: "switch")
        coordinator.expectConfirmation()
        coordinator.statusChanged(from: .idle, to: .recording(since: Date()))
        #expect(coordinator.pill.mode == .discreet)
        #expect(coordinator.pill.confirmation == nil)
        #expect(!coordinator.pillShown && !coordinator.menu.pillHidden && panels == 0)
        coordinator.handle(.showPill)
        #expect(!coordinator.pillShown && panels == 0)

        // The end question and a failed start still show: they need an answer or say nothing was recorded.
        coordinator.pill.endPrompt = EndPrompt(id: "e1", closesAt: Date().addingTimeInterval(10))
        coordinator.updatePill()
        #expect(coordinator.pillShown && panels == 1)
        coordinator.pill.endPrompt = nil
        coordinator.updatePill()
        #expect(!coordinator.pillShown)
        coordinator.showConfirmation(.failed("Registrazione non partita: permesso negato."), now: Date())
        #expect(panels == 2)
        coordinator.statusChanged(from: .recording(since: Date()), to: .idle)
    }

    @Test func aSwitchMidCallHidesThePillAndTheStartSignsAndTheShortcutBringsThePillBack() {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        coordinator.makePillPanel = { _, _ in nil }
        coordinator.settings.floatingPanel = true
        coordinator.handle(.settingsChanged)
        coordinator.statusChanged(from: .idle, to: .recording(since: Date()))
        coordinator.startNotificationID = "start-/m/call"
        coordinator.showConfirmation(.started, now: Date())
        #expect(coordinator.pill.mode == .normal)

        coordinator.handle(.setRecordingMode(.discreet))
        #expect(coordinator.controller.mode == .discreet && coordinator.pill.mode == .discreet)
        #expect(shell.removed == ["start-/m/call"] && coordinator.startNotificationID == nil)
        #expect(coordinator.pill.confirmation == nil)
        #expect(!coordinator.pillShown && !coordinator.menu.pillHidden)

        coordinator.toggleMode(via: "hotkey")
        #expect(coordinator.controller.mode == .normal && coordinator.pill.mode == .normal)
        #expect(coordinator.pillShown)
        #expect(shell.posted.isEmpty)
        coordinator.statusChanged(from: .recording(since: Date()), to: .idle)
    }

    @Test func theDefaultModeIsSavedAndComesBackAfterARelaunch() {
        let defaults = freshDefaults()
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(coordinator.settings.recordingMode == .normal && coordinator.controller.defaultMode == .normal)
        coordinator.settings.recordingMode = .discreet
        coordinator.handle(.settingsChanged)
        #expect(defaults.string(forKey: Settings.recordingModeKey) == "discreet")
        #expect(coordinator.controller.defaultMode == .discreet && coordinator.menu.defaultMode == .discreet)
        let relaunched = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(relaunched.settings.recordingMode == .discreet && relaunched.controller.defaultMode == .discreet)
        #expect(relaunched.menu.menuBarState.label.mark == .minus)
    }

    @Test func rememberedMeetingsCanBeChangedAndForgottenFromSettings() {
        let defaults = freshDefaults()
        let memory = MeetingMemory(defaults: defaults)
        memory.remember(MeetTitle("Meet - Orbit Daily"), mode: .discreet)
        memory.remember(MeetTitle("Meet - abc-defg-hij"), mode: .discreet)
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(coordinator.settings.rememberedMeetings.map(\.id) == ["code:abc-defg-hij", "name:orbit daily"])
        #expect(coordinator.settings.rememberedMeetings.map(\.displayName) == ["abc-defg-hij", "Orbit Daily"])

        coordinator.handle(.setRememberedMode("name:orbit daily", .normal))
        #expect(memory.lookup(MeetTitle("Meet - Orbit Daily"))?.mode == .normal)
        #expect(coordinator.settings.rememberedMeetings.last?.mode == .normal)
        coordinator.handle(.forgetMeeting("code:abc-defg-hij"))
        #expect(memory.lookup(MeetTitle("Meet - abc-defg-hij")) == nil)
        #expect(coordinator.settings.rememberedMeetings.map(\.id) == ["name:orbit daily"])
    }

    @Test func theStartNotificationIsTakenDownWhenTheRecordingEnds() {
        let coordinator = AppCoordinator(log: quietLog,
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        coordinator.startNotificationID = "start-/m/call"
        coordinator.statusChanged(from: .recording(since: Date()), to: .saving)
        coordinator.statusChanged(from: .saving, to: .idle)
        #expect(shell.removed == ["start-/m/call"])
    }
}

private func sessionWhileIdle(_ question: CallPrompt?) -> SessionState {
    SessionMapper.session(
        status: .idle, header: nil, levels: .silent, recordsDisplay: false, frames: 0, bytes: 0, screenGranted: true,
        now: Date(), question: question)
}

@MainActor
final class RecordingShell: AppShell {
    var removed: [String] = []
    var posted: [String] = []
    var popovers = 0
    var closedPopovers = 0
    var setups = 0
    var closedSetups = 0
    var holds: [Bool] = []
    var onHold: ((Bool) -> Void)?
    var notes: [NotesWindowModel] = []
    func statusItemChanged(_ state: MenuBarState) {}
    func showPopover() { popovers += 1 }
    func closePopover() { closedPopovers += 1 }
    func holdPopover(_ hold: Bool) {
        holds.append(hold)
        onHold?(hold)
    }
    func showSettings() {}
    func checkForUpdates() {}
    var updateChecks: [Bool] = []
    func setAutomaticUpdateChecks(_ enabled: Bool) { updateChecks.append(enabled) }
    func showSetup() { setups += 1 }
    func closeSetup() { closedSetups += 1 }
    func showNotes(_ model: NotesWindowModel) { notes.append(model) }
    func post(_ content: UNMutableNotificationContent, id: String) { posted.append(id) }
    func removeNotification(id: String) { removed.append(id) }
}
