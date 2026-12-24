import Foundation
import Testing
@testable import MeetRecorderNotes

struct SetupToolTests {
    private static let home = "/test"
    private static let base = ["PATH": "/usr/bin:/bin", "SHELL": "/bin/zsh", "ANTHROPIC_API_KEY": "test"]

    @Test func findsTypicalPathsAndPython() async {
        let executables = Set(["/test/.local/bin/claude", "/test/.local/bin/codex", "/opt/homebrew/bin/whisper-cli", "/usr/local/bin/python3"])
        let tools = await NotesExecutables.find(home: Self.home, environment: Self.base, isExecutable: executables.contains) {
            path, args, environment in
            #expect(path == "/usr/local/bin/python3")
            #expect(args.prefix(2) == ["-I", "-S"])
            #expect(environment["ANTHROPIC_API_KEY"] == nil)
            return "3.9\n"
        }
        #expect(tools.claude == "/test/.local/bin/claude")
        #expect(tools.codex == "/test/.local/bin/codex")
        #expect(tools.whisper == "/opt/homebrew/bin/whisper-cli")
        #expect(tools.python == "/usr/local/bin/python3")
    }

    @Test func findsLoginPathAndSkipsOlderPython() async {
        let executables = Set(["/opt/homebrew/bin/python3", "/custom/bin/python3", "/custom/bin/claude", "/custom/bin/codex", "/custom/bin/whisper-cli"])
        let tools = await NotesExecutables.find(home: Self.home, environment: Self.base, isExecutable: executables.contains) {
            path, args, environment in
            #expect(environment["ANTHROPIC_API_KEY"] == nil)
            if path == "/bin/zsh" {
                #expect(args.prefix(2) == ["-l", "-c"])
                return "startup noise\n__MEET_RECORDER_PATH__/custom/bin__MEET_RECORDER_PATH__\n"
            }
            return path == "/opt/homebrew/bin/python3" ? "3.8\n" : "3.11\n"
        }
        #expect(tools.claude == "/custom/bin/claude")
        #expect(tools.codex == "/custom/bin/codex")
        #expect(tools.whisper == "/custom/bin/whisper-cli")
        #expect(tools.python == "/custom/bin/python3")
    }

    @Test func reportsFailedSearchAndPythonProbe() async {
        let tools = await NotesExecutables.find(home: Self.home, environment: Self.base,
            isExecutable: { $0 == "/opt/homebrew/bin/python3" },
            run: { _, _, _ in throw URLError(.cannotLoadFromNetwork) })
        #expect(tools.searchFailed)
        #expect(tools.pythonCheckFailed)
        #expect(tools.python == nil)
    }

    @Test func aProbeReleasesPipesHeldByDescendantsAndKeepsItsLastLine() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        let marker = setup.scripts.appendingPathComponent("pipe-result")
        try setup.script("probe", """
        (
            trap '' PIPE
            sleep 3
            if /bin/dd if=/dev/zero bs=1 count=1 2>/dev/null; then result=open; else result=closed; fi
            echo "$result" > '\(marker.path)'
        ) &
        printf 'final line'
        """)
        let path = setup.scripts.appendingPathComponent("probe").path
        let output = try await NotesExecutables.runProbe(path, [], ["PATH": "/usr/bin:/bin"])
        #expect(output == "final line\n")
        try await waitUntil(6) {
            (try? String(contentsOf: marker, encoding: .utf8))?.hasSuffix("\n") == true
        }
        let result = try String(contentsOf: marker, encoding: .utf8)
        #expect(result == "closed\n")
    }

    @Test func cancellingAProbeTerminatesItsChild() async throws {
        let setup = try FakeSetup()
        defer { setup.remove() }
        try setup.script("probe", "echo $$ > '\(setup.scripts.path)/probe.pid'; exec sleep 15")
        let path = setup.scripts.appendingPathComponent("probe").path
        let task = Task { try await NotesExecutables.runProbe(path, [], ["PATH": "/usr/bin:/bin"]) }
        defer { task.cancel() }
        try await waitUntil { setup.pid("probe.pid") != nil }
        task.cancel()
        let start = ContinuousClock.now
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(start.duration(to: .now) < .seconds(3))
    }

    @Test func accountUsesItsOwnSkillDirectory() {
        let paths = NotesPaths.installed(accountConfigDir: "/test/.claude-work")
        #expect(paths.prepareScript == "/test/.claude-work/skills/call-notes/scripts/prepare.py")
        #expect(paths.localRunConfig == "/test/.claude-work/skills/call-notes/run.local.json")
    }

    @Test func claudeLoginClassificationReadsTheLoggedInFieldFromTheStatusObject() {
        let output = """
        {
          "loggedIn": true,
          "authMethod": "claude.ai",
          "apiProvider": "firstParty",
          "email": "demo@example.test",
          "orgId": "example-org",
          "orgName": "Example",
          "subscriptionType": "pro"
        }
        """
        let login = NotesLoginStatus.claudeLoggedIn(in: output)
        #expect(NotesLoginStatus.classify(engine: .claude, exit: 0, statusOutput: login) == .ready)
        let signedOut = NotesLoginStatus.claudeLoggedIn(in: #"{"loggedIn":false,"authMethod":"none","apiProvider":"firstParty"}"#)
        #expect(NotesLoginStatus.classify(engine: .claude, exit: 1, statusOutput: signedOut) == .signedOut)
        #expect(NotesLoginStatus.classify(engine: .claude, exit: 0, statusOutput: nil) == .unavailable)
    }

    @Test func claudeProbeSetsTheLocalLoginNameInItsMinimalEnvironment() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let binary = folder.appendingPathComponent("claude")
        try """
        #!/bin/sh
        if [ -n "$USER" ] && [ -z "$ANTHROPIC_API_KEY" ] && [ -z "$CLAUDE_CONFIG_DIR" ]; then
            printf '{"loggedIn":true}\\n'
        else
            printf '{"loggedIn":false}\\n'
            exit 1
        fi
        """.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        let login = await NotesLoginStatus.probe(engine: .claude, binary: binary.path, directory: nil)
        #expect(login == .ready)
    }
}
