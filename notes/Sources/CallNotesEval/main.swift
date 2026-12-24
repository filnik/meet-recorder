import Foundation
import MeetRecorderNotes

/// The Python harness stages the call and audits its files. The app builds and runs the engine command.
@main
struct CallNotesEval {
    @MainActor
    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3, let engine = NotesEngine(rawValue: arguments[2]) else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        let environment = ProcessInfo.processInfo.environment.filter {
            ["HOME", "USER", "LOGNAME", "PATH", "SHELL", "LANG", "TMPDIR", "LC_ALL"].contains($0.key)
        }
        let tools = await NotesExecutables.find(environment: environment, engine: engine)
        guard let binary = engine == .claude ? tools.claude : tools.codex else {
            print("unavailable")
            exit(69)
        }
        if arguments[1] == "probe", arguments.count == 3 {
            let status = await NotesLoginStatus.probe(engine: engine, binary: binary, directory: nil)
            print(status == .ready ? "ready" : status == .signedOut ? "signed_out" : "unavailable")
            exit(status == .ready ? 0 : 69)
        }
        guard arguments.count >= 6 else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        let call = URL(fileURLWithPath: arguments[3], isDirectory: true)
        var paths = engine == .claude ? NotesPaths.standard : .resources(skill: arguments[4])
        // Merge the fixture-specific read scope through the same app path as a normal local overlay.
        paths.localRunConfig = engine == .claude ? arguments[4] + "/run.local.json" : nil
        if arguments[1] == "claude-argv", engine == .claude, arguments.count == 6 {
            guard let config = SkillRunConfig.load(paths.runConfig, local: paths.localRunConfig)?
                .addingDraftsRule(callFolder: call.path) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let schema = String(decoding: try Data(contentsOf: URL(fileURLWithPath: paths.schema)), as: UTF8.self)
            let argv = [binary] + RunCommand.claudeArguments(callFolder: call.path, schema: schema, config: config)
            FileHandle.standardOutput.write(try JSONEncoder().encode(argv))
            return
        }
        guard arguments[1] == "run", arguments.count == (engine == .claude ? 7 : 6), let python = tools.python else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        paths.python = python
        paths.placeScript = arguments[5]
        if engine == .claude { paths.claude = arguments[6] } else { paths.codex = binary }
        let runner = NotesRunner(callFolder: call, paths: paths, environment: environment)
        await runner.run(.minuteOnly)
        if case .done = runner.state {
            print("done")
        } else {
            print("failed")
            exit(1)
        }
    }
}
