import Foundation

/// File names inside the call folder (docs/contracts.md).
public enum CallFile {
    public static let request = "notes-request.json"
    public static let notes = "notes.json"
    public static let run = "notes-run.json"
    public static let log = "notes-run.log"
    public static let meta = "meta.json"
    public static let markers = "markers.json"
    public static let prepared = "prepared.json"
    public static let framesManifest = "frames-manifest.json"
    public static let video = "call.mp4"
    public static let transcriptSrt = "transcript/transcript.srt"
}

/// `notes-request.json`, written by the app when "Fai le note" is pressed.
public struct NotesRequest: Codable, Sendable, Equatable {
    public var version: Int
    public var questions: [String]
    public var projectRoot: String
    public var accountConfigDir: String?
    public var created: Date

    public init(version: Int = 1, questions: [String], projectRoot: String, accountConfigDir: String?, created: Date) {
        self.version = version
        self.questions = questions
        self.projectRoot = projectRoot
        self.accountConfigDir = accountConfigDir
        self.created = created
    }

    /// `helios-product`.
    public var projectName: String { URL(fileURLWithPath: projectRoot).lastPathComponent }

    /// `claude-work` for `~/.claude-work`, `claude` for the default account.
    public var accountName: String { Self.accountName(accountConfigDir) }

    public static func accountName(_ configDir: String?) -> String {
        guard let configDir else { return "claude" }
        let name = URL(fileURLWithPath: configDir).lastPathComponent
        return name.hasPrefix(".") ? String(name.dropFirst()) : name
    }
    /// Writes `notes-request.json` in the shape of docs/contracts.md, nulls written out.
    public func write(to url: URL) throws {
        try NotesJSON.write(
            [
                "version": version, "questions": questions, "project_root": projectRoot,
                "account_config_dir": accountConfigDir ?? NSNull(), "created": NotesJSON.iso(created),
            ] as [String: Any], to: url)
    }
}

/// `notes-run.json`, written by the app.
public struct NotesRunRecord: Sendable, Equatable {
    public enum State: String, Sendable { case running, done, partial, failed }

    public var sessionId: String
    public var projectRoot: String
    public var accountConfigDir: String?
    public var started: Date
    public var ended: Date?
    public var state: State
    public var error: String?
    public var log: String

    public init(
        sessionId: String, projectRoot: String, accountConfigDir: String?, started: Date, ended: Date?, state: State,
        error: String?, log: String
    ) {
        self.sessionId = sessionId
        self.projectRoot = projectRoot
        self.accountConfigDir = accountConfigDir
        self.started = started
        self.ended = ended
        self.state = state
        self.error = error
        self.log = log
    }

    var jsonObject: [String: Any] {
        [
            "session_id": sessionId, "project_root": projectRoot, "account_config_dir": accountConfigDir ?? NSNull(),
            "started": NotesJSON.iso(started), "ended": ended.map(NotesJSON.iso) ?? NSNull(), "state": state.rawValue,
            "error": error ?? NSNull(), "log": log,
        ]
    }

    public func write(to url: URL) throws { try NotesJSON.write(jsonObject, to: url) }

    public static func read(_ url: URL) -> NotesRunRecord? {
        guard let data = try? Data(contentsOf: url),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let started = (object["started"] as? String).flatMap(NotesJSON.date),
            let state = (object["state"] as? String).flatMap(State.init(rawValue:))
        else { return nil }
        return NotesRunRecord(
            sessionId: object["session_id"] as? String ?? "", projectRoot: object["project_root"] as? String ?? "",
            accountConfigDir: object["account_config_dir"] as? String, started: started,
            ended: (object["ended"] as? String).flatMap(NotesJSON.date), state: state, error: object["error"] as? String,
            log: object["log"] as? String ?? "")
    }
}

/// The part of `meta.json` the notes window reads.
public struct CallMeta: Codable, Sendable, Equatable {
    public enum VideoState: String, Codable, Sendable { case quarantine, saved, deleted }

    public var title: String?
    public var meetCode: String?
    public var start: Date
    public var end: Date?
    public var durationS: Double
    public var video: String?
    public var videoState: VideoState

    public init(
        title: String?, meetCode: String?, start: Date, end: Date?, durationS: Double, video: String?,
        videoState: VideoState
    ) {
        self.title = title
        self.meetCode = meetCode
        self.start = start
        self.end = end
        self.durationS = durationS
        self.video = video
        self.videoState = videoState
    }
}

/// `markers.json`.
public struct CallMarkers: Codable, Sendable, Equatable {
    public struct Marker: Codable, Sendable, Equatable {
        public var tS: Double
        public var note: String?

        public init(tS: Double, note: String?) {
            self.tS = tS
            self.note = note
        }
    }

    public var markers: [Marker]
}

/// The part of `frames-manifest.json` the keyframe strip reads.
public struct FramesManifest: Codable, Sendable, Equatable {
    public struct Frame: Codable, Sendable, Equatable {
        public var file: String
        public var tS: Double

        public init(file: String, tS: Double) {
            self.file = file
            self.tS = tS
        }
    }

    public var frames: [Frame]
}

/// The part of `prepared.json` (written by `prepare.py`) used before `notes.json` exists.
public struct PreparedFile: Codable, Sendable, Equatable {
    public struct Turn: Codable, Sendable, Equatable {
        public enum Who: String, Codable, Sendable { case me, others, both }

        public var startS: Double
        public var endS: Double
        public var who: Who

        public init(startS: Double, endS: Double, who: Who) {
            self.startS = startS
            self.endS = endS
            self.who = who
        }
    }

    public var language: String?
    public var turns: [Turn]
}

enum CallFolderReader {
    static func decode<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? NotesJSON.decoder.decode(type, from: data)
    }

    /// A JSON file as a dictionary.
    static func object(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
