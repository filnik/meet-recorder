import Foundation

/// Shared by setup and the notes runner so both use the same search order and Python requirement.
public struct NotesExecutables: Sendable {
    public var claude: String?
    public var whisper: String?
    public var python: String?
    public var searchFailed = false
    public var pythonCheckFailed = false

    public typealias Run = @Sendable (String, [String], [String: String]) async throws -> String
    public typealias IsExecutable = @Sendable (String) -> Bool

    public static func find(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        environment: [String: String] = ProcessInfo.processInfo.environment,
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
                let claude = directory + "/claude"
                let whisper = directory + "/whisper-cli"
                let python = directory + "/python3"
                if result.claude == nil && isExecutable(claude) { result.claude = claude }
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
        guard result.claude == nil || result.whisper == nil || result.python == nil else { return result }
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

    private static func directories(_ path: String) -> [String] {
        path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
    }

    private enum ProbeError: Error { case failed }

    public static func runProbe(_ executable: String, _ arguments: [String], _ environment: [String: String]) async throws -> String {
        let child = try ChildProcess.launch(executable: executable, arguments: arguments, environment: environment, directory: "/")
        let timeout = Task {
            try await Task.sleep(for: .seconds(4))
            child.terminateTree()
        }
        defer { timeout.cancel() }
        var result = ""
        for await line in child.stdout { result += line + "\n" }
        guard await child.exitStatus() == 0 else { throw ProbeError.failed }
        return result
    }
}
