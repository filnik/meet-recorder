import Foundation
import Observation

public enum SetupStep: String, CaseIterable, Codable, Sendable {
    case welcome, screen, microphone, notifications, tools, model, skill, projects, preferences, finish

    public var permission: PermissionKind? {
        switch self {
        case .screen: .screenRecording
        case .microphone: .microphone
        case .notifications: .notifications
        default: nil
        }
    }

    var isNotesStep: Bool { [.tools, .model, .skill, .projects].contains(self) }
}

/// The checkpoint changes only on navigation or a transition in a macOS grant.
public struct SetupState: Equatable, Codable, Sendable {
    public private(set) var step: SetupStep
    public private(set) var includesNotes: Bool
    public private(set) var completed = false
    public private(set) var restartRequired = false
    private var grants: Set<PermissionKind> = []

    public init(step: SetupStep = .welcome, includesNotes: Bool = true) {
        self.includesNotes = includesNotes
        self.step = !includesNotes && step.isNotesStep ? .preferences : step
    }

    public var steps: [SetupStep] { SetupStep.allCases.filter { includesNotes || !$0.isNotesStep } }
    public var position: Int { (steps.firstIndex(of: step) ?? 0) + 1 }

    public mutating func advance() {
        if step == .finish { completed = true }
        else { step = steps[position] }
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

    public mutating func reopen() {
        guard completed else { return }
        completed = false
        includesNotes = true
        step = .welcome
    }

    public mutating func requireRestart(_ required: Bool) { restartRequired = required }

    /// Missing entries are unknown. Only a permission observed as granted can trigger reopening.
    @discardableResult
    public mutating func observe(_ statuses: [PermissionKind: PermissionStatus]) -> Bool {
        let revoked = SetupStep.allCases.first { step in
            guard let kind = step.permission, let status = statuses[kind] else { return false }
            return status != .granted && grants.contains(kind)
        }
        for (kind, status) in statuses {
            if status == .granted { grants.insert(kind) }
            else { grants.remove(kind) }
        }
        if statuses[.screenRecording] == .granted { restartRequired = false }
        guard let revoked else { return false }
        if revoked == .screen { restartRequired = false }
        completed = false
        step = revoked
        return true
    }
}

public enum SetupTool: String, CaseIterable, Identifiable, Sendable {
    case claude, account, whisper, python
    public var id: Self { self }

    var title: String {
        switch self {
        case .claude: "Claude Code"
        case .account: "Accesso a Claude"
        case .whisper: "whisper.cpp"
        case .python: "Python 3"
        }
    }
}

public enum SetupCheck: Equatable, Sendable {
    case checking, ready, missing, unverified, failed
}

public enum SetupDownloadState: Equatable, Sendable {
    case missing, downloading(name: String, fraction: Double?), ready(vadUnavailable: Bool), offline, failed

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

public struct SetupSkillLocation: Identifiable, Equatable, Sendable {
    public var path: String
    public var check: SetupCheck
    public var id: String { path }

    public init(path: String, check: SetupCheck) {
        self.path = path
        self.check = check
    }
}

public enum SetupAction: Equatable, Sendable {
    case back, next, skipNotes, recheck, download, cancelDownload, copySkill
    case copyCommand(SetupTool, account: String?)
    case screenEnabled, relaunch
}

@MainActor @Observable
public final class SetupModel {
    public var state: SetupState
    public var permissions: [PermissionKind: PermissionStatus] = [:]
    public var requesting: PermissionKind?
    public var tools: [SetupTool: SetupCheck] = [:]
    public var download: SetupDownloadState = .missing
    public var skills: [SetupSkillLocation] = []
    public var copyingSkill = false
    public var unavailableProjects: Set<UUID> = []
    public var accountChecks: [String: SetupCheck] = [:]
    public var cannotRelaunch = false

    public init(state: SetupState = SetupState()) { self.state = state }

    public func permission(_ kind: PermissionKind) -> PermissionStatus { permissions[kind] ?? .notDetermined }
    public func account(_ dir: String?) -> SetupCheck { accountChecks[dir ?? ""] ?? .checking }

    public var toolsReady: Bool {
        [.claude, .whisper, .python].allSatisfy { tools[$0] == .ready }
            && ![SetupCheck.checking, .failed].contains(tools[.account] ?? .checking)
    }

    public var skillsReady: Bool { !skills.isEmpty && skills.allSatisfy { $0.check == .ready } }
}
