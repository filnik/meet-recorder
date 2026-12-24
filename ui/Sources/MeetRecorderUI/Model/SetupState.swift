import Foundation
import Observation

public enum SetupStep: String, CaseIterable, Codable, Sendable {
    case screen, microphone, notifications, tools, projects, preferences

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let saved = try container.decode(String.self)
        switch saved {
        case "welcome": self = .screen
        case "model": self = .tools
        case "skill": self = .projects
        case "finish": self = .preferences
        default:
            guard let step = Self(rawValue: saved) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown setup step: \(saved)")
            }
            self = step
        }
    }

    public var permission: PermissionKind? {
        switch self {
        case .screen: .screenRecording
        case .microphone: .microphone
        case .notifications: .notifications
        default: nil
        }
    }

    public var isNotesStep: Bool { self == .tools || self == .projects }
}

/// The saved position, notes branch and pending screen-permission restart.
public struct SetupState: Equatable, Codable, Sendable {
    public private(set) var step: SetupStep
    public private(set) var includesNotes: Bool
    public private(set) var completed = false
    public private(set) var restartRequired = false
    /// The first setup's selection until confirmed. Existing checkpoints without a selection use the system state.
    public var loginItemChoice: Bool?

    public init(step: SetupStep = .screen, includesNotes: Bool = true, loginItemChoice: Bool? = nil) {
        self.includesNotes = includesNotes
        self.loginItemChoice = loginItemChoice
        self.step = !includesNotes && step.isNotesStep ? .preferences : step
    }

    public var steps: [SetupStep] { SetupStep.allCases.filter { includesNotes || !$0.isNotesStep } }
    public var position: Int { (steps.firstIndex(of: step) ?? 0) + 1 }

    public mutating func advance() {
        if step == .preferences {
            completed = true
            loginItemChoice = nil
        } else {
            step = steps[position]
        }
    }

    public mutating func back() {
        guard position > 1 else { return }
        step = steps[position - 2]
    }

    public mutating func skipNotes() {
        guard step.isNotesStep else { return }
        includesNotes = false
        step = .preferences
    }

    public mutating func enableNotes() {
        guard step == .preferences, !includesNotes else { return }
        includesNotes = true
        step = .tools
    }

    public mutating func returnToScreenPermission() {
        step = .screen
        completed = false
        restartRequired = false
    }

    public mutating func reopen() { completed = false }

    public mutating func requireRestart(_ required: Bool) { restartRequired = required }
}

public enum SetupTool: String, CaseIterable, Identifiable, Sendable {
    case claude, account, codex, codexAccount, whisper, python
    public var id: Self { self }

    public var installationCommand: String? {
        switch self {
        case .claude: "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex: "brew install --cask codex"
        case .whisper: "brew install whisper-cpp"
        case .python: "brew install python"
        case .account, .codexAccount: nil
        }
    }

    var title: String {
        switch self {
        case .claude: "Claude Code"
        case .account: L10n.text("claude_sign_in")
        case .codex: "Codex CLI"
        case .codexAccount: L10n.text("codex_sign_in")
        case .whisper: "whisper.cpp"
        case .python: "Python 3"
        }
    }
}

public enum SetupCheck: Equatable, Sendable {
    case checking, ready, missing, outdated, unverified, failed
}

struct SetupAccount: Hashable {
    let engine: ProjectNotesEngine
    let directory: String?
}

public struct SetupDownloadProgress: Equatable, Sendable {
    public let name: String
    public let written: Int64
    public let total: Int64

    public init(name: String, written: Int64 = 0, total: Int64 = 0) {
        self.name = name
        self.written = written
        self.total = total
    }

    public var fraction: Double? {
        total > 0 ? min(max(Double(written) / Double(total), 0), 1) : nil
    }
}

public enum SetupDownloadState: Equatable, Sendable {
    public static let speechFile = "ggml-large-v3-turbo-q5_0.bin"
    public static let vadFile = "ggml-silero-v6.2.0.bin"

    case missing, downloading(SetupDownloadProgress), cancelling, cancelled(written: Int64)
    case ready(vadUnavailable: Bool), cached(vadUnavailable: Bool), offline, failed

    public var isReady: Bool {
        switch self {
        case .ready, .cached: true
        default: false
        }
    }
}

public struct SetupSkillLocation: Identifiable, Equatable, Sendable {
    public var path: String
    public var check: SetupCheck
    public var copyError: String?
    public var id: String { path }

    public init(path: String, check: SetupCheck, copyError: String? = nil) {
        self.path = path
        self.check = check
        self.copyError = copyError
    }
}

public enum SetupAction: Equatable, Sendable {
    case back, next, skipNotes, enableNotes, recheck, download, cancelDownload, copySkill
    case copyCommand(SetupTool, account: String?)
    case setLoginItemChoice(Bool)
    case screenEnabled, relaunch
}

@MainActor @Observable
public final class SetupModel {
    public var state: SetupState
    public var permissions: [PermissionKind: PermissionStatus] = [:]
    public var requesting: PermissionKind?
    public var tools: [SetupTool: SetupCheck] = [:]
    public var download: SetupDownloadState = .missing
    public var toolDetails: [SetupTool: String] = [:]
    public var claudeLoginCommands: [String: String] = [:]
    public var codexLoginCommands: [String: String] = [:]
    public var copiedSkillPaths: Set<String> = []
    public var skills: [SetupSkillLocation] = []
    public var copyingSkill = false
    public var unavailableProjects: Set<UUID> = []
    public var accountChecks: [String: SetupCheck] = [:]
    public var codexAccountChecks: [String: SetupCheck] = [:]
    public var cannotRelaunch = false

    public init(state: SetupState = SetupState()) { self.state = state }

    public func permission(_ kind: PermissionKind) -> PermissionStatus { permissions[kind] ?? .notDetermined }
    public func account(_ dir: String?, engine: ProjectNotesEngine = .claude) -> SetupCheck {
        checks(for: engine)[dir ?? ""] ?? .checking
    }

    public func installationCommand(for tool: SetupTool) -> String? {
        if tool == .codex, tools[tool] == .outdated { return "brew upgrade --cask codex" }
        return tool.installationCommand
    }

    public func loginCommand(_ dir: String?, engine: ProjectNotesEngine) -> String? {
        let commands = engine == .codex ? codexLoginCommands : claudeLoginCommands
        return commands[dir ?? ""]
    }

    public var preferredEngine: ProjectNotesEngine {
        ProjectNotesEngine.allCases.first { engine in
            engineInstalled(engine) && checks(for: engine).values.contains(.ready)
        } ?? ProjectNotesEngine.allCases.first(where: engineInstalled) ?? .claude
    }

    public func readyAccount(for engine: ProjectNotesEngine, in settings: SettingsModel) -> String? {
        settings.choices(for: engine).first { account($0, engine: engine) == .ready } ?? nil
    }

    func readyAlternate(for engine: ProjectNotesEngine, in settings: SettingsModel) -> String? {
        settings.choices(for: engine).compactMap { $0 }.first { account($0, engine: engine) == .ready }
    }

    public func projectReady(_ project: ProjectSetting) -> Bool {
        !unavailableProjects.contains(project.id) && account(project.accountConfigDir, engine: project.engine) == .ready
    }

    public func engineReady(_ engine: ProjectNotesEngine) -> Bool {
        engineInstalled(engine) && account(nil, engine: engine) == .ready
    }

    private func engineInstalled(_ engine: ProjectNotesEngine) -> Bool {
        let binary: SetupTool = engine == .codex ? .codex : .claude
        return tools[binary] == .ready
    }

    public func toolsReady(in settings: SettingsModel) -> Bool {
        guard [.whisper, .python].allSatisfy({ tools[$0] == .ready }) else { return false }
        return ProjectNotesEngine.allCases.contains { engine in
            engineInstalled(engine) && (engineReady(engine) || settings.choices(for: engine).contains { $0 != nil })
        }
    }

    func projectAccountsNeedingAttention(_ projects: [ProjectSetting]) -> [SetupAccount] {
        var seen = Set<SetupAccount>()
        return projects.compactMap { project in
            let key = SetupAccount(engine: project.engine, directory: project.accountConfigDir)
            let check = account(key.directory, engine: key.engine)
            guard check != .ready, check != .checking, seen.insert(key).inserted else { return nil }
            return key
        }
    }

    private func checks(for engine: ProjectNotesEngine) -> [String: SetupCheck] {
        engine == .codex ? codexAccountChecks : accountChecks
    }

    public var skillsReady: Bool { !skills.isEmpty && skills.allSatisfy { $0.check == .ready } }
}
