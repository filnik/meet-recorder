import AppKit
import Foundation

/// The shell commands behind "Continua in Claude", "Copia comando" and "Apri in iTerm", and the iTerm tab opener.
public enum ClaudeCommands {
    /// Written as is in the command: the shell expands `~` at the start of a word.
    public static let claudeBinary = "~/.local/bin/claude"

    /// Wraps in single quotes; a quote inside becomes `'\''`.
    public static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Quotes only when the shell would split or expand it (like Python's shlex.quote).
    public static func word(_ text: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./-_")
        return !text.isEmpty && text.unicodeScalars.allSatisfy(safe.contains) ? text : quote(text)
    }

    public static func configDirectoryShellValue(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix(home + "/") {
            let relative = String(expanded.dropFirst(home.count + 1))
            if word(relative) == relative { return "~/" + relative }
        }
        return word(expanded)
    }

    /// `cd '<project>' && CLAUDE_CONFIG_DIR='…' ~/.local/bin/claude --resume <session_id>`
    public static func resume(projectRoot: String, accountConfigDir: String?, sessionId: String) -> String {
        prefix(projectRoot: projectRoot, accountConfigDir: accountConfigDir) + ["--resume", word(sessionId)]
            .joined(separator: " ")
    }

    /// The manual run: `cd '<project>' && CLAUDE_CONFIG_DIR='…' ~/.local/bin/claude '/call-notes <folder>'`.
    public static func manualRun(projectRoot: String, accountConfigDir: String?, callFolder: String) -> String {
        prefix(projectRoot: projectRoot, accountConfigDir: accountConfigDir)
            + quote(RunCommand.prompt(callFolder: callFolder))
    }

    private static func prefix(projectRoot: String, accountConfigDir: String?) -> String {
        let env = accountConfigDir.map { "CLAUDE_CONFIG_DIR=\(quote($0)) " } ?? ""
        return "cd \(quote(projectRoot)) && \(env)\(claudeBinary) "
    }

    /// Opens a new tab (or a window, when none is open) of iTerm2 that runs `item 1 of argv`.
    public static let openTabScript = """
        on run argv
          tell application "iTerm2"
            if (count of windows) is 0 then
              create window with default profile
            else
              tell current window to create tab with default profile
            end if
            tell current session of current window to write text (item 1 of argv)
          end tell
        end run
        """

    public struct ITermError: Error, Equatable {
        public var message: String
    }

    /// Runs `osascript -e OPEN_TAB <command>`; the command travels as an argument, so it needs no AppleScript escaping.
    public static func openInITerm(_ command: String) async throws {
        let message: String? = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", openTabScript, command]
                let errors = Pipe()
                process.standardError = errors
                process.standardOutput = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                    process.waitUntilExit()
                    let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    continuation.resume(returning: process.terminationStatus == 0 ? nil : text)
                } catch {
                    continuation.resume(returning: "\(error)")
                }
            }
        }
        if let message { throw ITermError(message: message.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    @MainActor
    public static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
