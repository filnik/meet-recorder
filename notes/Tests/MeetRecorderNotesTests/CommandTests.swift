import Foundation
import Testing

@testable import MeetRecorderNotes

struct CommandTests {
    let project = "/demo-home/test/Documents/projects/helios/helios-product"
    let account = "/demo-home/test/.claude-work"
    let session = "5b1d7c2e-4f3a-4e8b-9c21-7a6d0e3f8b14"

    @Test func resumeCommandCarriesProjectAccountAndSession() {
        #expect(
            ClaudeCommands.resume(projectRoot: project, accountConfigDir: account, sessionId: session)
                == "cd '\(project)' && CLAUDE_CONFIG_DIR='\(account)' ~/.local/bin/claude --resume \(session)")
    }

    @Test func resumeWithoutAccountLeavesTheVariableOut() {
        #expect(
            ClaudeCommands.resume(projectRoot: project, accountConfigDir: nil, sessionId: session)
                == "cd '\(project)' && ~/.local/bin/claude --resume \(session)")
    }

    @Test func singleQuotesInPathsAreEscaped() {
        let path = "/demo-home/test/Movies/Meet/2026-12-07 0945 Marta's sync"
        #expect(ClaudeCommands.quote(path) == #"'/demo-home/test/Movies/Meet/2026-12-07 0945 Marta'\''s sync'"#)
        #expect(
            ClaudeCommands.manualRun(projectRoot: project, accountConfigDir: nil, callFolder: path)
                == #"cd '/demo-home/test/Documents/projects/helios/helios-product' && ~/.local/bin/claude '/call-notes /demo-home/test/Movies/Meet/2026-12-07 0945 Marta'\''s sync'"#
        )
    }

    @Test func unsafeSessionIdIsQuotedAndSafeOneIsNot() {
        #expect(ClaudeCommands.word(session) == session)
        #expect(ClaudeCommands.word("x; rm -rf ~") == "'x; rm -rf ~'")
        #expect(ClaudeCommands.word("") == "''")
    }

    @Test func quotedCommandRoundTripsThroughTheShell() throws {
        let folder = "/tmp/a b/it's $HOME `x`"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "printf %s \(ClaudeCommands.quote(folder))"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        #expect(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == folder)
    }

    @Test func runLocalJsonAddsItsRulesAndAnInvalidOneStopsTheRun() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("run-config-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let resolved = try #require(realpath(temporary.path, nil))
        defer { free(resolved) }
        let dir = URL(fileURLWithPath: String(cString: resolved))
        let base = dir.appendingPathComponent("run.json").path
        let local = dir.appendingPathComponent("run.local.json").path
        try #"{"model":"sonnet","permission_mode":"dontAsk","allowed_tools":["Read"],"disallowed_tools":["WebFetch"]}"#
            .write(toFile: base, atomically: true, encoding: .utf8)
        let plain = SkillRunConfig(
            model: "sonnet", permissionMode: "dontAsk", allowedTools: ["Read"], disallowedTools: ["WebFetch"])
        #expect(SkillRunConfig.load(base, local: local) == plain)

        try #"{"allowed_tools":["Bash(board --json)"],"disallowed_tools":["Bash(board-write *)"],"tickets":{"section":"x"}}"#
            .write(toFile: local, atomically: true, encoding: .utf8)
        var merged = plain
        merged.allowedTools.append("Bash(board --json)")
        merged.disallowedTools.append("Bash(board-write *)")
        #expect(SkillRunConfig.load(base, local: local) == merged)

        let link = dir.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: dir.path)
        var linked = merged
        linked.allowedTools.append("Read(/\(dir.path)/**)")
        let viaLink = SkillRunConfig.load(
            link.appendingPathComponent("run.json").path, local: link.appendingPathComponent("run.local.json").path)
        #expect(viaLink == linked)

        try "{".write(toFile: local, atomically: true, encoding: .utf8)
        #expect(SkillRunConfig.load(base, local: local) == nil)
        #expect(NotesPaths.standard.verifyScript.hasSuffix("/.claude/skills/call-notes/scripts/verify_quotes.py"))
        #expect(NotesPaths.standard.localRunConfig?.hasSuffix("/.claude/skills/call-notes/run.local.json") == true)
    }

    @Test func claudeArgumentsPutThePromptBeforeTheToolLists() {
        let config = SkillRunConfig(
            model: "claude-sonnet-5-5", permissionMode: "dontAsk", allowedTools: ["Read", "Bash(python3:*)"],
            disallowedTools: ["WebFetch"])
        let args = RunCommand.claudeArguments(callFolder: "/f/2026-12-07 0945 Orbit Daily", schema: "{}", config: config)
        #expect(
            args == [
                "-p", "/call-notes /f/2026-12-07 0945 Orbit Daily", "--output-format", "stream-json", "--verbose",
                "--json-schema", "{}", "--model", "claude-sonnet-5-5", "--permission-mode", "dontAsk", "--allowedTools",
                "Read", "Bash(python3:*)", "--disallowedTools", "WebFetch",
            ])
    }

    @Test func environmentPutsHomebrewAndLocalBinFirstAndSetsTheAccount() {
        let base = ["PATH": "/usr/bin:/opt/homebrew/bin:/bin", "CLAUDECODE": "1", "CLAUDE_CONFIG_DIR": "/old", "LANG": "it_IT"]
        let env = RunCommand.environment(base: base, home: "/demo-home/test", accountConfigDir: account)
        #expect(env["PATH"] == "/opt/homebrew/bin:/demo-home/test/.local/bin:/usr/bin:/bin")
        #expect(env["CLAUDE_CONFIG_DIR"] == account)
        #expect(env["CLAUDECODE"] == nil)
        #expect(env["LANG"] == "it_IT")
        #expect(env["HOME"] == "/demo-home/test")
        #expect(RunCommand.environment(base: base, home: "/demo-home/test", accountConfigDir: nil)["CLAUDE_CONFIG_DIR"] == nil)
        #expect(env["MEET_RECORDER_CALL_FOLDER"] == nil)
        var withOld = base
        withOld["MEET_RECORDER_CALL_FOLDER"] = "/elsewhere"
        let inherited = RunCommand.environment(
            base: withOld, home: "/demo-home/test", accountConfigDir: nil,
            callFolder: "/nonexistent/call")
        #expect(inherited["MEET_RECORDER_CALL_FOLDER"] == "/nonexistent/call")
    }

    @Test func theRunMayEditOnlyTheDraftsOfItsCallFolderByRealPath() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-rule-\(UUID().uuidString)")
        let real = temporary.appendingPathComponent("real/2026-12-07 0945 Orbit Daily")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let link = temporary.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let resolved = try #require(realpath(real.path, nil))
        defer { free(resolved) }
        let target = String(cString: resolved)
        let base = SkillRunConfig(model: "sonnet", permissionMode: "dontAsk", allowedTools: ["Read"], disallowedTools: ["WebFetch"])

        #expect(base.addingDraftsRule(callFolder: real.path).allowedTools == ["Read", "Edit(/\(target)/notes-draft/**)"])
        #expect(base.addingDraftsRule(callFolder: link.path).allowedTools == ["Read", "Edit(/\(target)/notes-draft/**)"])
        #expect(base.addingDraftsRule(callFolder: link.path).disallowedTools == ["WebFetch"])
        #expect(base.addingDraftsRule(callFolder: "/nonexistent/call").allowedTools.last == "Edit(//nonexistent/call/notes-draft/**)")
    }

    @Test func glyphsOfTheRuleSyntaxInTheCallFolderNameAreEscaped() {
        let base = SkillRunConfig(model: "sonnet", permissionMode: "dontAsk", allowedTools: [], disallowedTools: [])
        func rule(_ name: String) -> String {
            base.addingDraftsRule(callFolder: "/nonexistent/\(name)").allowedTools[0]
        }
        #expect(rule("2026-12-07 0945 [Mobile] Weekly") == #"Edit(//nonexistent/2026-12-07 0945 \[Mobile\] Weekly/notes-draft/**)"#)
        #expect(rule("2026-12-07 0945 Q&A *draft*?") == #"Edit(//nonexistent/2026-12-07 0945 Q&A \*draft\*\?/notes-draft/**)"#)
        #expect(rule("2026-12-07 0945 Orbit Daily (2)") == "Edit(//nonexistent/2026-12-07 0945 Orbit Daily (2)/notes-draft/**)")
        #expect(rule(#"a\b"#) == #"Edit(//nonexistent/a\\b/notes-draft/**)"#)
    }

    @Test func verifyRunsOnTheDraftsAgainstTheTranscriptOfTheCallFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString)")
        let drafts = folder.appendingPathComponent("notes-draft")
        try FileManager.default.createDirectory(at: drafts, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("m".utf8).write(to: drafts.appendingPathComponent("minute.md"))
        #expect(!DraftFiles(callFolder: folder).ready)
        try FileManager.default.createSymbolicLink(
            at: drafts.appendingPathComponent("PROVENANCE.md"), withDestinationURL: drafts.appendingPathComponent("minute.md"))
        #expect(!DraftFiles(callFolder: folder).ready)
        try FileManager.default.removeItem(at: drafts.appendingPathComponent("PROVENANCE.md"))
        try Data("p".utf8).write(to: drafts.appendingPathComponent("PROVENANCE.md"))
        #expect(DraftFiles(callFolder: folder).ready)
        #expect(DraftFiles(callFolder: folder).proposals == nil)
        #expect(
            RunCommand.verifyArguments(script: "/s/verify_quotes.py", drafts: DraftFiles(callFolder: folder), transcript: "/t.srt")
                == ["/s/verify_quotes.py", "--strict", drafts.path + "/minute.md", "/t.srt", drafts.path + "/PROVENANCE.md"])
        try Data("u".utf8).write(to: drafts.appendingPathComponent("product-updates.md"))
        #expect(
            RunCommand.verifyArguments(script: "/s/v.py", drafts: DraftFiles(callFolder: folder), transcript: "/t.srt").last
                == drafts.path + "/product-updates.md")
    }

    @Test func notesFilesResolveAgainstTheProject() throws {
        let notes = try NotesDocument.decode(Data(contentsOf: Fixture.url("notes-sample.json")))
        #expect(ResolvedFiles(notes.files, projectRoot: project).minute == "\(project)/meetings/meeting-2026-12-07-0945-orbit-daily.md")
        var absolute = notes.files
        absolute.minute = "/elsewhere/m.md"
        #expect(ResolvedFiles(absolute, projectRoot: project).minute == "/elsewhere/m.md")
    }

    @Test func placeOutputGivesTheFilesOrAReasonForTheCard() {
        let files = PlaceOutput.files(#"{"files": {"minute": "/p/meetings/m.md", "proposals": null}, "placed": []}"#)
        #expect(files?["minute"] as? String == "/p/meetings/m.md")
        #expect(files?["proposals"] is NSNull)
        #expect(PlaceOutput.files("") == nil)
        #expect(PlaceOutput.files(#"{"placed": []}"#) == nil)
        let conflict = "place_notes: not overwriting files that differ from the drafts and were not placed by this tool:\n  /p/meetings/meeting-x.md"
        #expect(PlaceOutput.reason(conflict).hasPrefix("Nel progetto c'è già meeting-x.md,"))
        #expect(PlaceOutput.reason("place_notes: [Errno 1] Operation not permitted: '/c/notes-placed.json'")
            == "[Errno 1] Operation not permitted: '/c/notes-placed.json'")
    }

    @Test(arguments: [
        ("en", "The project destinations changed or are missing. Prepare the call again."),
        ("it", "Le destinazioni nel progetto sono cambiate o mancano. Prepara di nuovo la call."),
    ])
    func changedProjectDestinationsHaveLocalizedRecovery(language: String, expected: String) {
        let diagnostic = "place_notes: project destinations changed or are missing from prepared.json. Prepare the call again."
        let reason = PlaceOutput.reason(diagnostic)
        let displayed = L10n.$bundle.withValue(L10n.resources(for: language)) { PlaceOutput.displayReason(reason) }
        #expect(displayed == expected)
    }

    @Test func verifyOutputIsCounted() {
        let output = """
            MISSING  /p/m.md:12  Diciamo venerdì
                     · Diciamo venerdì
            /p/m.md: ok 13, screen 0, without anchor 0
            /p/PROVENANCE.md: ok 2, screen 0, without anchor 0
            failed 1
            """
        #expect(VerifyOutput.parse(output) == NotesDocument.Verify(passed: 15, failed: 1))
        #expect(VerifyOutput.parse("Traceback (most recent call last):") == nil)
    }
}
