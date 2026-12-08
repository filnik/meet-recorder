import Foundation

/// `~/.claude/skills/call-notes/run.json`.
public struct SkillRunConfig: Codable, Sendable, Equatable {
    public var model: String
    public var permissionMode: String
    public var allowedTools: [String]
    public var disallowedTools: [String]

    public init(model: String, permissionMode: String, allowedTools: [String], disallowedTools: [String]) {
        self.model = model
        self.permissionMode = permissionMode
        self.allowedTools = allowedTools
        self.disallowedTools = disallowedTools
    }
}

/// Where the runner finds its programs. `standard` is the layout of docs/contracts.md.
public struct NotesPaths: Sendable, Equatable {
    /// Run with `/usr/bin/env` and the runner's PATH, so Homebrew's python3 wins over the system one.
    public var python: String
    public var prepareScript: String
    public var verifyScript: String
    public var claude: String
    public var schema: String
    public var runConfig: String

    public init(
        python: String, prepareScript: String, verifyScript: String, claude: String, schema: String, runConfig: String
    ) {
        self.python = python
        self.prepareScript = prepareScript
        self.verifyScript = verifyScript
        self.claude = claude
        self.schema = schema
        self.runConfig = runConfig
    }

    public static var standard: NotesPaths {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let skill = "\(home)/.claude/skills/call-notes"
        return NotesPaths(
            python: "python3", prepareScript: "\(skill)/scripts/prepare.py",
            verifyScript: "\(home)/.claude/skills/meeting-notes/scripts/verify_quotes.py",
            claude: "\(home)/.local/bin/claude", schema: "\(skill)/notes.schema.json", runConfig: "\(skill)/run.json")
    }
}

/// The argv and environment of each process of the pipeline.
public enum RunCommand {
    public static func prompt(callFolder: String) -> String { "/call-notes \(callFolder)" }

    /// `claude -p "/call-notes <folder>"` with the flags of the contract. The prompt sits right after `-p`, before
    /// the variadic tool lists, so they cannot swallow it.
    public static func claudeArguments(callFolder: String, schema: String, config: SkillRunConfig) -> [String] {
        var args = [
            "-p", prompt(callFolder: callFolder), "--output-format", "stream-json", "--verbose", "--json-schema", schema,
            "--model", config.model, "--permission-mode", config.permissionMode,
        ]
        if !config.allowedTools.isEmpty { args += ["--allowedTools"] + config.allowedTools }
        if !config.disallowedTools.isEmpty { args += ["--disallowedTools"] + config.disallowedTools }
        return args
    }

    public static func verifyArguments(script: String, files: ResolvedFiles) -> [String] {
        [script, "--strict", files.minute, files.transcriptSrt, files.provenance] + (files.proposals.map { [$0] } ?? [])
    }

    /// The parent's environment with `/opt/homebrew/bin` and `~/.local/bin` first in PATH and `CLAUDE_CONFIG_DIR` set
    /// to the project's account (removed for the default one). `CLAUDECODE` is dropped so a run started from inside a
    /// Claude Code session does not think it is nested.
    public static func environment(base: [String: String], home: String, accountConfigDir: String?) -> [String: String] {
        var env = base
        let inherited = (base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        var seen = Set<String>()
        env["PATH"] = (["/opt/homebrew/bin", "\(home)/.local/bin"] + inherited).filter { seen.insert($0).inserted }
            .joined(separator: ":")
        env["CLAUDE_CONFIG_DIR"] = accountConfigDir
        env["CLAUDECODE"] = nil
        if env["HOME"] == nil { env["HOME"] = home }
        return env
    }
}

/// `files` of notes.json resolved against the project root.
public struct ResolvedFiles: Sendable, Equatable {
    public var minute: String
    public var transcriptSrt: String
    public var transcriptTxt: String
    public var provenance: String
    public var proposals: String?
    public var tickets: String?

    public init(_ files: NotesDocument.Files, projectRoot: String) {
        func resolve(_ path: String) -> String {
            let expanded = (path as NSString).expandingTildeInPath
            return expanded.hasPrefix("/") ? expanded : (projectRoot as NSString).appendingPathComponent(expanded)
        }
        minute = resolve(files.minute)
        transcriptSrt = resolve(files.transcriptSrt)
        transcriptTxt = resolve(files.transcriptTxt)
        provenance = resolve(files.provenance)
        proposals = files.proposals.map(resolve)
        tickets = files.tickets.map(resolve)
    }
}

/// Reads the counts out of `verify_quotes.py --strict` output: one `<file>: ok N, …` line per file, then `failed N`.
public enum VerifyOutput {
    public static func parse(_ output: String) -> NotesDocument.Verify? {
        var passed = 0
        var failed: Int?
        for line in output.split(separator: "\n") {
            if let range = line.range(of: ": ok "), let n = Int(line[range.upperBound...].prefix { $0.isNumber }) {
                passed += n
            } else if line.hasPrefix("failed "), let n = Int(line.dropFirst("failed ".count)) {
                failed = n
            }
        }
        return failed.map { NotesDocument.Verify(passed: passed, failed: $0) }
    }
}
