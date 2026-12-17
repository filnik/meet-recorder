import Foundation
import Observation

/// State of the menu bar item and its popover. The app owns one and updates it from the core.
@MainActor @Observable
public final class MenuModel {
    public var session: SessionState
    /// Calls waiting for a decision, newest first. A call leaves this list (for `recent`) once both choices are made.
    public var recaps: [RecapModel]
    public var recent: [RecentCall]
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

    public init(
        session: SessionState = .idle, recaps: [RecapModel] = [], recent: [RecentCall] = [],
        projects: [ProjectOption] = [], now: Date = Date(), asksBeforeRecording: Bool = true,
        pillHidden: Bool = false, defaultMode: RecordingModeChoice = .normal, callMode: RecordingModeChoice? = nil
    ) {
        self.defaultMode = defaultMode
        self.callMode = callMode
        self.session = session
        self.recaps = recaps
        self.recent = recent
        self.projects = projects
        self.now = now
        self.asksBeforeRecording = asksBeforeRecording
        self.pillHidden = pillHidden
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

/// One call's recap row.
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
    /// The manual command for "Copia comando" and "Apri in iTerm", built by the app for the selected project.
    public var command: String
    public var notes: NotesState
    public var notesFeedback: NotesFeedback?

    public init(
        id: CallID, header: CallHeader, start: Date, end: Date, videoBytes: Int64, audioBytes: Int64, frames: Int,
        preview: PreviewFrame, quarantineUntil: Date, interruptedAt: Date? = nil,
        video: VideoState = .notSaved, videoAvailable: Bool = true, saveError: MoveFailure? = nil, selectedProjectPath: String? = nil,
        question: String = "", command: String = "", notes: NotesState = .choosing, notesFeedback: NotesFeedback? = nil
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
        self.command = command
        self.notes = notes
        self.notesFeedback = notesFeedback
    }

    /// The questions for `notes-request.json`: one per non-empty line.
    public var questions: [String] { Fmt.questions(from: question) }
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
        case .ask: "Chiedi ogni volta"
        case .automatic: "Automatico"
        }
    }
}

/// "Modalità" in Settings, and the mode of one call.
public enum RecordingModeChoice: String, CaseIterable, Sendable {
    case normal
    case discreet

    public var label: String {
        switch self {
        case .normal: "Normale"
        case .discreet: "Discreta"
        }
    }

    /// The line under "Modalità".
    public var summary: String {
        switch self {
        case .normal: "Pallino rosso e tempo nella barra dei menu"
        case .discreet: "Solo − e + nella barra, niente tempo, pannelli né notifiche. macOS mostra comunque il suo indicatore di registrazione"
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

/// A project row in Settings.
public struct ProjectSetting: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var path: String
    /// nil = the default account (`~/.claude`).
    public var accountConfigDir: String?

    public init(id: UUID = UUID(), name: String, path: String, accountConfigDir: String?) {
        self.id = id
        self.name = name
        self.path = path
        self.accountConfigDir = accountConfigDir
    }
}

@MainActor @Observable
public final class SettingsModel {
    public static let quarantineRange = 1...90

    public var projects: [ProjectSetting]
    /// The account dirs offered in the Account menu; nil = the default account.
    public var accountChoices: [String?]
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
    /// "Modalità": Normale by default.
    public var recordingMode: RecordingModeChoice
    /// "Riunioni ricordate", newest first. The app fills it; changes go through `forgetMeeting` and `setRememberedMode`.
    public var rememberedMeetings: [RememberedMeetingRow]

    public init(
        projects: [ProjectSetting], accountChoices: [String?], defaultSaveFolder: String, quarantineDays: Int,
        recordingStart: RecordingStartChoice = .ask, floatingPanel: Bool = false, autoClose: Bool = true,
        recordingMode: RecordingModeChoice = .normal, rememberedMeetings: [RememberedMeetingRow] = [],
        selection: UUID? = nil
    ) {
        self.recordingMode = recordingMode
        self.rememberedMeetings = rememberedMeetings
        self.recordingStart = recordingStart
        self.floatingPanel = floatingPanel
        self.autoClose = autoClose
        self.projects = projects
        self.accountChoices = accountChoices
        self.defaultSaveFolder = defaultSaveFolder
        self.quarantineDays = quarantineDays
        self.selection = selection
    }
}

@MainActor @Observable
public final class PermissionsModel {
    public var statuses: [PermissionKind: PermissionStatus]

    public init(statuses: [PermissionKind: PermissionStatus] = [:]) {
        self.statuses = statuses
    }

    public func status(_ kind: PermissionKind) -> PermissionStatus { statuses[kind] ?? .notDetermined }
    public var allGranted: Bool { PermissionKind.allCases.allSatisfy { status($0) == .granted } }
    /// The first denied permission, in the order of the list.
    public var firstDenied: PermissionKind? { PermissionKind.allCases.first { status($0) == .denied } }
}
