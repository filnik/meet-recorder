import Foundation

/// `~/.claude/skills/call-notes/run.json`, with the rules of the optional, gitignored `run.local.json` added.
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

    /// What the app reads of `run.local.json`; its other keys are for the skill.
    struct LocalRules: Decodable {
        var allowedTools: [String]?
        var disallowedTools: [String]?
    }

    /// nil when `run.json` is missing or invalid, or when `run.local.json` exists and is invalid: a broken local file
    /// must not drop its deny rules silently. When the skill folder is a link, a Read rule for the folder it points
    /// to is added: Claude Code checks a Read against the resolved path too.
    public static func load(_ path: String, local: String?) -> SkillRunConfig? {
        let fileManager = FileManager.default
        guard let data = fileManager.contents(atPath: path),
            var config = try? NotesJSON.decoder.decode(SkillRunConfig.self, from: data)
        else { return nil }
        if let local, fileManager.fileExists(atPath: local) {
            guard let data = fileManager.contents(atPath: local),
                let rules = try? NotesJSON.decoder.decode(LocalRules.self, from: data)
            else { return nil }
            config.allowedTools += rules.allowedTools ?? []
            config.disallowedTools += rules.disallowedTools ?? []
        }
        let folder = (path as NSString).deletingLastPathComponent
        if let resolved = realpath(folder, nil) {
            defer { free(resolved) }
            let target = String(cString: resolved)
            if target != folder { config.allowedTools.append("Read(/\(target)/**)") }
        }
        return config
    }
}

extension SkillRunConfig {
    /// The one Edit rule of a run: the drafts folder of its call folder, by real path (Claude Code checks a path with its
    /// links resolved). Nothing else in the call folder, and nothing in the project, is editable by the model.
    public func addingDraftsRule(callFolder: String) -> SkillRunConfig {
        var config = self
        let real = realpath(callFolder, nil).map { pointer -> String in
            defer { free(pointer) }
            return String(cString: pointer)
        } ?? callFolder
        config.allowedTools.append("Edit(/\(Self.escapingGlob(real))/notes-draft/**)")
        return config
    }

    /// A path inside a permission rule: `\`, `[`, `]`, `*` and `?` would be read as glob syntax, so each gets a backslash.
    static func escapingGlob(_ path: String) -> String {
        var escaped = ""
        for character in path {
            if "\\[]*?".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return escaped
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
    public var localRunConfig: String?

    public init(
        python: String, prepareScript: String, verifyScript: String, claude: String, schema: String, runConfig: String,
        localRunConfig: String? = nil
    ) {
        self.python = python
        self.prepareScript = prepareScript
        self.verifyScript = verifyScript
        self.claude = claude
        self.schema = schema
        self.runConfig = runConfig
        self.localRunConfig = localRunConfig
    }

    public static var standard: NotesPaths {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let skill = "\(home)/.claude/skills/call-notes"
        return NotesPaths(
            python: "python3", prepareScript: "\(skill)/scripts/prepare.py",
            verifyScript: "\(skill)/scripts/verify_quotes.py", claude: "\(home)/.local/bin/claude",
            schema: "\(skill)/notes.schema.json", runConfig: "\(skill)/run.json",
            localRunConfig: "\(skill)/run.local.json")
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
    public static func environment(
        base: [String: String], home: String, accountConfigDir: String?, callFolder: String? = nil
    ) -> [String: String] {
        var env = base
        let inherited = (base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        var seen = Set<String>()
        env["PATH"] = (["/opt/homebrew/bin", "\(home)/.local/bin"] + inherited).filter { seen.insert($0).inserted }
            .joined(separator: ":")
        env["CLAUDE_CONFIG_DIR"] = accountConfigDir
        env["CLAUDECODE"] = nil
        // place_notes.py accepts only this folder: the run cannot aim it at another call or at a folder it wrote.
        env["MEET_RECORDER_CALL_FOLDER"] = callFolder.map { folder in
            realpath(folder, nil).map { pointer -> String in
                defer { free(pointer) }
                return String(cString: pointer)
            } ?? folder
        }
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
