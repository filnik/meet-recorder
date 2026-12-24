import Darwin
import Foundation
import Testing
@testable import MeetRecorderNotes

struct CodexTests {
    @Test func streamTracksSessionPhaseAndUsage() throws {
        var stream = CodexStream()
        let phases = try Fixture.lines("codex-events.jsonl").compactMap {
            stream.add($0, verifier: "/tmp/call-notes/scripts/verify_quotes.py")
        }
        #expect(phases == [.verify])
        #expect(stream.id == "12345678-4321-4321-4321-123456789abc")
        #expect(stream.usage == .init(inputTokens: 1234, cachedInputTokens: 432, outputTokens: 91, reasoningOutputTokens: 30))
        #expect(stream.failure(cancelled: false, missing: false, status: 0, stderr: "") == nil)
    }

    @Test func failuresAreDistinctAndTruncatedStreamsFail() {
        var stream = CodexStream()
        _ = stream.add(#"{"type":"turn.completed""#, verifier: "verify")
        #expect(stream.failure(cancelled: false, missing: false, status: 0, stderr: "") == .minuteFailed)
        #expect(stream.failure(cancelled: false, missing: true, status: 127, stderr: "") == .codexNotFound)
        #expect(stream.failure(cancelled: false, missing: false, status: 1, stderr: "Not logged in") == .codexLogin)
        #expect(stream.failure(cancelled: true, missing: false, status: 0, stderr: "") == .interrupted)
        _ = stream.add(#"{"type":"turn.failed","error":{"message":"You’ve hit your usage limit."}}"#, verifier: "verify")
        #expect(stream.failure(cancelled: false, missing: false, status: 1, stderr: "") == .usageLimit(resetsAt: nil))
        _ = stream.add(#"{"type":"item.started","item":{"type":"mcp_tool_call"}}"#, verifier: "verify")
        #expect(stream.failure(cancelled: false, missing: false, status: 143, stderr: "") == .codexIsolation)
    }

    @Test(arguments: [
        #"{"type":"thread.started","thread_id":"22222222-4321-4321-4321-123456789abc"}"#,
        #"{"type":"turn.started"}"#,
    ])
    func aDifferentThreadOrAnUnfinishedTurnCannotReuseACompletion(extraEvent: String) {
        var stream = CodexStream()
        let first = #"{"type":"thread.started","thread_id":"12345678-4321-4321-4321-123456789abc"}"#
        for line in [first, #"{"type":"turn.completed"}"#, extraEvent, #"{"type":"future.event"}"#] {
            _ = stream.add(line, verifier: "verify")
        }
        #expect(stream.id == "12345678-4321-4321-4321-123456789abc")
        #expect(stream.failure(cancelled: false, missing: false, status: 0, stderr: "") == .minuteFailed)
    }

    @Test func commandUsesNamedProfileAndOnlyFixedDraftPaths() throws {
        let args = CodexCommands.arguments(
            cwd: "/tmp/private", call: "/tmp/Call \"a.b\"", project: "/tmp/Project's", skill: "/tmp/Skill",
            account: "/tmp/.codex", result: "/tmp/Call/result", prompt: "Trusted instructions",
            store: .keyring, model: nil, effort: nil, binary: "/usr/local/bin/codex")
        #expect(!args.contains("--add-dir"))
        #expect(!args.contains("--model"))
        #expect(!args.contains("--ephemeral"))
        #expect(args.contains(#"approval_policy="never""#))
        #expect(args.contains(#"model_reasoning_effort="medium""#))
        #expect(args.contains(#"cli_auth_credentials_store="keyring""#))
        let prefix = "permissions.meet_notes={filesystem={"
        let profile = try #require(args.first(where: { $0.hasPrefix(prefix) }))
        let sections = profile.dropFirst(prefix.count).components(separatedBy: "},network=")
        try #require(sections.count == 2)
        #expect(sections[1] == "{enabled=false}}")
        let rules = sections[0].components(separatedBy: ",")
        #expect(Set(rules.filter { $0.hasSuffix(#"="write""#) }) == [
            #""/tmp/Call \"a.b\"/notes-draft/minute.md"="write""#,
            #""/tmp/Call \"a.b\"/notes-draft/PROVENANCE.md"="write""#,
            #""/tmp/Call \"a.b\"/notes-draft/product-updates.md"="write""#,
        ])
        for name in ["call.mp4", "audio-16k.wav"] {
            #expect(rules.contains(CodexCommands.quoted("/tmp/Call \"a.b\"/\(name)") + #"="deny""#))
        }
        #expect(args.last == "Trusted instructions")
    }

    @Test func profileDeniesProjectSecretsAndEnvFilesButAllowsProjectConfig() {
        let profile = CodexCommands.profile(cwd: "/tmp/private", call: "/tmp/call", project: "/tmp/orbit-app",
                                            skill: "/tmp/skill", account: "/tmp/.codex", binary: "/usr/local/bin/codex")
        #expect(profile.contains(#""/tmp/orbit-app"="read""#))
        #expect(profile.contains(#""/tmp/orbit-app/.claude/secrets"="deny""#))
        #expect(profile.contains(#""/tmp/orbit-app/**/.env"="deny""#))
        #expect(!profile.contains(#""/tmp/orbit-app/.claude"="deny""#))
        #expect(!profile.contains(#""/tmp/orbit-app/.claude/config/project.json"="deny""#))
    }

    @Test func installedSkillAndSymlinkResolveWithoutReadingCredentials() throws {
        let home = try temporary()
        defer { try? FileManager.default.removeItem(at: home) }
        let shared = URL(fileURLWithPath: NotesPaths.codexSkillDestination(home: home.path))
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try "# Fallback skill".write(to: shared.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        #expect(NotesPaths.codexSkill(home: home.path) == shared.path)
        let links = home.appendingPathComponent(".claude/skills")
        try FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        let target = home.appendingPathComponent("linked-skill")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        try "---\nname: call-notes\n---\nPath: ${CLAUDE_SKILL_DIR}, call: $ARGUMENTS\n".write(
            to: target.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: links.appendingPathComponent("call-notes"), withDestinationURL: target)
        let selected = NotesPaths.codexSkill(home: home.path)
        #expect(selected == target.path)
        let prompt = try CodexCommands.prompt(call: "/call", project: "/project", skill: selected)
        #expect(!prompt.contains("${CLAUDE_SKILL_DIR}"))
        #expect(prompt.contains("Path: \(target.path), call: /call"))
        #expect(CodexCredentialStore.automatic(account: home.path) == .keyring)
        #expect(CodexCredentialStore.resolved(.file, account: home.path) == .file)
        #expect(CodexCredentialStore.resolved(nil, account: home.path) == .keyring)
        try Data().write(to: home.appendingPathComponent("auth.json"))
        #expect(CodexCredentialStore.automatic(account: home.path) == .file)
    }

    private var schema: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("skill/call-notes/notes.schema.json")
    }

    private func draftAnswer(create: Int = 0, update: Int = 0, comment: Int = 0) throws -> Data {
        let fixture = Data(try Fixture.lines("notes-sample.json").joined(separator: "\n").utf8)
        var object = try #require(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        object["tickets"] = ["create": create, "update": update, "comment": comment, "items": []] as [String: Any]
        var files = try #require(object["files"] as? [String: Any])
        files["tickets"] = NSNull()
        object["files"] = files
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test(arguments: [(Int.max, 1, 0), (1, -1, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1)])
    func draftRejectsNonzeroTicketCounts(create: Int, update: Int, comment: Int) throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let drafts = CodexDrafts(call: root)
        try drafts.prepare()
        let invalid = try draftAnswer(create: create, update: update, comment: comment)
        try CodexDrafts.validate(invalid, schema: schema.path)
        try invalid.write(to: drafts.result)
        #expect(throws: CocoaError(.fileReadCorruptFile)) {
            try drafts.accept(schema: schema.path, id: "session")
        }
    }

    @Test func draftCheckpointRejectsStaleOrChangedFiles() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let drafts = CodexDrafts(call: root)
        try drafts.prepare()
        let answer = try draftAnswer()
        try answer.write(to: drafts.result)
        let minute = drafts.directory.appendingPathComponent("minute.md")
        try Data("minute".utf8).write(to: minute)
        _ = try drafts.accept(schema: schema.path, id: "session")
        #expect(drafts.previous(schema: schema.path, id: "session")?.answer == answer)
        #expect(drafts.previous(schema: schema.path, id: "other") == nil)
        let tickets = drafts.directory.appendingPathComponent("tickets.json")
        try Data("[]".utf8).write(to: tickets)
        #expect(drafts.previous(schema: schema.path, id: "session") == nil)
        try FileManager.default.removeItem(at: tickets)
        try Data("changed".utf8).write(to: minute)
        #expect(drafts.previous(schema: schema.path, id: "session") == nil)
        var broken = try #require(JSONSerialization.jsonObject(with: answer) as? [String: Any])
        broken.removeValue(forKey: "coverage")
        #expect(throws: (any Error).self) {
            try CodexDrafts.validate(JSONSerialization.data(withJSONObject: broken), schema: schema.path)
        }
    }

    @Test func oldRequestsDefaultToClaudeAndCodexSnapshotsItsStore() throws {
        let url = try temporary()
        defer { try? FileManager.default.removeItem(at: url) }
        let file = url.appendingPathComponent("request.json")
        let request = NotesRequest(questions: [], projectRoot: "/project", accountConfigDir: "/.codex-work",
            created: Date(timeIntervalSince1970: 1_700_000_000), engine: .codex, codexCredentialStore: .keyring, codexModel: "custom", codexEffort: "high")
        try request.write(to: file)
        let decoded = try NotesJSON.decoder.decode(NotesRequest.self, from: Data(contentsOf: file))
        #expect(decoded == request)
        let resumed = CodexCommands.resume(request: decoded, id: "12345678-4321-4321-4321-123456789abc")
        #expect(resumed?.contains("keyring") == true)
        #expect(resumed?.contains("CODEX_HOME") == true)
        try NotesRequest(questions: [], projectRoot: "/project", accountConfigDir: nil, created: .now).write(to: file)
        #expect(try NotesJSON.decoder.decode(NotesRequest.self, from: Data(contentsOf: file)).engine == .claude)
    }

    @MainActor
    @Test func verifierFailurePreventsCodexPlacementEvenWithModelSuccess() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        var paths = setup.paths
        paths.codex = setup.scripts.appendingPathComponent("codex").path
        try Data(contentsOf: schema).write(to: URL(fileURLWithPath: paths.schema))
        try "# Call notes".write(to: setup.scripts.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let account = setup.root.appendingPathComponent("codex-account")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: false)
        try NotesRequest(questions: [], projectRoot: setup.project.path, accountConfigDir: account.path,
                         created: .now, engine: .codex, codexCredentialStore: .file)
            .write(to: setup.folder.appendingPathComponent(CallFile.request))
        var object = try #require(JSONSerialization.jsonObject(with: draftAnswer()) as? [String: Any])
        object["status"] = "partial"
        var coverage = try #require(object["coverage"] as? [String: Any])
        coverage["note"] = "testo riservato della copertura"
        object["coverage"] = coverage
        let answer = setup.scripts.appendingPathComponent("answer.json")
        try JSONSerialization.data(withJSONObject: object).write(to: answer)
        let drafts = setup.folder.appendingPathComponent("notes-draft")
        try setup.script("codex", """
            if [ "$1" = --version ]; then printf 'codex-cli 0.178.0\n'; exit 0; fi
            printf '# Synthetic minute\n' > '\(drafts.path)/minute.md'
            printf 'Provenance\n' > '\(drafts.path)/PROVENANCE.md'
            /bin/cat '\(answer.path)' > '\(drafts.path)/.codex-result.json'
            /bin/cat '\(Fixture.url("codex-events.jsonl").path)'
            """)
        try setup.script("verify.sh", """
            echo 'estratto riservato da stdout'
            echo 'estratto riservato da stderr' >&2
            exit 2
            """)
        let runner = NotesRunner(callFolder: setup.folder, paths: paths)
        await runner.run(.minuteOnly)
        guard case .failed(let failure) = runner.state else {
            Issue.record("Expected quote verification to fail")
            return
        }
        #expect(failure.kind == .quotesFailed(0))
        #expect(failure.engine == .codex)
        #expect(setup.calls.isEmpty)
        let log = try String(contentsOf: runner.logURL, encoding: .utf8)
        #expect(log.contains("status partial"))
        #expect(log.contains("exit 2"))
        #expect(!log.contains("testo riservato della copertura"))
        #expect(!log.contains("estratto riservato"))
    }

    @Test func manualCommandRequiresPreparedDraftsAndUsesStoredQuestionsAndResolvedBinary() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        var paths = try configureCodex(setup)
        let binary = setup.scripts.appendingPathComponent("codex 'helios'").path
        let stub = URL(fileURLWithPath: paths.codex)
        try setup.script(stub.lastPathComponent, #"""
            [ "$1" = exec ] && [ "$2" = --cd ] || exit 64
            [ "$3" = "$HOME" ] && [ "$3" = "$(/bin/pwd -P)" ] || exit 65
            printf '%s\n' "$@"
            """#)
        try FileManager.default.copyItem(at: stub, to: URL(fileURLWithPath: binary))
        paths.codex = binary
        let request = try #require(CallFolderReader.decode(NotesRequest.self, setup.folder.appendingPathComponent(CallFile.request)))
        let drafts = CodexDrafts(call: setup.folder)
        #expect(CodexCommands.manual(request: request, callFolder: setup.folder.path, binary: binary, skill: setup.scripts.path) == nil)
        try drafts.prepare()
        let prepared = ["questions": ["Qual è la prossima tappa?"], "outputs": [
            "minute": setup.minute.path,
            "drafts": ["minute": drafts.directory.appendingPathComponent("minute.md").path,
                       "provenance": drafts.directory.appendingPathComponent("PROVENANCE.md").path,
                       "proposals": drafts.directory.appendingPathComponent("product-updates.md").path],
        ]] as [String: Any]
        try JSONSerialization.data(withJSONObject: prepared).write(to: setup.folder.appendingPathComponent(CallFile.prepared))
        let command = try #require(CodexCommands.manual(request: request, callFolder: setup.folder.path,
                                                       binary: binary, skill: setup.scripts.path))
        #expect(command.contains(ClaudeCommands.quote(binary)))
        let argv = try await NotesExecutables.runProbe("/bin/sh", ["-c", command], ["PATH": "/usr/bin:/bin"])
        let lines = argv.split(separator: "\n").map(String.init)
        #expect(lines.first == "exec")
        for flag in ["--ignore-user-config", "--ignore-rules", "--strict-config", "--skip-git-repo-check", "--output-schema"] {
            #expect(lines.dropFirst().contains(flag))
        }
        #expect(!lines.contains("--json"))
        #expect(!lines.contains("--no-daemon"))
        let workspace = try #require(lines.dropFirst(2).first)
        #expect(workspace.hasPrefix("/private/tmp/meet-recorder-"))
        #expect(argv.contains(CodexCommands.quoted(workspace) + #"="read""#))
        #expect(!FileManager.default.fileExists(atPath: workspace))
        #expect(argv.contains(#"default_permissions="meet_notes""#))
        #expect(argv.contains("network={enabled=false}"))
        #expect(argv.contains(#"["Qual è la prossima tappa?"]"#))
        #expect(argv.hasSuffix("Last line of the skill\n"))
        #expect(argv.contains(#"/notes-draft/minute.md"="write""#))
        #expect(!argv.contains("--sandbox"))
        let preparation = setup.folder.appendingPathComponent(CallFile.prepared)
        let previous = try Data(contentsOf: preparation)
        try Data("{}".utf8).write(to: preparation)
        await #expect(throws: (any Error).self) {
            _ = try await NotesExecutables.runProbe("/bin/sh", ["-c", command], ["PATH": "/usr/bin:/bin"])
        }
        try previous.write(to: preparation)
        let fd = open(setup.folder.path, O_RDONLY | O_CLOEXEC)
        try #require(fd >= 0)
        defer { close(fd) }
        try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
        await #expect(throws: (any Error).self) {
            _ = try await NotesExecutables.runProbe("/bin/sh", ["-c", command], ["PATH": "/usr/bin:/bin"])
        }
        try FileManager.default.removeItem(at: drafts.directory.appendingPathComponent("minute.md"))
        #expect(CodexCommands.manual(request: request, callFolder: setup.folder.path, binary: binary, skill: setup.scripts.path) == nil)
        #expect(CodexCommands.login(request: request, binary: binary).contains(ClaudeCommands.quote(binary) + " login "))
        #expect(CodexCommands.login(request: request).contains(" codex login "))
        #expect(CodexCommands.resume(request: request, id: session, binary: binary)?
            .contains(ClaudeCommands.quote(binary) + " resume ") == true)
    }

    @MainActor
    @Test(arguments: ["0.178.0", "0.177.0", "missing-output"])
    func codexUsesOutputArgumentAndOnlyResumesSuccessfullyPlacedNotes(scenario: String) async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        let paths = try configureCodex(setup, version: scenario == "missing-output" ? "0.178.0" : scenario,
                                       writeOutput: scenario != "missing-output")
        let runner = NotesRunner(callFolder: setup.folder, paths: paths)
        await runner.run(.minuteOnly)
        if scenario == "0.178.0" {
            guard case .done = runner.state else {
                Issue.record("Expected Codex to place its notes, got \(runner.state)")
                return
            }
            #expect(setup.calls == ["codex", "place"])
            #expect(try String(contentsOf: setup.minute, encoding: .utf8) == "# Orbit Daily\n")
            let restored = NotesWindowModel(callFolder: setup.folder,
                                            runner: NotesRunner.restored(callFolder: setup.folder, paths: paths))
            #expect(restored.notes?.status == .ok)
            #expect(restored.sessionId == session)
            let command = try #require(restored.resumeCommand)
            #expect(command.contains(ClaudeCommands.word(paths.codex) + " resume "))
            #expect(command.contains(session))
            #expect(command.contains(#"cli_auth_credentials_store="file""#))
        } else {
            guard case .failed(let failure) = runner.state else {
                Issue.record("Expected failure for \(scenario)")
                return
            }
            #expect(failure.kind == (scenario == "missing-output" ? .minuteFailed : .codexIsolation))
            #expect(setup.calls == (scenario == "missing-output" ? ["codex"] : []))
            #expect(!FileManager.default.fileExists(atPath: setup.folder.appendingPathComponent(CallFile.notes).path))
        }
    }

    @MainActor
    @Test(arguments: [false, true])
    func restoredRetryOnlyRerunsCodexWhenDraftsChanged(edited: Bool) async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        let paths = try configureCodex(setup)
        try setup.placeScript("exit 1")
        let first = NotesRunner(callFolder: setup.folder, paths: paths)
        await first.run(.minuteOnly)
        guard case .failed(let failure) = first.state, case .placementFailed = failure.kind else {
            Issue.record("Expected placement failure")
            return
        }
        #expect(first.sessionId == session)
        if edited {
            try Data("# Helios\n".utf8).write(to: setup.folder.appendingPathComponent("notes-draft/minute.md"))
        }
        try setup.placeScript()
        let restored = try #require(NotesRunner.restored(callFolder: setup.folder, paths: paths))
        restored.retry()
        try await waitUntil { if case .done = restored.state { true } else { false } }
        #expect(setup.calls == (edited ? ["codex", "place", "codex", "place"] : ["codex", "place", "place"]))
        #expect(restored.sessionId == session)
    }

    @MainActor
    @Test func retryFailingBeforeSessionStartsDoesNotOfferTheOldSession() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        let paths = try configureCodex(setup)
        try setup.placeScript("exit 1")
        let first = NotesRunner(callFolder: setup.folder, paths: paths)
        await first.run(.minuteOnly)
        let restored = try #require(NotesRunner.restored(callFolder: setup.folder, paths: paths))
        let model = NotesWindowModel(callFolder: setup.folder, runner: restored)
        #expect(model.sessionId == session)
        #expect(model.resumeCommand != nil)
        let drafts = CodexDrafts(call: setup.folder)
        try Data("# Helios\n".utf8).write(to: drafts.directory.appendingPathComponent("minute.md"))
        try FileManager.default.removeItem(atPath: paths.codex)
        await restored.run(.resume)
        #expect(model.runRecord?.sessionId == session)
        #expect(model.sessionId == nil)
        #expect(model.resumeCommand == nil)
        let withoutRunner = NotesWindowModel(callFolder: setup.folder)
        #expect(withoutRunner.sessionId == nil)
    }

    private var session: String { "12345678-4321-4321-4321-123456789abc" }

    private func configureCodex(_ setup: FakeSetup, version: String = "0.178.0",
                                writeOutput: Bool = true) throws -> NotesPaths {
        var paths = setup.paths
        paths.codex = setup.scripts.appendingPathComponent("codex").path
        try Data(contentsOf: schema).write(to: URL(fileURLWithPath: paths.schema))
        try "# Call notes\nLast line of the skill".write(to: setup.scripts.appendingPathComponent("SKILL.md"),
                                                            atomically: true, encoding: .utf8)
        let transcript = setup.folder.appendingPathComponent(CallFile.transcriptSrt)
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1\n00:00:00,000 --> 00:00:01,000\nOrbit\n".utf8).write(to: transcript)
        let account = setup.root.appendingPathComponent("helios")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: false)
        try NotesRequest(questions: ["Orbit?"], projectRoot: setup.project.path, accountConfigDir: account.path,
                         created: .now, engine: .codex, codexCredentialStore: .file)
            .write(to: setup.folder.appendingPathComponent(CallFile.request))
        let answer = setup.scripts.appendingPathComponent("answer.json")
        try draftAnswer().write(to: answer)
        let saveAnswer = writeOutput ? "/bin/cat \(ClaudeCommands.quote(answer.path)) > \"$output\"" : ""
        try setup.script("codex", """
            if [ "$1" = --version ]; then printf 'codex-cli \(version)\n'; exit 0; fi
            [ "$1" = exec ] || exit 1
            while [ "$#" -gt 0 ]; do
                case "$1" in
                    --output-last-message) output="$2"; shift ;;
                    --output-schema) [ -s "$2" ] || exit 1; shift ;;
                esac
                shift
            done
            [ -n "$output" ] || exit 1
            printf 'codex\n' >> '\(setup.scripts.path)/calls.txt'
            drafts=${output%/*}
            printf '# Orbit Daily\n' > "$drafts/minute.md"
            printf 'Provenance\n' > "$drafts/PROVENANCE.md"
            \(saveAnswer)
            /bin/cat '\(Fixture.url("codex-events.jsonl").path)'
            """)
        return paths
    }

    @Test func statusSeparatesSignedOutFromProbeFailure() {
        #expect(NotesLoginStatus.classify(engine: .codex, exit: 0, statusOutput: nil) == .ready)
        #expect(NotesLoginStatus.classify(engine: .codex, exit: 1, statusOutput: false) == .signedOut)
        #expect(NotesLoginStatus.classify(engine: .codex, exit: 1, statusOutput: nil) == .unavailable)
        #expect(NotesLoginStatus.classify(engine: .claude, exit: 0, statusOutput: true) == .ready)
    }

    @MainActor
    @Test(arguments: [NotesEngine.claude, .codex])
    func proposalsReferToTheSameEngineAsTheHeader(engine: NotesEngine) throws {
        let request = NotesRequest(questions: [], projectRoot: "/project", accountConfigDir: nil,
                                   created: .now, engine: engine)
        let model = NotesWindowModel(preview: URL(fileURLWithPath: "/call"), notes: nil, request: request, meta: nil)
        let text = try #require(model.proposalsResumeText)
        #expect(text.contains(model.resumeTitle))
        #expect(text.components(separatedBy: engine.name).count == 3)
    }

    private func temporary() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
