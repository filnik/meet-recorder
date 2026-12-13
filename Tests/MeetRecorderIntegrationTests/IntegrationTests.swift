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
        #expect(recap.video == .undecided)
        #expect(recap.selectedProjectPath == project.path)
        #expect(recap.command.hasPrefix("cd '/p/helios-product' && CLAUDE_CONFIG_DIR='/u/.claude-work' "))
        #expect(recap.command.hasSuffix("'/call-notes \(folder.url.path)'"))
        let without = CallLibrary.recap(call, projects: [], selectedProject: nil)
        #expect(without.selectedProjectPath == nil)
        #expect(without.command.hasPrefix("Nessun progetto: aggiungilo in Impostazioni… o in "))
    }

    @Test func recentKeepsTheLastSevenDaysNewestFirstAndSkipsOpenRows() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let old = try makeCall(root: root, start: now.addingTimeInterval(-8 * 86400), title: "Meet - Old")
        let yesterday = try makeCall(root: root, start: now.addingTimeInterval(-86400), title: "Meet - Yesterday")
        let today = try makeCall(root: root, start: now.addingTimeInterval(-600), title: "Meet - Today")
        let open = try makeCall(root: root, start: now.addingTimeInterval(-300), title: "Meet - Open")
        let recent = CallLibrary.recent(root: root, now: now, excluding: [open.url.path])
        #expect(recent.map(\.id) == [today.url.path, yesterday.url.path])
        #expect(!recent.contains { $0.id == old.url.path })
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
    @Test func notSavingAndClosingKeepTheVideoInQuarantineForTheDaysSet() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        defaults.set(3, forKey: Settings.quarantineDaysKey)
        let coordinator = AppCoordinator(root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
        let first = try makeCall(root: root, start: Date().addingTimeInterval(-7200), title: "Meet - First")
        let second = try makeCall(root: root, start: Date().addingTimeInterval(-3600), title: "Meet - Second")
        coordinator.addRecap(first.url)
        coordinator.addRecap(second.url)
        #expect(coordinator.menu.recaps.map(\.id) == [second.url.path, first.url.path])

        coordinator.handle(.dontSaveVideo(first.url.path))
        let meta = try first.readMeta()
        #expect(meta.videoState == .quarantine)
        #expect(meta.deleteAfter == meta.start.addingTimeInterval(3 * 86400))
        #expect(coordinator.recap(first.url.path)?.video == .notSaved)
        #expect(coordinator.recap(first.url.path)?.quarantineUntil == meta.deleteAfter)

        coordinator.handle(.closeRecap(second.url.path))
        #expect(coordinator.menu.recaps.map(\.id) == [first.url.path])
        #expect(try second.readMeta().deleteAfter == second.readMeta().start.addingTimeInterval(3 * 86400))
        #expect(defaults.stringArray(forKey: AppCoordinator.openRecapsKey) == [first.url.path])
        #expect(coordinator.menu.recent.map(\.id) == [second.url.path])
    }

    @Test func notSavingShowsTheChoiceWithTheDeleteDateAndSavingStaysPossible() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(
            root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let recap = try #require(coordinator.recap(call.url.path))
        #expect(recap.video == .undecided)

        coordinator.handle(.dontSaveVideo(call.url.path))
        let meta = try call.readMeta()
        #expect(meta.videoDeclined)
        #expect(recap.video == .notSaved)
        #expect(recap.quarantineUntil == meta.deleteAfter)
        #expect(Fmt.notSaved(until: recap.quarantineUntil).hasPrefix("Non salvato: si cancella "))
        #expect(coordinator.recap(call.url.path) != nil)

        let destination = root.appendingPathComponent("saved/Orbit Daily.mp4")
        await coordinator.move(recap, to: destination)
        #expect(recap.video == .saved(destination))
        #expect(try !call.readMeta().videoDeclined)
    }

    @Test func makingNotesWritesTheRequestOfTheChosenProjectAndStartsTheRun() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let projectsFile = root.appendingPathComponent("projects.json")
        try Settings.setProjects(
            [
                NotesProject(name: "a", path: "/p/a", accountConfigDir: nil),
                NotesProject(name: "b", path: "/p/b", accountConfigDir: "/u/.claude-work"),
            ], file: projectsFile)
        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: projectsFile)
        var started: [URL] = []
        coordinator.startRunner = { started.append($0.callFolder) }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        coordinator.addRecap(call.url)
        let id = call.url.path

        coordinator.handle(.selectProject(id, projectPath: "/p/b"))
        #expect(coordinator.recap(id)?.command.contains("CLAUDE_CONFIG_DIR='/u/.claude-work'") == true)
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

    @Test func savingMovesTheVideoAndMarksItSaved() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(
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

        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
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

        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: projectsFile)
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

    @Test func claudeNotFoundAndTheNotesWindowAlsoGoBackToTheProjectChoice() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let projectsFile = root.appendingPathComponent("projects.json")
        try Settings.setProjects([NotesProject(name: "a", path: "/p/a", accountConfigDir: nil)], file: projectsFile)
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        let record: [String: Any] = [
            "session_id": "", "project_root": "/p/a", "account_config_dir": NSNull(), "started": "2026-12-07T10:32:00+01:00",
            "ended": NSNull(), "state": "failed", "error": "Claude Code non trovato", "log": "/dev/null",
        ]
        try JSONSerialization.data(withJSONObject: record).write(to: call.url.appendingPathComponent(CallFile.run))
        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: projectsFile)
        let shell = RecordingShell()
        coordinator.shell = shell
        var started = 0
        coordinator.startRunner = { _ in started += 1 }
        coordinator.addRecap(call.url)
        let id = call.url.path

        coordinator.recap(id)?.notes = .started
        coordinator.retryNotes(id)
        #expect(coordinator.recap(id)?.notes == .choosing)
        #expect(shell.popovers == 0)

        coordinator.handle(.closeRecap(id))
        #expect(coordinator.recap(id) == nil)
        coordinator.openNotes(id)
        let window = try #require(shell.notes.last)
        window.retry()
        #expect(coordinator.recap(id)?.notes == .choosing)
        #expect(shell.popovers == 1)
        #expect(started == 0)
    }

    @Test func quittingTakesDownTheStartNotification() async {
        let coordinator = AppCoordinator(
            root: URL(fileURLWithPath: "/nonexistent"), defaults: freshDefaults(), projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        coordinator.startNotificationID = "start-/m/call"
        #expect(!coordinator.needsShutdown)
        await coordinator.shutdown()
        #expect(shell.removed == ["start-/m/call"])
        #expect(coordinator.startNotificationID == nil)
    }

    @Test func aRowStaysAfterTheNotesAreDoneAndTheVideoIsDecidedAndGoesWhenItsFolderIsGone() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let call = try makeCall(root: root, start: Date().addingTimeInterval(-600))
        try call.keepInQuarantine(days: 3, declined: true)
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("notes/Tests/MeetRecorderNotesTests/Fixtures/notes-sample.json")
        try Data(contentsOf: sample).write(to: call.url.appendingPathComponent(CallFile.notes))

        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        coordinator.addRecap(call.url)
        #expect(coordinator.recap(call.url.path)?.video == .notSaved)
        #expect(coordinator.menu.recent.isEmpty)

        try FileManager.default.removeItem(at: call.url)
        coordinator.refresh(now: Date())
        #expect(coordinator.recap(call.url.path) == nil)
    }

    @Test func recentCallsComeBackAsARecapRowAndOpenTheirNotesWhenTheyHaveSome() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let withNotes = try makeCall(root: root, start: Date().addingTimeInterval(-7200), title: "Meet - With Notes")
        let without = try makeCall(root: root, start: Date().addingTimeInterval(-3600), title: "Meet - Without")
        try withNotes.keepInQuarantine(days: 3, declined: true)
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("notes/Tests/MeetRecorderNotesTests/Fixtures/notes-sample.json")
        try Data(contentsOf: sample).write(to: withNotes.url.appendingPathComponent(CallFile.notes))
        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
        let shell = RecordingShell()
        coordinator.shell = shell
        coordinator.refreshRecent()
        #expect(Set(coordinator.menu.recent.map(\.id)) == [withNotes.url.path, without.url.path])

        coordinator.handle(.openRecent(without.url.path))
        #expect(coordinator.recap(without.url.path)?.video == .undecided)
        #expect(shell.notes.isEmpty)

        coordinator.handle(.openRecent(withNotes.url.path))
        let row = try #require(coordinator.recap(withNotes.url.path))
        #expect(row.video == .notSaved)
        #expect(shell.notes.count == 1)
        coordinator.handle(.openRecent(withNotes.url.path))
        #expect(coordinator.menu.recaps.filter { $0.id == withNotes.url.path }.count == 1)
        #expect(coordinator.menu.recent.isEmpty)
    }

    @Test func aStopNotificationActsOnlyOnTheRecordingInProgress() {
        let current = URL(fileURLWithPath: "/m/2026-12-09 1000 Orbit Daily")
        #expect(AppCoordinator.isRecording(current.path, current: current))
        #expect(!AppCoordinator.isRecording("/m/2026-12-08 0900 Old", current: current))
        #expect(!AppCoordinator.isRecording(current.path, current: nil))
        #expect(!AppCoordinator.isRecording(nil, current: current))
    }

    @Test func aCallFoundAsksOnThePillAndANotificationAndNonRegistrareLeavesOnlyThePopover() {
        let coordinator = AppCoordinator(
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
        let coordinator = AppCoordinator(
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
        let coordinator = AppCoordinator(
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(coordinator.settings.recordingStart == .ask)
        #expect(coordinator.controller.recordingStart == .ask)
        #expect(coordinator.menu.asksBeforeRecording)

        coordinator.settings.recordingStart = .automatic
        coordinator.handle(.settingsChanged)
        #expect(defaults.string(forKey: Settings.recordingStartKey) == "automatic")
        #expect(coordinator.controller.recordingStart == .automatic)
        #expect(!coordinator.menu.asksBeforeRecording)
        let relaunched = AppCoordinator(
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(relaunched.controller.recordingStart == .automatic)
    }

    @Test func theVideoChoiceCanChangeAtAnyTimeAndMetaFollowsEachMove() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = freshDefaults()
        defaults.set(3, forKey: Settings.quarantineDaysKey)
        let coordinator = AppCoordinator(root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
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
        let coordinator = AppCoordinator(root: root, defaults: defaults, projectsFile: root.appendingPathComponent("none.json"))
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
        #expect(videoWhenReleased == .undecided)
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
        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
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
        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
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
        try await Task.sleep(for: .milliseconds(800))
        #expect(recap.video == .notSaved)
        #expect(FileManager.default.fileExists(atPath: call.video.path))
        let meta = try call.readMeta()
        #expect(meta.videoState == .quarantine && meta.videoDeclined)
    }

    @Test func aRetryAfterAFailedMoveMovesToTheSameDestinationAndNonSalvareForgetsIt() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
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
        try await Task.sleep(for: .milliseconds(800))
        #expect(recap.video == .saved(destination))
    }

    @Test func retentionLeavesASavedVideoAlone() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = AppCoordinator(root: root, defaults: freshDefaults(), projectsFile: root.appendingPathComponent("none.json"))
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
        let coordinator = AppCoordinator(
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
        let relaunched = AppCoordinator(
            root: URL(fileURLWithPath: "/nonexistent"), defaults: defaults, projectsFile: URL(fileURLWithPath: "/nonexistent/none.json"))
        #expect(relaunched.settings.floatingPanel)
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

    @Test func theStartNotificationIsTakenDownWhenTheRecordingEnds() {
        let coordinator = AppCoordinator(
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
private final class RecordingShell: AppShell {
    var removed: [String] = []
    var posted: [String] = []
    var popovers = 0
    var holds: [Bool] = []
    var onHold: ((Bool) -> Void)?
    var notes: [NotesWindowModel] = []
    func statusItemChanged(_ state: MenuBarState) {}
    func showPopover() { popovers += 1 }
    func closePopover() {}
    func holdPopover(_ hold: Bool) {
        holds.append(hold)
        onHold?(hold)
    }
    func showSettings() {}
    func showPermissions() {}
    func closePermissions() {}
    func showNotes(_ model: NotesWindowModel) { notes.append(model) }
    func post(_ content: UNMutableNotificationContent, id: String) { posted.append(id) }
    func removeNotification(id: String) { removed.append(id) }
}
