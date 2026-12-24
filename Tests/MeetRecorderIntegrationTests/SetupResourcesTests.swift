import Foundation
import MeetRecorderCore
import MeetRecorderNotes
import MeetRecorderUI
import Testing
@testable import MeetRecorderIntegration

struct SetupResourcesTests {
    private func inTempDirectory<T>(isolation: isolated (any Actor)? = #isolation, _ body: (URL) async throws -> T) async throws -> T {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        return try await body(root)
    }

    private func writeModel(to file: URL, size: UInt64) throws {
        _ = FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: size)
    }

    @MainActor
    @Test(arguments: [SetupStep.tools, .projects])
    func restoredNotesStepChecksOnlyTheAccountsItNeeds(step: SetupStep) async throws {
        let root = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: FileManager.default.temporaryDirectory, create: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(SetupState(step: step)), forKey: "setupCheckpoint")
        let claude = root.appendingPathComponent(".local/bin/claude")
        try FileManager.default.createDirectory(at: claude.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho '{\"loggedIn\":true}'\n".write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let cache = SetupModelCache(home: root, environment: [:]) { _, _, _ in
            throw URLError(.notConnectedToInternet)
        }
        let flow = SetupFlow(defaults: defaults, cache: cache,
                             skill: SetupSkill(source: nil, home: root), findTools: {
            await NotesExecutables.find(home: root.path, environment: [:], engine: .claude,
                isExecutable: { $0 == claude.path }, run: { _, _, _ in "" })
        })
        let account = root.appendingPathComponent("account")
        let skill = SetupSkill(source: try makeSkill(in: root), home: root)
        let destination = skill.destination(account: account.path)
        try #require(skill.install(destination) == .ready)
        let ready = ProjectSetting(name: "Esempio", path: root.path, accountConfigDir: account.path)
        let missing = ProjectSetting(name: "Assente", path: root.appendingPathComponent("absent").path,
                                     accountConfigDir: account.path)
        let settings = SettingsModel(projects: [ready, missing], accountChoices: [account.path],
                                     defaultSaveFolder: root.path, quarantineDays: 7)
        settings.codexAccountChoices = []
        #expect(flow.model.state.step == step)
        flow.reopen(settings: settings, shell: RecordingShell())
        try #require(flow.model.tools[.claude] == .checking)
        let deadline = Date().addingTimeInterval(5)
        while flow.model.tools[.claude] == .checking && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(flow.model.tools[.claude] == .ready)
        #expect(flow.model.account(nil) == .ready)
        if step == .projects {
            #expect(flow.model.account(account.path) == .ready)
            #expect(flow.model.skills == [.init(path: destination.standardizedFileURL.path, check: .ready)])
            #expect(flow.model.unavailableProjects == [missing.id])
            #expect(flow.model.projectReady(ready) && !flow.model.projectReady(missing))
        } else {
            #expect(Set(flow.model.accountChecks.keys) == [""])
        }
    }

    @MainActor
    @Test func aDiscoveredSignedInAccountIsReadyBeforeAddingTheFirstProject() async throws {
        try await inTempDirectory { root in
            let suite = "SetupResourcesTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(try JSONEncoder().encode(SetupState(step: .tools)), forKey: "setupCheckpoint")
            let alternate = root.appendingPathComponent(".claude-demo").path
            let claude = root.appendingPathComponent(".local/bin/claude")
            try FileManager.default.createDirectory(at: claude.deletingLastPathComponent(), withIntermediateDirectories: true)
            try """
            #!/bin/sh
            if [ -n "$CLAUDE_CONFIG_DIR" ]; then
                echo '{"loggedIn":true}'
            else
                echo '{"loggedIn":false}'
                exit 1
            fi
            """.write(to: claude, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: claude.path)
            let cache = SetupModelCache(home: root, environment: [:]) { _, _, _ in
                throw URLError(.notConnectedToInternet)
            }
            let flow = SetupFlow(defaults: defaults, cache: cache, findTools: {
                await NotesExecutables.find(home: root.path, environment: [:], engine: .claude,
                    isExecutable: { $0 == claude.path }, run: { _, _, _ in "" })
            })
            let settings = SettingsModel(projects: [], accountChoices: [nil, alternate],
                                         defaultSaveFolder: root.path, quarantineDays: 7)
            flow.reopen(settings: settings, shell: RecordingShell())
            let deadline = ContinuousClock.now + .seconds(5)
            while flow.model.account(alternate) == .checking, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(flow.model.account(nil) == .missing)
            #expect(flow.model.preferredEngine == .claude)
            #expect(flow.model.readyAccount(for: .claude, in: settings) == alternate)
        }
    }

    @MainActor
    @Test func projectTextEditsDoNotRestartToolChecksAndClosingCancelsThem() async throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(SetupState(step: .projects)), forKey: "setupCheckpoint")
        let (events, updates) = AsyncStream<String>.makeStream()
        var iterator = events.makeAsyncIterator()
        var lookups = 0
        defer { updates.finish() }
        let flow = SetupFlow(defaults: defaults, findTools: {
            lookups += 1
            updates.yield("started")
            do { try await Task.sleep(for: .seconds(5)) } catch { updates.yield("cancelled") }
            updates.finish()
            return await NotesExecutables.find(home: "/test", environment: [:], isExecutable: { _ in false },
                                               run: { _, _, _ in "" })
        })
        let settings = MockData.settings()
        let shell = RecordingShell()
        flow.reopen(settings: settings, shell: shell)
        #expect(await iterator.next() == "started")
        settings.projects[0].name = "orbit-app"
        flow.projectsChanged(settings)
        try await Task.sleep(for: .milliseconds(50))
        #expect(lookups == 1)
        flow.windowClosed()
        #expect(await iterator.next() == "cancelled")
        #expect(await iterator.next() == nil)
        #expect(lookups == 1)
    }

    @MainActor
    @Test(arguments: ["0.177.0", "0.178.0", "unknown"])
    func codexVersionControlsAccountCheckAndNext(version: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let binary = root.appendingPathComponent("codex")
        let login = root.appendingPathComponent("login-checked")
        try """
        #!/bin/sh
        if [ "$1" = --version ]; then echo 'codex-cli \(version)'; exit 0; fi
        : > '\(login.path)'
        """.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let flow = SetupFlow(defaults: defaults, findTools: {
            await NotesExecutables.find(home: root.path, environment: ["PATH": root.path], engine: .codex,
                isExecutable: { [binary.path, root.path + "/python3", root.path + "/whisper-cli"].contains($0) },
                run: { _, _, _ in "3.12" })
        })
        let settings = SettingsModel(projects: [], accountChoices: [nil], defaultSaveFolder: root.path, quarantineDays: 7)
        settings.codexStores[CodexCommands.account(nil)] = "file"
        flow.model.state = SetupState(step: .tools)
        flow.model.download = .cached(vadUnavailable: false)
        flow.handle(.recheck, settings: settings, shell: nil)
        let deadline = Date().addingTimeInterval(5)
        while flow.model.tools[.codex] == .checking && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let supported = version == "0.178.0"
        let check: SetupCheck = supported ? .ready : version == "unknown" ? .failed : .outdated
        #expect(flow.model.tools[.codex] == check)
        #expect(flow.model.tools[.codexAccount] == (supported ? .ready : .unverified))
        #expect(FileManager.default.fileExists(atPath: login.path) == supported)
        #expect(flow.model.toolsReady(in: settings) == supported)
        if check == .outdated {
            #expect(flow.model.installationCommand(for: .codex) == "brew upgrade --cask codex")
            flow.handle(.next, settings: settings, shell: nil)
            #expect(flow.model.state.step == .tools)
        }
    }

    @MainActor
    @Test func finishingRechecksScreenPermissionEvenWhenTheLastPollWasGranted() throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shell = RecordingShell()
        let flow = SetupFlow(defaults: defaults, screenGranted: { false })
        flow.model.state = SetupState(step: .preferences, loginItemChoice: true)
        flow.model.permissions[.screenRecording] = .granted
        flow.handle(.next, settings: MockData.settings(), shell: shell)
        #expect(flow.model.state.step == .screen)
        #expect(!flow.model.state.completed)
        #expect(flow.model.state.loginItemChoice == true)
        #expect(flow.model.permission(.screenRecording) == .denied)
        #expect(shell.closedSetups == 0)
    }

    @MainActor
    @Test func unreachableClaudeFolderDoesNotBlockAReadyCodexProject() async throws {
        try await inTempDirectory { root in
            let suite = "SetupResourcesTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let installer = SetupSkill(source: try makeSkill(in: root), home: root)
            let codexSkill = URL(fileURLWithPath: NotesPaths.codexSkillDestination(home: root.path))
            #expect(try installer.install(codexSkill) == .ready)
            let account = root.appendingPathComponent("claude-demo")
            let incomplete = installer.destination(account: account.path)
            try FileManager.default.createDirectory(at: incomplete, withIntermediateDirectories: true)
            let orbit = root.appendingPathComponent("orbit-app")
            try FileManager.default.createDirectory(at: orbit, withIntermediateDirectories: false)
            let settings = SettingsModel(projects: [
                .init(name: "helios", path: root.appendingPathComponent("helios").path, accountConfigDir: account.path),
                .init(name: "orbit-app", path: orbit.path, accountConfigDir: nil, engine: .codex),
            ], accountChoices: [nil], defaultSaveFolder: root.path, quarantineDays: 7)
            let flow = SetupFlow(defaults: defaults, skill: installer)
            flow.model.state = SetupState(step: .projects)
            flow.model.accountChecks[account.path] = .ready
            flow.model.codexAccountChecks[""] = .ready
            flow.handle(.next, settings: settings, shell: nil)
            #expect(flow.model.state.step == .preferences)
            #expect(flow.model.skills.map(\.path) == [codexSkill.path])
        }
    }

    @MainActor
    @Test func firstSkillCopyFailureLeavesTheDestinationMissingWithAReasonAndCanBeRetried() async throws {
        try await inTempDirectory { root in
            let suite = "SetupResourcesTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let installer = SetupSkill(source: try makeSkill(in: root), home: root)
            let account = root.appendingPathComponent("claude-demo")
            try Data().write(to: account)
            let settings = SettingsModel(projects: [
                .init(name: "orbit-app", path: root.path, accountConfigDir: account.path),
            ], accountChoices: [nil], defaultSaveFolder: root.path, quarantineDays: 7)
            let flow = SetupFlow(defaults: defaults, skill: installer)
            flow.model.state = SetupState(step: .projects)
            flow.model.accountChecks[account.path] = .ready
            flow.handle(.next, settings: settings, shell: nil)
            flow.handle(.copySkill, settings: settings, shell: nil)
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while flow.model.copyingSkill && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(flow.model.skills.first?.check == .missing)
            #expect(flow.model.skills.first?.copyError?.isEmpty == false)
            try FileManager.default.removeItem(at: account)
            flow.handle(.copySkill, settings: settings, shell: nil)
            let retryDeadline = ContinuousClock.now.advanced(by: .seconds(5))
            while flow.model.copyingSkill && ContinuousClock.now < retryDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(flow.model.skills.first?.check == .ready)
            #expect(flow.model.skills.first?.copyError == nil)
        }
    }

    @MainActor
    @Test func setupOpensOnlyOnceAndManualOpenResumesAfterClosing() async throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shell = RecordingShell()
        let settings = MockData.settings()
        var permissions: [PermissionKind: PermissionStatus] = [.screenRecording: .granted]
        let flow = SetupFlow(defaults: defaults, readPermissions: { _ in permissions })
        await flow.refresh(settings: settings, shell: shell, openAtLaunch: false)
        #expect(shell.setups == 0)
        await flow.refresh(settings: settings, shell: shell, openAtLaunch: true)
        #expect(shell.setups == 1)
        // A restart before any interaction must also recognize the checkpoint.
        let untouched = SetupFlow(defaults: defaults, readPermissions: { _ in permissions })
        await untouched.refresh(settings: settings, shell: shell, openAtLaunch: true)
        #expect(shell.setups == 1)
        flow.handle(.next, settings: settings, shell: shell)
        #expect(flow.model.state.step == .microphone)
        flow.windowClosed()

        let restarted = SetupFlow(defaults: defaults, readPermissions: { _ in permissions })
        await restarted.refresh(settings: settings, shell: shell, openAtLaunch: true)
        #expect(shell.setups == 1)
        permissions[.screenRecording] = .denied
        await restarted.refresh(settings: settings, shell: shell, openAtLaunch: false)
        #expect(shell.setups == 1)
        #expect(restarted.model.permission(.screenRecording) == .denied)
        restarted.reopen(settings: settings, shell: shell)
        #expect(shell.setups == 2)
        #expect(restarted.model.state.step == .microphone)
    }

    @MainActor
    @Test(arguments: [false, true])
    func existingCheckpointSuppressesLaunchBeforeAndAfterCompletion(completed: Bool) async throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Persist the pre-update format to cover both upgrade paths.
        defaults.set(Data("""
        {"step":"finish","includesNotes":false,"completed":\(completed),"restartRequired":false,"grants":["screenRecording"]}
        """.utf8), forKey: "setupCheckpoint")
        let shell = RecordingShell()
        let settings = MockData.settings()
        let flow = SetupFlow(defaults: defaults, readPermissions: { _ in [.screenRecording: .denied] }, screenGranted: { true })
        await flow.refresh(settings: settings, shell: shell, openAtLaunch: true)
        #expect(shell.setups == 0)
        #expect(flow.model.state.step == .preferences)
        #expect(flow.model.state.completed == completed)
        #expect(flow.model.state.loginItemChoice == nil)

        flow.reopen(settings: settings, shell: shell)
        #expect(flow.model.state.step == .preferences)
        #expect(!flow.model.state.completed)
        if !completed {
            flow.handle(.next, settings: settings, shell: shell)
            #expect(shell.closedSetups == 1)
            let restarted = SetupFlow(defaults: defaults, readPermissions: { _ in [.screenRecording: .denied] }, screenGranted: { true })
            await restarted.refresh(settings: settings, shell: shell, openAtLaunch: true)
            #expect(shell.setups == 1)
            #expect(restarted.model.state.completed)
        }
    }

    @MainActor
    @Test(arguments: [true, false])
    func firstSetupRegistersOnlyOnFinishAndDoesNotOverrideLaterSettings(enabled: Bool) async throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = SetupLoginItemStub()
        let loginItem = LoginItemModel(service: service)
        let settings = MockData.settings()
        let shell = RecordingShell()
        let flow = SetupFlow(defaults: defaults, loginItem: loginItem, readPermissions: { _ in [:] }, screenGranted: { true })

        await flow.refresh(settings: settings, shell: shell, openAtLaunch: true)
        #expect(flow.model.state.loginItemChoice == true)
        #expect(!loginItem.isOn)
        #expect(service.registrations == 0)
        flow.model.state = SetupState(step: .tools, loginItemChoice: flow.model.state.loginItemChoice)
        flow.handle(.skipNotes, settings: settings, shell: shell)
        flow.handle(.setLoginItemChoice(enabled), settings: settings, shell: shell)
        flow.windowClosed()
        #expect(service.registrations == 0)

        let resumed = SetupFlow(defaults: defaults, loginItem: loginItem, readPermissions: { _ in [:] }, screenGranted: { true })
        resumed.reopen(settings: settings, shell: shell)
        #expect(resumed.model.state.loginItemChoice == enabled)
        #expect(service.registrations == 0)
        resumed.handle(.next, settings: settings, shell: shell)
        let expected = enabled ? 1 : 0
        #expect(service.registrations == expected)
        #expect(loginItem.isOn == enabled)
        #expect(shell.closedSetups == 1)

        resumed.setLoginItemFromSettings(false)
        let restarted = SetupFlow(defaults: defaults, loginItem: loginItem, readPermissions: { _ in [:] }, screenGranted: { true })
        await restarted.refresh(settings: settings, shell: shell, openAtLaunch: true)
        #expect(service.registrations == expected)
        restarted.reopen(settings: settings, shell: shell)
        #expect(restarted.model.state.loginItemChoice == nil)
        #expect(!loginItem.isOn)
        restarted.handle(.next, settings: settings, shell: shell)
        #expect(service.registrations == expected)
        #expect(!loginItem.isOn)
    }

    @MainActor
    @Test func anUnsuccessfulInitialRegistrationKeepsTheErrorVisibleAndDoesNotRetryOnFinish() throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(SetupState(step: .preferences, loginItemChoice: true)),
                     forKey: "setupCheckpoint")
        let service = SetupLoginItemStub()
        service.registrationFails = true
        let loginItem = LoginItemModel(service: service)
        let flow = SetupFlow(defaults: defaults, loginItem: loginItem, screenGranted: { true })
        let settings = MockData.settings()
        let shell = RecordingShell()
        flow.reopen(settings: settings, shell: shell)
        flow.handle(.next, settings: settings, shell: shell)
        #expect(service.registrations == 1)
        #expect(!loginItem.isOn)
        #expect(loginItem.errorMessage != nil)
        #expect(shell.closedSetups == 0)

        flow.handle(.next, settings: settings, shell: shell)
        #expect(service.registrations == 1)
        #expect(shell.closedSetups == 1)
    }

    @MainActor
    @Test(arguments: [true, false])
    func returningToNotesAfterPendingLoginStillReachesProjects(registrationFails: Bool) throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = SetupLoginItemStub()
        service.registrationFails = registrationFails
        service.requiresApproval = !registrationFails
        let shell = RecordingShell()
        let settings = MockData.settings()
        let flow = SetupFlow(defaults: defaults, loginItem: LoginItemModel(service: service), screenGranted: { true }, findTools: {
            await NotesExecutables.find(environment: [:], isExecutable: { _ in false }, run: { _, _, _ in "" })
        })
        flow.model.state = SetupState(step: .preferences, includesNotes: false, loginItemChoice: true)
        flow.model.download = .cached(vadUnavailable: false)
        flow.handle(.next, settings: settings, shell: shell)
        #expect(shell.closedSetups == 0)
        #expect(service.registrations == 1)
        flow.handle(.enableNotes, settings: settings, shell: shell)
        #expect(flow.model.state.step == .tools)
        flow.model.tools = [.claude: .ready, .whisper: .ready, .python: .ready]
        flow.model.accountChecks[""] = .ready
        flow.handle(.next, settings: settings, shell: shell)
        #expect(flow.model.state.step == .projects)
        #expect(shell.closedSetups == 0)
        flow.handle(.skipNotes, settings: settings, shell: shell)
        flow.handle(.next, settings: settings, shell: shell)
        #expect(shell.closedSetups == 1)
        #expect(service.registrations == 1)
    }

    @MainActor
    @Test func automaticUpdatesReachAnAttachedUpdaterAndPersistTheSameValue() throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let coordinator = AppCoordinator(log: EventLog(directory: root), root: root, defaults: defaults,
                                         projectsFile: root.appendingPathComponent("projects.json"))
        let updater = RecordingShell()
        coordinator.shell = updater
        coordinator.settings.hasUpdater = true
        for enabled in [false, true] {
            coordinator.handle(.setAutomaticUpdateChecks(enabled))
            #expect(updater.updateChecks.last == enabled)
            #expect(coordinator.settings.automaticallyChecksForUpdates == enabled)
            #expect(defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool == enabled)
        }
        #expect(updater.updateChecks == [false, true])
    }

    @MainActor
    @Test func automaticUpdateChecksDefaultOnAndPersistInTheSparkleKeyWithoutAnUpdater() throws {
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projects = root.appendingPathComponent("projects.json")
        let coordinator = AppCoordinator(log: EventLog(directory: root), root: root, defaults: defaults, projectsFile: projects)
        #expect(!coordinator.settings.hasUpdater)
        #expect(coordinator.settings.automaticallyChecksForUpdates)

        coordinator.sink(.setAutomaticUpdateChecks(false))
        #expect(!coordinator.settings.automaticallyChecksForUpdates)
        #expect(defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool == false)
        #expect(!AppCoordinator.settingsModel(defaults, projectsFile: projects).automaticallyChecksForUpdates)

        coordinator.sink(.setAutomaticUpdateChecks(true))
        #expect(coordinator.settings.automaticallyChecksForUpdates)
        #expect(defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool == true)
    }

    @MainActor
    @Test(arguments: [SetupAction.cancelDownload, .skipNotes])
    func enteringNotesStartsDefaultDownloadAndCancelOrSkipCleansUp(action: SetupAction) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "SetupResourcesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(SetupState(step: .notifications)), forKey: "setupCheckpoint")
        let (events, started) = AsyncStream<Void>.makeStream()
        let cache = SetupModelCache(home: root, environment: [:]) { remote, local, progress in
            defer { started.finish() }
            #expect(remote.lastPathComponent == SetupDownloadState.speechFile)
            try Data(repeating: 0, count: 100).write(to: local)
            progress(100, 200)
            started.yield(())
            try await Task.sleep(for: .seconds(5))
        }
        let flow = SetupFlow(defaults: defaults, cache: cache, readPermissions: { _ in [.notifications: .granted] }, findTools: {
            await NotesExecutables.find(home: root.path, environment: [:], engine: .claude,
                                        isExecutable: { _ in false }, run: { _, _, _ in "" })
        })
        let settings = SettingsModel(projects: [], accountChoices: [], defaultSaveFolder: root.path, quarantineDays: 7)
        settings.codexAccountChoices = []
        let shell = RecordingShell()
        await flow.refresh(settings: settings, shell: shell, openAtLaunch: false)
        flow.reopen(settings: settings, shell: shell)
        #expect(flow.model.download == .missing)
        flow.handle(.next, settings: settings, shell: shell)
        #expect(flow.model.state.step == .tools)
        let download = flow.model.download
        try #require(download == .downloading(.init(name: SetupDownloadState.speechFile)))
        var iterator = events.makeAsyncIterator()
        _ = await iterator.next()
        started.finish()

        flow.handle(action, settings: settings, shell: shell)
        #expect(flow.model.download == .cancelling)
        let deadline = Date().addingTimeInterval(5)
        while flow.model.download == .cancelling && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case .cancelled = flow.model.download else {
            Issue.record("The transfer did not cancel")
            return
        }
        let remaining = try FileManager.default.contentsOfDirectory(atPath: cache.folder.path)
        #expect(remaining.isEmpty)
        #expect(flow.model.state.step == (action == .skipNotes ? .preferences : .tools))
    }

    @Test func removesOnlyStaleModelPartFilesBeforeDownloading() async throws {
        try await inTempDirectory { root in
            let folder = root.appendingPathComponent("models")
            let nested = folder.appendingPathComponent("nested")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            let stale = [SetupDownloadState.speechFile, SetupDownloadState.vadFile].map {
                ".\($0).\(UUID().uuidString).part"
            }
            let retained = [".unknown-model.\(UUID().uuidString).part", ".\(SetupDownloadState.speechFile).manual.part"]
            for name in stale + retained {
                try Data().write(to: folder.appendingPathComponent(name))
            }
            try Data().write(to: nested.appendingPathComponent(stale[0]))
            let directory = folder.appendingPathComponent(".\(SetupDownloadState.vadFile).\(UUID().uuidString).part")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let cache = SetupModelCache(home: root, environment: ["CALL_NOTES_MODELS_DIR": folder.path]) { _, _, _ in
                for name in stale {
                    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
                }
                throw URLError(.notConnectedToInternet)
            }
            await #expect(throws: URLError(.notConnectedToInternet)) { try await cache.download { _ in } }
            for name in retained {
                #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
            }
            #expect(FileManager.default.fileExists(atPath: nested.appendingPathComponent(stale[0]).path))
            #expect(FileManager.default.fileExists(atPath: directory.path))
        }
    }

    @Test func aSecondDownloadCannotRemoveTheFirstDownloadsStagedSpeech() async throws {
        try await inTempDirectory { root in
            let (events, reachedVAD) = AsyncStream<Void>.makeStream()
            let (gate, releaseVAD) = AsyncStream<Void>.makeStream()
            defer { releaseVAD.finish() }
            let first = SetupModelCache(home: root, environment: [:]) { remote, local, _ in
                let vad = remote.lastPathComponent.contains("silero")
                try writeModel(to: local, size: vad ? 100_000 : 100_000_000)
                if vad {
                    reachedVAD.yield(())
                    var iterator = gate.makeAsyncIterator()
                    _ = await iterator.next()
                }
            }
            let second = SetupModelCache(home: root, environment: [:]) { _, _, _ in
                Issue.record("The second download should reuse the first one's models")
                throw URLError(.cannotLoadFromNetwork)
            }
            let downloading = Task {
                defer { reachedVAD.finish() }
                return try await first.download { _ in }
            }
            defer { downloading.cancel() }
            try #require(await transferStarted(events))
            let competing = Task { try await second.download { _ in } }
            defer { competing.cancel() }
            try await Task.sleep(for: .milliseconds(150))
            let parts = try FileManager.default.contentsOfDirectory(atPath: first.folder.path)
            #expect(parts.contains { $0.hasPrefix(".\(SetupDownloadState.speechFile).") && $0.hasSuffix(".part") })
            releaseVAD.yield(())
            #expect(try await downloading.value)
            #expect(try await competing.value)
            #expect(first.speechIsReady && first.vadIsReady)
        }
    }

    @MainActor
    @Test func shutdownWaitsForCancellationToRemoveTheStagedModels() async throws {
        try await inTempDirectory { root in
            let suite = "SetupResourcesTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(try JSONEncoder().encode(SetupState(step: .tools)), forKey: "setupCheckpoint")
            let (events, reachedVAD) = AsyncStream<Void>.makeStream()
            defer { reachedVAD.finish() }
            let cache = SetupModelCache(home: root, environment: [:]) { remote, local, _ in
                let vad = remote.lastPathComponent.contains("silero")
                try writeModel(to: local, size: vad ? 100_000 : 100_000_000)
                if vad {
                    reachedVAD.yield(())
                    try await Task.sleep(for: .seconds(10))
                }
            }
            let flow = SetupFlow(defaults: defaults, cache: cache, skill: SetupSkill(source: nil, home: root), findTools: {
                await NotesExecutables.find(home: root.path, environment: [:], isExecutable: { _ in false },
                                            run: { _, _, _ in "" })
            })
            let log = EventLog(directory: root.appendingPathComponent("logs"))
            let coordinator = AppCoordinator(log: log, root: root, defaults: defaults,
                                             projectsFile: root.appendingPathComponent("projects.json"), setupFlow: flow)
            let idleNeedsShutdown = coordinator.needsShutdown
            #expect(!idleNeedsShutdown)
            coordinator.handle(.setup(.download))
            try #require(await transferStarted(events))
            let downloadNeedsShutdown = coordinator.needsShutdown
            #expect(downloadNeedsShutdown)
            await coordinator.shutdown()
            let finishedNeedsShutdown = coordinator.needsShutdown
            #expect(!finishedNeedsShutdown)
            #expect(try FileManager.default.contentsOfDirectory(atPath: cache.folder.path).isEmpty)
        }
    }

    @Test func downloadsBothModelsAndReportsMeasuredAndUnknownProgress() async throws {
        try await inTempDirectory { root in
            let (events, recorder) = AsyncStream<Double?>.makeStream()
            let cache = SetupModelCache(home: root, environment: [:]) { remote, local, progress in
                #expect(local.pathExtension == "part")
                progress(1, -1)
                progress(25, 100)
                try writeModel(to: local, size: remote.lastPathComponent.contains("silero") ? 100_000 : 100_000_000)
            }
            let vadReady = try await cache.download { recorder.yield($0.fraction) }
            #expect(vadReady)
            recorder.finish()
            var fractions: [Double?] = []
            for await fraction in events { fractions.append(fraction) }
            #expect(fractions == [nil, nil, 0.25, nil, nil, 0.25])
            #expect(cache.speechIsReady)
            let names = try FileManager.default.contentsOfDirectory(atPath: cache.folder.path)
            #expect(Set(names) == [cache.speech.name, cache.vad.name])
        }
    }

    @Test func cancellationDiscardsPartialFile() async throws {
        try await inTempDirectory { root in
            let (events, started) = AsyncStream<Void>.makeStream()
            let cache = SetupModelCache(home: root, environment: [:]) { _, local, _ in
                try writeModel(to: local, size: 100)
                started.yield(())
                try await Task.sleep(for: .seconds(15))
            }
            let download = Task {
                defer { started.finish() }
                return try await cache.download { _ in }
            }
            defer { download.cancel() }
            let reachedTransfer = await transferStarted(events)
            try #require(reachedTransfer, "The speech transfer did not start")
            download.cancel()
            await #expect(throws: CancellationError.self) { try await download.value }
            #expect(!cache.speechIsReady)
            let checked1 = try FileManager.default.contentsOfDirectory(atPath: cache.folder.path).isEmpty
            #expect(checked1)
        }
    }

    private func transferStarted(_ events: AsyncStream<Void>) async -> Bool {
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var iterator = events.makeAsyncIterator()
                return await iterator.next() != nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return false
            }
            let reached = await group.next() ?? false
            group.cancelAll()
            return reached
        }
    }

    @Test func cancellationDuringVoiceDetectionDiscardsBothStagedFiles() async throws {
        try await inTempDirectory { root in
            let (events, started) = AsyncStream<Void>.makeStream()
            let cache = SetupModelCache(home: root, environment: [:]) { remote, local, _ in
                if remote.lastPathComponent.contains("silero") {
                    try writeModel(to: local, size: 100)
                    started.yield(())
                    try await Task.sleep(for: .seconds(15))
                } else {
                    try writeModel(to: local, size: 100_000_000)
                }
            }
            let download = Task {
                defer { started.finish() }
                return try await cache.download { _ in }
            }
            defer { download.cancel() }
            let reachedTransfer = await transferStarted(events)
            try #require(reachedTransfer, "The VAD transfer did not start")
            #expect(!cache.speechIsReady)
            download.cancel()
            await #expect(throws: CancellationError.self) { try await download.value }
            let remaining = try FileManager.default.contentsOfDirectory(atPath: cache.folder.path)
            #expect(remaining.isEmpty)
        }
    }

    @Test func offlineAndIncompleteDownloadsLeaveNoModel() async throws {
        try await inTempDirectory { root in
            let offline = SetupModelCache(home: root, environment: [:]) { _, _, _ in throw URLError(.notConnectedToInternet) }
            await #expect(throws: URLError(.notConnectedToInternet)) { try await offline.download { _ in } }
            let truncated = SetupModelCache(home: root, environment: [:]) { _, local, _ in try writeModel(to: local, size: 99) }
            await #expect(throws: URLError(.cannotDecodeContentData)) { try await truncated.download { _ in } }
            #expect(!truncated.speechIsReady)
            let checked2 = try FileManager.default.contentsOfDirectory(atPath: truncated.folder.path).isEmpty
            #expect(checked2)
        }
    }

    @Test func cachedModelsAvoidTransfers() async throws {
        try await inTempDirectory { root in
            let cache = SetupModelCache(home: root, environment: [:]) { _, _, _ in
                Issue.record("Unexpected download for a cached model")
            }
            try FileManager.default.createDirectory(at: cache.folder, withIntermediateDirectories: true)
            try writeModel(to: cache.folder.appendingPathComponent(cache.speech.name), size: 100_000_000)
            try writeModel(to: cache.folder.appendingPathComponent(cache.vad.name), size: 100_000)
            #expect(cache.speechIsReady)
            let vadReady = try await cache.download { _ in }
            #expect(vadReady)
        }
    }

    @Test func vadFailureLeavesSpeechReady() async throws {
        try await inTempDirectory { root in
            let cache = SetupModelCache(home: root, environment: [:]) { remote, local, _ in
                if remote.lastPathComponent.contains("silero") { throw URLError(.notConnectedToInternet) }
                try writeModel(to: local, size: 100_000_000)
            }
            let vadReady = try await cache.download { _ in }
            #expect(!vadReady)
            #expect(cache.speechIsReady)
        }
    }

    @Test func installsOnlyInSpecifiedAccountAndKeepsExistingContent() async throws {
        try await inTempDirectory { root in
            let source = try makeSkill(in: root)
            let skill = SetupSkill(source: source, home: root)
            let alternate = root.appendingPathComponent(".claude-work")
            let destination = skill.destination(account: alternate.path)
            #expect(destination.path == alternate.appendingPathComponent("skills/call-notes").path)
            #expect(skill.status(destination) == .missing)
            #expect(try skill.install(destination) == .ready)
            let marker = destination.appendingPathComponent("SKILL.md")
            try Data("local edit".utf8).write(to: marker)
            #expect(try skill.install(destination) == .ready)
            let checked3 = try String(contentsOf: marker, encoding: .utf8) == "local edit"
            #expect(checked3)
            #expect(skill.status(skill.destination(account: nil)) == .missing)
        }
    }

    @Test func validAndBrokenLinksArePreserved() async throws {
        try await inTempDirectory { root in
            let files = FileManager.default
            let source = try makeSkill(in: root)
            let skill = SetupSkill(source: source, home: root)
            let valid = skill.destination(account: nil)
            let broken = skill.destination(account: root.appendingPathComponent(".claude-work").path)
            try files.createDirectory(at: valid.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.createSymbolicLink(at: valid, withDestinationURL: source)
            let missing = root.appendingPathComponent("missing")
            try files.createSymbolicLink(at: broken, withDestinationURL: missing)
            #expect(try skill.install(valid) == .ready)
            #expect(try skill.install(broken) == .failed)
            let checked4 = try files.destinationOfSymbolicLink(atPath: valid.path) == source.path
            #expect(checked4)
            let checked5 = try files.destinationOfSymbolicLink(atPath: broken.path) == missing.path
            #expect(checked5)
        }
    }

    @Test func invalidExistingFolderIsPreserved() async throws {
        try await inTempDirectory { root in
            let skill = SetupSkill(source: try makeSkill(in: root), home: root)
            let destination = skill.destination(account: nil)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let invalid = destination.appendingPathComponent("SKILL.md")
            try Data("existing".utf8).write(to: invalid)
            #expect(try skill.install(destination) == .failed)
            let checked6 = try String(contentsOf: invalid, encoding: .utf8) == "existing"
            #expect(checked6)
            let checked7 = try FileManager.default.contentsOfDirectory(atPath: destination.path) == ["SKILL.md"]
            #expect(checked7)
        }
    }

    private func makeSkill(in root: URL) throws -> URL {
        let source = root.appendingPathComponent("shipped")
        let files = ["SKILL.md", "notes.schema.json", "run.json", "references/rules.md",
                     "scripts/prepare.py", "scripts/verify_quotes.py", "scripts/place_notes.py"]
        for file in files {
            let item = source.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: item)
        }
        return source
    }
}

@MainActor
private final class SetupLoginItemStub: LoginItemService {
    var status: LoginItemStatus = .disabled
    var registrations = 0
    var registrationFails = false
    var requiresApproval = false

    func register() throws {
        registrations += 1
        if registrationFails { throw CocoaError(.featureUnsupported) }
        status = requiresApproval ? .requiresApproval : .enabled
    }

    func unregister() { status = .disabled }
    func openApprovalSettings() {}
}
