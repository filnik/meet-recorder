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
        let folder = (path as NSString).deletingLastPathComponent
        if let homeSkill = NotesPaths.standard.localRunConfig.map({ ($0 as NSString).deletingLastPathComponent }),
            (folder as NSString).lastPathComponent == "call-notes"
        {
            let read = "Read(~/.claude/skills/call-notes/**)"
            let verify = "Bash(python3 ~/.claude/skills/call-notes/scripts/verify_quotes.py --strict *)"
            let replacements = [
                read: "Read(/\(escapingGlob(folder))/**)",
                verify: "Bash(python3 \(ClaudeCommands.word(folder + "/scripts/verify_quotes.py")) --strict *)",
            ]
            if folder == homeSkill {
                config.allowedTools += config.allowedTools.compactMap { replacements[$0] }
            } else {
                config.allowedTools = config.allowedTools.map { replacements[$0] ?? $0 }
            }
        }
        if let local, fileManager.fileExists(atPath: local) {
            guard let data = fileManager.contents(atPath: local),
                let rules = try? NotesJSON.decoder.decode(LocalRules.self, from: data)
            else { return nil }
            config.allowedTools += rules.allowedTools ?? []
            config.disallowedTools += rules.disallowedTools ?? []
        }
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
    public var placeScript: String
    public var claude: String
    public var codex: String
    public var schema: String
    public var runConfig: String
    public var localRunConfig: String?

    public init(
        python: String, prepareScript: String, verifyScript: String, placeScript: String, claude: String, schema: String,
        runConfig: String, localRunConfig: String? = nil, codex: String = NSHomeDirectory() + "/.local/bin/codex"
    ) {
        self.python = python
        self.prepareScript = prepareScript
        self.verifyScript = verifyScript
        self.placeScript = placeScript
        self.claude = claude
        self.codex = codex
        self.schema = schema
        self.runConfig = runConfig
        self.localRunConfig = localRunConfig
    }

    public static var standard: NotesPaths { installed(accountConfigDir: nil) }

    public static func installed(accountConfigDir: String?) -> NotesPaths {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let config = accountConfigDir.map { ($0 as NSString).expandingTildeInPath } ?? "\(home)/.claude"
        let skill = URL(fileURLWithPath: config).appendingPathComponent("skills/call-notes").path
        return resources(skill: skill, home: home)
    }

    public static func codexSkillDestination(home: String = NSHomeDirectory()) -> String {
        home + "/Library/Application Support/MeetRecorder/skills/call-notes"
    }

    public static func codexSkill(home: String = NSHomeDirectory()) -> String {
        let local = home + "/.claude/skills/call-notes"
        let shared = codexSkillDestination(home: home)
        let files = FileManager.default
        if (try? files.destinationOfSymbolicLink(atPath: local)) != nil,
           files.fileExists(atPath: local + "/SKILL.md") { return CodexCommands.real(local) }
        if files.fileExists(atPath: shared + "/SKILL.md") { return CodexCommands.real(shared) }
        if files.fileExists(atPath: local + "/SKILL.md") { return CodexCommands.real(local) }
        return shared
    }

    public static func resources(skill: String, home: String = NSHomeDirectory()) -> NotesPaths {
        NotesPaths(
            python: "python3", prepareScript: "\(skill)/scripts/prepare.py",
            verifyScript: "\(skill)/scripts/verify_quotes.py", placeScript: "\(skill)/scripts/place_notes.py",
            claude: "\(home)/.local/bin/claude",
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

    /// `verify_quotes.py --strict` on the drafts, against the call folder's own transcript (the run cannot edit it).
    public static func verifyArguments(script: String, drafts: DraftFiles, transcript: String) -> [String] {
        [script, "--strict", drafts.minute, transcript, drafts.provenance] + (drafts.proposals.map { [$0] } ?? [])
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
        // place_notes.py, which the app runs after the model, accepts only this folder.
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

/// The drafts the model writes in `<call folder>/notes-draft/` (docs/contracts.md).
public struct DraftFiles: Sendable, Equatable {
    static let minuteName = "minute.md"
    static let provenanceName = "PROVENANCE.md"
    static let proposalsName = "product-updates.md"
    static let names = [minuteName, provenanceName, proposalsName]
    public var minute: String
    public var provenance: String
    /// nil when the knowledge-base branch wrote no proposals.
    public var proposals: String?

    public init(callFolder: URL) {
        let folder = callFolder.appendingPathComponent("notes-draft", isDirectory: true)
        minute = folder.appendingPathComponent(Self.minuteName).path
        provenance = folder.appendingPathComponent(Self.provenanceName).path
        let proposals = folder.appendingPathComponent(Self.proposalsName).path
        self.proposals = FileManager.default.fileExists(atPath: proposals) ? proposals : nil
    }

    /// The minute and the provenance are there as regular files (a link is never placed).
    public var ready: Bool {
        [minute, provenance].allSatisfy { path in
            (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeRegular
        }
    }
}

/// What `place_notes.py` prints: `{"files":{…},"placed":[…]}` on success, one `place_notes: …` line on stderr otherwise.
public enum PlaceOutput {
    static let preparationRequired = "project destinations changed or are missing from prepared.json. Prepare the call again."
    /// The `files` object, with the project paths, or nil when stdout is not that JSON.
    public static func files(_ stdout: String) -> [String: Any]? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any],
            let files = object["files"] as? [String: Any], files["minute"] is String
        else { return nil }
        return files
    }

    private static let conflictPrefix = "Nel progetto c'è già "
    private static let conflictSuffix = ", diverso dalla bozza e modificato dopo l'ultima copia: non lo sovrascrivo."

    /// The reason as written to the run log. Script diagnostics retain their original wording.
    public static func reason(_ stderr: String) -> String {
        let lines = stderr.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let at = lines.firstIndex(where: { $0.contains("not overwriting files") }), at + 1 < lines.count {
            let name = (lines[at + 1] as NSString).lastPathComponent
            return conflictPrefix + name + conflictSuffix
        }
        let last = lines.last ?? ""
        return last.hasPrefix("place_notes: ") ? String(last.dropFirst("place_notes: ".count)) : last
    }

    static func displayReason(_ reason: String) -> String {
        if reason == preparationRequired {
            return L10n.text("prepared_destinations_changed")
        }
        guard reason.hasPrefix(conflictPrefix), reason.hasSuffix(conflictSuffix) else { return reason }
        let name = String(reason.dropFirst(conflictPrefix.count).dropLast(conflictSuffix.count))
        return L10n.format("edited_file_conflict", name)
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
