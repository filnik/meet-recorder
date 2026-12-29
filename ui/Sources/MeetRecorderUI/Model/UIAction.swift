import SwiftUI

/// Everything the user asks for. The UI sends these; the app (core) carries them out and updates the models.
public enum UIAction: Equatable, Sendable {
    // Session card and popover footer
    case stopRecording
    case setRecordsPresentedScreen(Bool)
    case openCallsFolder
    case openSettings
    case checkForUpdates
    case quit
    /// A minimized row: its recap opens in place, or in Recordings when the Now tab is busy.
    case openCall(CallID)
    case openSystemSettings(PermissionKind)

    // Call found in "Chiedi ogni volta" mode (pill, popover); the id is `CallPrompt.id`
    case recordCall(String)
    case dontRecordCall(String)
    /// The eye next to "Registra": the mode that recording will start in.
    case setPromptMode(String, RecordingModeChoice)

    // Modes during a recording
    /// The "Discreta" switch in the popover.
    case setRecordingMode(RecordingModeChoice)
    /// "Ricorda per questa riunione".
    case rememberMeeting(Bool)

    // "La call sembra finita" on the panel; the id is `EndPrompt.id`
    /// "Chiudi ora": the recording ends at once, as a call that ended.
    case closeEndedCall(String)
    /// "Continua a registrare".
    case keepRecording(String)

    // Recap row
    /// "Salva…": run `SaveVideoPanel` (it opens in the last folder a save succeeded in), then move the MP4. The popover
    /// stays open while the panel does.
    case saveVideo(CallID)
    /// "Non salvare": quarantine; a video already saved goes back into the call folder.
    case dontSaveVideo(CallID)
    case revealSavedVideo(CallID)
    /// The thumbnail of the row: a Quick Look preview of the call's video, in front of the popover.
    case previewVideo(CallID)
    /// "Riprova" after a failed move, or after a failed "Non salvare" (`VideoState.restoreFailed`).
    case retryMove(CallID)
    /// "Scegli un'altra cartella…": like `saveVideo`, after a failed move.
    case chooseAnotherFolder(CallID)
    /// The app updates manual command availability for the new project.
    case selectProject(CallID, projectPath: String)
    case makeNotes(CallID, projectPath: String, questions: [String])
    case copyNotesCommand(CallID)
    case openInITerm(CallID)
    case showInFinder(CallID)
    /// "Minimizza": the recap becomes a row again, the video stays where it is.
    case minimizeRecap(CallID)

    // Pill
    /// "Segna" or ⌥⌘M: the app records the marker and calls `PillPanelController.beginMarker(at:)`.
    case mark
    /// The × on the pill: hidden for the rest of the call.
    case closePill
    /// "Mostra pannello" in the popover.
    case showPill
    /// Enter on the marker note (nil when the note is empty or Esc closed it).
    case markerNote(String?)

    // First launch
    case reopenSetup
    case setup(SetupAction)

    // Settings
    case settingsChanged
    case setLoginItem(Bool)
    case setAutomaticUpdateChecks(Bool)
    /// "Dimentica" in "Riunioni ricordate"; the id is `RememberedMeetingRow.id`.
    case forgetMeeting(String)
    /// The mode menu of a remembered meeting.
    case setRememberedMode(String, RecordingModeChoice)
}

/// Where the UI sends `UIAction`s.
public struct ActionSink: Sendable {
    let handler: @MainActor @Sendable (UIAction) -> Void

    public init(_ handler: @escaping @MainActor @Sendable (UIAction) -> Void) {
        self.handler = handler
    }

    @MainActor public func callAsFunction(_ action: UIAction) { handler(action) }

    public static let ignore = ActionSink { _ in }
}

/// The hooks the notes package fills.
public struct NotesSlots: Sendable {
    /// Replaces the "Note" section of a recap row once `RecapModel.notes == .started`.
    public var row: (@MainActor @Sendable (CallID) -> AnyView?)?
    /// A status line at the top of the Now tab (e.g. "Note di Orbit Daily · Scrivo la minuta · 6:12").
    public var status: (@MainActor @Sendable () -> AnyView?)?

    public init(
        row: (@MainActor @Sendable (CallID) -> AnyView?)? = nil, status: (@MainActor @Sendable () -> AnyView?)? = nil
    ) {
        self.row = row
        self.status = status
    }
}

/// Switches for the PNG renders: ImageRenderer draws no AppKit controls, so text fields and menus are drawn as
/// look-alikes, and the "…" menu can be shown open.
public struct RenderOptions: Equatable, Sendable {
    public var isStatic: Bool
    public var commandMenuOpen: Bool

    public init(isStatic: Bool = false, commandMenuOpen: Bool = false) {
        self.isStatic = isStatic
        self.commandMenuOpen = commandMenuOpen
    }

    public static let live = RenderOptions()
}

extension EnvironmentValues {
    @Entry public var notesSlots = NotesSlots()
    @Entry public var renderOptions = RenderOptions.live
    @Entry var actionSink = ActionSink.ignore
}
