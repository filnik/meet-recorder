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

    /// One span per mode in use, from `startS` until the next span or the end.
    public struct ModeSpan: Codable, Sendable, Equatable {
        public var mode: RecordingMode
        public var startS: Double

        public init(mode: RecordingMode, startS: Double) {
            self.mode = mode
            self.startS = startS
        }

        enum CodingKeys: String, CodingKey {
            case mode
            case startS = "start_s"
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
    /// The modes the call was recorded in; empty in files written before the modes existed.
    public var modes: [ModeSpan]
    /// Where `call.mp4` shows the screen or window the user presented instead of Meet; empty in older files.
    public var presented: [Interval]

    public init(
        title: String?, meetCode: String?, start: Date, end: Date? = nil, durationS: Double = 0, video: String?,
        videoState: VideoState = .quarantine, deleteAfter: Date, notVisible: [Interval] = [], interruptedAtS: Double? = nil,
        videoDeclined: Bool = false, modes: [ModeSpan] = [], presented: [Interval] = []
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
        self.modes = modes
        self.presented = presented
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
        case modes, presented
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
        modes = try c.decodeIfPresent([ModeSpan].self, forKey: .modes) ?? []
        presented = try c.decodeIfPresent([Interval].self, forKey: .presented) ?? []
    }

    /// The spans of a timeline of modes (each with when it began), counted from `start`: a mode chosen before the first
    /// frame starts at 0, and a mode equal to the one before it adds nothing.
    public static func spans(_ timeline: [(mode: RecordingMode, at: Date)], start: Date) -> [ModeSpan] {
        var spans: [ModeSpan] = []
        for entry in timeline {
            let at = max(0, entry.at.timeIntervalSince(start)).rounded(1)
            if let last = spans.last, last.startS >= at { spans.removeLast() }
            if spans.last?.mode == entry.mode { continue }
            spans.append(ModeSpan(mode: entry.mode, startS: at))
        }
        return spans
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
        try c.encode(modes, forKey: .modes)
        try c.encode(presented, forKey: .presented)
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

    /// Start time followed by the Meet title or code. Replace "/" and ":" and the glob characters "[]*?{}"
    /// with dashes so Codex can use the folder as a literal path in its permission rules.
    public static func name(start: Date, title: MeetTitle, calendar: Calendar = .current) -> String {
        let label = title.name ?? title.code ?? "Meet"
        var cleaned = label.components(separatedBy: CharacterSet(charactersIn: "/:[]*?{}")).joined(separator: "-")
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
        root: URL, start: Date, title: MeetTitle, days: Double = Settings.retentionDays, mode: RecordingMode = .normal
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
            deleteAfter: start.addingTimeInterval(days * 86400), modes: [CallMeta.ModeSpan(mode: mode, startS: 0)])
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
    /// after the start, and at least a day from `now`.
    public func keepInQuarantine(days: Int, declined: Bool = false, now: Date = Date()) throws {
        var meta = try readMeta()
        guard meta.videoState != .saved else { return }
        meta.videoState = .quarantine
        meta.videoDeclined = declined || meta.videoDeclined
        // Never sooner than a day from now: a call older than its quarantine must not lose the video at the next sweep.
        meta.deleteAfter = max(meta.start.addingTimeInterval(Double(days) * 86400), now.addingTimeInterval(86400))
        try write(meta)
    }

    /// "Salva…": moves the video to `destination` and records it in `meta.json`, also when it
    /// was saved somewhere else before. Retention never touches it again.
    public func saveVideo(to destination: URL) throws {
        let fm = FileManager.default
        var meta = try readMeta()
        let source = meta.videoState == .saved ? meta.video.map { URL(fileURLWithPath: $0) } ?? video : video
        if !Self.sameFile(source, destination) {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.move(source, to: destination)
        }
        meta.video = destination.path
        meta.videoState = .saved
        meta.videoDeclined = false
        try write(meta)
    }

    /// "Non salvare" on a saved video: moves it back as `call.mp4` and returns to quarantine, declined. The delete date
    /// is the usual one, but never sooner than a day from `now`: the file must not vanish at the next sweep.
    public func restoreVideo(days: Int, now: Date = Date()) throws {
        var meta = try readMeta()
        if meta.videoState == .saved, let saved = meta.video.map({ URL(fileURLWithPath: $0) }), !Self.sameFile(saved, video) {
            try Self.move(saved, to: video)
        }
        meta.video = video.path
        meta.videoState = .quarantine
        meta.videoDeclined = true
        meta.deleteAfter = max(meta.start.addingTimeInterval(Double(days) * 86400), now.addingTimeInterval(86400))
        try write(meta)
    }

    /// The two paths are one file (also spelled with another case, or through a link).
    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let x = try? a.resourceValues(forKeys: keys).fileResourceIdentifier,
            let y = try? b.resourceValues(forKeys: keys).fileResourceIdentifier
        else { return a.standardizedFileURL == b.standardizedFileURL }
        return x.isEqual(y)
    }

    /// Moves `source` to `destination` through a temporary name beside the destination: the file already there is
    /// replaced only once the whole video has arrived, and a failure leaves both as they were.
    static func move(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).part")
        do {
            try fm.moveItem(at: source, to: temporary)
        } catch {
            try? fm.removeItem(at: temporary)
            throw error
        }
        do {
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try fm.moveItem(at: temporary, to: destination)
            }
        } catch {
            try? fm.moveItem(at: temporary, to: source)
            throw error
        }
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
