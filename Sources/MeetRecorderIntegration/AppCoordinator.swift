import AppKit
import MeetRecorderCore
import MeetRecorderNotes
import MeetRecorderUI
import SwiftUI
import UserNotifications

/// What the coordinator needs from the AppKit side: the status item, the popover and the windows.
@MainActor
public protocol AppShell: AnyObject {
    func statusItemChanged(_ state: MenuBarState)
    func showPopover()
    func closePopover()
    /// Keeps the popover open while a save panel is in front: a transient popover closes when the app loses focus.
    /// Calls come in pairs (`true` then `false`) and the shell counts them: it opens again when the count is back to 0.
    func holdPopover(_ hold: Bool)
    /// The popover's window, read for the level and the screen the panels in front of it use; nil when it is not shown.
    var popoverWindow: NSWindow? { get }
    func showSettings()
    func checkForUpdates()
    func setAutomaticUpdateChecks(_ enabled: Bool)
    func showSetup()
    func closeSetup()
    func relaunchForSetup() -> Bool
    func showNotes(_ model: NotesWindowModel)
    func post(_ content: UNMutableNotificationContent, id: String)
    func removeNotification(id: String)
}

extension AppShell {
    public var popoverWindow: NSWindow? { nil }
    public func relaunchForSetup() -> Bool { false }
}

/// The holds on the popover: overlapping save dialogs (two rows) keep it open until the last one is gone.
public struct HoldCounter: Equatable, Sendable {
    public private(set) var count = 0

    public init() {}

    public var isHeld: Bool { count > 0 }

    /// `true` takes a hold, `false` gives one back; an extra release does nothing.
    public mutating func hold(_ on: Bool) {
        count = on ? count + 1 : max(0, count - 1)
    }
}

/// What the popover remembers of the calls across launches.
struct CallsMemory: Codable, Equatable {
    var last: LastCall?
    var seen: Set<CallID> = []
    /// The questions written and not sent.
    var questions: [CallID: String] = [:]
}

/// Binds the core to the UI: the recording state into the models, the UI's actions into the core, the notes runs.
@MainActor
public final class AppCoordinator {
    static let callsKey = "calls"
    /// Until 0.1.2: the ids of the open recaps, newest first.
    static let oldOpenRecapsKey = "openRecaps"
    static let lastProjectKey = "lastProject"

    public let controller: RecordingController
    public let menu: MenuModel
    public let pill = PillModel()
    public let settings: SettingsModel
    private let setupFlow: SetupFlow
    public var setup: SetupModel { setupFlow.model }
    private var setupMonitor: Task<Void, Never>?
    public weak var shell: AppShell?
    public private(set) var runners: [CallID: NotesRunner] = [:]

    let root: URL
    let defaults: UserDefaults
    let projectsFile: URL
    /// Tests replace it so no process starts.
    var startRunner: (NotesRunner) -> Void = { $0.start() }
    /// Tests replace it so no window opens.
    var makePillPanel: (PillModel, ActionSink) -> PillPanelController? = { PillPanelController(model: $0, onAction: $1) }
    /// Tests replace it so no save panel opens. The folder memory is the one of `defaults`.
    var pickDestination: @MainActor (_ defaultName: String, _ fallback: URL, _ memory: SaveFolderMemory) async -> URL? = { _, _, _ in nil }
    /// Tests replace it so no Quick Look panel opens. Returns false when there is no panel: the file opens in the default player.
    var showPreview: @MainActor (_ video: URL, _ onClose: @escaping () -> Void) -> Bool = { _, _ in false }
    /// Every video decision is logged here (`video_decision`); tests pass their own.
    let log: EventLog
    /// The Quick Look panel is up and holds the popover open.
    private var previewHeld = false

    private var pillPanel: PillPanelController?
    /// The pill is on screen (or its question is).
    public private(set) var pillShown = false
    /// What the user chose for the call in progress with × or "Mostra pannello"; nil shows the question and, while
    /// recording, follows "Pannello durante la registrazione".
    private var pillOverride: Bool?
    private var recordingActive = false
    /// "Registra" was pressed and the recording has not shown its first sign yet.
    private var confirmPending = false
    private var confirmationUntil: Date?
    /// How long the confirmation stays on the panel.
    static let confirmationSeconds = 3.0
    private let hotKeys = GlobalHotKeys()
    private var loop: Task<Void, Never>?
    private var lastStatus: RecordingController.Status = .idle
    private var lastQuestion: CallQuestion?
    private var lastEndQuestion: EndQuestion?
    private var header: CallHeader?
    private var frames = 0
    private var bytes: Int64 = 0
    private var screenGranted = true
    private var lastFolderSeen: URL?
    private var lastSlowTick = Date.distantPast
    private var lastMenuBarLabel: MenuBarLabel?
    /// The controller's mode last applied to the pill, the notification and the confirmation.
    private var lastMode: RecordingMode = .normal
    private var runnerDone: [CallID: Bool] = [:]
    private var destinations: [CallID: URL] = [:]
    private var notesWindows: [CallID: NotesWindowModel] = [:]
    /// What `callsKey` holds.
    private var memory = CallsMemory()
    /// The "Registrazione avviata" notification of the recording in progress, taken down when it ends.
    var startNotificationID: String?
    /// The "Call rilevata" notification, taken down on an answer or when the call ends.
    var askNotificationID: String?

    public convenience init(
        log: EventLog = .shared, root: URL = MeetRecorderCore.Settings.meetRoot, defaults: UserDefaults = .standard,
        projectsFile: URL = MeetRecorderCore.Settings.projectsFile, loginItem: LoginItemModel? = nil
    ) {
        self.init(log: log, root: root, defaults: defaults, projectsFile: projectsFile,
                  setupFlow: SetupFlow(defaults: defaults, loginItem: loginItem))
    }

    init(log: EventLog, root: URL, defaults: UserDefaults, projectsFile: URL, setupFlow: SetupFlow) {
        self.log = log
        self.root = root
        self.defaults = defaults
        self.projectsFile = projectsFile
        self.setupFlow = setupFlow
        controller = RecordingController(root: root, log: log, memory: MeetingMemory(defaults: defaults))
        settings = Self.settingsModel(defaults, projectsFile: projectsFile)
        menu = MenuModel()
        menu.projects = Self.projectOptions(settings.projects, stores: settings.codexStores)
        applyRecordingStart(settings.recordingStart)
        controller.autoClose = settings.autoClose
        controller.setRecordsDisplay(settings.recordsPresentedScreen)
        applyDefaultMode(settings.recordingMode)
        pickDestination = { [weak self] name, fallback, memory in
            await SaveVideoPanel.run(defaultName: name, fallbackFolder: fallback, memory: memory, above: self?.shell?.popoverWindow)
        }
        showPreview = { [weak self] url, onClose in
            QuickLookPreview.shared.show(url, above: self?.shell?.popoverWindow, onClose: onClose)
        }
    }

    public var sink: ActionSink { ActionSink { [weak self] action in self?.handle(action) } }

    /// The notes package's progress in the recap row, and its status line at the top of the popover.
    public var slots: NotesSlots {
        NotesSlots(
            row: { [weak self] id in
                guard let self, let runner = runners[id] else { return nil }
                return AnyView(NotesRunSection(runner: runner, actions: rowActions(id, runner: runner)))
            },
            status: { [weak self] in
                guard let self, let (id, runner) = runners.first(where: { $0.value.isRunning }) else { return nil }
                let title = recap(id)?.header.displayName ?? URL(fileURLWithPath: id).lastPathComponent
                return AnyView(NotesStatusStrip(runner: runner, title: title))
            })
    }

    // MARK: Lifecycle

    public func start() {
        controller.launch(requestPermissions: false)
        restoreCalls()
        refresh(now: Date())
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.refresh(now: Date())
                let recording = if case .recording = self.controller.status { true } else { false }
                try? await Task.sleep(for: .milliseconds(recording ? 100 : 1000))
            }
        }
        setupMonitor = Task { [weak self] in
            var launching = true
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshSetup(openAtLaunch: launching)
                launching = false
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// Quit: closes the recording properly and stops the notes runs.
    public func shutdown() async {
        setupMonitor?.cancel()
        for runner in runners.values where runner.isRunning { runner.cancel() }
        hotKeys.unregisterAll()
        async let setupShutdown: Void = setupFlow.shutdown()
        // The refresh goes on meanwhile: closing a long recording takes many seconds, and the menu bar says so.
        await controller.shutdown()
        await setupShutdown
        loop?.cancel()
        // The call that ended here opens on the Now tab at the next launch, like any other.
        refresh(now: Date())
        saveCalls()
        for id in [startNotificationID, askNotificationID].compactMap(\.self) { shell?.removeNotification(id: id) }
        startNotificationID = nil
        askNotificationID = nil
    }

    public var isRecording: Bool {
        if case .recording = controller.status { true } else { controller.isStarting }
    }

    public var needsShutdown: Bool {
        controller.status != .idle && controller.status != .waiting || controller.isStarting
            || runners.values.contains { $0.isRunning } || setupFlow.hasActiveDownload || controller.readsCaptureLog
    }

    /// The popover opens on the Now tab, with every row of Recordings minimized.
    public func popoverWillOpen() {
        let now = Date()
        menu.now = now
        menu.tab = .now
        menu.openRecording = nil
        refreshCalls(now: now)
        guard let recap = menu.lastCall.flatMap({ recap($0.id) }) else { return }
        refreshVideoAvailability(recap)
        menu.lastCall = LastCall.next(
            menu.lastCall, on: .popoverOpened(ended: recap.end, isSettled: recap.isSettled, now: now))
        if menu.openCall == recap.id { recap.seen = true }
    }

    public func refreshSetup(openAtLaunch: Bool = false) async {
        await setupFlow.refresh(settings: settings, shell: shell, openAtLaunch: openAtLaunch)
    }

    public func setupWindowClosed() { setupFlow.windowClosed() }

    // MARK: Polling

    func refresh(now: Date) {
        let status = controller.status
        if status != lastStatus {
            statusChanged(from: lastStatus, to: status)
            lastStatus = status
        }
        let question = controller.question
        if question != lastQuestion {
            questionChanged(from: lastQuestion, to: question)
            lastQuestion = question
        }
        let endQuestion = controller.endQuestion
        if endQuestion != lastEndQuestion {
            lastEndQuestion = endQuestion
            pill.endPrompt = endQuestion.map { EndPrompt(id: $0.id, closesAt: $0.closesAt) }
            updatePill()
        }
        expireConfirmation(now: now)
        if now.timeIntervalSince(lastSlowTick) >= 1 {
            lastSlowTick = now
            menu.now = now
            screenGranted = SystemPermissions.screenGranted()
            if let folder = controller.currentFolder {
                frames = CallLibrary.frameCount(folder)
                bytes = CallLibrary.size(CallFolder(url: folder).video)
            }
            checkRunners()
            // A call whose folder was deleted (retention, Finder) has nothing left to decide.
            for recap in menu.calls where !FileManager.default.fileExists(atPath: recap.id) { removeRecap(recap.id) }
            if let open = menu.openCall.flatMap(recap) {
                refreshVideoAvailability(open)
                if shell?.popoverWindow?.isVisible == true { open.seen = true }
            }
            saveCalls()
        }
        if let folder = controller.lastFolder, folder != lastFolderSeen {
            lastFolderSeen = folder
            callFinished(folder)
        }
        applyMode()
        menu.callMode = Self.callMode(status: status, question: question, mode: controller.mode)
        menu.session = SessionMapper.session(
            status: status, header: header, levels: controller.levels, recordsDisplay: controller.recordsDisplay,
            frames: frames, bytes: bytes, screenGranted: screenGranted, now: now, question: question.map(Self.prompt),
            mode: Self.choice(controller.mode),
            remember: controller.rememberState.map { RememberInfo(checked: $0.checked, label: $0.key.label, isCode: $0.key.isCode) })
        if case .recording(let since) = status {
            pill.elapsed = now.timeIntervalSince(since)
            pill.micDB = controller.levels.mic
            pill.callDB = controller.levels.call
        }
        // Redrawn when the drawn label changes (once a second while recording), not at every level update.
        let state = menu.menuBarState
        if state.label != lastMenuBarLabel {
            lastMenuBarLabel = state.label
            shell?.statusItemChanged(state)
        }
    }

    func statusChanged(from old: RecordingController.Status, to new: RecordingController.Status) {
        switch new {
        case .recording:
            menu.lastCall = LastCall.next(menu.lastCall, on: .recordingStarted)
            let meta = controller.currentFolder.flatMap { try? CallFolder(url: $0).readMeta() }
            header = meta.map(CallLibrary.header)
            frames = 0
            bytes = 0
            lastMode = controller.mode
            pill.mode = Self.choice(controller.mode)
            // Discreta shows nothing that says a recording started: no notification, no confirmation, no pill.
            let discreet = controller.mode == .discreet
            if !discreet, let header, let folder = controller.currentFolder {
                startNotificationID = "start-" + folder.path
                shell?.post(
                    MeetNotifications.recordingStarted(
                        header, presentedScreen: controller.recordsDisplay, callFolder: folder.path),
                    id: "start-" + folder.path)
            }
            pill.elapsed = 0
            pill.marker = nil
            pill.prompt = nil
            pill.isCollapsed = false
            recordingActive = true
            if confirmPending {
                confirmPending = false
                if !discreet && !(pillOverride ?? settings.floatingPanel) { showConfirmation(.started, now: Date()) }
            }
            updatePill()
            hotKeys.register(.mark) { [weak self] in self?.handle(.mark) }
            hotKeys.register(.recordPresentedScreen) { [weak self] in
                guard let self else { return }
                handle(.setRecordsPresentedScreen(!controller.recordsDisplay))
            }
            hotKeys.register(.discreet) { [weak self] in self?.toggleMode(via: "hotkey") }
        case .saving:
            confirmPending = false
            clearConfirmation()
            leaveRecording()
        case .idle, .waiting:
            leaveRecording()
            header = nil
        }
    }

    private func leaveRecording() {
        if let id = startNotificationID {
            shell?.removeNotification(id: id)
            startNotificationID = nil
        }
        recordingActive = false
        updatePill()
        pill.marker = nil
        hotKeys.unregisterAll()
    }

    /// "Registra" from the panel, a notification or the popover: starts the recording, then tells the panel how it went.
    func recordAsked() {
        let clicked = Date()
        expectConfirmation()
        Task {
            await controller.recordAskedCall()
            if case .recording = controller.status { return }
            let failure = controller.lastFailure.flatMap { $0.at >= clicked ? controller.notice : nil }
            if let failure { showConfirmation(.failed(failure), now: Date()) } else { confirmPending = false }
        }
    }

    func expectConfirmation() { confirmPending = true }

    func showConfirmation(_ confirmation: PillConfirmation, now: Date) {
        pill.confirmation = confirmation
        confirmationUntil = now.addingTimeInterval(Self.confirmationSeconds)
        updatePill()
    }

    func expireConfirmation(now: Date) {
        guard let until = confirmationUntil, now >= until else { return }
        clearConfirmation()
        updatePill()
    }

    private func clearConfirmation() {
        pill.confirmation = nil
        confirmationUntil = nil
    }

    /// The question panels ("Call rilevata", "La call sembra finita") are always on screen; the recording pill follows
    /// "Pannello durante la registrazione". × or "Mostra pannello" decide for this call. A call that is not asked about
    /// or recorded any more forgets that choice. In Discreta the recording pill never shows, and the popover does not
    /// offer it.
    func updatePill() {
        guard pill.prompt != nil || pill.endPrompt != nil || recordingActive || pill.confirmation != nil else {
            if !controller.isStarting { pillOverride = nil }
            menu.pillHidden = false
            pillShown = false
            pillPanel?.hide()
            return
        }
        let hiddenByMode = recordingActive && controller.mode == .discreet && pill.prompt == nil
        let wanted = pill.endPrompt != nil
            || !hiddenByMode && (pillOverride ?? (recordingActive ? settings.floatingPanel : true))
        let confirming = pill.confirmation != nil
        menu.pillHidden = !wanted && !hiddenByMode
        pillShown = wanted && !confirming
        if wanted || confirming {
            pillPanel = pillPanel ?? makePillPanel(pill, sink)
            pillPanel?.show()
        } else {
            pill.marker = nil
            pillPanel?.hide()
        }
    }

    /// The question about a call found: on its panel (always) and in a notification until answered, in the popover
    /// (through `menu.session`) and as its own menu bar mark until the call ends or "Registra".
    func questionChanged(from old: CallQuestion?, to new: CallQuestion?) {
        let open = new.flatMap { $0.declined ? nil : Self.prompt($0) }
        if let id = askNotificationID, open == nil || id != Self.askNotificationID(open!.id) {
            shell?.removeNotification(id: id)
            askNotificationID = nil
        }
        if let open {
            if old?.id != open.id {
                pillOverride = nil
                confirmPending = false
                clearConfirmation()
            }
            if askNotificationID == nil, old?.id != open.id {
                askNotificationID = Self.askNotificationID(open.id)
                shell?.post(MeetNotifications.callDetected(open), id: Self.askNotificationID(open.id))
            }
            pill.prompt = open
            updatePill()
        } else if pill.prompt != nil || old != nil {
            pill.prompt = nil
            updatePill()
        }
    }

    static func askNotificationID(_ promptID: String) -> String { "ask-" + promptID }

    static func prompt(_ question: CallQuestion) -> CallPrompt {
        CallPrompt(
            id: question.id, header: CallHeader(title: question.title.name, code: question.title.code),
            declined: question.declined, mode: choice(question.mode))
    }

    // MARK: Modes

    static func choice(_ mode: RecordingMode) -> RecordingModeChoice {
        switch mode {
        case .normal: .normal
        case .discreet: .discreet
        }
    }

    static func core(_ choice: RecordingModeChoice) -> RecordingMode {
        switch choice {
        case .normal: .normal
        case .discreet: .discreet
        }
    }

    /// The menu bar's mode: the recording's while it records or saves, the open question's while it asks, else nil
    /// (the default).
    static func callMode(status: RecordingController.Status, question: CallQuestion?, mode: RecordingMode) -> RecordingModeChoice? {
        switch status {
        case .recording, .saving: return choice(mode)
        case .idle, .waiting: return question.flatMap { $0.declined ? nil : choice($0.mode) }
        }
    }

    /// ⌃⌥⌘H: the other mode, for the recording in progress.
    func toggleMode(via: String) {
        controller.setMode(controller.mode == .discreet ? .normal : .discreet, via: via)
        refresh(now: Date())
    }

    /// A switch while recording: to Discreta the start notification and confirmation go and the pill hides; back to
    /// Normale the pill follows the setting again. No new notification: the recording did not start now.
    func applyMode() {
        let mode = controller.mode
        pill.mode = Self.choice(mode)
        guard mode != lastMode else { return }
        lastMode = mode
        guard recordingActive else { return }
        if mode == .discreet {
            if let id = startNotificationID {
                shell?.removeNotification(id: id)
                startNotificationID = nil
            }
            if pill.confirmation == .started { clearConfirmation() }
        }
        updatePill()
    }

    private func applyDefaultMode(_ choice: RecordingModeChoice) {
        controller.defaultMode = Self.core(choice)
        menu.defaultMode = choice
    }

    /// "Riunioni ricordate" in Settings, from the defaults.
    func refreshRememberedMeetings() {
        settings.rememberedMeetings = Self.rememberedRows(controller.memory)
    }

    static func rememberedRows(_ memory: MeetingMemory) -> [RememberedMeetingRow] {
        memory.all.map { RememberedMeetingRow(id: $0.id, name: $0.name, code: $0.code, mode: choice($0.mode)) }
    }

    static func notesRun(_ state: NotesRunState) -> NotesRunStatus {
        switch state {
        case .idle: .none
        case .running: .running
        case .done: .done
        case .failed: .failed
        }
    }

    /// The state of the runs in the calls' rows; "Note pronte": the notification and the "Documento" window, once per run.
    private func checkRunners() {
        for (id, runner) in runners {
            let run = Self.notesRun(runner.state)
            if let recap = recap(id), recap.notesRun != run {
                recap.notesRun = run
                if run == .done || run == .failed { recap.seen = false }
            }
            let done = if case .done = runner.state { true } else { false }
            defer { runnerDone[id] = done }
            guard done, runnerDone[id] != true, case .done(let summary) = runner.state else { continue }
            let header = recap(id)?.header ?? CallHeader(title: summary.title, code: nil)
            shell?.post(
                MeetNotifications.notesReady(
                    header, decisions: summary.decisions, actions: summary.actions, proposals: summary.proposals,
                    callFolder: id),
                id: "notes-" + id)
            openNotes(id)
        }
    }

    // MARK: Actions

    public func handle(_ action: UIAction) {
        switch action {
        case .stopRecording:
            Task { await controller.stop() }
        case .setRecordsPresentedScreen(let on):
            settings.recordsPresentedScreen = on
            defaults.set(on, forKey: MeetRecorderCore.Settings.recordsPresentedScreenKey)
            controller.setRecordsDisplay(on)
        case .openCallsFolder:
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            NSWorkspace.shared.open(root)
        case .openSettings:
            shell?.closePopover()
            shell?.showSettings()
        case .checkForUpdates:
            guard menu.updates == .ready else { return }
            shell?.closePopover()
            shell?.checkForUpdates()
        case .setAutomaticUpdateChecks(let enabled):
            shell?.setAutomaticUpdateChecks(enabled)
            defaults.set(enabled, forKey: MeetRecorderCore.Settings.automaticUpdateChecksKey)
            settings.automaticallyChecksForUpdates = enabled
        case .setLoginItem(let enabled):
            setupFlow.setLoginItemFromSettings(enabled)
        case .quit:
            saveCalls()
            NSApp.terminate(nil)
        case .openCall(let id):
            // An untouched call proposes the last project chosen.
            if let recap = recap(id), recap.notes == .choosing, !recap.hasUnsentQuestion,
               let path = defaults.string(forKey: Self.lastProjectKey) { select(path, in: recap) }
            showRecap(id)
        case .openSystemSettings(let kind):
            NSWorkspace.shared.open(kind.settingsURL)
        case .recordCall(let id):
            if Self.isAsked(id, current: controller.question) { recordAsked() }
        case .dontRecordCall(let id):
            if Self.isAsked(id, current: controller.question) { controller.declineAskedCall() }
        case .setPromptMode(let id, let mode):
            guard Self.isAsked(id, current: controller.question) else { return }
            controller.setQuestionMode(Self.core(mode))
            refresh(now: Date())
        case .setRecordingMode(let mode):
            controller.setMode(Self.core(mode), via: "switch")
            refresh(now: Date())
        case .rememberMeeting(let on):
            controller.setRemembered(on)
            refreshRememberedMeetings()
            refresh(now: Date())
        case .forgetMeeting(let id):
            controller.memory.forget(id: id)
            log.emit("remember_forgotten", ["key": id.hasPrefix("code:") ? "code" : "name", "via": "settings"])
            refreshRememberedMeetings()
        case .setRememberedMode(let id, let mode):
            controller.memory.setMode(id: id, mode: Self.core(mode))
            log.emit("remember_set", ["mode": Self.core(mode).rawValue, "key": id.hasPrefix("code:") ? "code" : "name", "via": "settings"])
            refreshRememberedMeetings()
        case .closeEndedCall(let id):
            if controller.endQuestion?.id == id { Task { await controller.closeEndedCall() } }
        case .keepRecording(let id):
            if controller.endQuestion?.id == id { controller.keepRecordingAfterEnd() }
        case .saveVideo(let id), .chooseAnotherFolder(let id):
            guard let recap = recap(id) else { return }
            Task { await save(recap) }
        case .dontSaveVideo(let id):
            guard let recap = recap(id) else { return }
            if case .saved = recap.video { Task { await restore(recap) } } else if savedOnDisk(recap) { Task { await restore(recap) } } else { decline(recap) }
        case .previewVideo(let id):
            guard let recap = recap(id) else { return }
            preview(recap)
        case .revealSavedVideo(let id):
            if case .saved(let url) = recap(id)?.video { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case .retryMove(let id):
            guard let recap = recap(id) else { return }
            if case .restoreFailed = recap.video {
                Task { await restore(recap) }
            } else if let destination = destinations[id] {
                Task { await move(recap, to: destination) }
            } else {
                Task { await save(recap) }
            }
        case .selectProject(let id, let path):
            guard let recap = recap(id) else { return }
            select(path, in: recap)
            defaults.set(path, forKey: Self.lastProjectKey)
        case .makeNotes(let id, let path, let questions):
            makeNotes(id, projectPath: path, questions: questions)
        case .copyNotesCommand(let id):
            Task {
                guard let recap = recap(id), let command = await manualNotesCommand(for: recap) else { return }
                ClaudeCommands.copy(command)
                recap.notesFeedback = .commandCopied
            }
        case .openInITerm(let id):
            Task {
                guard let recap = recap(id), let command = await manualNotesCommand(for: recap) else { return }
                do { try await ClaudeCommands.openInITerm(command) } catch { recap.notesFeedback = .itermUnavailable }
            }
        case .showInFinder(let id):
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: id)])
        case .minimizeRecap(let id):
            minimize(id)
        case .mark:
            guard case .recording(let since) = controller.status else { return }
            try? controller.addMarker(note: nil)
            // With the panel hidden the marker is saved without a note.
            if pillShown { pillPanel?.beginMarker(at: Date().timeIntervalSince(since)) }
        case .closePill:
            pillOverride = false
            updatePill()
        case .showPill:
            pillOverride = true
            updatePill()
        case .markerNote(let note):
            if let note { try? controller.noteLastMarker(note) }
        case .reopenSetup:
            guard let shell else { return }
            Self.refreshAccounts(settings)
            setupFlow.reopen(settings: settings, shell: shell)
        case .setup(let action):
            if action == .recheck { Self.refreshAccounts(settings) }
            setupFlow.handle(action, settings: settings, shell: shell)
        case .settingsChanged:
            Self.refreshAccounts(settings)
            saveSettings()
            setupFlow.projectsChanged(settings)
        }
    }

    /// The actions of the notifications. `prompt`: the `CallPrompt.id` of a "Call rilevata" notification.
    public func handleNotification(action: String, category: String, callFolder: String?, prompt: String? = nil) {
        switch action {
        case MeetNotifications.recordAction:
            if Self.isAsked(prompt, current: controller.question) { recordAsked() }
        case MeetNotifications.dontRecordAction:
            if Self.isAsked(prompt, current: controller.question) { controller.declineAskedCall() }
        case MeetNotifications.stopAction:
            if Self.isRecording(callFolder, current: controller.currentFolder) { Task { await controller.stop() } }
        case MeetNotifications.stopAndDiscardAction:
            if Self.isRecording(callFolder, current: controller.currentFolder) { Task { await controller.stop(discard: true) } }
        case UNNotificationDefaultActionIdentifier:
            if category == MeetNotifications.notesReadyCategory, let callFolder {
                recap(callFolder)?.seen = true
                openNotes(callFolder)
            } else { shell?.showPopover() }
        default: break
        }
    }

    /// An old "Registrazione avviata" notification must not stop the recording of another call.
    static func isRecording(_ callFolder: String?, current: URL?) -> Bool {
        guard let callFolder, let current else { return false }
        return callFolder == current.path
    }

    /// An answer to an old question (a call already over) must not start the recording of another call.
    static func isAsked(_ promptID: String?, current: CallQuestion?) -> Bool {
        guard let promptID, let current else { return false }
        return promptID == current.id
    }

    // MARK: Recaps

    func recap(_ id: CallID) -> RecapModel? { menu.calls.first { $0.id == id } }

    /// A call just recorded: its video starts as not saved, as after "Non salvare" (the same quarantine and delete
    /// date), and its recap opens on the Now tab in place of the previous one.
    func callFinished(_ url: URL) {
        let folder = CallFolder(url: url)
        do {
            try folder.keepInQuarantine(days: settings.quarantineDays, declined: true)
            logDecision(folder, "default_not_saved")
        } catch {
            logDecision(folder, "default_not_saved", error: error)
        }
        // The list may have read the folder before the lines above changed it.
        menu.calls.removeAll { $0.id == url.path }
        addRecap(url)
        if recap(url.path) != nil { menu.lastCall = LastCall.next(menu.lastCall, on: .callFinished(url.path)) }
    }

    /// A finished call joins the list of the Recordings tab.
    func addRecap(_ folder: URL) {
        guard recap(folder.path) == nil, let call = CallLibrary.read(folder) else { return }
        menu.calls = (menu.calls + [makeRecap(call)]).sorted { $0.start > $1.start }
    }

    private func makeRecap(_ call: CallLibrary.Call) -> RecapModel {
        let recap = CallLibrary.recap(
            call, projects: menu.projects, selectedProject: defaults.string(forKey: Self.lastProjectKey))
        restoreRunner(of: recap)
        recap.seen = memory.seen.contains(recap.id)
        recap.question = memory.questions[recap.id] ?? ""
        refreshVideoAvailability(recap)
        return recap
    }

    /// The call picks up where its notes run stopped: after a relaunch, or a run made by hand in a terminal.
    private func restoreRunner(of recap: RecapModel) {
        let id = recap.id
        if runners[id] == nil, let runner = NotesRunner.restored(callFolder: URL(fileURLWithPath: id)) {
            runners[id] = runner
            runnerDone[id] = if case .done = runner.state { true } else { false }
            recap.seen = false
        }
        guard let runner = runners[id] else { return }
        recap.notes = Self.needsNewRequest(runner.state) ? .choosing : .started
        recap.notesRun = Self.notesRun(runner.state)
    }

    private func removeRecap(_ id: CallID) {
        menu.calls.removeAll { $0.id == id }
        if menu.lastCall?.id == id { menu.lastCall = nil }
        if menu.openRecording == id { menu.openRecording = nil }
        destinations[id] = nil
    }

    /// Opens a call's recap: on the Now tab when it is there and nothing else needs the room, else in Recordings.
    func showRecap(_ id: CallID) {
        guard let recap = recap(id) else { return }
        if menu.visibleTab == .now, menu.lastCall?.id == id, !menu.isBusy {
            menu.lastCall?.isOpen = true
        } else {
            menu.tab = .recordings
            menu.openRecording = id
        }
        refreshVideoAvailability(recap)
        recap.seen = true
    }

    /// In both tabs: the last call can be open in each.
    private func minimize(_ id: CallID) {
        recap(id)?.seen = true
        if menu.lastCall?.id == id { menu.lastCall?.isOpen = false }
        if menu.openRecording == id { menu.openRecording = nil }
    }

    /// At launch: the calls, and on the Now tab the last one when it ended today.
    func restoreCalls(now: Date = Date()) {
        let saved = defaults.data(forKey: Self.callsKey).flatMap { try? JSONDecoder().decode(CallsMemory.self, from: $0) }
        memory = saved ?? CallsMemory()
        refreshCalls(now: now)
        if saved == nil {
            // The first launch with this list: the calls already there are not news.
            for recap in menu.calls { recap.seen = true }
            memory.last = defaults.stringArray(forKey: Self.oldOpenRecapsKey)?.first.map { LastCall(id: $0) }
            defaults.removeObject(forKey: Self.oldOpenRecapsKey)
        }
        menu.lastCall = memory.last.flatMap { last in
            recap(last.id).flatMap { LastCall.next(last, on: .launched(ended: $0.end, now: now)) }
        }
        saveCalls()
    }

    /// Keeps across launches what the call folders do not say.
    func saveCalls() {
        let current = CallsMemory(
            last: menu.lastCall, seen: Set(menu.calls.filter(\.seen).map(\.id)),
            questions: Dictionary(uniqueKeysWithValues: menu.calls.filter(\.hasUnsentQuestion).map { ($0.id, $0.question) }))
        guard current != memory, let data = try? JSONEncoder().encode(current) else { return }
        memory = current
        defaults.set(data, forKey: Self.callsKey)
    }

    /// The calls of the last 7 days, and the older ones that still need attention. Those already listed keep their model.
    func refreshCalls(now: Date = Date()) {
        let kept = menu.calls.filter {
            now.timeIntervalSince($0.start) < CallLibrary.recentSeconds || $0.attention != nil || $0.id == menu.openCall
        }
        for recap in kept where runners[recap.id] == nil { restoreRunner(of: recap) }
        var excluding = Set(kept.map(\.id))
        if let current = controller.currentFolder { excluding.insert(current.path) }
        let found = CallLibrary.recent(
            root: root, now: now, excluding: excluding, keeping: Set(memory.questions.keys)).map(makeRecap)
        menu.calls = (kept + found).sorted { $0.start > $1.start }
    }

    // MARK: Video

    private var fallbackSaveFolder: URL {
        URL(fileURLWithPath: CallLibrary.expand(settings.defaultSaveFolder), isDirectory: true)
    }

    private var folderMemory: SaveFolderMemory { SaveFolderMemory(defaults: defaults) }

    /// "Salva…": the save dialog, with the popover held open only while it is in front so it can neither close nor take
    /// the panel with it; the move runs after the hold is released.
    func save(_ recap: RecapModel) async {
        shell?.holdPopover(true)
        let destination = await pickDestination(
            Fmt.videoFileName(start: recap.start, header: recap.header), fallbackSaveFolder, folderMemory)
        shell?.holdPopover(false)
        guard let destination else {
            logDecision(CallFolder(url: URL(fileURLWithPath: recap.id)), "cancelled_save_panel")
            return
        }
        await move(recap, to: destination)
    }

    /// One `video_decision` line: the call folder, what was asked and whether `meta.json` took it.
    func logDecision(_ folder: CallFolder, _ action: String, error: Error? = nil) {
        var line: [String: Any] = ["folder": folder.url.lastPathComponent, "action": action, "outcome": error == nil ? "ok" : "error"]
        if let error { line["error"] = error.logInfo }
        log.emit("video_decision", line)
    }

    /// `meta.json` says the video was saved elsewhere although the row does not: "Non salvare" must bring it back.
    private func savedOnDisk(_ recap: RecapModel) -> Bool {
        (try? CallFolder(url: URL(fileURLWithPath: recap.id)).readMeta())?.videoState == .saved
    }

    private struct NotPersisted: Error, CustomNSError {
        static var errorDomain: String { "MeetRecorder.VideoDecision" }
        var errorCode: Int { 1 }
        var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: "meta.json does not say the video was declined"] }
    }

    /// The video of the row where it is now: the saved path while `video_state` is saved, else `call.mp4`.
    func videoFile(_ recap: RecapModel) -> URL {
        let folder = CallFolder(url: URL(fileURLWithPath: recap.id))
        return CallLibrary.videoLocation(folder)
    }

    /// The thumbnail is clickable only while the file exists.
    func refreshVideoAvailability(_ recap: RecapModel) {
        if case .moving = recap.video { return }
        let available = FileManager.default.fileExists(atPath: videoFile(recap).path)
        if recap.videoAvailable != available { recap.videoAvailable = available }
    }

    /// The thumbnail: Quick Look in front of the popover, held open until the panel closes; without a panel, the
    /// default player.
    func preview(_ recap: RecapModel) {
        refreshVideoAvailability(recap)
        guard recap.videoAvailable else { return }
        let url = videoFile(recap)
        if !previewHeld {
            previewHeld = true
            shell?.holdPopover(true)
        }
        let shown = showPreview(url) { [weak self] in
            guard let self, previewHeld else { return }
            previewHeld = false
            shell?.holdPopover(false)
        }
        if !shown {
            previewHeld = false
            shell?.holdPopover(false)
            NSWorkspace.shared.open(url)
        }
    }

    /// "Non salvare" on a video that is not saved elsewhere: quarantine with the usual date.
    func decline(_ recap: RecapModel) {
        let folder = CallFolder(url: URL(fileURLWithPath: recap.id))
        destinations[recap.id] = nil
        // The row says "Non salvato" only once meta.json says so too, read back from the disk.
        do {
            try folder.keepInQuarantine(days: settings.quarantineDays, declined: true)
            let meta = try folder.readMeta()
            guard meta.videoState == .quarantine, meta.videoDeclined else { throw NotPersisted() }
            recap.quarantineUntil = meta.deleteAfter
            recap.saveError = nil
            recap.video = .notSaved
            logDecision(folder, "decline")
        } catch {
            logDecision(folder, "decline", error: error)
            recap.video = .restoreFailed(CallLibrary.moveFailure(error, destination: folder.video))
        }
        refreshVideoAvailability(recap)
    }

    /// "Non salvare" on a saved video: it comes back into the call folder (off the main actor, with the progress of a
    /// move). A failure has its own state, and "Riprova" calls this again.
    func restore(_ recap: RecapModel) async {
        let folder = CallFolder(url: URL(fileURLWithPath: recap.id))
        destinations[recap.id] = nil
        recap.saveError = nil
        let source = (try? folder.readMeta()).flatMap { $0.videoState == .saved ? $0.video : nil }
            .map { URL(fileURLWithPath: $0) } ?? folder.video
        let days = settings.quarantineDays
        let result = await run(recap, from: source, to: folder.video) {
            Result { try folder.restoreVideo(days: days) }
        }
        switch result {
        case .success:
            if let meta = try? folder.readMeta() { recap.quarantineUntil = meta.deleteAfter }
            recap.video = .notSaved
            logDecision(folder, "restore")
        case .failure(let error):
            recap.video = .restoreFailed(CallLibrary.moveFailure(error, destination: folder.video))
            logDecision(folder, "restore", error: error)
        }
        refreshVideoAvailability(recap)
    }

    /// Moves the MP4 off the main actor; the progress is the size reached at the destination. The folder is remembered
    /// for the next dialog only once the move has succeeded.
    func move(_ recap: RecapModel, to destination: URL) async {
        let folder = CallFolder(url: URL(fileURLWithPath: recap.id))
        destinations[recap.id] = destination
        let previous = recap.video
        let source = (try? folder.readMeta()).flatMap { $0.videoState == .saved ? $0.video : nil }
            .map { URL(fileURLWithPath: $0) } ?? folder.video
        recap.saveError = nil
        let result = await run(recap, from: source, to: destination) {
            Result { try folder.saveVideo(to: destination) }
        }
        switch result {
        case .success:
            folderMemory.remember(savedFile: destination)
            recap.video = .saved(destination)
            logDecision(folder, "save")
        case .failure(let error):
            logDecision(folder, "save", error: error)
            let failure = CallLibrary.moveFailure(error, destination: destination)
            // A saved video is still where it was: the row goes back to it and says why the move failed.
            if case .saved = previous {
                recap.video = previous
                recap.saveError = failure
            } else {
                recap.video = .moveFailed(failure)
            }
        }
        refreshVideoAvailability(recap)
    }

    /// Runs a file move in the background with the row in `.moving`, its progress the size reached at `destination`.
    private func run(
        _ recap: RecapModel, from source: URL, to destination: URL, _ work: @escaping @Sendable () -> Result<Void, Error>
    ) async -> Result<Void, Error> {
        let total = max(1, CallLibrary.size(source))
        recap.video = .moving(progress: 0)
        let progress = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                recap.video = .moving(progress: min(0.99, Double(CallLibrary.size(destination)) / Double(total)))
            }
        }
        let result = await Task.detached(operation: work).value
        progress.cancel()
        return result
    }

    // MARK: Notes

    func manualNotesCommand(for recap: RecapModel) async -> String? {
        guard let project = menu.projects.first(where: { $0.path == recap.selectedProjectPath }) else { return nil }
        let binary = project.engine == .codex
            ? await NotesExecutables.codexForTerminal(resolved: runners[recap.id]?.resolvedCodex ?? setup.toolDetails[.codex]) : nil
        guard menu.projects.first(where: { $0.path == recap.selectedProjectPath }) == project else { return nil }
        return CallLibrary.manualCommand(project: project, callFolder: recap.id,
                                         running: runners[recap.id]?.isRunning == true, codexBinary: binary)
    }

    private func select(_ path: String, in recap: RecapModel) {
        guard let project = menu.projects.first(where: { $0.path == path }) else { return }
        recap.selectedProjectPath = path
        CallLibrary.updateCommandPreview(in: recap, project: project, running: runners[recap.id]?.isRunning == true)
        recap.notesFeedback = nil
    }

    private func refreshProject(in recap: RecapModel) {
        let path = menu.projects.contains { $0.path == recap.selectedProjectPath }
            ? recap.selectedProjectPath : menu.projects.first?.path
        if let path {
            select(path, in: recap)
        } else {
            recap.selectedProjectPath = nil
            CallLibrary.updateCommandPreview(in: recap, project: nil)
            recap.notesFeedback = nil
        }
    }

    func makeNotes(_ id: CallID, projectPath: String, questions: [String]) {
        guard let recap = recap(id), let project = menu.projects.first(where: { $0.path == projectPath }) else { return }
        if runners[id]?.isRunning == true { return }
        let folder = URL(fileURLWithPath: id)
        let request = CallLibrary.notesRequest(project: project, questions: questions, now: Date())
        guard (try? request.write(to: folder.appendingPathComponent(CallFile.request))) != nil else { return }
        let runner = runners[id] ?? NotesRunner(callFolder: folder)
        runners[id] = runner
        runnerDone[id] = false
        recap.notes = .started
        startRunner(runner)
    }

    /// A missing project, unavailable CLI or Codex isolation failure returns to the row's project choice.
    /// The window also reveals the row. "Make notes" then writes a new request with the current settings.
    /// Other failures, including Codex sign-in and usage limits, retry the same request.
    func retryNotes(_ id: CallID, showChoice: Bool = false) {
        guard let runner = runners[id] else { return }
        guard Self.needsNewRequest(runner.state) else { return runner.retry() }
        if recap(id) == nil { addRecap(URL(fileURLWithPath: id)) }
        guard let recap = recap(id) else { return }
        refreshProject(in: recap)
        recap.notes = .choosing
        if showChoice {
            shell?.showPopover()
            showRecap(id)
        }
    }

    static func needsNewRequest(_ state: NotesRunState) -> Bool {
        guard case .failed(let failure) = state else { return false }
        switch failure.kind {
        case .projectFolderMissing, .claudeNotFound, .codexIsolation, .codexNotFound: return true
        default: return false
        }
    }

    /// The buttons of the row's notes: "Apri le note", "Trascrizione" and "Apri trascrizione" open the window on their
    /// tab; "Rifai le note" may go back to the project choice.
    func rowActions(_ id: CallID, runner: NotesRunner) -> NotesRunActions {
        var actions = NotesRunActions.runner(runner, openNotes: { [weak self] in self?.openNotesFromRow(id, tab: .notes) }) {
            [weak self] in self?.openNotesFromRow(id, tab: .transcript)
        }
        actions.retry = { [weak self] in self?.retryNotes(id) }
        return actions
    }

    private func openNotesFromRow(_ id: CallID, tab: NotesWindowModel.Tab) {
        shell?.closePopover()
        recap(id)?.seen = true
        openNotes(id, tab: tab)
    }

    /// The "Documento" window of a call, with its run when there is one, in front; on `tab` when given.
    func openNotes(_ id: CallID, tab: NotesWindowModel.Tab? = nil) {
        let model = notesWindows[id] ?? NotesWindowModel(callFolder: URL(fileURLWithPath: id), runner: runners[id])
        if model.runner == nil, let runner = runners[id] { model.runner = runner }
        if let tab { model.tab = tab }
        model.onRetry = { [weak self] in self?.retryNotes(id, showChoice: true) }
        model.reload()
        notesWindows[id] = model
        shell?.showNotes(model)
    }

    // MARK: Settings

    static func settingsModel(_ defaults: UserDefaults, projectsFile: URL) -> SettingsModel {
        let projects = MeetRecorderCore.Settings.projects(file: projectsFile).map {
            ProjectSetting(name: $0.name, path: $0.path, accountConfigDir: $0.accountConfigDir,
                engine: $0.notesEngine.flatMap {
                    ProjectNotesEngine(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                } ?? .claude,
                codexModel: $0.codexModel ?? "", codexEffort: $0.codexEffort ?? "medium")
        }
        let model = SettingsModel(
            projects: projects, accountChoices: accountChoices(projects),
            defaultSaveFolder: MeetRecorderCore.Settings.saveFolder(defaults),
            quarantineDays: MeetRecorderCore.Settings.quarantineDays(defaults),
            recordingStart: MeetRecorderCore.Settings.recordingStart(defaults) == .automatic ? .automatic : .ask,
            floatingPanel: MeetRecorderCore.Settings.floatingPanel(defaults),
            autoClose: MeetRecorderCore.Settings.autoClose(defaults),
            recordsPresentedScreen: MeetRecorderCore.Settings.recordsPresentedScreen(defaults),
            recordingMode: choice(MeetRecorderCore.Settings.recordingMode(defaults)),
            rememberedMeetings: rememberedRows(MeetingMemory(defaults: defaults)))
        model.automaticallyChecksForUpdates = MeetRecorderCore.Settings.automaticUpdateChecks(defaults)
        model.codexStores = defaults.dictionary(forKey: "codexCredentialStores") as? [String: String] ?? [:]
        model.codexDirectories = defaults.stringArray(forKey: "codexAccountDirectories") ?? []
        refreshAccounts(model)
        return model
    }

    private func applyRecordingStart(_ choice: RecordingStartChoice) {
        controller.recordingStart = choice == .automatic ? .automatic : .ask
        menu.asksBeforeRecording = choice == .ask
    }

    /// The default account, every `~/.claude-<name>` dir, and the accounts the projects already use.
    static func accountChoices(_ projects: [ProjectSetting]) -> [String?] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let found = ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? [])
            .filter { $0.wholeMatch(of: /\.claude-[A-Za-z0-9_]+/) != nil }
            .sorted()
            .map { home.appendingPathComponent($0).path }
        var choices: [String?] = [nil]
        for dir in found + projects.filter({ $0.engine == .claude }).compactMap(\.accountConfigDir) where !choices.contains(dir) { choices.append(dir) }
        return choices
    }

    static func refreshAccounts(_ settings: SettingsModel) {
        settings.accountChoices = accountChoices(settings.projects)
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser
        let discovered = ((try? files.contentsOfDirectory(atPath: home.path)) ?? [])
            .filter { $0.hasPrefix(".codex-") }.sorted().map { home.appendingPathComponent($0).path }
        let custom = settings.codexDirectories + settings.projects.filter { $0.engine == .codex }
            .compactMap(\.accountConfigDir)
        let inherited = ProcessInfo.processInfo.environment["CODEX_HOME"].map { [$0] } ?? []
        var choices: [String?] = [nil]
        var seen = Set([CodexCommands.account(nil)])
        for candidate in inherited + discovered + custom {
            let path = CodexCommands.account(candidate)
            var directory: ObjCBool = false
            guard (files.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue)
                    || custom.contains(candidate) else { continue }
            if seen.insert(path).inserted { choices.append(path) }
        }
        settings.codexAccountChoices = choices
    }

    static func projectOptions(_ projects: [ProjectSetting], stores: [String: String] = [:]) -> [ProjectOption] {
        projects.map {
            ProjectOption(name: $0.name, path: $0.path, accountConfigDir: $0.accountConfigDir,
                engine: $0.engine, codexModel: $0.codexModel, codexEffort: $0.codexEffort,
                codexStore: $0.engine == .codex ? stores[CodexCommands.account($0.accountConfigDir)] : nil)
        }
    }

    private func saveSettings() {
        try? MeetRecorderCore.Settings.setProjects(
            settings.projects.map {
                NotesProject(name: $0.name, path: $0.path, accountConfigDir: $0.accountConfigDir,
                    notesEngine: $0.engine == .codex ? $0.engine.rawValue : nil,
                    codexModel: $0.codexModel.isEmpty ? nil : $0.codexModel,
                    codexEffort: $0.engine == .codex || $0.codexEffort != "medium" ? $0.codexEffort : nil)
            },
            file: projectsFile)
        defaults.set(settings.codexStores, forKey: "codexCredentialStores")
        defaults.set(settings.codexDirectories, forKey: "codexAccountDirectories")
        defaults.set(settings.defaultSaveFolder, forKey: MeetRecorderCore.Settings.saveFolderKey)
        defaults.set(settings.quarantineDays, forKey: MeetRecorderCore.Settings.quarantineDaysKey)
        defaults.set(settings.recordingStart.rawValue, forKey: MeetRecorderCore.Settings.recordingStartKey)
        defaults.set(settings.floatingPanel, forKey: MeetRecorderCore.Settings.floatingPanelKey)
        defaults.set(settings.autoClose, forKey: MeetRecorderCore.Settings.autoCloseKey)
        defaults.set(settings.recordsPresentedScreen, forKey: MeetRecorderCore.Settings.recordsPresentedScreenKey)
        defaults.set(settings.recordingMode.rawValue, forKey: MeetRecorderCore.Settings.recordingModeKey)
        applyRecordingStart(settings.recordingStart)
        controller.autoClose = settings.autoClose
        controller.setRecordsDisplay(settings.recordsPresentedScreen)
        applyDefaultMode(settings.recordingMode)
        updatePill()
        menu.projects = Self.projectOptions(settings.projects, stores: settings.codexStores)
        for recap in menu.calls where recap.notes == .choosing {
            refreshProject(in: recap)
        }
    }
}
