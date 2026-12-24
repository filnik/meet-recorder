import Foundation

/// Shared by setup and the notes runner so both use the same search order and Python requirement.
public struct NotesExecutables: Sendable {
    public var claude: String?
    public var codex: String?
    public var whisper: String?
    public var python: String?
    public var searchFailed = false
    public var pythonCheckFailed = false

    public typealias Run = @Sendable (String, [String], [String: String]) async throws -> String
    public typealias IsExecutable = @Sendable (String) -> Bool

    public static func find(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        engine: NotesEngine? = nil,
        isExecutable: IsExecutable = {
            let url = URL(fileURLWithPath: $0).resolvingSymlinksInPath()
            return (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
                && FileManager.default.isExecutableFile(atPath: url.path)
        },
        run: Run = runProbe
    ) async -> Self {
        var result = Self()
        let systemPath = "/usr/bin:/bin:/usr/sbin:/sbin"
        let typical = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let inherited = environment["PATH"] ?? systemPath
        let paths = typical + directories(inherited) + directories(systemPath)
        var tried = Set<String>()

        func search(_ paths: [String]) async {
            for directory in paths where tried.insert(directory).inserted {
                guard !Task.isCancelled else { return }
                let claude = directory + "/claude"
                let codex = directory + "/codex"
                let whisper = directory + "/whisper-cli"
                let python = directory + "/python3"
                if result.claude == nil && isExecutable(claude) { result.claude = claude }
                if result.codex == nil && isExecutable(codex) { result.codex = codex }
                if result.whisper == nil && isExecutable(whisper) { result.whisper = whisper }
                if result.python == nil && isExecutable(python) {
                    let probeEnvironment = ["PATH": systemPath, "HOME": home]
                    if python == "/usr/bin/python3" {
                        // The system stub can open the Command Line Tools installer when no developer directory exists.
                        guard let developerDirectory = try? await run("/usr/bin/xcode-select", ["-p"], probeEnvironment),
                              !developerDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    }
                    do {
                        let version = try await run(python, ["-I", "-S", "-c",
                            "import sys; print('%d.%d' % sys.version_info[:2])"], probeEnvironment)
                        let numbers = version.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").compactMap { Int($0) }
                        if numbers.count == 2, numbers[0] == 3, numbers[1] >= 9 { result.python = python }
                    } catch { result.pythonCheckFailed = true }
                }
            }
        }

        await search(paths)
        let missingEngine = (engine != .codex && result.claude == nil) || (engine != .claude && result.codex == nil)
        guard !Task.isCancelled, missingEngine || result.whisper == nil || result.python == nil else { return result }
        let shell = environment["SHELL"] ?? "/bin/zsh"
        do {
            // Login startup files may emit text. Consume only the PATH between the two markers.
            let marker = "__MEET_RECORDER_PATH__"
            let output = try await run(shell, ["-l", "-c", "printf '\\n\(marker)%s\(marker)\\n' \"$PATH\""],
                                       ["PATH": inherited, "HOME": home, "SHELL": shell])
            let sections = output.components(separatedBy: marker)
            guard sections.count >= 3 else { throw ProbeError.failed }
            await search(directories(sections[sections.count - 2]))
        } catch { result.searchFailed = true }
        return result
    }

    public static func codexForTerminal(resolved: String?) async -> String? {
        if let resolved { return resolved }
        return await find(engine: .codex).codex
    }

    private static func directories(_ path: String) -> [String] {
        path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
    }

    private enum ProbeError: Error { case failed }

    public static func runProbe(_ executable: String, _ arguments: [String], _ environment: [String: String]) async throws -> String {
        try Task.checkCancellation()
        let child = try ChildProcess.launch(executable: executable, arguments: arguments, environment: environment, directory: "/")
        let result = await child.probe(timeout: .seconds(4)) {
            var output = ""
            for await line in child.stdout { output += line + "\n" }
            return (await child.exitStatus(), output)
        }
        try Task.checkCancellation()
        guard result.0 == 0 else { throw ProbeError.failed }
        return result.1
    }

}

public enum NotesLoginStatus: Sendable, Equatable {
    case ready, signedOut, unavailable

    public static func probe(engine: NotesEngine, binary: String, directory: String?,
                             store: CodexCredentialStore? = nil) async -> Self {
        guard !Task.isCancelled else { return .unavailable }
        let home = NSHomeDirectory()
        let account = CodexCommands.account(directory)
        var env = ["HOME": home, "PATH": CodexCommands.systemPath, "LANG": "en_US.UTF-8"]
        let args: [String]
        switch engine {
        case .claude:
            // Claude needs the local login name to find the default account on macOS.
            env["USER"] = NSUserName()
            env["CLAUDE_CONFIG_DIR"] = directory.map { ($0 as NSString).expandingTildeInPath }
            args = ["auth", "status", "--json"]
        case .codex:
            env["CODEX_HOME"] = account
            args = ["login", "status", "-c", CodexCredentialStore.resolved(store, account: account).override]
        }
        let cwd = FileManager.default.temporaryDirectory.appendingPathComponent("meet-login-\(UUID().uuidString)")
        guard (try? FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])) != nil else { return .unavailable }
        defer { try? FileManager.default.removeItem(at: cwd) }
        guard let child = try? ChildProcess.launch(executable: binary, arguments: args, environment: env, directory: cwd.path)
        else { return .unavailable }
        return await child.probe(timeout: .seconds(5)) {
            async let stdout = readStatus(child.stdout, engine: engine)
            async let stderr = readStatus(child.stderr, engine: engine)
            let status = await child.exitStatus()
            let checks = await (stdout, stderr)
            guard !Task.isCancelled else { return .unavailable }
            return classify(engine: engine, exit: status, statusOutput: checks.0 ?? checks.1)
        }
    }

    private static func readStatus(_ stream: AsyncStream<String>, engine: NotesEngine) async -> Bool? {
        var result: Bool?
        var claude = ""
        for await line in stream {
            if engine == .codex {
                if line == "Not logged in" { result = false }
            } else if claude.utf8.count + line.utf8.count < 8192 {
                claude.append(line + "\n")
            }
        }
        return engine == .claude ? claudeLoggedIn(in: claude) : result
    }

    static func claudeLoggedIn(in output: String) -> Bool? {
        let value = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
        return value?["loggedIn"] as? Bool
    }

    static func classify(engine: NotesEngine, exit: Int32, statusOutput: Bool?) -> Self {
        if exit == 0, engine == .codex || statusOutput == true { return .ready }
        if exit == 1, statusOutput == false { return .signedOut }
        return .unavailable
    }
}

private extension ChildProcess {
    func probe<T>(timeout: Duration, _ operation: () async -> T) async -> T {
        let deadline = Task {
            try await Task.sleep(for: timeout)
            terminateTree()
        }
        defer { deadline.cancel() }
        return await withTaskCancellationHandler(operation: operation, onCancel: { self.terminateTree() })
    }
}
