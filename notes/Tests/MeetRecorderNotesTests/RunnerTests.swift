import CryptoKit
import Darwin
import Foundation
import Testing

@testable import MeetRecorderNotes

/// A call folder, a project and fake prepare.py / claude / verify_quotes.py written as shell scripts.
struct FakeSetup {
    let root: URL
    let folder: URL
    let project: URL
    let scripts: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString)")
        folder = root.appendingPathComponent("2026-12-07 0945 Orbit Daily")
        project = root.appendingPathComponent("helios-product")
        scripts = root.appendingPathComponent("scripts")
        for dir in [folder, scripts, project.appendingPathComponent("meetings")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let minute = project.appendingPathComponent("meetings/meeting-2026-12-07-0945-orbit-daily.md")
        try Data("# Orbit Daily\n".utf8).write(to: minute)
        try Self.recordPlacement(folder: folder, minute: minute, planned: minute)
        let request: [String: Any] = [
            "version": 1, "questions": ["Abbiamo fissato la data del rilascio?"], "project_root": project.path,
            "account_config_dir": NSNull(), "created": "2026-12-07T10:32:00+01:00",
        ]
        try JSONSerialization.data(withJSONObject: request).write(to: folder.appendingPathComponent("notes-request.json"))
        try #"{"model":"claude-sonnet-5-5","permission_mode":"dontAsk","allowed_tools":["Read"],"disallowed_tools":[]}"#
            .write(to: scripts.appendingPathComponent("run.json"), atomically: true, encoding: .utf8)
        try "{}".write(to: scripts.appendingPathComponent("notes.schema.json"), atomically: true, encoding: .utf8)
        try script("prepare.sh", "cat '\(Fixture.url("prepare-progress.jsonl").path)'")
        try script("verify.sh", "echo \"$3: ok 3, screen 0, without anchor 0\"; echo 'failed 0'")
        try placeScript()
    }

    /// Like place_notes.py: copies the minute draft to the planned minute, records its digest and prints the files.
    func placeScript(_ before: String = "", after: String = "") throws {
        let media = project.appendingPathComponent("media/2026-12-07-0945-orbit-daily").path
        try script(
            "place.sh",
            """
            echo place >> '\(scripts.path)/calls.txt'
            \(before)
            cp "$1/notes-draft/minute.md" '\(minute.path)' || exit 1
            sum=$(shasum -a 256 '\(minute.path)' | cut -d' ' -f1)
            printf '{"%s": "%s"}' '\(minute.path)' "$sum" > "$1/notes-placed.json"
            \(after)
            echo '{"files": {"minute": "\(minute.path)", "transcript_srt": "\(media)/transcript.srt", "transcript_txt": "\(media)/transcript.txt", "provenance": "\(media)/PROVENANCE.md", "proposals": null, "tickets": null}, "placed": ["\(minute.path)"]}'
            """)
    }

    /// A fake claude that writes the two drafts, as the skill does, then prints `fixture` through `edit`.
    func claude(_ fixture: String = "two-results.jsonl", edit: String = "cat", before: String = "") throws {
        let drafts = folder.appendingPathComponent("notes-draft").path
        try script(
            "claude",
            """
            echo claude >> '\(scripts.path)/calls.txt'
            \(before)
            mkdir -p '\(drafts)'
            printf '# Orbit Daily\\n' > '\(drafts)/minute.md'
            printf 'provenance\\n' > '\(drafts)/PROVENANCE.md'
            \(edit) '\(Fixture.url(fixture).path)'
            """)
    }

    var calls: [String] {
        ((try? String(contentsOf: scripts.appendingPathComponent("calls.txt"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    /// What prepare.py and place_notes.py leave in the call folder: the planned minute and its digest.
    static func recordPlacement(folder: URL, minute: URL, planned: URL, digestOf: URL? = nil) throws {
        let data = try Data(contentsOf: digestOf ?? minute)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try JSONSerialization.data(withJSONObject: ["outputs": ["minute": planned.path]])
            .write(to: folder.appendingPathComponent("prepared.json"))
        try JSONSerialization.data(withJSONObject: [minute.path: digest])
            .write(to: folder.appendingPathComponent("notes-placed.json"))
    }

    func script(_ name: String, _ body: String) throws {
        let url = scripts.appendingPathComponent(name)
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    var paths: NotesPaths {
        NotesPaths(
            python: "sh", prepareScript: scripts.appendingPathComponent("prepare.sh").path,
            verifyScript: scripts.appendingPathComponent("verify.sh").path,
            placeScript: scripts.appendingPathComponent("place.sh").path, claude: scripts.appendingPathComponent("claude").path,
            schema: scripts.appendingPathComponent("notes.schema.json").path,
            runConfig: scripts.appendingPathComponent("run.json").path)
    }

    var minute: URL { project.appendingPathComponent("meetings/meeting-2026-12-07-0945-orbit-daily.md") }

    func json(_ name: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(name))) as? [String: Any])
    }

    func pid(_ name: String) -> pid_t? {
        (try? String(contentsOf: scripts.appendingPathComponent(name), encoding: .utf8))
            .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@MainActor
func waitUntil(_ seconds: Double = 10, _ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() {
        guard Date() < deadline else { throw CancellationError() }
        try await Task.sleep(for: .milliseconds(50))
    }
}

@MainActor
struct RunnerTests {
    @Test(arguments: [NotesRunMode.full, .minuteOnly])
    func aBusyCallExplainsTheConflictAndRetriesTheOriginalMode(mode: NotesRunMode) async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.claude()
        let prepared = setup.scripts.appendingPathComponent("prepare-called")
        try setup.script("prepare.sh", ": > \(ClaudeCommands.quote(prepared.path))")
        let fd = open(setup.folder.path, O_RDONLY | O_CLOEXEC)
        try #require(fd >= 0)
        defer { close(fd) }
        try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)

        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths)
        await runner.run(mode)
        let busyFailure = try #require(failure(runner))
        #expect(busyFailure.kind == .alreadyWriting(mode))
        #expect(setup.calls.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: runner.logURL.path))
        L10n.$bundle.withValue(L10n.resources(for: "en")) {
            #expect(busyFailure.message(accountName: "claude") == "Notes are already being written for this call.")
            #expect(busyFailure.detail(accountName: "claude") == "Wait for the other run to finish, for example in a terminal, then click Retry.")
        }
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(busyFailure.message(accountName: "claude") == "Le note di questa call sono già in scrittura.")
            #expect(busyFailure.detail(accountName: "claude") == "Attendi che finisca l’altra esecuzione, per esempio nel terminale, poi fai clic su Riprova.")
        }

        try #require(flock(fd, LOCK_UN) == 0)
        NotesRunActions.runner(runner, openTranscript: {}).retry()
        try await waitUntil { if case .done = runner.state { true } else { false } }
        #expect(setup.calls == ["claude", "place"])
        #expect(FileManager.default.fileExists(atPath: prepared.path) == (mode == .full))
    }

    @Test func fullRunEndsAtExitAndWritesNotesAndRun() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        // A grandchild keeps stdout open after claude exits, like a background task.
        try setup.claude(
            edit: "sleep 20 & echo $! > '\(setup.scripts.path)/bg.pid'; cat",
            before: "{ pwd; echo \"$1|$2|$7|${CLAUDE_CONFIG_DIR-unset}\"; cat; } > '\(setup.scripts.path)/seen.txt'")
        let runner = NotesRunner(
            callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin", "CLAUDE_CONFIG_DIR": "/x"])
        let started = Date()
        await runner.run()
        defer { setup.pid("bg.pid").map { _ = kill($0, SIGKILL) } }

        #expect(Date().timeIntervalSince(started) < 10)
        #expect(runner.state == .done(NotesSummary(title: "Orbit Daily", decisions: 2, actions: 3, proposals: 4)))
        #expect(runner.sessionId == "5b1d7c2e-4f3a-4e8b-9c21-7a6d0e3f8b14")
        let notes = try setup.json("notes.json")
        #expect(notes["verify"] as? [String: Int] == ["passed": 3, "failed": 0])
        #expect(notes["status"] as? String == "ok")
        #expect((notes["files"] as? [String: Any])?["minute"] as? String == setup.minute.path)
        #expect((notes["files"] as? [String: Any])?["tickets"] is NSNull)
        #expect(setup.calls == ["claude", "place"])
        let run = try setup.json("notes-run.json")
        #expect(run["state"] as? String == "done")
        #expect(run["session_id"] as? String == "5b1d7c2e-4f3a-4e8b-9c21-7a6d0e3f8b14")
        #expect(run["ended"] is String)
        let seen = try String(contentsOf: setup.scripts.appendingPathComponent("seen.txt"), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
        #expect(seen[0].hasSuffix("/helios-product"))
        #expect(seen[1] == "-p|/call-notes \(setup.folder.path)|{}|unset")
        #expect(seen[2].isEmpty)
        let log = try String(contentsOf: runner.logURL, encoding: .utf8)
        #expect(log.contains("verifica 3 passate, 0 fallite"))
        #expect(!log.contains("task_notification"))
    }

    func runWithTheStandardResult(_ setup: FakeSetup, edit: String = "cat") async throws -> NotesRunner {
        try setup.claude(edit: edit)
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run()
        return runner
    }

    func expectPartial(_ runner: NotesRunner, _ setup: FakeSetup, kind: NotesFailure.Kind) throws {
        guard case .failed(let failure) = runner.state else { Issue.record("not failed: \(runner.state)"); return }
        #expect(failure.kind == kind)
        #expect(try setup.json("notes-run.json")["state"] as? String == "partial")
        #expect(!FileManager.default.fileExists(atPath: setup.folder.appendingPathComponent("notes.json").path))
    }

    func failure(_ runner: NotesRunner) -> NotesFailure? {
        if case .failed(let failure) = runner.state { return failure }
        Issue.record("not failed: \(runner.state)")
        return nil
    }

    @Test func aPlacementThatFailsIsItsOwnStepAndRiprovaPlacesTheSameDraftsWithoutANewModelRun() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.placeScript("echo \"place_notes: [Errno 1] Operation not permitted: '$1/notes-placed.json'\" >&2; exit 1")
        let runner = try await runWithTheStandardResult(setup)
        let failed = try #require(failure(runner))
        #expect(failed.kind == .placementFailed("[Errno 1] Operation not permitted: '\(setup.folder.path)/notes-placed.json'"))
        #expect(failed.phase == .place)
        #expect(L10n.$bundle.withValue(L10n.resources(for: "it")) { failed.message(accountName: "claude") } == "Minuta scritta, non ancora nel progetto.")
        try expectPartial(runner, setup, kind: failed.kind)
        #expect(try setup.json("notes-run.json")["error"] as? String == "Minuta scritta, non ancora nel progetto.")
        let restoredRunner = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths))
        let restored = try #require(failure(restoredRunner))
        #expect(restored.kind == .placementFailed("") && restored.phase == .place)

        try setup.placeScript()
        runner.retry()
        try await waitUntil { if case .done = runner.state { return true } else { return false } }
        #expect(setup.calls == ["claude", "place", "place"])
        #expect(runner.sessionId == "5b1d7c2e-4f3a-4e8b-9c21-7a6d0e3f8b14")
        #expect(try setup.json("notes-run.json")["session_id"] as? String == "5b1d7c2e-4f3a-4e8b-9c21-7a6d0e3f8b14")
        #expect(try String(contentsOf: setup.minute, encoding: .utf8) == "# Orbit Daily\n")
    }

    @Test func aMinuteThatIsNotThePlannedOneOrNotTheRecordedOneIsNotDone() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.placeScript()
        try FakeSetup.recordPlacement(
            folder: setup.folder, minute: setup.minute, planned: setup.project.appendingPathComponent("meetings/other.md"))
        let runner = try await runWithTheStandardResult(setup)
        try expectPartial(runner, setup, kind: .placementFailed(""))

        try FakeSetup.recordPlacement(folder: setup.folder, minute: setup.minute, planned: setup.minute)
        try setup.placeScript(after: "printf x >> '\(setup.minute.path)'")
        try expectPartial(try await runWithTheStandardResult(setup), setup, kind: .placementFailed(""))
    }

    @Test func theModelSaysPartialButTheAppDecidesOnTheDraftsAndTheirCheck() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        let runner = try await runWithTheStandardResult(
            setup, edit: """
            sed -e 's/"status": "ok"/"status": "partial"/' -e 's/"note": null/"note": "copertura riservata"/'
            """)
        guard case .done = runner.state else { Issue.record("not done: \(runner.state)"); return }
        #expect(try setup.json("notes.json")["status"] as? String == "ok")
        let log = try String(contentsOf: runner.logURL, encoding: .utf8)
        #expect(log.contains("status partial"))
        #expect(log.contains("verifica 3 passate, 0 fallite"))
        #expect(!log.contains("copertura riservata"))

        try setup.script("claude", "cat '\(Fixture.url("two-results.jsonl").path)'")
        let noDrafts = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        try FileManager.default.removeItem(at: setup.folder.appendingPathComponent("notes.json"))
        await noDrafts.run()
        #expect(failure(noDrafts)?.kind == .minuteFailed)
        #expect(failure(noDrafts)?.phase == .write)
    }

    @Test func quotesThatFailTheAppsCheckAreNotPlacedAndRiprovaWritesTheMinuteAgain() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script("verify.sh", "echo \"$3: ok 3, screen 0, without anchor 0\"; echo 'failed 2'; exit 1")
        let runner = try await runWithTheStandardResult(setup)
        let failed = try #require(failure(runner))
        #expect(failed.kind == .quotesFailed(2) && failed.phase == .verify)
        #expect(L10n.$bundle.withValue(L10n.resources(for: "it")) { failed.detail(accountName: "claude") } == "2 citazioni non trovate nella trascrizione.")
        try expectPartial(runner, setup, kind: .quotesFailed(2))
        #expect(setup.calls == ["claude"])

        try setup.script("verify.sh", "echo \"$3: ok 3, screen 0, without anchor 0\"; echo 'failed 0'")
        runner.retry()
        try await waitUntil { if case .done = runner.state { return true } else { return false } }
        #expect(setup.calls == ["claude", "claude", "place"])
    }

    @Test func verifierErrorPreventsClaudePlacementEvenWhenTheModelReportsNoFailures() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script("verify.sh", "echo verify >> '\(setup.scripts.path)/calls.txt'; exit 2")
        let runner = try await runWithTheStandardResult(setup)
        try expectPartial(runner, setup, kind: .quotesFailed(0))
        #expect(failure(runner)?.phase == .verify)
        #expect(try setup.json(CallFile.run)["error"] as? String == NotesFailure.Kind.quotesFailedMessage)
        #expect(setup.calls == ["claude", "verify"])
    }

    @Test(arguments: [NotesPhase.verify, .place], [false, true])
    func retryAfterInterruptingAfterTheDraftsSkipsTheModel(phase: NotesPhase, reopen: Bool) async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.claude()
        let transcript = setup.folder.appendingPathComponent(CallFile.transcriptSrt)
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: transcript)
        let delay = "echo waiting >> '\(setup.scripts.path)/calls.txt'; sleep 30"
        if phase == .verify {
            try setup.script("verify.sh", delay)
        } else {
            try setup.placeScript(delay)
        }
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        let task = Task { await runner.run(.minuteOnly) }
        try await waitUntil { setup.calls.contains("waiting") }
        runner.cancel()
        await task.value
        let interrupted = try #require(failure(runner))
        #expect(interrupted.kind == .interrupted && interrupted.phase == phase && interrupted.transcriptReady)

        try setup.script("verify.sh", "echo 'verifica: ok 3'; echo 'failed 0'")
        try setup.placeScript()
        let recovered = reopen ? try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths)) : runner
        #expect(failure(recovered)?.phase == phase)
        recovered.retry()
        try await waitUntil { if case .done = recovered.state { return true } else { return false } }
        #expect(setup.calls.filter { $0 == "claude" }.count == 1)
        #expect(setup.calls.last == "place")
    }

    @Test(arguments: [false, true])
    func retryPreparesAgainWhenThePlacementPlanChanged(reopen: Bool) async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.claude()
        let transcript = setup.folder.appendingPathComponent(CallFile.transcriptSrt)
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: transcript)
        try setup.script("prepare.sh", "echo prepare >> '\(setup.scripts.path)/calls.txt'; touch \"$1/prepared-again\"")
        try setup.placeScript("""
        if [ ! -f "$1/prepared-again" ]; then
            echo 'place_notes: \(PlaceOutput.preparationRequired)' >&2
            exit 1
        fi
        """)
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run(.minuteOnly)
        #expect(failure(runner)?.kind == .placementFailed(PlaceOutput.preparationRequired))
        let recovered = reopen ? try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths)) : runner
        #expect(failure(recovered)?.kind == .placementFailed(PlaceOutput.preparationRequired))
        recovered.retry()
        try await waitUntil { !recovered.isRunning && setup.calls.filter { $0 == "place" }.count == 2 }
        guard case .done = recovered.state else {
            Issue.record("Expected a complete run after preparing the updated destinations")
            return
        }
        #expect(setup.calls == ["claude", "place", "prepare", "claude", "place"])
    }

    @Test func stoppingAResumeDuringToolDiscoveryPreservesTheLocalCheckpoint() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.claude()
        let transcript = setup.folder.appendingPathComponent(CallFile.transcriptSrt)
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: transcript)
        try setup.script("verify.sh", "echo verifying >> '\(setup.scripts.path)/calls.txt'; sleep 30")
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        let task = Task { await runner.run(.minuteOnly) }
        defer { task.cancel() }
        try await waitUntil { setup.calls.contains("verifying") }
        runner.cancel()
        await task.value
        let first = try #require(NotesRunRecord.read(setup.folder.appendingPathComponent(CallFile.run)))
        #expect(first.localPhase == .verify && !first.sessionId.isEmpty)

        let interrupted = try #require(NotesRunner.restored(callFolder: setup.folder))
        let (discovery, signal) = AsyncStream<Void>.makeStream()
        var discovering = false
        interrupted.findTools = { _, _, _ in
            discovering = true
            for await _ in discovery {}
            return NotesExecutables()
        }
        defer {
            interrupted.cancel()
            signal.finish()
        }
        interrupted.retry()
        try await waitUntil { discovering }
        interrupted.cancel()
        signal.finish()
        try await waitUntil { !interrupted.isRunning }
        #expect(failure(interrupted)?.phase == .verify)
        let second = try #require(NotesRunRecord.read(setup.folder.appendingPathComponent(CallFile.run)))
        #expect(second.localPhase == .verify && second.sessionId == first.sessionId)

        try setup.script("verify.sh", "echo 'verifica: ok 3'; echo 'failed 0'")
        let recovered = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths))
        recovered.retry()
        try await waitUntil { if case .done = recovered.state { return true } else { return false } }
        #expect(setup.calls == ["claude", "verifying", "place"])
    }

    @Test func riprovaOnAMinuteFailedBeforeThisVersionPlacesTheDraftsOfThatRunAndSkipsTheModel() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.claude(edit: "sed 's/\"status\": \"ok\"/\"status\": \"partial\"/'")
        try FileManager.default.createDirectory(
            at: setup.folder.appendingPathComponent("transcript"), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: setup.folder.appendingPathComponent(CallFile.transcriptSrt))
        let old = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        try setup.placeScript("exit 1")
        await old.run()
        let legacyOutput = try Fixture.lines("two-results.jsonl").joined(separator: "\n")
        try "$ \(setup.paths.claude) -p /call-notes\n\(legacyOutput)\n".write(to: old.logURL, atomically: true, encoding: .utf8)
        try record(setup, state: "partial", error: "Trascrizione pronta, la minuta non è riuscita.")
        let restored = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths))
        #expect(failure(restored)?.kind == .minuteFailed)

        try setup.placeScript()
        restored.retry()
        try await waitUntil { if case .done = restored.state { return true } else { return false } }
        #expect(setup.calls == ["claude", "place", "place"])
        #expect(try String(contentsOf: restored.logURL, encoding: .utf8).contains("riprendo dalle bozze"))
    }

    @Test func riprovaAfterAModelRunWithoutAnAnswerRunsTheModelAgain() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script("claude", "echo claude >> '\(setup.scripts.path)/calls.txt'; echo '{\"type\":\"system\",\"subtype\":\"init\",\"session_id\":\"s-1\"}'; exit 1")
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run()
        #expect(failure(runner)?.kind == .minuteFailed)
        try setup.claude()
        runner.retry()
        try await waitUntil { if case .done = runner.state { return true } else { return false } }
        #expect(setup.calls == ["claude", "claude", "place"])
    }

    @Test func theRunKnowsItsCallFolderAndStartsWithEmptyDrafts() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        let drafts = setup.folder.appendingPathComponent("notes-draft")
        try FileManager.default.createDirectory(at: drafts.appendingPathComponent("old"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: drafts.appendingPathComponent("minute.md"))
        try setup.claude(
            before: """
                echo "$MEET_RECORDER_CALL_FOLDER" > '\(setup.scripts.path)/env.txt'
                ls -A '\(drafts.path)' > '\(setup.scripts.path)/drafts.txt'
                """)
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run()
        let real = String(cString: try #require(realpath(setup.folder.path, nil)))
        #expect(try String(contentsOf: setup.scripts.appendingPathComponent("env.txt"), encoding: .utf8) == real + "\n")
        #expect(try String(contentsOf: setup.scripts.appendingPathComponent("drafts.txt"), encoding: .utf8) == "")
        #expect(FileManager.default.fileExists(atPath: drafts.path))
        guard case .done = runner.state else { Issue.record("not done: \(runner.state)"); return }
    }

    @Test func rateLimitFailsWithItsResetAndKeepsTheTranscript() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script("claude", "cat '\(Fixture.url("rate-limit.jsonl").path)'; exit 1")
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run()
        let failure = NotesFailure(
            kind: .usageLimit(resetsAt: Date(timeIntervalSince1970: 1_796_738_400)), phase: .write, transcriptReady: true,
            logURL: runner.logURL)
        #expect(runner.state == .failed(failure))
        let run = try setup.json("notes-run.json")
        #expect(run["state"] as? String == "failed")
        #expect((run["error"] as? String)?.hasPrefix("Limite di Claude raggiunto, riprova") == true)
        #expect(run["log"] as? String == runner.logURL.path)
    }

    @Test func missingClaudeIsNotFound() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run()
        guard case .failed(let failure) = runner.state else { Issue.record("not failed"); return }
        #expect(failure.kind == .claudeNotFound)
    }

    @Test func aMovedProjectFolderIsItsOwnFailureNotAMissingClaude() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script("claude", "cat '\(Fixture.url("two-results.jsonl").path)'")
        try FileManager.default.removeItem(at: setup.project)
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run()
        guard case .failed(let failure) = runner.state else { Issue.record("not failed"); return }
        #expect(failure.kind == .projectFolderMissing(setup.project.path))
        #expect(L10n.$bundle.withValue(L10n.resources(for: "it")) { failure.message(accountName: "claude") } == "Cartella del progetto non trovata")
        #expect(try setup.json("notes-run.json")["state"] as? String == "failed")
    }

    @Test func failedMinuteIsPartialAndRetryRunsOnlyTheMinute() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script("prepare.sh", "echo prepare >> '\(setup.scripts.path)/calls.txt'; cat '\(Fixture.url("prepare-progress.jsonl").path)'")
        try setup.script("claude", "echo '{\"type\":\"system\",\"subtype\":\"init\",\"session_id\":\"s-1\"}'; exit 1")
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run()
        guard case .failed(let failure) = runner.state else { Issue.record("not failed"); return }
        #expect(failure.kind == .minuteFailed)
        #expect(try setup.json("notes-run.json")["state"] as? String == "partial")

        try setup.claude()
        runner.retry()
        try await waitUntil { if case .done = runner.state { return true } else { return false } }
        #expect(setup.calls == ["prepare", "claude", "place"])
    }

    @Test func prepareErrorStopsBeforeClaude() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script("prepare.sh", "cat '\(Fixture.url("prepare-error.jsonl").path)'; exit 1")
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        await runner.run()
        guard case .failed(let failure) = runner.state else { Issue.record("not failed"); return }
        #expect(failure.kind == .transcriptionFailed("whisper-cli non trovato in PATH"))
        #expect(failure.phase == .transcribe)
        #expect(!failure.transcriptReady)
    }

    @Test func cancelKillsTheProcessTree() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script(
            "claude",
            """
            echo '{"type":"system","subtype":"init","session_id":"s-2"}'
            sh -c 'sleep 30' &
            echo $! > '\(setup.scripts.path)/child.pid'
            wait
            """)
        let runner = NotesRunner(callFolder: setup.folder, paths: setup.paths, environment: ["PATH": "/usr/bin:/bin"])
        let task = Task { await runner.run() }
        try await waitUntil { runner.sessionId == "s-2" && setup.pid("child.pid") != nil }
        let child = try #require(setup.pid("child.pid"))
        runner.cancel()
        await task.value
        guard case .failed(let failure) = runner.state else { Issue.record("not failed"); return }
        #expect(failure.kind == .interrupted)
        #expect(failure.phase == .write)
        #expect(L10n.$bundle.withValue(L10n.resources(for: "it")) { failure.message(accountName: "claude") } == "Note interrotte durante «Scrivo la minuta». La trascrizione è salvata.")
        try await waitUntil(5) { kill(child, 0) != 0 }
    }

    func record(_ setup: FakeSetup, state: String, error: String?, ended: Date? = nil) throws {
        let object: [String: Any] = [
            "session_id": "s-9", "project_root": setup.project.path, "account_config_dir": NSNull(),
            "started": "2026-12-07T10:32:00+01:00", "ended": ended.map(NotesJSON.iso) ?? NSNull(), "state": state,
            "error": error ?? NSNull(),
            "log": setup.folder.appendingPathComponent("notes-run.log").path,
        ]
        try JSONSerialization.data(withJSONObject: object).write(to: setup.folder.appendingPathComponent("notes-run.json"))
    }

    @Test func aRunnerRestoredAfterRelaunchShowsDoneFromNotesAndRecord() throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        #expect(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths) == nil)
        try Data(contentsOf: Fixture.url("notes-sample.json")).write(to: setup.folder.appendingPathComponent("notes.json"))
        try record(setup, state: "done", error: nil)
        let runner = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths))
        guard case .done = runner.state else { Issue.record("not done: \(runner.state)"); return }
        #expect(runner.sessionId == "s-9")
        #expect(runner.request?.projectRoot == setup.project.path)
    }

    @Test func aRestoredRunKilledMidwayIsInterruptedAndAFailedOneKeepsItsKind() throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try record(setup, state: "running", error: nil)
        guard case .failed(let killed) = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths)).state
        else { Issue.record("not failed"); return }
        #expect(killed.kind == .interrupted)
        #expect(killed.phase == .transcribe && !killed.transcriptReady)

        try FileManager.default.createDirectory(
            at: setup.folder.appendingPathComponent("transcript"), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: setup.folder.appendingPathComponent("transcript/transcript.srt"))
        try record(setup, state: "partial", error: "Trascrizione pronta, la minuta non è riuscita.")
        guard case .failed(let partial) = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths)).state
        else { Issue.record("not failed"); return }
        #expect(partial.kind == .minuteFailed && partial.transcriptReady)

        try record(setup, state: "failed", error: "Limite di Claude raggiunto, riprova alle 18:00")
        guard case .failed(let limit) = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths)).state
        else { Issue.record("not failed"); return }
        #expect(limit.kind == .usageLimit(resetsAt: nil))
    }

    @Test func aRestoredFailureKeepsTheProjectPathAndTheResetTime() throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try record(setup, state: "failed", error: "Cartella del progetto non trovata", ended: Date())
        guard case .failed(let missing) = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths)).state
        else { Issue.record("not failed"); return }
        #expect(missing.kind == .projectFolderMissing(setup.project.path))

        let calendar = Calendar.current
        let ended = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10, minute: 40)))
        for reset in [ended.addingTimeInterval(3 * 3600), ended.addingTimeInterval(3 * 86400 + 600)] {
            let message = L10n.$bundle.withValue(L10n.resources(for: "it")) {
                NotesFailure(kind: .usageLimit(resetsAt: reset), phase: .write, transcriptReady: true, logURL: setup.folder)
                    .message(accountName: "claude", now: ended)
            }
            try record(setup, state: "failed", error: message, ended: ended)
            guard case .failed(let limit) = try #require(NotesRunner.restored(callFolder: setup.folder, paths: setup.paths)).state
            else { Issue.record("not failed"); return }
            #expect(limit.kind == .usageLimit(resetsAt: reset), "\(message)")
        }
        let newYear = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23)))
        let message = L10n.$bundle.withValue(L10n.resources(for: "it")) {
            "Limite di Claude raggiunto, riprova " + NotesFormat.resetTime(newYear.addingTimeInterval(7200), now: newYear)
        }
        #expect(NotesRunner.restoredReset(message, ended: newYear) == newYear.addingTimeInterval(7200))
    }
}
