import Foundation

/// Every tunable number of the app, in one place.
public enum Settings {
    // Detection
    public static let pollSeconds = 2.0
    /// In call for this long before "Chiedi ogni volta" asks.
    public static let askAfterSeconds = 1.0
    public static let startAfterSeconds = 5.0
    public static let stopAfterSeconds = 20.0
    /// Out of call while recording for this long before "La call sembra finita"; with the 10 s of the question the
    /// recording still ends about 18 s after the call, close to the 20 s it took before the question existed.
    public static let endAskAfterSeconds = 8.0
    public static let endCloseAfterSeconds = 10.0
    /// With "Chiudi da sola" off (or after "Continua a registrare"): at most this long with no call and no answer.
    public static let endCapSeconds = 30 * 60.0
    public static let defaultTitlePattern = "^(Google )?Meet( [-–—] |: |$)|meet\\.google\\.com"
    public static let titlePatternKey = "titlePattern"
    public static let chromeBundlePrefix = "com.google.Chrome"
    /// Failed recordings in a row after which the detector waits for the call to end.
    public static let maxFailuresInRow = 3
    /// Readings in a row without Chrome's sharing bar before the presentation is over: one alone can miss it.
    public static let presentingMissedReadings = 2
    /// The system log names the process of a capture within some 50 ms: one without a name for longer has no owner.
    public static let captureOwnerSeconds = 2.0
    /// `log stream` ends on its own after this, should it outlive the app without a line to write.
    public static let captureLogTimeout = "12h"
    /// Below this area (points) a Meet window is a small one of its own, like picture-in-picture (300 × 562 at most).
    public static let smallWindowArea = 200_000.0
    /// Chrome's sharing bar is 60 points high; its dialog to choose what to share is 609.
    public static let sharingBarMaxHeight = 120.0

    // Capture (the Meet window and what is presented)
    public static let videoLongSide = 1920
    public static let framesPerSecond: Int32 = 10
    public static let videoBitsPerSecond = 1_200_000
    public static let videoKeyFrameSeconds = 10
    public static let audioSampleRate = 48_000
    public static let audioBitsPerSecond = 64_000
    public static let fragmentSeconds = 10.0
    public static let statsSeconds = 30.0
    /// Below this much free space the recording stops on its own, while the file can still be closed.
    public static let minimumFreeBytes: Int64 = 1_000_000_000
    /// How long the stop waits for a display toggle in flight, and Quit for a recording that is starting.
    public static let displayToggleWaitSeconds = 3.0
    /// A stream that ScreenCaptureKit refuses to start, or to move to another window, is tried again this many times.
    public static let captureRetries = 2
    public static let captureRetrySeconds = 1.0
    public static let shutdownStartWaitSeconds = 10.0

    // Levels
    public static let levelInterval = 0.1

    // Keyframes
    public static let keyframeLongSide = 1600
    public static let keyframeMinSeconds = 3.0
    public static let keyframePeriodicSeconds = 60.0
    public static let keyframeCap = 240
    public static let keyframeSampleSeconds = 0.5
    public static let sheetColumns = 4
    public static let sheetRows = 4
    public static let tileWidth = 480
    public static let tileHeight = 270

    // Folders
    public static let retentionDays = 7.0
    public static let retentionSweepSeconds = 6 * 3600.0
    public static let whisperSampleRate = 16_000.0

    public static var meetRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Meet", isDirectory: true)
    }

    public static var logDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MeetRecorder", isDirectory: true)
    }

    // User settings (the Settings window)
    public static let quarantineDaysKey = "quarantineDays"
    public static let saveFolderKey = "defaultSaveFolder"
    public static let recordingStartKey = "recordingStart"
    public static let floatingPanelKey = "floatingPanel"
    public static let autoCloseKey = "autoCloseEndedCall"
    public static let recordsPresentedScreenKey = "recordsPresentedScreen"
    /// Also used by Sparkle when the bundle has an updater.
    public static let automaticUpdateChecksKey = "SUEnableAutomaticChecks"
    public static let recordingModeKey = "recordingMode"
    /// "Ricorda per questa riunione": JSON of `[RememberedMeeting]`.
    public static let rememberedMeetingsKey = "rememberedMeetings"

    /// "Modalità": the mode a call starts in unless its meeting is remembered. Normale by default.
    public static func recordingMode(_ defaults: UserDefaults = .standard) -> RecordingMode {
        defaults.string(forKey: recordingModeKey).flatMap(RecordingMode.init(rawValue:)) ?? .normal
    }

    /// "Chiudi da sola dopo 10 secondi": the end question closes the recording when nobody answers. On by default.
    public static func autoClose(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: autoCloseKey) as? Bool ?? true
    }

    /// "Registra anche lo schermo o la finestra che presento": what is presented goes into the video. On by default.
    public static func recordsPresentedScreen(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: recordsPresentedScreenKey) as? Bool ?? true
    }

    public static func automaticUpdateChecks(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: automaticUpdateChecksKey) as? Bool ?? true
    }

    /// "Pannello durante la registrazione": the pill on screen while recording. Off by default; the question always shows.
    public static func floatingPanel(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: floatingPanelKey)
    }

    /// "Avvio della registrazione": ask every time (the default) or start on its own.
    public static func recordingStart(_ defaults: UserDefaults = .standard) -> RecordingStart {
        defaults.string(forKey: recordingStartKey).flatMap(RecordingStart.init(rawValue:)) ?? .ask
    }

    /// Days before an unsaved video and its call folder are deleted.
    public static func quarantineDays(_ defaults: UserDefaults = .standard) -> Int {
        let days = defaults.integer(forKey: quarantineDaysKey)
        return days > 0 ? days : Int(retentionDays)
    }

    /// Where "Salva…" opens the first time.
    public static func saveFolder(_ defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: saveFolderKey)
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Call").path
    }

    /// The notes projects, outside the repository: `~/Library/Application Support/MeetRecorder/projects.json`.
    public static var projectsFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MeetRecorder/projects.json")
    }

    /// The projects the notes can run in; none while the file is missing or unreadable.
    public static func projects(file: URL = projectsFile) -> [NotesProject] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([NotesProject].self, from: data)) ?? []
    }

    public static func setProjects(_ projects: [NotesProject], file: URL = projectsFile) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(projects).write(to: file, options: .atomic)
    }
}

/// What happens when the detector finds a call: ask first, or record on its own.
public enum RecordingStart: String, Sendable, Equatable {
    case ask
    case automatic
}

/// A project of the notes picker: the `claude` run starts in `path` with `CLAUDE_CONFIG_DIR = accountConfigDir`.
public struct NotesProject: Codable, Equatable, Sendable {
    public var name: String
    /// Absolute path of the project root.
    public var path: String
    /// Absolute path of the Claude account dir; nil = the default `~/.claude`.
    public var accountConfigDir: String?
    public var notesEngine: String?
    public var codexModel: String?
    public var codexEffort: String?

    public init(name: String, path: String, accountConfigDir: String?, notesEngine: String? = nil,
                codexModel: String? = nil, codexEffort: String? = nil) {
        self.name = name
        self.path = path
        self.accountConfigDir = accountConfigDir
        self.notesEngine = notesEngine
        self.codexModel = codexModel
        self.codexEffort = codexEffort
    }

    enum CodingKeys: String, CodingKey {
        case name, path
        case accountConfigDir = "account_config_dir"
        case notesEngine = "notes_engine"
        case codexModel = "codex_model"
        case codexEffort = "codex_effort"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(path, forKey: .path)
        try c.encode(accountConfigDir, forKey: .accountConfigDir)
        try c.encodeIfPresent(notesEngine, forKey: .notesEngine)
        try c.encodeIfPresent(codexModel, forKey: .codexModel)
        try c.encodeIfPresent(codexEffort, forKey: .codexEffort)
    }
}
