import Foundation
import Testing
@testable import MeetRecorderNotes

struct SetupToolTests {
    private static let home = "/test"
    private static let base = ["PATH": "/usr/bin:/bin", "SHELL": "/bin/zsh", "ANTHROPIC_API_KEY": "test"]

    @Test func findsTypicalPathsAndPython() async {
        let executables = Set(["/test/.local/bin/claude", "/opt/homebrew/bin/whisper-cli", "/usr/local/bin/python3"])
        let tools = await NotesExecutables.find(home: Self.home, environment: Self.base, isExecutable: executables.contains) {
            path, args, environment in
            #expect(path == "/usr/local/bin/python3")
            #expect(args.prefix(2) == ["-I", "-S"])
            #expect(environment["ANTHROPIC_API_KEY"] == nil)
            return "3.9\n"
        }
        #expect(tools.claude == "/test/.local/bin/claude")
        #expect(tools.whisper == "/opt/homebrew/bin/whisper-cli")
        #expect(tools.python == "/usr/local/bin/python3")
    }

    @Test func findsLoginPathAndSkipsOlderPython() async {
        let executables = Set(["/opt/homebrew/bin/python3", "/custom/bin/python3", "/custom/bin/claude", "/custom/bin/whisper-cli"])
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

    @Test func accountUsesItsOwnSkillDirectory() {
        let paths = NotesPaths.installed(accountConfigDir: "/test/.claude-work")
        #expect(paths.prepareScript == "/test/.claude-work/skills/call-notes/scripts/prepare.py")
        #expect(paths.localRunConfig == "/test/.claude-work/skills/call-notes/run.local.json")
    }
}
