import Foundation

/// `meta.json`, in the shape fixed by docs/contracts.md. Every `_s` time counts from `start`, which is second 0 of
/// `call.mp4` once the first frame arrived.
public struct CallMeta: Codable, Sendable, Equatable {
    public enum VideoState: String, Codable, Sendable {
        /// In the call folder until retention deletes it (also while recording).
        case quarantine
        /// Moved by "Salva…" to `video`; never touched again.
        case saved
        case deleted
    }

    public struct Interval: Codable, Sendable, Equatable {
        public var startS: Double
        public var endS: Double

        public init(startS: Double, endS: Double) {
            self.startS = startS
            self.endS = endS
        }

        enum CodingKeys: String, CodingKey {
            case startS = "start_s"
            case endS = "end_s"
        }
    }

    public var version = 1
    public var title: String?
    public var meetCode: String?
    public var start: Date
    public var end: Date?
    public var durationS: Double
    public var video: String?
    public var videoState: VideoState
    public var deleteAfter: Date
    public var notVisible: [Interval]
    /// "Registrazione interrotta alle HH:MM" is `start + interruptedAtS`.
    public var interruptedAtS: Double?
    /// "Non salvare" was chosen: the video stays in quarantine and the recap row remembers it after a relaunch.
    public var videoDeclined: Bool

    public init(
        title: String?, meetCode: String?, start: Date, end: Date? = nil, durationS: Double = 0, video: String?,
        videoState: VideoState = .quarantine, deleteAfter: Date, notVisible: [Interval] = [], interruptedAtS: Double? = nil,
        videoDeclined: Bool = false
    ) {
        self.title = title
        self.meetCode = meetCode
        self.start = start
        self.end = end
        self.durationS = durationS
        self.video = video
        self.videoState = videoState
        self.deleteAfter = deleteAfter
        self.notVisible = notVisible
        self.interruptedAtS = interruptedAtS
        self.videoDeclined = videoDeclined
    }

    enum CodingKeys: String, CodingKey {
        case version, title, start, end, video
        case meetCode = "meet_code"
        case durationS = "duration_s"
        case videoState = "video_state"
        case deleteAfter = "delete_after"
        case notVisible = "not_visible"
        case interruptedAtS = "interrupted_at_s"
        case videoDeclined = "video_declined"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        meetCode = try c.decodeIfPresent(String.self, forKey: .meetCode)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end)
        durationS = try c.decode(Double.self, forKey: .durationS)
        video = try c.decodeIfPresent(String.self, forKey: .video)
        videoState = try c.decode(VideoState.self, forKey: .videoState)
        deleteAfter = try c.decode(Date.self, forKey: .deleteAfter)
        notVisible = try c.decode([Interval].self, forKey: .notVisible)
        interruptedAtS = try c.decodeIfPresent(Double.self, forKey: .interruptedAtS)
        // Written by older builds without it.
        videoDeclined = try c.decodeIfPresent(Bool.self, forKey: .videoDeclined) ?? false
    }

    // Nullable keys are written as null, never left out.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(title, forKey: .title)
        try c.encode(meetCode, forKey: .meetCode)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(durationS.rounded(3), forKey: .durationS)
        try c.encode(video, forKey: .video)
        try c.encode(videoState, forKey: .videoState)
        try c.encode(deleteAfter, forKey: .deleteAfter)
        try c.encode(notVisible, forKey: .notVisible)
        try c.encode(interruptedAtS, forKey: .interruptedAtS)
        try c.encode(videoDeclined, forKey: .videoDeclined)
    }
}

/// `markers.json`.
public struct MarkersFile: Codable, Sendable, Equatable {
    public struct Marker: Codable, Sendable, Equatable {
        public var tS: Double
        public var note: String?

        enum CodingKeys: String, CodingKey {
            case note
            case tS = "t_s"
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(tS, forKey: .tS)
            try c.encode(note, forKey: .note)
        }
    }

    public var version = 1
    public var markers: [Marker] = []
}

/// `~/Movies/Meet/<yyyy-MM-dd HHmm> <title>/`: one folder per call, with `latest` pointing at the newest.
public struct CallFolder: Sendable {
    public let url: URL

    public var video: URL { url.appendingPathComponent("call.mp4") }
    public var meta: URL { url.appendingPathComponent("meta.json") }
    public var markers: URL { url.appendingPathComponent("markers.json") }
    public var levels: URL { url.appendingPathComponent("levels.json") }
    public var voiceActivity: URL { url.appendingPathComponent("voice-activity.json") }
    public var whisperAudio: URL { url.appendingPathComponent("audio-16k.wav") }
    public var frames: URL { url.appendingPathComponent("frames", isDirectory: true) }
    public var sheets: URL { url.appendingPathComponent("sheets", isDirectory: true) }
    public var framesManifest: URL { url.appendingPathComponent("frames-manifest.json") }

    public init(url: URL) {
        self.url = url
    }

    /// The folder name: start time, then the Meet title, else the meeting code, with "/" and ":" made "-".
    public static func name(start: Date, title: MeetTitle, calendar: Calendar = .current) -> String {
        let label = title.name ?? title.code ?? "Meet"
        var cleaned = label.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        cleaned = cleaned.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if cleaned.hasPrefix(".") { cleaned = "-" + cleaned.dropFirst() }
        if cleaned.count > 80 { cleaned = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces) }
        return "\(dayString(start, calendar: calendar)) \(timeString(start, calendar: calendar)) \(cleaned)"
    }

    static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func timeString(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// "HH:MM", for "Registrazione interrotta alle HH:MM".
    public static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// Creates the folder (adding " (2)", " (3)"… when the name is taken), writes `meta.json` and points `latest` at it.
    public static func create(
        root: URL, start: Date, title: MeetTitle, days: Double = Settings.retentionDays
    ) throws -> (CallFolder, CallMeta) {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let base = name(start: start, title: title)
        var candidate = root.appendingPathComponent(base, isDirectory: true)
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(base) (\(index))", isDirectory: true)
            index += 1
        }
        try fm.createDirectory(at: candidate, withIntermediateDirectories: false)
        let folder = CallFolder(url: candidate)
        let meta = CallMeta(
            title: title.name, meetCode: title.code, start: start, video: folder.video.path,
            deleteAfter: start.addingTimeInterval(days * 86400))
        try folder.write(meta)
        try folder.pointLatest(root: root)
        return (folder, meta)
    }

    public func pointLatest(root: URL) throws {
        let link = root.appendingPathComponent("latest")
        let fm = FileManager.default
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil || fm.fileExists(atPath: link.path) {
            try fm.removeItem(at: link)
        }
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: url.lastPathComponent)
    }

    public func write(_ meta: CallMeta) throws {
        try JSON.write(meta, to: self.meta)
    }

    public func readMeta() throws -> CallMeta {
        try JSON.read(CallMeta.self, from: meta)
    }

    /// Appends a marker to `markers.json`; `start` is second 0 of the video.
    @discardableResult
    public func addMarker(note: String?, at date: Date, start: Date) throws -> MarkersFile.Marker {
        var file = (try? JSON.read(MarkersFile.self, from: markers)) ?? MarkersFile()
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let marker = MarkersFile.Marker(
            tS: max(0, date.timeIntervalSince(start)).rounded(1), note: trimmed?.isEmpty == false ? trimmed : nil)
        file.markers.append(marker)
        try JSON.write(file, to: markers)
        return marker
    }

    /// The note typed on the pill after "Segna": it belongs to the last marker. An empty note clears it.
    public func noteLastMarker(_ note: String?) throws {
        var file = try JSON.read(MarkersFile.self, from: markers)
        guard !file.markers.isEmpty else { return }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        file.markers[file.markers.count - 1].note = trimmed?.isEmpty == false ? trimmed : nil
        try JSON.write(file, to: markers)
    }

    /// "Non salvare" (`declined`), or the recap closed without a choice: the video stays in quarantine until `days`
    /// after the start.
    public func keepInQuarantine(days: Int, declined: Bool = false) throws {
        var meta = try readMeta()
        guard meta.videoState != .saved else { return }
        meta.videoState = .quarantine
        meta.videoDeclined = declined || meta.videoDeclined
        meta.deleteAfter = meta.start.addingTimeInterval(Double(days) * 86400)
        try write(meta)
    }

    /// "Salva…": moves `call.mp4` to `destination` and records it in `meta.json`. Retention never touches it again.
    public func saveVideo(to destination: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: video, to: destination)
        var meta = try readMeta()
        meta.video = destination.path
        meta.videoState = .saved
        meta.videoDeclined = false
        try write(meta)
    }

    /// "Ferma e scarta": the whole folder goes, and `latest` with it when it pointed here.
    public func discard(root: URL) throws {
        let link = root.appendingPathComponent("latest")
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == url.lastPathComponent {
            try? FileManager.default.removeItem(at: link)
        }
        try FileManager.default.removeItem(at: url)
    }
}
