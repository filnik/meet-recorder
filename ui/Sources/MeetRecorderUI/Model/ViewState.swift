import Foundation

/// The call folder path: the id every call-level action carries.
public typealias CallID = String

/// Title and meeting code of a call, as read from the Meet window.
public struct CallHeader: Equatable, Sendable {
    public var title: String?
    public var code: String?

    public init(title: String?, code: String?) {
        self.title = title
        self.code = code
    }

    /// The title when there is one, otherwise the code (shown monospaced).
    public var hasTitle: Bool { !(title ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    public var displayName: String { hasTitle ? title! : (code ?? "Meet") }
}

/// What the session card at the top of the popover shows.
public enum SessionState: Equatable, Sendable {
    case idle
    /// Screen Recording is missing: calls are not recorded.
    case permissionDenied
    case recording(RecordingInfo)
    /// Stopped; the last files are being written.
    case saving(CallHeader)
    /// A call found and not recorded: "Registra" / "Non registrare", or "Registra questa call" once declined.
    case asking(CallPrompt)
}

/// The question about a call found in "Chiedi ogni volta" mode, shown on the pill, the popover and a notification.
public struct CallPrompt: Equatable, Sendable {
    /// Tells one call's question from the next one's: an old answer never starts another call.
    public var id: String
    public var header: CallHeader
    /// "Non registrare" was pressed: only the popover keeps "Registra questa call".
    public var declined: Bool
    /// The mode "Registra" starts in: the eye next to it.
    public var mode: RecordingModeChoice

    public init(id: String, header: CallHeader, declined: Bool = false, mode: RecordingModeChoice = .normal) {
        self.id = id
        self.header = header
        self.declined = declined
        self.mode = mode
    }
}

/// "Ricorda per questa riunione" in the recording card. `label`: what it is remembered by, the Meet code (`isCode`)
/// or the meeting name. `checked`: remembered with the mode in use.
public struct RememberInfo: Equatable, Sendable {
    public var checked: Bool
    public var label: String
    public var isCode: Bool

    public init(checked: Bool, label: String, isCode: Bool) {
        self.checked = checked
        self.label = label
        self.isCode = isCode
    }
}

/// "La call sembra finita": asked on the panel while recording out of call. `closesAt`: when the recording closes on
/// its own (the countdown), nil when "Chiudi da sola" is off.
public struct EndPrompt: Equatable, Sendable {
    /// Tells one question from the next: an old answer never closes another recording.
    public var id: String
    public var closesAt: Date?

    public init(id: String, closesAt: Date?) {
        self.id = id
        self.closesAt = closesAt
    }
}

/// What the panel shows for a few seconds after "Registra" when the recording pill stays hidden.
public enum PillConfirmation: Equatable, Sendable {
    case started
    /// The recording did not start: the notice text.
    case failed(String)
}

public struct RecordingInfo: Equatable, Sendable {
    public var header: CallHeader
    public var elapsed: TimeInterval
    /// dBFS, -120 = silence (the unit of `levels.json`).
    public var micDB: Double
    public var callDB: Double
    public var frames: Int
    public var bytes: Int64
    public var recordsPresentedScreen: Bool
    public var mode: RecordingModeChoice
    /// Nil when the call cannot be remembered (no name, no code).
    public var remember: RememberInfo?

    public init(
        header: CallHeader, elapsed: TimeInterval, micDB: Double = -120, callDB: Double = -120, frames: Int = 0,
        bytes: Int64 = 0, recordsPresentedScreen: Bool = false, mode: RecordingModeChoice = .normal,
        remember: RememberInfo? = nil
    ) {
        self.mode = mode
        self.remember = remember
        self.header = header
        self.elapsed = elapsed
        self.micDB = micDB
        self.callDB = callDB
        self.frames = frames
        self.bytes = bytes
        self.recordsPresentedScreen = recordsPresentedScreen
    }
}

/// The preview keyframe of a call.
public enum PreviewFrame: Equatable, Sendable {
    /// Meet was never visible: no frame.
    case none
    case image(URL)
    /// A neutral grid of tiles, for mocks and renders.
    case placeholder
}

/// The "Video" section of a recap row.
public enum VideoState: Equatable, Sendable {
    /// Not saved, the state every call starts in: the MP4 stays in quarantine until its date.
    case notSaved
    /// 0...1
    case moving(progress: Double)
    /// The MP4's new location.
    case saved(URL)
    case moveFailed(MoveFailure)
    /// "Non salvare" on a saved video could not bring the MP4 back into the call folder: "Riprova" tries again.
    case restoreFailed(MoveFailure)
}

public enum MoveFailure: Equatable, Sendable {
    case diskFull
    /// The destination folder no longer exists.
    case folderGone(URL)
    case other(String)
}

/// The "Note" section of a recap row.
public enum NotesState: Equatable, Sendable {
    /// Picker, question and "Fai le note".
    case choosing
    /// "Fai le note" was pressed: the notes package fills the row through `NotesSlots`.
    case started
}

/// Short feedback under the notes actions.
public enum NotesFeedback: Equatable, Sendable {
    case commandCopied
    case itermUnavailable
}

/// A project the notes can run in.
public struct ProjectOption: Identifiable, Equatable, Sendable {
    /// The project root path.
    public var id: String { path }
    public var name: String
    public var path: String
    /// `CLAUDE_CONFIG_DIR`, nil = the default account.
    public var accountConfigDir: String?

    public var engine: ProjectNotesEngine
    public var codexModel: String
    public var codexEffort: String
    public var codexStore: String?

    public init(name: String, path: String, accountConfigDir: String?, engine: ProjectNotesEngine = .claude,
                codexModel: String = "", codexEffort: String = "medium", codexStore: String? = nil) {
        self.name = name
        self.path = path
        self.accountConfigDir = accountConfigDir
        self.engine = engine
        self.codexModel = codexModel
        self.codexEffort = codexEffort
        self.codexStore = codexStore
    }

    public var accountLabel: String { engine.accountLabel(accountConfigDir) }
}

/// A row of "Ultimi 7 giorni".
public struct RecentCall: Identifiable, Equatable, Sendable {
    public var id: CallID
    public var header: CallHeader
    public var start: Date
    /// When retention deletes the call folder.
    public var deleteAfter: Date
    public var preview: PreviewFrame

    public init(id: CallID, header: CallHeader, start: Date, deleteAfter: Date, preview: PreviewFrame) {
        self.id = id
        self.header = header
        self.start = start
        self.deleteAfter = deleteAfter
        self.preview = preview
    }
}

public enum PermissionKind: String, CaseIterable, Codable, Sendable {
    case screenRecording
    case microphone
    case notifications
}

public enum PermissionStatus: Equatable, Sendable {
    case notDetermined
    case granted
    case denied
}

/// The marker being noted on the pill.
public struct MarkerDraft: Equatable, Sendable {
    /// Seconds from the start of the call.
    public var at: TimeInterval
    public var note: String

    public init(at: TimeInterval, note: String = "") {
        self.at = at
        self.note = note
    }
}
