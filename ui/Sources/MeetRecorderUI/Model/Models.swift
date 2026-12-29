import Foundation
import Observation

/// State of the menu bar item and its popover. The app owns one and updates it from the core.
@MainActor @Observable
public final class MenuModel {
    public var session: SessionState
    /// The calls of the last 7 days, newest first.
    public var calls: [RecapModel]
    public var lastCall: LastCall?
    /// The row open in the Recordings tab, one at a time.
    public var openRecording: CallID?
    /// The tab chosen; `visibleTab` is the one on screen.
    public var tab = PopoverTab.now
    public var projects: [ProjectOption]
    /// The clock the relative texts ("Oggi", "si cancella tra 3 giorni") are computed against.
    public var now: Date
    /// "Avvio della registrazione" is "Chiedi ogni volta": the idle line says so.
    public var asksBeforeRecording: Bool
    /// A call is asked about or recorded and its panel is not on screen: the popover offers "Mostra pannello".
    public var pillHidden: Bool
    /// "Modalità" in Settings: the menu bar's look while no call is asked about or recorded.
    public var defaultMode: RecordingModeChoice
    /// The mode of the call asked about, recorded or saving; nil otherwise.
    public var callMode: RecordingModeChoice?
    public var updates = UpdateCheck.unavailable

    public init(
        session: SessionState = .idle, calls: [RecapModel] = [], lastCall: LastCall? = nil,
        projects: [ProjectOption] = [], now: Date = Date(), asksBeforeRecording: Bool = true,
        pillHidden: Bool = false, defaultMode: RecordingModeChoice = .normal, callMode: RecordingModeChoice? = nil
    ) {
        self.defaultMode = defaultMode
        self.callMode = callMode
        self.session = session
        self.calls = calls
        self.lastCall = lastCall
        self.projects = projects
        self.now = now
        self.asksBeforeRecording = asksBeforeRecording
        self.pillHidden = pillHidden
    }

    /// Without calls there are no tabs.
    public var visibleTab: PopoverTab { calls.isEmpty ? .now : tab }

    /// A recording, or a question not answered yet: the Now tab leaves the room to it.
    public var isBusy: Bool {
        switch session {
        case .idle, .permissionDenied: false
        case .asking(let prompt): !prompt.declined
        case .recording, .saving: true
        }
    }

    /// The call whose recap is open in the visible tab.
    public var openCall: CallID? {
        switch visibleTab {
        case .now: lastCall.flatMap { $0.isOpen && !isBusy ? $0.id : nil }
        case .recordings: openRecording
        }
    }

    /// A call that waits for the user and is not on the Now tab.
    public var recordingsNeedLook: Bool {
        calls.contains { $0.id != lastCall?.id && $0.attention?.needsLook == true }
    }

    public var menuBarState: MenuBarState {
        let activity: MenuBarState.Activity
        switch session {
        case .idle, .permissionDenied: activity = .idle
        // After "Non registrare" nothing waits for an answer.
        case .asking(let prompt): activity = prompt.declined ? .idle : .asking
        case .recording(let info): activity = .recording(elapsed: info.elapsed)
        case .saving: activity = .saving
        }
        return MenuBarState(activity: activity, mode: callMode ?? defaultMode)
    }
}

/// One call: its row and its recap.
@MainActor @Observable
public final class RecapModel: Identifiable {
    public let id: CallID
    public var header: CallHeader
    public var start: Date
    public var end: Date
    public var videoBytes: Int64
    public var audioBytes: Int64
    public var frames: Int
    public var preview: PreviewFrame
    /// When the MP4 is deleted if nobody saves it.
    public var quarantineUntil: Date
    /// Set when the recording stopped early; the file is readable up to here.
    public var interruptedAt: Date?
    public var video: VideoState
    /// The MP4 is where the row says it is: the thumbnail opens its preview only then.
    public var videoAvailable: Bool
    /// A move of a saved video failed: the row went back to `.saved` with the file where it was, and says why.
    public var saveError: MoveFailure?
    public var selectedProjectPath: String?
    public var question: String
    public var commandPreview: String
    public var manualCommandAvailable = true
    public var notes: NotesState
    public var notesFeedback: NotesFeedback?
    public var notesRun: NotesRunStatus
    /// The recap was opened since the recording, or the last notes run, ended.
    public var seen: Bool

    public init(
        id: CallID, header: CallHeader, start: Date, end: Date, videoBytes: Int64, audioBytes: Int64, frames: Int,
        preview: PreviewFrame, quarantineUntil: Date, interruptedAt: Date? = nil,
        video: VideoState = .notSaved, videoAvailable: Bool = true, saveError: MoveFailure? = nil, selectedProjectPath: String? = nil,
        question: String = "", commandPreview: String = "", notes: NotesState = .choosing, notesFeedback: NotesFeedback? = nil,
        notesRun: NotesRunStatus = .none, seen: Bool = false
    ) {
        self.id = id
        self.header = header
        self.start = start
        self.end = end
        self.videoBytes = videoBytes
        self.audioBytes = audioBytes
        self.frames = frames
        self.preview = preview
        self.quarantineUntil = quarantineUntil
        self.interruptedAt = interruptedAt
        self.video = video
        self.videoAvailable = videoAvailable
        self.saveError = saveError
        self.selectedProjectPath = selectedProjectPath
        self.question = question
        self.commandPreview = commandPreview
        self.notes = notes
        self.notesFeedback = notesFeedback
        self.notesRun = notesRun
        self.seen = seen
    }

    /// The questions for `notes-request.json`: one per non-empty line.
    public var questions: [String] { Fmt.questions(from: question) }

    public var hasUnsentQuestion: Bool { notes == .choosing && !questions.isEmpty }

    public var attention: CallAttention? {
        .of(video: video, saveFailed: saveError != nil, notes: notesRun, interrupted: interruptedAt != nil, seen: seen,
            unsentQuestion: hasUnsentQuestion)
    }

    /// The video is saved, or gone, and the notes were made and seen: nothing left to decide.
    public var isSettled: Bool {
        let videoSettled = switch video {
        case .saved: true
        case .notSaved: !videoAvailable
        case .moving, .moveFailed, .restoreFailed: false
        }
        return videoSettled && notes == .started && attention == nil
    }
}

/// The floating pill during a recording.
@MainActor @Observable
public final class PillModel {
    public var elapsed: TimeInterval
    public var micDB: Double
    public var callDB: Double
    public var isCollapsed: Bool
    /// Non-nil while the one-line note of the last marker is open.
    public var marker: MarkerDraft?
    /// A call found and not answered yet: the panel shows the question instead of the pill.
    public var prompt: CallPrompt?
    /// After "Registra" with the pill hidden: the panel confirms (or reports the failure) for a few seconds.
    public var confirmation: PillConfirmation?
    /// "La call sembra finita" while recording: the panel shows it, even with the pill hidden.
    public var endPrompt: EndPrompt?
    /// The recording's mode: Discreta draws the end question without red.
    public var mode: RecordingModeChoice

    public init(
        elapsed: TimeInterval = 0, micDB: Double = -120, callDB: Double = -120, isCollapsed: Bool = false,
        marker: MarkerDraft? = nil, prompt: CallPrompt? = nil, confirmation: PillConfirmation? = nil,
        endPrompt: EndPrompt? = nil, mode: RecordingModeChoice = .normal
    ) {
        self.mode = mode
        self.endPrompt = endPrompt
        self.elapsed = elapsed
        self.micDB = micDB
        self.callDB = callDB
        self.isCollapsed = isCollapsed
        self.marker = marker
        self.prompt = prompt
        self.confirmation = confirmation
    }
}

/// "Avvio della registrazione" in Settings.
public enum RecordingStartChoice: String, CaseIterable, Sendable {
    case ask
    case automatic

    public var label: String {
        switch self {
        case .ask: L10n.text("ask_every_time")
        case .automatic: L10n.text("automatic")
        }
    }
}

/// "Modalità" in Settings, and the mode of one call.
public enum RecordingModeChoice: String, CaseIterable, Sendable {
    case normal
    case discreet

    public var label: String {
        switch self {
        case .normal: L10n.text("normal")
        case .discreet: L10n.text("discreet")
        }
    }

    /// The line under "Modalità".
    public var summary: String {
        switch self {
        case .normal: L10n.text("red_dot_and_timer_in_the")
        case .discreet: L10n.text("only_and_in_the_menu_bar")
        }
    }

    public var toggled: RecordingModeChoice { self == .normal ? .discreet : .normal }
}

/// A row of "Riunioni ricordate". `id` is the key the app remembers it by.
public struct RememberedMeetingRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var code: String?
    public var mode: RecordingModeChoice

    public init(id: String, name: String?, code: String?, mode: RecordingModeChoice) {
        self.id = id
        self.name = name
        self.code = code
        self.mode = mode
    }

    public var displayName: String { name ?? code ?? "Meet" }
}

public enum ProjectNotesEngine: String, CaseIterable, Sendable {
    case claude, codex
    public var title: String { self == .claude ? "Claude Code" : "Codex CLI" }

    public func accountLabel(_ directory: String?) -> String {
        directory == nil && self == .codex ? "codex" : Fmt.accountLabel(configDir: directory)
    }
}

/// A project row in Settings.
public struct ProjectSetting: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var path: String
    /// nil = the default account (`~/.claude`).
    public var accountConfigDir: String?

    public var engine: ProjectNotesEngine
    public var codexModel: String
    public var codexEffort: String

    public init(id: UUID = UUID(), name: String, path: String, accountConfigDir: String?,
                engine: ProjectNotesEngine = .claude, codexModel: String = "", codexEffort: String = "medium") {
        self.id = id
        self.name = name
        self.path = path
        self.accountConfigDir = accountConfigDir
        self.engine = engine
        self.codexModel = codexModel
        self.codexEffort = codexEffort
    }
}

@MainActor @Observable
public final class SettingsModel {
    public static let quarantineRange = 1...90

    public var automaticallyChecksForUpdates = true
    public var hasUpdater = false

    public var projects: [ProjectSetting]

    func addProject(_ project: ProjectSetting) -> UUID {
        let folder = Self.projectFolder(project.path)
        if let existing = projects.first(where: { Self.projectFolder($0.path) == folder }) {
            return existing.id
        }
        projects.append(project)
        return project.id
    }

    public func hasDuplicateFolder(_ project: ProjectSetting) -> Bool {
        folderInUse(project.path, excluding: project.id)
    }

    @discardableResult
    public func updateProjectFolder(_ id: UUID, to path: String) -> Bool {
        guard let index = projects.firstIndex(where: { $0.id == id }), !folderInUse(path, excluding: id) else {
            return false
        }
        projects[index].path = path
        return true
    }

    private func folderInUse(_ path: String, excluding id: UUID) -> Bool {
        let folder = Self.projectFolder(path)
        return projects.contains { $0.id != id && Self.projectFolder($0.path) == folder }
    }

    private static func projectFolder(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// The account dirs offered in the Account menu; nil = the default account.
    public var accountChoices: [String?]
    public var codexAccountChoices: [String?] = [nil]
    public var codexStores: [String: String] = [:]
    public var codexDirectories: [String] = []

    public func codexAccountKey(_ dir: String?) -> String {
        let path = dir.map { ($0 as NSString).expandingTildeInPath } ?? NSHomeDirectory() + "/.codex"
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    func chooseCodexDirectory(_ path: String) -> String? {
        let canonical = codexAccountKey(path)
        guard canonical != codexAccountKey(nil) else { return nil }
        if !codexDirectories.contains(canonical) { codexDirectories.append(canonical) }
        return canonical
    }

    public func choices(for engine: ProjectNotesEngine) -> [String?] {
        engine == .codex ? codexAccountChoices : accountChoices
    }
    public var defaultSaveFolder: String
    public var quarantineDays: Int {
        didSet {
            let clamped = min(max(quarantineDays, Self.quarantineRange.lowerBound), Self.quarantineRange.upperBound)
            if clamped != quarantineDays { quarantineDays = clamped }
        }
    }
    public var selection: UUID?
    public var recordingStart: RecordingStartChoice
    /// "Pannello durante la registrazione": show the pill on screen while recording. Off by default; the question about
    /// a call found always shows.
    public var floatingPanel: Bool
    /// "Chiudi da sola dopo 10 secondi": the end question closes the recording when nobody answers. On by default.
    public var autoClose: Bool
    /// "Registra anche lo schermo o la finestra che presento": also the popover's switch. On by default.
    public var recordsPresentedScreen: Bool
    /// "Modalità": Normale by default.
    public var recordingMode: RecordingModeChoice
    /// "Riunioni ricordate", newest first. The app fills it; changes go through `forgetMeeting` and `setRememberedMode`.
    public var rememberedMeetings: [RememberedMeetingRow]

    public init(
        projects: [ProjectSetting], accountChoices: [String?], defaultSaveFolder: String, quarantineDays: Int,
        recordingStart: RecordingStartChoice = .ask, floatingPanel: Bool = false, autoClose: Bool = true,
        recordsPresentedScreen: Bool = true, recordingMode: RecordingModeChoice = .normal,
        rememberedMeetings: [RememberedMeetingRow] = [], selection: UUID? = nil
    ) {
        self.recordingMode = recordingMode
        self.rememberedMeetings = rememberedMeetings
        self.recordingStart = recordingStart
        self.floatingPanel = floatingPanel
        self.autoClose = autoClose
        self.recordsPresentedScreen = recordsPresentedScreen
        self.projects = projects
        self.accountChoices = accountChoices
        self.defaultSaveFolder = defaultSaveFolder
        self.quarantineDays = quarantineDays
        self.selection = selection
    }
}
