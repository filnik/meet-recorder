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
    private let skill: SetupSkill
    private let screenGranted: @MainActor () -> Bool
    private var downloadTask: Task<Void, Never>?
    private var toolsTask: Task<Void, Never>?
    private var checkedAccounts: ToolAccounts?
    private var toolsGeneration = 0

    private struct ToolAccounts: Equatable {
        var claude: Set<String?>
        var codex: Set<String?>
        var claudeAlternates: Set<String?>
        var codexAlternates: Set<String?>
        var stores: [String: String]
    }
    private var refreshGeneration = 0
    private var isPresented = false

    init(defaults: UserDefaults, loginItem: LoginItemModel? = nil, cache: SetupModelCache = SetupModelCache(),
         readPermissions: @escaping @MainActor (UserDefaults) async -> [PermissionKind: PermissionStatus] = SystemPermissions.statuses,
         screenGranted: @escaping @MainActor () -> Bool = SystemPermissions.screenGranted,
         skill: SetupSkill = SetupSkill(
             source: Bundle.main.resourceURL?.appendingPathComponent("call-notes", isDirectory: true),
             home: FileManager.default.homeDirectoryForCurrentUser),
         findTools: @escaping () async -> NotesExecutables = { await NotesExecutables.find() }) {
        self.defaults = defaults
        self.loginItem = loginItem
        self.cache = cache
        self.readPermissions = readPermissions
        self.screenGranted = screenGranted
        self.skill = skill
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
        stopTools()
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
        guard model.state.step.isNotesStep else {
            stopTools()
            return
        }
        checkTools(settings: settings, force: false)
        if model.state.step == .tools, model.download == .missing { download() }
    }

    func projectsChanged(_ settings: SettingsModel) {
        guard isPresented, model.state.step.isNotesStep else { return }
        checkTools(settings: settings, force: false)
    }

    var hasActiveDownload: Bool { downloadTask != nil }

    func shutdown() async {
        windowClosed()
        let deadline = ContinuousClock.now + .seconds(2)
        while hasActiveDownload, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
        }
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
            if let command = model.installationCommand(for: tool)
                ?? model.loginCommand(account, engine: tool == .codexAccount ? .codex : .claude) {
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
        case .preferences:
            guard screenGranted() else {
                refreshGeneration += 1
                model.permissions[.screenRecording] = .denied
                model.state.returnToScreenPermission()
                moved(settings)
                return
            }
        default: break
        }
        let loginItemChoice = step == .preferences ? model.state.loginItemChoice : nil
        model.state.advance()
        moved(settings)
        guard step == .preferences else { return }
        if let loginItemChoice, let loginItem {
            loginItem.setEnabled(loginItemChoice)
            if loginItem.errorMessage != nil || loginItem.status == .requiresApproval { return }
        }
        shell?.closeSetup()
    }

    private func stopTools() {
        toolsGeneration += 1
        toolsTask?.cancel()
        toolsTask = nil
        checkedAccounts = nil
    }

    private func checkTools(settings: SettingsModel, force: Bool = true) {
        let projects = model.state.step == .projects ? settings.projects : []
        let claudeAccounts = Set([nil] + projects.filter { $0.engine == .claude }.map(\.accountConfigDir))
        let codexAccounts = Set([nil] + projects.filter { $0.engine == .codex }.map(\.accountConfigDir))
        let claudeAlternates = Set(settings.choices(for: .claude)).subtracting(claudeAccounts)
        let codexAlternates = Set(settings.choices(for: .codex)).subtracting(codexAccounts)
        let relevantStoreKeys = Set(codexAccounts.union(codexAlternates).map { CodexCommands.account($0) })
        let stores = settings.codexStores.filter { relevantStoreKeys.contains($0.key) }
        let accounts = ToolAccounts(claude: claudeAccounts, codex: codexAccounts,
                                    claudeAlternates: claudeAlternates, codexAlternates: codexAlternates, stores: stores)
        if !force, accounts == checkedAccounts {
            if model.state.step == .projects, toolsTask == nil { checkProjectsAndSkills(settings) }
            return
        }
        stopTools()
        checkedAccounts = accounts
        let generation = toolsGeneration
        model.tools = Dictionary(uniqueKeysWithValues: SetupTool.allCases.map { ($0, .checking) })
        model.accountChecks = [:]
        model.codexAccountChecks = [:]
        model.claudeLoginCommands = Dictionary(uniqueKeysWithValues: claudeAccounts.map { dir in
            (dir ?? "", dir.map { "CLAUDE_CONFIG_DIR=\(ClaudeCommands.configDirectoryShellValue($0)) claude" } ?? "claude")
        })
        model.codexLoginCommands = [:]
        toolsTask = Task {
            let findings = await findTools()
            guard !Task.isCancelled else { return }
            let codexCheck: SetupCheck
            if let binary = findings.codex {
                codexCheck = switch await CodexCommands.cliSupport(binary) {
                case .supported: .ready
                case .outdated: .outdated
                case .unavailable: .failed
                }
            } else {
                codexCheck = findings.searchFailed ? .failed : .missing
            }
            let codexBinary = codexCheck == .ready ? findings.codex : nil
            guard !Task.isCancelled else { return }
            async let claude = Self.accounts(claudeAccounts, alternates: claudeAlternates,
                                             engine: .claude, binary: findings.claude)
            async let codex = Self.accounts(codexAccounts, alternates: codexAlternates,
                                            engine: .codex, binary: codexBinary, stores: stores)
            let checks = await (claude, codex)
            guard generation == toolsGeneration, !Task.isCancelled else { return }
            model.tools[.claude] = check(found: findings.claude, failed: findings.searchFailed)
            model.tools[.codex] = codexCheck
            model.tools[.whisper] = check(found: findings.whisper, failed: findings.searchFailed)
            model.tools[.python] = check(found: findings.python, failed: findings.searchFailed || findings.pythonCheckFailed)
            model.toolDetails = [.claude: findings.claude, .codex: findings.codex,
                                 .whisper: findings.whisper, .python: findings.python].compactMapValues { $0 }
            model.codexLoginCommands = Dictionary(uniqueKeysWithValues: codexAccounts.map { dir in
                let path = CodexCommands.account(dir)
                let store = CodexCredentialStore.resolved(stores[path].flatMap(CodexCredentialStore.init(rawValue:)), account: path)
                return (dir ?? "", CodexCommands.login(account: path, store: store, binary: findings.codex))
            })
            model.accountChecks = checks.0
            model.codexAccountChecks = checks.1
            model.tools[.account] = checks.0[""]
            model.tools[.codexAccount] = checks.1[""]
            if model.state.step == .projects { checkProjectsAndSkills(settings) }
            toolsTask = nil
        }
    }

    private static func accounts(_ directories: Set<String?>, alternates: Set<String?>,
                                 engine: NotesEngine, binary: String?, stores: [String: String] = [:]) async -> [String: SetupCheck] {
        var checks = await probeAccounts(directories, engine: engine, binary: binary, stores: stores)
        if checks[""] != .ready, binary != nil, !Task.isCancelled {
            for (key, status) in await probeAccounts(alternates, engine: engine, binary: binary, stores: stores) {
                checks[key] = status
            }
        }
        return checks
    }

    private static func probeAccounts(_ directories: Set<String?>, engine: NotesEngine, binary: String?,
                                      stores: [String: String]) async -> [String: SetupCheck] {
        await withTaskGroup(of: (String, SetupCheck).self, returning: [String: SetupCheck].self) { group in
            for directory in directories {
                group.addTask {
                    guard let binary else { return (directory ?? "", engine == .codex ? .unverified : .missing) }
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
        let reachable = settings.projects.filter(model.projectReady)
        let claude = reachable.filter { $0.engine == .claude }
        let codex = reachable.contains { $0.engine == .codex }
        var destinations = Set(claude.map { skill.destination(account: $0.accountConfigDir).standardizedFileURL })
        if codex {
            destinations.insert(URL(fileURLWithPath: NotesPaths.codexSkill(home: skill.home.path)))
        }
        model.skills = destinations.sorted { $0.path < $1.path }.map { destination in
            let status = skill.status(destination)
            let error = status == .missing ? model.skills.first { $0.path == destination.path }?.copyError : nil
            return SetupSkillLocation(path: destination.path, check: status, copyError: error)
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
            let results = await Task.detached {
                missing.map { destination in (destination.path, Result { try installer.install(destination) }) }
            }.value
            checkProjectsAndSkills(settings)
            for (path, result) in results {
                if case .success(.ready) = result { model.copiedSkillPaths.insert(path) }
                if case .failure(let error) = result,
                   let index = model.skills.firstIndex(where: { $0.path == path && $0.check == .missing }) {
                    model.skills[index].copyError = error.localizedDescription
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
