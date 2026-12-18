import Foundation
import MeetRecorderNotes
import MeetRecorderUI

@MainActor
final class SetupFlow {
    private static let key = "setupCheckpoint"
    let model: SetupModel
    private let defaults: UserDefaults
    private let loginItem: LoginItemModel?
    private let findTools: () async -> NotesExecutables
    private let readPermissions: @MainActor (UserDefaults) async -> [PermissionKind: PermissionStatus]
    private let cache: SetupModelCache
    private let skill = SetupSkill(
        source: Bundle.main.resourceURL?.appendingPathComponent("call-notes", isDirectory: true),
        home: FileManager.default.homeDirectoryForCurrentUser)
    private var downloadTask: Task<Void, Never>?
    private var toolsTask: Task<Void, Never>?
    private var toolsGeneration = 0
    private var refreshGeneration = 0
    private var isPresented = false

    init(defaults: UserDefaults, loginItem: LoginItemModel? = nil, cache: SetupModelCache = SetupModelCache(),
         readPermissions: @escaping @MainActor (UserDefaults) async -> [PermissionKind: PermissionStatus] = SystemPermissions.statuses,
         findTools: @escaping () async -> NotesExecutables = { await NotesExecutables.find() }) {
        self.defaults = defaults
        self.loginItem = loginItem
        self.cache = cache
        self.readPermissions = readPermissions
        self.findTools = findTools
        var state = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SetupState.self, from: $0) }
            ?? SetupState(loginItemChoice: defaults.object(forKey: Self.key) == nil ? true : nil)
        // The new process can now preflight its own grant.
        state.requireRestart(false)
        model = SetupModel(state: state)
    }

    private func persist() {
        if let checkpoint = try? JSONEncoder().encode(model.state) { defaults.set(checkpoint, forKey: Self.key) }
    }

    private func refreshPermissions() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        let statuses = await readPermissions(defaults)
        guard generation == refreshGeneration else { return }
        model.permissions = statuses
        if statuses[.screenRecording] == .granted, model.state.restartRequired {
            model.state.requireRestart(false)
            persist()
        }
    }

    func refresh(settings: SettingsModel, shell: AppShell?, openAtLaunch: Bool) async {
        guard model.requesting == nil else { return }
        await refreshPermissions()
        // The checkpoint also records that the window was shown, even before the first click.
        guard openAtLaunch, let shell, defaults.object(forKey: Self.key) == nil else { return }
        show(settings: settings, shell: shell)
    }

    func reopen(settings: SettingsModel, shell: AppShell) {
        model.state.reopen()
        show(settings: settings, shell: shell)
    }

    private func show(settings: SettingsModel, shell: AppShell) {
        isPresented = true
        persist()
        prepareStep(settings)
        shell.showSetup()
    }

    func windowClosed() {
        isPresented = false
        cancelDownload()
    }

    func setLoginItemFromSettings(_ enabled: Bool) {
        guard let loginItem else { return }
        // An explicit choice in Settings replaces the setup's pending suggestion.
        if model.state.loginItemChoice != nil {
            model.state.loginItemChoice = nil
            if defaults.object(forKey: Self.key) != nil { persist() }
        }
        loginItem.setEnabled(enabled)
    }

    private func prepareStep(_ settings: SettingsModel) {
        guard model.state.step.isNotesStep else { return }
        checkTools(settings: settings)
        if model.state.step == .tools, model.download == .missing { download() }
    }

    func projectsChanged(_ settings: SettingsModel) {
        guard isPresented, model.state.step.isNotesStep else { return }
        checkTools(settings: settings)
    }

    func cancelDownload() {
        guard case .downloading = model.download else { return }
        model.download = .cancelling
        downloadTask?.cancel()
    }

    func handle(_ action: SetupAction, settings: SettingsModel, shell: AppShell?) {
        switch action {
        case .back:
            guard model.requesting == nil else { return }
            if model.state.step == .tools { cancelDownload() }
            model.state.back()
            moved(settings)
        case .next: next(settings: settings, shell: shell)
        case .skipNotes:
            cancelDownload()
            model.state.skipNotes()
            moved(settings)
        case .enableNotes:
            guard model.state.step == .preferences, !model.state.includesNotes,
                  model.download != .cancelling else { return }
            if case .cancelled = model.download { model.download = .missing }
            model.state.enableNotes()
            moved(settings)
        case .recheck: checkTools(settings: settings)
        case .download: download()
        case .cancelDownload: cancelDownload()
        case .copySkill:
            guard model.state.step == .projects, toolsTask == nil else { return }
            copySkills(settings)
        case .setLoginItemChoice(let enabled):
            guard model.state.step == .preferences, model.state.loginItemChoice != nil else { return }
            model.state.loginItemChoice = enabled
            persist()
        case .copyCommand(let tool, let account):
            if let command = tool.installationCommand ?? model.loginCommand(account, engine: tool == .codexAccount ? .codex : .claude) {
                ClaudeCommands.copy(command)
            }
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
        prepareStep(settings)
    }

    private func next(settings: SettingsModel, shell: AppShell?) {
        let step = model.state.step
        if let kind = step.permission {
            guard model.requesting == nil, kind != .screenRecording || !model.state.restartRequired else { return }
            switch model.permission(kind) {
            case .granted: break
            case .denied:
                guard kind != .screenRecording else { return }
            case .notDetermined:
                model.requesting = kind
                Task {
                    // Another app may have changed the grant while the wizard was in the background.
                    await refreshPermissions()
                    if isPresented, model.state.step == step, model.permission(kind) == .notDetermined {
                        await SystemPermissions.request(kind, defaults)
                        await refreshPermissions()
                    }
                    model.requesting = nil
                    if isPresented, model.state.step == step, model.permission(kind) == .granted {
                        model.state.advance()
                        moved(settings)
                    }
                }
                return
            }
        }
        switch step {
        case .tools: guard model.toolsReady(in: settings) && model.download.isReady else { return }
        case .projects:
            guard toolsTask == nil, !model.copyingSkill else { return }
            checkProjectsAndSkills(settings)
            guard model.skillsReady, settings.projects.contains(where: model.projectReady) else { return }
        default: break
        }
        let loginItemChoice = step == .preferences ? model.state.loginItemChoice : nil
        model.state.advance()
        moved(settings)
        guard model.state.completed else { return }
        if let loginItemChoice, let loginItem {
            loginItem.setEnabled(loginItemChoice)
            if loginItem.errorMessage != nil || loginItem.status == .requiresApproval { return }
        }
        shell?.closeSetup()
    }

    private func checkTools(settings: SettingsModel) {
        toolsGeneration += 1
        let generation = toolsGeneration
        toolsTask?.cancel()
        model.tools = Dictionary(uniqueKeysWithValues: SetupTool.allCases.map { ($0, .checking) })
        model.accountChecks = [:]
        model.codexAccountChecks = [:]
        let projects = model.state.step == .projects ? settings.projects : []
        let claudeAccounts = Set([nil] + projects.filter { $0.engine == .claude }.map(\.accountConfigDir))
        let codexAccounts = Set([nil] + projects.filter { $0.engine == .codex }.map(\.accountConfigDir))
        let stores = settings.codexStores
        model.claudeLoginCommands = Dictionary(uniqueKeysWithValues: claudeAccounts.map { dir in
            (dir ?? "", dir.map { "CLAUDE_CONFIG_DIR=\(ClaudeCommands.configDirectoryShellValue($0)) claude" } ?? "claude")
        })
        model.codexLoginCommands = Dictionary(uniqueKeysWithValues: codexAccounts.map { dir in
            let path = CodexCommands.account(dir)
            let store = stores[path].flatMap(CodexCredentialStore.init(rawValue:)) ?? .automatic(account: path)
            return (dir ?? "", CodexCommands.login(account: path, store: store))
        })
        toolsTask = Task {
            let findings = await findTools()
            let codexBinary: String?
            if let binary = findings.codex, await CodexCommands.supportsCLI(binary) {
                codexBinary = binary
            } else {
                codexBinary = nil
            }
            async let claude = Self.accounts(claudeAccounts, engine: .claude, binary: findings.claude)
            async let codex = Self.accounts(codexAccounts, engine: .codex, binary: codexBinary, stores: stores)
            let checks = await (claude, codex)
            guard generation == toolsGeneration, !Task.isCancelled else { return }
            model.tools[.claude] = check(found: findings.claude, failed: findings.searchFailed)
            model.tools[.codex] = check(found: codexBinary, failed: findings.searchFailed || findings.codex != nil)
            model.tools[.whisper] = check(found: findings.whisper, failed: findings.searchFailed)
            model.tools[.python] = check(found: findings.python, failed: findings.searchFailed || findings.pythonCheckFailed)
            model.toolDetails = [.claude: findings.claude, .codex: findings.codex,
                                 .whisper: findings.whisper, .python: findings.python].compactMapValues { $0 }
            model.accountChecks = checks.0
            model.codexAccountChecks = checks.1
            model.tools[.account] = checks.0[""]
            model.tools[.codexAccount] = checks.1[""]
            if model.state.step == .projects { checkProjectsAndSkills(settings) }
            toolsTask = nil
        }
    }

    private static func accounts(_ directories: Set<String?>, engine: NotesEngine, binary: String?,
                                 stores: [String: String] = [:]) async -> [String: SetupCheck] {
        await withTaskGroup(of: (String, SetupCheck).self, returning: [String: SetupCheck].self) { group in
            for directory in directories {
                group.addTask {
                    guard let binary else { return (directory ?? "", .missing) }
                    let store = stores[CodexCommands.account(directory)].flatMap(CodexCredentialStore.init(rawValue:))
                    let status = await NotesLoginStatus.probe(engine: engine, binary: binary, directory: directory, store: store)
                    let check: SetupCheck = switch status {
                    case .ready: .ready
                    case .signedOut: .missing
                    case .unavailable: .failed
                    }
                    return (directory ?? "", check)
                }
            }
            var result: [String: SetupCheck] = [:]
            for await (key, status) in group { result[key] = status }
            return result
        }
    }

    private func check(found: String?, failed: Bool) -> SetupCheck {
        found != nil ? .ready : failed ? .failed : .missing
    }

    private func checkProjectsAndSkills(_ settings: SettingsModel) {
        model.unavailableProjects = Set(settings.projects.filter { !Self.isDirectory($0.path) }.map(\.id))
        let claude = settings.projects.filter { $0.engine == .claude && model.account($0.accountConfigDir) == .ready }
        let codex = settings.projects.contains {
            $0.engine == .codex && model.account($0.accountConfigDir, engine: .codex) == .ready
        }
        var destinations = Set(claude.map { skill.destination(account: $0.accountConfigDir).standardizedFileURL })
        if codex {
            destinations.insert(URL(fileURLWithPath: NotesPaths.codexSkill()))
        }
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
            for (path, status) in results {
                if status == .ready { model.copiedSkillPaths.insert(path) }
                if status == .failed, let index = model.skills.firstIndex(where: { $0.path == path }) {
                    model.skills[index].check = .failed
                }
            }
            model.copyingSkill = false
        }
    }

    private func download() {
        guard model.state.step == .tools, downloadTask == nil, !model.download.isReady else { return }
        if cache.speechIsReady {
            model.download = .cached(vadUnavailable: !cache.vadIsReady)
            return
        }
        let cache = cache
        model.download = .downloading(SetupDownloadProgress(name: SetupDownloadState.speechFile))
        downloadTask = Task {
            defer {
                downloadTask = nil
            }
            let (events, updates) = AsyncStream<SetupDownloadProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
            var lastWritten: Int64 = 0
            let progress = Task {
                for await update in events {
                    lastWritten = max(lastWritten, update.written)
                    guard case .downloading = model.download else { continue }
                    model.download = .downloading(update)
                }
            }
            let result: Result<Bool, any Error>
            do {
                let vadReady = try await cache.download { updates.yield($0) }
                model.download = .ready(vadUnavailable: !vadReady)
                result = .success(vadReady)
            } catch {
                result = .failure(error)
            }
            updates.finish()
            await progress.value
            switch result {
            case .success: break
            case .failure where Task.isCancelled:
                model.download = .cancelled(written: lastWritten)
            case .failure(let error) where (error as? URLError)?.code == .notConnectedToInternet:
                model.download = .offline
            case .failure:
                model.download = .failed
            }
        }
    }
}
