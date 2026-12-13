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
    func showSettings()
    func showPermissions()
    func closePermissions()
    func showNotes(_ model: NotesWindowModel)
    func post(_ content: UNMutableNotificationContent, id: String)
    func removeNotification(id: String)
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

/// Binds the core to the UI: the recording state into the models, the UI's actions into the core, the notes runs.
@MainActor
public final class AppCoordinator {
    static let openRecapsKey = "openRecaps"
    static let lastProjectKey = "lastProject"
    static let permissionsShownKey = "permissionsShown"

    public let controller: RecordingController
    public let menu: MenuModel
    public let pill = PillModel()
    public let settings: SettingsModel
    public let permissions = PermissionsModel()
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
    var pickDestination: @MainActor (_ defaultName: String, _ fallback: URL, _ memory: SaveFolderMemory) async -> URL? = {
        await SaveVideoPanel.run(defaultName: $0, fallbackFolder: $1, memory: $2)
    }

    private var pillPanel: PillPanelController?
    /// The pill is on screen (or its question is).
    public private(set) var pillShown = false
    /// What the user chose for the call in progress with × or "Mostra pannello"; nil shows the question and, while
    /// recording, follows "Pannello durante la registrazione".
    private var pillOverride: Bool?
    private var recordingActive = false
    private let hotKeys = GlobalHotKeys()
    private var loop: Task<Void, Never>?
    private var lastStatus: RecordingController.Status = .idle
    private var lastQuestion: CallQuestion?
    private var header: CallHeader?
    private var frames = 0
    private var bytes: Int64 = 0
    private var screenGranted = true
    private var lastFolderSeen: URL?
    private var lastSlowTick = Date.distantPast
    private var lastMenuBarLabel: MenuBarLabel?
    private var runnerDone: [CallID: Bool] = [:]
    private var destinations: [CallID: URL] = [:]
    private var notesWindows: [CallID: NotesWindowModel] = [:]
    /// The "Registrazione avviata" notification of the recording in progress, taken down when it ends.
    var startNotificationID: String?
    /// The "Call rilevata" notification, taken down on an answer or when the call ends.
    var askNotificationID: String?

    public init(
        root: URL = MeetRecorderCore.Settings.meetRoot, defaults: UserDefaults = .standard,
        projectsFile: URL = MeetRecorderCore.Settings.projectsFile
    ) {
        self.root = root
        self.defaults = defaults
        self.projectsFile = projectsFile
        controller = RecordingController(root: root)
        settings = Self.settingsModel(defaults, projectsFile: projectsFile)
        menu = MenuModel()
        menu.projects = Self.projectOptions(settings.projects)
        applyRecordingStart(settings.recordingStart)
    }

    public var sink: ActionSink { ActionSink { [weak self] action in self?.handle(action) } }

    /// The notes package's progress in the recap row, and its status line at the top of the popover.
    public var slots: NotesSlots {
        NotesSlots(
            row: { [weak self] id in
                guard let self, let runner = runners[id] else { return nil }
                var actions = NotesRunActions.runner(runner) { [weak self] in self?.openNotes(id) }
                actions.retry = { [weak self] in self?.retryNotes(id) }
                return AnyView(NotesRunSection(runner: runner, actions: actions))
            },
            status: { [weak self] in
                guard let self, let (id, runner) = runners.first(where: { $0.value.isRunning }) else { return nil }
                let title = menu.recaps.first { $0.id == id }?.header.displayName ?? URL(fileURLWithPath: id).lastPathComponent
                return AnyView(NotesStatusStrip(runner: runner, title: title))
            })
    }

    // MARK: Lifecycle

    public func start() {
        controller.launch(requestPermissions: false)
        restoreRecaps()
        refreshRecent()
        refresh(now: Date())
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.refresh(now: Date())
                let recording = if case .recording = self.controller.status { true } else { false }
                try? await Task.sleep(for: .milliseconds(recording ? 100 : 1000))
            }
        }
        Task {
            await refreshPermissions()
            if !permissions.allGranted && !defaults.bool(forKey: Self.permissionsShownKey) { shell?.showPermissions() }
        }
    }

    /// Quit: closes the recording properly and stops the notes runs.
    public func shutdown() async {
        loop?.cancel()
        for runner in runners.values where runner.isRunning { runner.cancel() }
        hotKeys.unregisterAll()
        await controller.shutdown()
        // The refresh loop that takes it down at the end of a recording is already cancelled.
        for id in [startNotificationID, askNotificationID].compactMap(\.self) { shell?.removeNotification(id: id) }
        startNotificationID = nil
        askNotificationID = nil
    }

    public var needsShutdown: Bool {
        controller.status != .idle && controller.status != .waiting || controller.isStarting
            || runners.values.contains { $0.isRunning }
    }

    public func popoverWillOpen() {
        menu.now = Date()
        refreshRecent()
    }

    public func popoverDidClose() { menu.popoverDidClose() }

    public func refreshPermissions() async {
        permissions.statuses = await SystemPermissions.statuses(defaults)
    }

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
        if now.timeIntervalSince(lastSlowTick) >= 1 {
            lastSlowTick = now
            menu.now = now
            screenGranted = SystemPermissions.screenGranted()
            if let folder = controller.currentFolder {
                frames = CallLibrary.frameCount(folder)
                bytes = CallLibrary.size(CallFolder(url: folder).video)
            }
            checkRunners()
            // A row whose call folder was deleted (retention, Finder) has nothing left to decide.
            for recap in menu.recaps where !FileManager.default.fileExists(atPath: recap.id) { removeRecap(recap.id) }
        }
        if let folder = controller.lastFolder, folder != lastFolderSeen {
            lastFolderSeen = folder
            addRecap(folder)
        }
        menu.session = SessionMapper.session(
            status: status, header: header, levels: controller.levels, recordsDisplay: controller.recordsDisplay,
            frames: frames, bytes: bytes, screenGranted: screenGranted, now: now, question: question.map(Self.prompt))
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
            let meta = controller.currentFolder.flatMap { try? CallFolder(url: $0).readMeta() }
            header = meta.map(CallLibrary.header)
            frames = 0
            bytes = 0
            if let header, let folder = controller.currentFolder {
                startNotificationID = "start-" + folder.path
                shell?.post(MeetNotifications.recordingStarted(header, callFolder: folder.path), id: "start-" + folder.path)
            }
            pill.elapsed = 0
            pill.marker = nil
            pill.prompt = nil
            pill.isCollapsed = false
            recordingActive = true
            updatePill()
            hotKeys.register(.mark) { [weak self] in self?.handle(.mark) }
            hotKeys.register(.recordPresentedScreen) { [weak self] in
                guard let self else { return }
                handle(.setRecordsPresentedScreen(!controller.recordsDisplay))
            }
        case .saving:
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

    /// The question panel is always on screen; the recording pill follows "Pannello durante la registrazione". × or
    /// "Mostra pannello" decide for this call. A call that is not asked about or recorded any more forgets that choice.
    func updatePill() {
        guard pill.prompt != nil || recordingActive else {
            if !controller.isStarting { pillOverride = nil }
            menu.pillHidden = false
            pillShown = false
            pillPanel?.hide()
            return
        }
        let wanted = pillOverride ?? (recordingActive ? settings.floatingPanel : true)
        menu.pillHidden = !wanted
        pillShown = wanted
        if wanted {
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
            if old?.id != open.id { pillOverride = nil }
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
            declined: question.declined)
    }

    /// "Note pronte": the notification and the "Documento" window, once per run.
    private func checkRunners() {
        for (id, runner) in runners {
            let done = if case .done = runner.state { true } else { false }
            defer { runnerDone[id] = done }
            guard done, runnerDone[id] != true, case .done(let summary) = runner.state else { continue }
            let header = menu.recaps.first { $0.id == id }?.header ?? CallHeader(title: summary.title, code: nil)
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
            Task { await controller.setRecordsDisplay(on) }
        case .openCallsFolder:
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            NSWorkspace.shared.open(root)
        case .openSettings:
            shell?.closePopover()
            shell?.showSettings()
        case .quit:
            NSApp.terminate(nil)
        case .openRecent(let id):
            openRecent(id)
        case .openSystemSettings(let kind):
            NSWorkspace.shared.open(kind.settingsURL)
        case .recordCall(let id):
            if Self.isAsked(id, current: controller.question) { Task { await controller.recordAskedCall() } }
        case .dontRecordCall(let id):
            if Self.isAsked(id, current: controller.question) { controller.declineAskedCall() }
        case .saveVideo(let id), .chooseAnotherFolder(let id):
            guard let recap = recap(id) else { return }
            Task { await save(recap) }
        case .dontSaveVideo(let id):
            guard let recap = recap(id) else { return }
            if case .saved = recap.video { Task { await restore(recap) } } else { decline(recap) }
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
        case .openInITerm(let id):
            guard let recap = recap(id), recap.selectedProjectPath != nil else { return }
            let command = recap.command
            Task {
                do { try await ClaudeCommands.openInITerm(command) } catch { recap.notesFeedback = .itermUnavailable }
            }
        case .showInFinder(let id):
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: id)])
        case .closeRecap(let id):
            guard let recap = recap(id) else { return }
            if recap.video == .undecided { keepInQuarantine(recap) }
            removeRecap(id)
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
        case .requestPermission(let kind):
            Task {
                await SystemPermissions.request(kind, defaults)
                await refreshPermissions()
            }
        case .permissionsLater, .permissionsDone:
            defaults.set(true, forKey: Self.permissionsShownKey)
            shell?.closePermissions()
        case .settingsChanged:
            saveSettings()
        }
    }

    /// The actions of the notifications. `prompt`: the `CallPrompt.id` of a "Call rilevata" notification.
    public func handleNotification(action: String, category: String, callFolder: String?, prompt: String? = nil) {
        switch action {
        case MeetNotifications.recordAction:
            if Self.isAsked(prompt, current: controller.question) { Task { await controller.recordAskedCall() } }
        case MeetNotifications.dontRecordAction:
            if Self.isAsked(prompt, current: controller.question) { controller.declineAskedCall() }
        case MeetNotifications.stopAction:
            if Self.isRecording(callFolder, current: controller.currentFolder) { Task { await controller.stop() } }
        case MeetNotifications.stopAndDiscardAction:
            if Self.isRecording(callFolder, current: controller.currentFolder) { Task { await controller.stop(discard: true) } }
        case UNNotificationDefaultActionIdentifier:
            if category == MeetNotifications.notesReadyCategory, let callFolder { openNotes(callFolder) } else { shell?.showPopover() }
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

    func recap(_ id: CallID) -> RecapModel? { menu.recaps.first { $0.id == id } }

    /// A finished call, or an older one reopened from "Ultimi 7 giorni", becomes a recap row at the top.
    func addRecap(_ folder: URL) {
        guard recap(folder.path) == nil, let call = CallLibrary.read(folder) else { return }
        let recap = CallLibrary.recap(
            call, projects: menu.projects, selectedProject: defaults.string(forKey: Self.lastProjectKey))
        // After a relaunch the row picks up where the notes run of this call stopped.
        if runners[recap.id] == nil, let runner = NotesRunner.restored(callFolder: folder) {
            runners[recap.id] = runner
            runnerDone[recap.id] = if case .done = runner.state { true } else { false }
            recap.notes = Self.needsNewRequest(runner.state) ? .choosing : .started
        }
        menu.recaps.insert(recap, at: 0)
        saveOpenRecaps()
        refreshRecent()
    }

    private func removeRecap(_ id: CallID) {
        menu.recaps.removeAll { $0.id == id }
        destinations[id] = nil
        saveOpenRecaps()
        refreshRecent()
    }

    private func keepInQuarantine(_ recap: RecapModel, declined: Bool = false) {
        let folder = CallFolder(url: URL(fileURLWithPath: recap.id))
        try? folder.keepInQuarantine(days: settings.quarantineDays, declined: declined)
        if let meta = try? folder.readMeta() { recap.quarantineUntil = meta.deleteAfter }
        if recap.video == .undecided { recap.video = .notSaved }
    }

    /// "Ultimi 7 giorni": the call comes back as a recap row with its video actions, and its notes window opens too
    /// when it has notes.
    private func openRecent(_ id: CallID) {
        let folder = URL(fileURLWithPath: id)
        addRecap(folder)
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent(CallFile.notes).path) {
            shell?.closePopover()
            openNotes(id)
        }
    }

    private func restoreRecaps() {
        let ids = defaults.stringArray(forKey: Self.openRecapsKey) ?? []
        for id in ids.reversed() { addRecap(URL(fileURLWithPath: id)) }
    }

    private func saveOpenRecaps() {
        defaults.set(menu.recaps.map(\.id), forKey: Self.openRecapsKey)
    }

    func refreshRecent() {
        var excluding = Set(menu.recaps.map(\.id))
        if let current = controller.currentFolder { excluding.insert(current.path) }
        menu.recent = CallLibrary.recent(root: root, now: Date(), excluding: excluding)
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
        guard let destination else { return }
        await move(recap, to: destination)
    }

    /// "Non salvare" on a video that is not saved elsewhere: quarantine with the usual date.
    func decline(_ recap: RecapModel) {
        let folder = CallFolder(url: URL(fileURLWithPath: recap.id))
        destinations[recap.id] = nil
        try? folder.keepInQuarantine(days: settings.quarantineDays, declined: true)
        if let meta = try? folder.readMeta() { recap.quarantineUntil = meta.deleteAfter }
        recap.saveError = nil
        recap.video = .notSaved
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
        case .failure(let error):
            recap.video = .restoreFailed(CallLibrary.moveFailure(error, destination: folder.video))
        }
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
        case .failure(let error):
            let failure = CallLibrary.moveFailure(error, destination: destination)
            // A saved video is still where it was: the row goes back to it and says why the move failed.
            if case .saved = previous {
                recap.video = previous
                recap.saveError = failure
            } else {
                recap.video = .moveFailed(failure)
            }
        }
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

    private func select(_ path: String, in recap: RecapModel) {
        guard let project = menu.projects.first(where: { $0.path == path }) else { return }
        recap.selectedProjectPath = path
        recap.command = CallLibrary.manualCommand(project: project, callFolder: recap.id)
        recap.notesFeedback = nil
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

    /// "Rifai le note" in the row or the window: a run that failed on the project or on Claude goes back to the project
    /// choice of the row (shown from the window), so "Fai le note" writes a new request from the current settings; the
    /// others retry as they are.
    func retryNotes(_ id: CallID, showChoice: Bool = false) {
        guard let runner = runners[id] else { return }
        guard Self.needsNewRequest(runner.state) else { return runner.retry() }
        if recap(id) == nil { addRecap(URL(fileURLWithPath: id)) }
        guard let recap = recap(id) else { return }
        recap.notes = .choosing
        if showChoice { shell?.showPopover() }
    }

    static func needsNewRequest(_ state: NotesRunState) -> Bool {
        guard case .failed(let failure) = state else { return false }
        switch failure.kind {
        case .projectFolderMissing, .claudeNotFound: return true
        default: return false
        }
    }

    /// The "Documento" window of a call, with its run when there is one.
    func openNotes(_ id: CallID) {
        let model = notesWindows[id] ?? NotesWindowModel(callFolder: URL(fileURLWithPath: id), runner: runners[id])
        if model.runner == nil, let runner = runners[id] { model.runner = runner }
        model.onRetry = { [weak self] in self?.retryNotes(id, showChoice: true) }
        model.reload()
        notesWindows[id] = model
        shell?.showNotes(model)
    }

    // MARK: Settings

    static func settingsModel(_ defaults: UserDefaults, projectsFile: URL) -> SettingsModel {
        let projects = MeetRecorderCore.Settings.projects(file: projectsFile).map {
            ProjectSetting(name: $0.name, path: $0.path, accountConfigDir: $0.accountConfigDir)
        }
        return SettingsModel(
            projects: projects, accountChoices: accountChoices(projects),
            defaultSaveFolder: MeetRecorderCore.Settings.saveFolder(defaults),
            quarantineDays: MeetRecorderCore.Settings.quarantineDays(defaults),
            recordingStart: MeetRecorderCore.Settings.recordingStart(defaults) == .automatic ? .automatic : .ask,
            floatingPanel: MeetRecorderCore.Settings.floatingPanel(defaults))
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
        for dir in found + projects.compactMap(\.accountConfigDir) where !choices.contains(dir) { choices.append(dir) }
        return choices
    }

    static func projectOptions(_ projects: [ProjectSetting]) -> [ProjectOption] {
        projects.map { ProjectOption(name: $0.name, path: $0.path, accountConfigDir: $0.accountConfigDir) }
    }

    private func saveSettings() {
        try? MeetRecorderCore.Settings.setProjects(
            settings.projects.map { NotesProject(name: $0.name, path: $0.path, accountConfigDir: $0.accountConfigDir) },
            file: projectsFile)
        defaults.set(settings.defaultSaveFolder, forKey: MeetRecorderCore.Settings.saveFolderKey)
        defaults.set(settings.quarantineDays, forKey: MeetRecorderCore.Settings.quarantineDaysKey)
        defaults.set(settings.recordingStart.rawValue, forKey: MeetRecorderCore.Settings.recordingStartKey)
        defaults.set(settings.floatingPanel, forKey: MeetRecorderCore.Settings.floatingPanelKey)
        applyRecordingStart(settings.recordingStart)
        updatePill()
        menu.projects = Self.projectOptions(settings.projects)
        for recap in menu.recaps where recap.notes == .choosing {
            let path = menu.projects.contains { $0.path == recap.selectedProjectPath }
                ? recap.selectedProjectPath : menu.projects.first?.path
            if let path {
                select(path, in: recap)
            } else {
                recap.selectedProjectPath = nil
                recap.command = CallLibrary.command(project: nil, callFolder: recap.id)
            }
        }
    }
}
