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
        try Data().write(to: home.appendingPathComponent("auth.json"))
        #expect(CodexCredentialStore.automatic(account: home.path) == .file)
    }

    @Test func draftCheckpointRejectsStaleOrChangedFiles() throws {
        let root = try temporary()
        defer { try? FileManager.default.removeItem(at: root) }
        let drafts = CodexDrafts(call: root)
        try drafts.prepare()
        let schema = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("skill/call-notes/notes.schema.json")
        let fixture = Data(try Fixture.lines("notes-sample.json").joined(separator: "\n").utf8)
        var object = try #require(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        object["tickets"] = ["create": 0, "update": 0, "comment": 0, "items": []] as [String: Any]
        var files = try #require(object["files"] as? [String: Any])
        files["tickets"] = NSNull()
        object["files"] = files
        let answer = try JSONSerialization.data(withJSONObject: object)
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
        let schema = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("skill/call-notes/notes.schema.json")
        try Data(contentsOf: schema).write(to: URL(fileURLWithPath: paths.schema))
        try "# Call notes".write(to: setup.scripts.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let account = setup.root.appendingPathComponent("codex-account")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: false)
        try NotesRequest(questions: [], projectRoot: setup.project.path, accountConfigDir: account.path,
                         created: .now, engine: .codex, codexCredentialStore: .file)
            .write(to: setup.folder.appendingPathComponent(CallFile.request))
        let fixture = Data(try Fixture.lines("notes-sample.json").joined(separator: "\n").utf8)
        var object = try #require(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        object["tickets"] = ["create": 0, "update": 0, "comment": 0, "items": []] as [String: Any]
        var files = try #require(object["files"] as? [String: Any])
        files["tickets"] = NSNull()
        object["files"] = files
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
        #expect(text.contains("«\(model.resumeTitle)»"))
        #expect(text.contains("\(engine.name) te le propone"))
    }

    private func temporary() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
