import Foundation
import MeetRecorderNotes
import MeetRecorderUI

@MainActor
final class SetupFlow {
    private static let key = "setupCheckpoint"
    let model: SetupModel
    private let defaults: UserDefaults
    private let cache = SetupModelCache()
    private let skill = SetupSkill(
        source: Bundle.main.resourceURL?.appendingPathComponent("call-notes", isDirectory: true),
        home: FileManager.default.homeDirectoryForCurrentUser)
    private var downloadTask: Task<Void, Never>?
    private var transferID: UUID?
    private var toolsTask: Task<Void, Never>?
    private var refreshGeneration = 0

    init(defaults: UserDefaults) {
        self.defaults = defaults
        var state = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SetupState.self, from: $0) }
            ?? SetupState()
        // The new process can now preflight its own grant.
        state.requireRestart(false)
        model = SetupModel(state: state)
    }

    private func persist() {
        if let checkpoint = try? JSONEncoder().encode(model.state) { defaults.set(checkpoint, forKey: Self.key) }
    }

    /// The caller presents the window if a grant was revoked since the previous observation.
    func refreshPermissions() async -> Bool {
        refreshGeneration += 1
        let generation = refreshGeneration
        let statuses = await SystemPermissions.statuses(defaults)
        guard generation == refreshGeneration else { return false }
        model.permissions = statuses
        var state = model.state
        let revoked = state.observe(statuses)
        if state != model.state {
            model.state = state
            persist()
        }
        return revoked
    }

    func reopen(settings: SettingsModel) {
        model.state.reopen()
        persist()
        prepare(settings: settings)
    }

    func prepare(settings: SettingsModel) {
        switch model.state.step {
        case .tools: checkTools(settings: settings)
        case .model:
            if downloadTask == nil, !model.download.isReady {
                model.download = cache.speechIsReady ? .ready(vadUnavailable: false) : .missing
            }
        case .skill, .projects: checkProjectsAndSkills(settings)
        default: break
        }
    }

    func projectsChanged(_ settings: SettingsModel) {
        guard [.tools, .skill, .projects].contains(model.state.step) else { return }
        checkProjectsAndSkills(settings)
    }

    func cancelDownload() {
        transferID = nil
        downloadTask?.cancel()
    }

    func handle(_ action: SetupAction, settings: SettingsModel, shell: AppShell?) {
        switch action {
        case .back:
            guard model.requesting == nil else { return }
            if model.state.step == .model { cancelDownload() }
            model.state.back()
            moved(settings)
        case .next: next(settings: settings, shell: shell)
        case .skipNotes:
            cancelDownload()
            model.state.skipNotes()
            moved(settings)
        case .recheck: prepare(settings: settings)
        case .download: download()
        case .cancelDownload: cancelDownload()
        case .copySkill: copySkills(settings)
        case .copyCommand(let tool, let account): ClaudeCommands.copy(command(tool, account: account))
        case .screenEnabled:
            guard model.state.step == .screen, model.permission(.screenRecording) == .denied else { return }
            model.cannotRelaunch = false
            model.state.requireRestart(true)
            persist()
        case .relaunch:
            guard model.state.step == .screen, model.state.restartRequired else { return }
            persist()
            model.cannotRelaunch = shell?.relaunchForSetup() != true
        }
    }

    private func moved(_ settings: SettingsModel) {
        persist()
        prepare(settings: settings)
    }

    private func next(settings: SettingsModel, shell: AppShell?) {
        let step = model.state.step
        if let kind = step.permission {
            guard model.requesting == nil else { return }
            switch model.permission(kind) {
            case .granted: break
            case .denied:
                guard kind != .screenRecording else { return }
            case .notDetermined:
                model.requesting = kind
                Task {
                    // Another app may have changed the grant while the wizard was in the background.
                    _ = await refreshPermissions()
                    if model.state.step == step, model.permission(kind) == .notDetermined {
                        await SystemPermissions.request(kind, defaults)
                        _ = await refreshPermissions()
                    }
                    model.requesting = nil
                    if model.state.step == step, model.permission(kind) == .granted {
                        model.state.advance()
                        moved(settings)
                    }
                }
                return
            }
        }
        switch step {
        case .tools: guard model.toolsReady else { return }
        case .model: guard model.download.isReady else { return }
        case .skill: guard model.skillsReady else { return }
        case .projects:
            checkProjectsAndSkills(settings)
            guard model.skillsReady, settings.projects.contains(where: { !model.unavailableProjects.contains($0.id) }) else { return }
        case .finish:
            // Recheck the required grant even if the polling interval has not elapsed.
            guard SystemPermissions.screenGranted() else {
                _ = model.state.observe([.screenRecording: .denied])
                model.permissions[.screenRecording] = .denied
                moved(settings)
                return
            }
        default: break
        }
        model.state.advance()
        moved(settings)
        if step == .finish { shell?.closeSetup() }
    }

    private func checkTools(settings: SettingsModel) {
        checkProjectsAndSkills(settings)
        guard toolsTask == nil else { return }
        model.tools = Dictionary(uniqueKeysWithValues: SetupTool.allCases.map { ($0, .checking) })
        toolsTask = Task {
            let findings = await NotesExecutables.find()
            model.tools[.claude] = check(found: findings.claude, failed: findings.searchFailed)
            model.tools[.whisper] = check(found: findings.whisper, failed: findings.searchFailed)
            model.tools[.python] = check(found: findings.python, failed: findings.searchFailed || findings.pythonCheckFailed)
            model.tools[.account] = .unverified
            toolsTask = nil
        }
    }

    private func check(found: String?, failed: Bool) -> SetupCheck {
        found != nil ? .ready : failed ? .failed : .missing
    }

    private func accountStatus(_ account: String?) -> SetupCheck {
        // Claude's status command uses its credential stores. Only check for the config directory.
        let config = skill.destination(account: account).deletingLastPathComponent().deletingLastPathComponent()
        return Self.isDirectory(config.path) ? .unverified : .missing
    }

    private func checkProjectsAndSkills(_ settings: SettingsModel) {
        model.unavailableProjects = Set(settings.projects.filter { !Self.isDirectory($0.path) }.map(\.id))
        let accounts = Set(settings.accountChoices + settings.projects.map(\.accountConfigDir))
        model.accountChecks = Dictionary(uniqueKeysWithValues: accounts.map { ($0 ?? "", accountStatus($0)) })
        let configured = [nil] + settings.projects.map(\.accountConfigDir)
        let destinations = Set(configured.map { skill.destination(account: $0).standardizedFileURL })
        model.skills = destinations.sorted { $0.path < $1.path }.map {
            SetupSkillLocation(path: $0.path, check: skill.status($0))
        }
    }

    private static func isDirectory(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath, isDirectory: &directory)
            && directory.boolValue
    }

    private func copySkills(_ settings: SettingsModel) {
        guard !model.copyingSkill else { return }
        let missing = model.skills.filter { $0.check == .missing }.map { URL(fileURLWithPath: $0.path) }
        guard !missing.isEmpty else { return }
        model.copyingSkill = true
        let installer = skill
        Task {
            let results = await Task.detached { missing.map { ($0.path, installer.install($0)) } }.value
            checkProjectsAndSkills(settings)
            for (path, status) in results where status == .failed {
                if let index = model.skills.firstIndex(where: { $0.path == path }) { model.skills[index].check = .failed }
            }
            model.copyingSkill = false
        }
    }

    private func download() {
        guard model.state.step == .model, downloadTask == nil, !model.download.isReady else { return }
        let cache = cache
        let id = UUID()
        transferID = id
        model.download = .downloading(name: "Modello di trascrizione", fraction: nil)
        downloadTask = Task {
            defer { downloadTask = nil }
            do {
                let vadReady = try await cache.download { [weak self] label, fraction in
                    Task { @MainActor in
                        guard let self, self.transferID == id else { return }
                        self.model.download = .downloading(name: label, fraction: fraction)
                    }
                }
                model.download = .ready(vadUnavailable: !vadReady)
            } catch {
                if Task.isCancelled {
                    model.download = cache.speechIsReady ? .ready(vadUnavailable: true) : .missing
                } else if (error as? URLError)?.code == .notConnectedToInternet {
                    model.download = .offline
                } else {
                    model.download = .failed
                }
            }
            transferID = nil
        }
    }

    private func command(_ tool: SetupTool, account: String?) -> String {
        switch tool {
        case .claude: "curl -fsSL https://claude.ai/install.sh | bash"
        case .account:
            if let account {
                "CLAUDE_CONFIG_DIR=\(ClaudeCommands.configDirectoryShellValue(account)) claude"
            } else {
                "claude"
            }
        case .whisper: "brew install whisper-cpp"
        case .python: "brew install python"
        }
    }
}
